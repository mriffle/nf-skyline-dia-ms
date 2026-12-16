// The MS files Osprey tunes its prediction models on, from the carafe.* file parameters
// (carafe.spectra_file, or carafe.spectra_dir with its glob or regex). With Osprey these name
// the training files of Osprey's own models, and the Java Carafe step does not run.
//
// The files are treated as the files to be quantified are: a .raw file is read as it is with
// use_vendor_raw and converted to mzML otherwise.

include { get_ms_files as get_osprey_training_ms_files } from "../get_ms_files"
include { is_panorama_url } from "../get_ms_files"
include { panorama_auth_required_for_url } from "../get_ms_files"
include { get_carafe_file_regex } from "../../workflows/carafe"
include { PANORAMA_GET_MS_FILE } from "../../modules/panorama"
include { PANORAMA_PUBLIC_GET_MS_FILE } from "../../modules/panorama"
include { MSCONVERT } from "../../modules/msconvert"
include { resolve_user_path } from "../../modules/utils.nf"
include { run_is_aborted } from "../../modules/utils.nf"

workflow get_osprey_training_files {
    take:
        aws_secret_id
        quant_ms_file_ch       // [batch, file]: the files to be quantified, converted if they are
        quant_ms_file_json     // their names before conversion, as get_ms_files lists them

    main:
        if (params.carafe.spectra_file != null) {
            if (is_panorama_url(params.carafe.spectra_file)) {
                training_url_ch = Channel.of(['training', params.carafe.spectra_file])
                if (panorama_auth_required_for_url(params.carafe.spectra_file)) {
                    PANORAMA_GET_MS_FILE(training_url_ch, aws_secret_id)
                    resolved_ch = PANORAMA_GET_MS_FILE.out.panorama_file.map { it[1] }
                } else {
                    PANORAMA_PUBLIC_GET_MS_FILE(training_url_ch)
                    resolved_ch = PANORAMA_PUBLIC_GET_MS_FILE.out.panorama_file.map { it[1] }
                }
            } else {
                resolved_ch = Channel.of(resolve_user_path(params.carafe.spectra_file, 'carafe.spectra_file'))
            }
        } else {
            get_osprey_training_ms_files(
                params.carafe.spectra_dir,
                get_carafe_file_regex(params.carafe.spectra_glob, params.carafe.spectra_regex),
                null,
                aws_secret_id,
                ['raw', 'mzML'],
                'carafe.spectra_dir',
                false
            )
            resolved_ch = get_osprey_training_ms_files.out.ms_file_ch.map { it[1] }
        }

        if (params.use_vendor_raw) {
            ready_ch = resolved_ch
        } else {
            // A .raw training file that is also to be quantified is converted once: the mzML
            // file of the search is used. Two conversions of one file would run at the same
            // time and write the same file of the mzML cache, which is named after the .raw
            // file, perhaps while another step reads it. A training file is taken to be a
            // file to be quantified when the two have the same name, as that cache does.
            quant_names_ch = quant_ms_file_json.map { json -> ms_file_names_in_json(json) }

            resolved_ch
                .combine(quant_names_ch.map { [it] })
                .branch { ms_file, quant_names ->
                    mzml: ms_file.name.endsWith('.mzML')
                        return ms_file
                    shared: ms_file.name in quant_names
                        return [ms_file.baseName, ms_file]
                    raw: true
                        return ms_file
                }
                .set { training_ch }

            MSCONVERT(training_ch.raw)

            converted_with_quant_ch = training_ch.shared
                .combine(quant_ms_file_ch.map { batch, ms_file -> [ms_file.baseName, ms_file] }, by: 0)
                .map { base_name, raw_file, mzml_file -> mzml_file }

            ready_ch = training_ch.mzml.mix(MSCONVERT.out.mzml_file, converted_with_quant_ch)
        }

        // One item: the list of files, sorted by name, so that a resumed run sees the same
        // list. A file lost on the way here would be training on less than was asked for, so
        // the number is checked (not on a run that is stopping, where the list is cut short).
        training_list_ch = ready_ch
            .toSortedList { a, b -> a.name <=> b.name }
            .map { [it] }
            .combine(resolved_ch.count())
            .filter { !run_is_aborted() }
            .map { files, n_resolved ->
                if (files.size() != n_resolved) {
                    error "Found ${n_resolved} training files for Osprey but only ${files.size()} " +
                          "reached its tuning step: ${files.collect { it.name }.join(', ')}"
                }
                return files
            }
            .first()    // a value channel, so that what is made from it reaches every task of a step

    emit:
        training_files = training_list_ch
}

/**
 * The file names in the JSON text get_ms_files emits: a list, or a map of lists by batch.
 */
def ms_file_names_in_json(json) {
    def parsed = new groovy.json.JsonSlurperClassic().parseText(json.toString())
    def lists = parsed instanceof Map ? parsed.values().toList() : [parsed]
    return lists.flatten().collect { it.toString() }
}
