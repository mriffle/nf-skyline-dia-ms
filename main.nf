#!/usr/bin/env nextflow

nextflow.enable.dsl = 2

// functions for parameter validation
include { validateParameters } from 'plugin/nf-schema'

// Sub workflows
include { get_input_files } from "./subworkflows/get_input_files"
include { get_replicate_metadata } from "./subworkflows/get_replicate_metadata"
include { get_ms_files as get_narrow_ms_files } from "./subworkflows/get_ms_files"
include { get_ms_files as get_wide_ms_files } from "./subworkflows/get_ms_files"
include { carafe } from "./workflows/carafe"
include { get_osprey_training_files } from "./subworkflows/osprey/get_training_files"
include { dia_search } from "./workflows/dia_search"
include { skyline } from "./workflows/skyline"
include { panorama_upload_results } from "./subworkflows/panorama_upload"
include { panorama_upload_mzmls } from "./subworkflows/panorama_upload"
include { save_run_details } from "./subworkflows/save_run_details"
include { get_pdc_files } from "./subworkflows/get_pdc_files"
include { combine_file_hashes } from "./subworkflows/combine_file_hashes"

// modules
include { GET_AWS_USER_ID } from "./modules/aws"
include { BUILD_AWS_SECRETS } from "./modules/aws"

// useful functions and variables
include { param_to_list } from "./modules/utils.nf"
include { resolve_user_path } from "./modules/utils.nf"
include { parse_batch_file } from "./modules/utils.nf"
include { validate_batch_names } from "./modules/utils.nf"
include { normalize_batch_map } from "./modules/utils.nf"
include { validate_document_name } from "./modules/utils.nf"
include { validate_batch_names_for_documents } from "./modules/utils.nf"
include { reject_whitespace_in_file_name } from "./modules/utils.nf"
include { require_spectra_dir } from "./modules/utils.nf"
include { carafe_library_requested } from "./modules/utils.nf"
include { check_modifications } from "./modules/modifications.nf"
include { digestion_option_parameters } from "./modules/modifications.nf"
include { check_digestion } from "./modules/digestion.nf"

// Check if old Skyline parameter variables are defined.
// If the old variable is defnied, return the params value of the old variable,
// otherwise return the params value of the new variable
def check_old_param_name(old_var, new_var) {
    def(section, param) = new_var.split(/\./)
    if(params[old_var] != null) {
        if(params[section][param] != null) {
            log.warn "Both params.$old_var and params.$new_var are defined!"
        }
        log.warn "Setting params.$new_var = params.$old_var"
        return params[old_var]
    }
    return params[section][param]
}

// check for old param variable names
params.skyline.document_name = check_old_param_name('skyline_document_name',
                                                    'skyline.document_name')
params.skyline.skip = check_old_param_name('skip_skyline',
                                            'skyline.skip')
params.skyline.template_file = check_old_param_name('skyline_template_file',
                                                    'skyline.template_file')
params.skyline.skyr_file = check_old_param_name('skyline_skyr_file',
                                                'skyline.skyr_file')

//
// The main workflow
//
workflow {

    // Slack notifications. Registered before anything that can fail, including parameter
    // validation: an error raised before a handler exists notifies no one. onComplete fires
    // once at the end of every run, whether it succeeded, failed or never got past its checks.
    workflow.onComplete = { slack_notify('complete') }

    all_ms_file_ch = null       // hold all mzml files generated
    all_mzml_ch = null

    // Validate input parameters
    validateParameters()

    // version file channels
    search_engine_version = null
    proteowizard_version = null
    dia_qc_version = null

    // The config file uploaded to Panorama with the results, in a channel that is empty
    // when there is none.
    config_file = run_config_file()
    if(config_file == null && params.panorama.upload) {
        log.warn "No config file was given with -c, so no config file will be uploaded to Panorama."
    }
    config_file_ch = Channel.fromList(config_file == null ? [] : [config_file])
    search_engine = params.search_engine == null ? 'null' : params.search_engine.toLowerCase().trim()

    // check for required params or incompatible params
    if(params.panorama.upload && !params.panorama.upload_url) {
        error "Panorama upload requested, but missing param: \'panorama.upload_url\'."
    }

    if(params.panorama.import_skyline) {
        if(!params.panorama.upload) {
            error "Import of Skyline document in Panorama requested, but \'panorama.upload\' is not set to true."
        }
        if(params.skyline.skip) {
            error "Import of Skyline document in Panorama requested, but \'skyline.skip\' is set to true."
        }
    }

    if (params.pdc.study_id && !params.msconvert_only) {
        def normalized_engine = params.search_engine == null ? null : params.search_engine.toString().toLowerCase().trim()
        if (normalized_engine != 'diann') {
            def shown = params.search_engine == null ? "null (no-search mode)" : "'${params.search_engine}'"
            error "When using the PDC branch (params.pdc.study_id is set), params.search_engine must be 'diann'. " +
                  "Got: ${shown}.\n" +
                  "  - To run a non-DIA-NN analysis, supply MS inputs via params.quant_spectra_dir instead of params.pdc.study_id.\n" +
                  "  - To download and convert PDC files without running a search, set params.msconvert_only = true."
        }
    }

    // use_vendor_raw skips msconvert for every search engine, but only DIA-NN, Osprey and
    // Skyline read vendor raw files. EncyclopeDIA and Cascadia need mzML, so with them the run failed
    // in the search step, after the inputs had been resolved, with nothing pointing at this
    // setting. Allowed with DIA-NN, with Osprey (which reads Thermo .raw files natively) and
    // with no search (Skyline alone reads the files).
    // Checked first of the use_vendor_raw guards: do_demultiplex is true by default, and
    // being told to turn it off would be the wrong advice here. Not checked in
    // msconvert_only mode, where no search runs; the guard below covers that.
    if(params.use_vendor_raw && !params.msconvert_only && search_engine in ['encyclopedia', 'cascadia']) {
        error "Parameter `use_vendor_raw` cannot be true when `search_engine` is '${params.search_engine}'.\n" +
              "  use_vendor_raw skips msconvert and hands the vendor raw files to the search engine,\n" +
              "  but EncyclopeDIA and Cascadia read mzML only. DIA-NN and Osprey are the search\n" +
              "  engines that read vendor raw files.\n" +
              "  - To keep this search engine, set use_vendor_raw = false.\n" +
              "  - To search the raw files directly, set search_engine = 'diann' or 'osprey'."
    }

    // The modifications are stated once (modifications.fixed, modifications.variable) and the
    // workflow writes each program's options from them. A request that the program which
    // makes this run's spectral library cannot honour stops the run here: each of those
    // programs fails silently, or after the search, when asked for a modification it does
    // not know. The lines it returns go into the run details. See modules/modifications.nf.
    //
    // The same for the peptides to look for (digestion.*, precursors.*): modules/digestion.nf.
    // check_modifications() comes first because it checks the option strings, for both.
    setting_details = params.msconvert_only ? [] : check_modifications() + check_digestion()

    // DIA-NN flags that the workflow passes itself, or that would break one of its DIA-NN
    // steps, must not also be in diann.search_params. Checked for DIA-NN searches only.
    if(search_engine == 'diann' && !params.msconvert_only) {
        check_diann_search_params()
    }

    // The same for Osprey, whose steps must all be given the same options; and the inputs
    // Osprey cannot use. See docs/source/osprey.rst.
    if(search_engine == 'osprey' && !params.msconvert_only) {
        check_osprey_params()
        warn_about_osprey_memory_cap()
    }

    // Demultiplexing overlapping DIA windows requires msconvert. use_vendor_raw skips
    // msconvert and hands the raw files to DIA-NN and Skyline, neither of which
    // demultiplexes them, so the two settings cannot both be set. Checked before the
    // msconvert_only guard below so a config with all three flags reports the conflict
    // that changes results, not the no-op one.
    if(params.use_vendor_raw && params.msconvert.do_demultiplex) {
        error "Parameter `msconvert.do_demultiplex` cannot be true when `use_vendor_raw` is true.\n" +
              "  Demultiplexing overlapping DIA windows requires msconvert, but use_vendor_raw feeds\n" +
              "  the vendor raw files directly to the search engine and Skyline, neither of which demultiplexes them.\n" +
              "  - If your DIA windows overlap (staggered windows), set use_vendor_raw = false.\n" +
              "  - If they do not overlap, set msconvert.do_demultiplex = false."
    }

    // msconvert_only exists to run msconvert; use_vendor_raw skips it, leaving nothing to do.
    if(params.msconvert_only && params.use_vendor_raw) {
        error "Parameter `msconvert_only` requires `use_vendor_raw` to be false.\n" +
              "  msconvert_only converts spectra with msconvert and exits, but use_vendor_raw\n" +
              "  skips msconvert, so no files would be converted."
    }

    // Say so when the resource caps will cut down what the larger steps ask for.
    warn_about_low_resource_caps()

    // Fail fast on Carafe param-combination errors before any process runs.
    carafe_enabled()

    // The MS files to quantify come from a PDC study or from quant_spectra_dir. Without
    // either there is nothing to run on. Checked here, before the first thing that reads
    // the directories (the Panorama authentication check just below).
    if(!params.pdc.study_id) {
        require_spectra_dir(params.quant_spectra_dir, 'quant_spectra_dir',
                            'the directory that holds the MS files to quantify ' +
                            '(it is required unless `pdc.study_id` is set)')
    }

    // if accessing panoramaweb and running on aws, set up an aws secret
    if(workflow.profile == 'aws' && is_panorama_authentication_required()) {
        GET_AWS_USER_ID()
        BUILD_AWS_SECRETS(GET_AWS_USER_ID.out)
        aws_secret_id = BUILD_AWS_SECRETS.out.aws_secret_id
    } else {
        aws_secret_id = Channel.of('none').collect()    // ensure this is a value channel
    }

    // get raw/mzML files
    use_batch_mode = params.quant_spectra_dir instanceof Map || params.pdc.batch_file != null

    // Resolve and validate batch definitions up front, before any input resolution runs, so a
    // bad batch name or malformed batch file fails before the first file is listed or converted.
    pdc_batch_map = params.pdc.batch_file == null ? null
                                                 : parse_batch_file(params.pdc.batch_file, 'pdc.batch_file')

    // Batch names are trimmed here and this one normalized value feeds both get_ms_files and
    // batch_name_list, so the two can never disagree about a batch's name.
    quant_spectra_dir = normalize_batch_map(params.quant_spectra_dir, 'quant_spectra_dir')

    // The Skyline document name becomes part of file names too, so it is checked here with
    // the batch names. It is not used when no document is made.
    if(!params.msconvert_only && !params.skyline.skip) {
        validate_document_name(params.skyline.document_name, 'skyline.document_name')

        // On PDC runs the default name 'final' is replaced by the study name. A name fetched
        // from PDC is reduced to letters and underscores by PDC_client; one taken from the
        // config (with pdc.metadata_tsv) is used as it is.
        if(params.pdc.study_id && params.pdc.metadata_tsv != null && params.skyline.document_name == 'final') {
            if(params.pdc.study_name != null) {
                validate_document_name(params.pdc.study_name, 'pdc.study_name')
            } else {
                validate_document_name(params.pdc.study_id, 'pdc.study_id')
            }
        }

        // In multi-batch mode the batch name is part of the document name
        // (<document_name>_<batch>), so it cannot contain those characters either.
        if(quant_spectra_dir instanceof Map) {
            validate_batch_names_for_documents(quant_spectra_dir.keySet(), 'quant_spectra_dir')
        }
        if(pdc_batch_map != null) {
            validate_batch_names_for_documents(pdc_batch_map.values().toList().unique(), 'pdc.batch_file')
        }
    }

    // Input files may have spaces in their names, with one exception. The gene-level table
    // is read by EXPORT_GENE_REPORTS, which is part of the QC reporting code and has not
    // been made to cope with one. That step runs last, so without these checks the run would
    // fail only after everything else had finished. Checked only when the step will run.
    if(!params.msconvert_only && !params.skyline.skip &&
       (!params.qc_report.skip || !params.batch_report.skip)) {
        reject_whitespace_in_file_name(
            params.pdc.gene_level_data, 'pdc.gene_level_data',
            'The gene report step cannot read a table whose file name contains a space.')

        // The same step reads the QC database, and takes only one that was built per gene,
        // which is what skyline.group_by_gene does. Without it the step stops with
        // "Precursors in database must be grouped by gene!" (audit item R72).
        if(params.pdc.gene_level_data != null && !params.skyline.group_by_gene) {
            error "Parameter `pdc.gene_level_data` requires `skyline.group_by_gene` to be true.\n" +
                  "  The gene report step, which runs last, reads a QC database built per gene,\n" +
                  "  and the database is built per gene only when skyline.group_by_gene is true.\n" +
                  "  - To get the gene reports, set skyline.group_by_gene = true. The Skyline\n" +
                  "    document is then grouped by gene as well.\n" +
                  "  - To keep a document grouped by protein, remove pdc.gene_level_data."
        }
    }

    quant_spectra_file_json = Channel.empty()
    if(params.pdc.study_id) {
        get_pdc_files()
        wide_ms_file_ch = get_pdc_files.out.wide_ms_file_ch
        wide_mzml_ch = get_pdc_files.out.converted_mzml_ch
        pdc_study_name = get_pdc_files.out.study_name
        pdc_result_files = get_pdc_files.out.pdc_files
        pdc_study_metadata = get_pdc_files.out.metadata
        pdc_client_version = get_pdc_files.out.pdc_client_version
        batch_name_list = pdc_batch_map == null ? [null] : pdc_batch_map.values().toList().unique().sort()
        if(params.skyline.document_name == 'final') {
            skyline_document_name = pdc_study_name
         } else {
            skyline_document_name = Channel.value(params.skyline.document_name)
         }
    } else {
        String quant_spectra_regex = get_file_regex(
            params.quant_spectra_glob, params.quant_spectra_regex, 'quant_spectra'
        )
        get_wide_ms_files(
            quant_spectra_dir,
            quant_spectra_regex,
            params.files_per_quant_batch,
            aws_secret_id,
            allowed_ms_extensions_for_engine(params.search_engine),
            'quant_spectra_dir',
            !params.use_vendor_raw
        )
        wide_ms_file_ch = get_wide_ms_files.out.ms_file_ch
        wide_mzml_ch = get_wide_ms_files.out.converted_mzml_ch
        quant_spectra_file_json = get_wide_ms_files.out.file_json
        pdc_study_name = null
        pdc_result_files = Channel.empty()
        pdc_study_metadata = Channel.empty()
        pdc_client_version = Channel.empty()
        batch_name_list = use_batch_mode ? quant_spectra_dir.collect{ k, v -> k } : [null]
        skyline_document_name = Channel.value(params.skyline.document_name)
    }

    narrow_ms_file_ch = null
    chrom_lib_file_json = null
    if(params.chromatogram_library_spectra_dir != null) {
        String chrom_lib_spectra_regex = get_file_regex(
            params.chromatogram_library_spectra_glob, params.chromatogram_library_spectra_regex,
            'chromatogram_library_spectra'
        )
        get_narrow_ms_files(
            params.chromatogram_library_spectra_dir,
            chrom_lib_spectra_regex,
            params.files_per_chrom_lib,
            aws_secret_id,
            allowed_ms_extensions_for_engine(params.search_engine),
            'chromatogram_library_spectra_dir',
            !params.use_vendor_raw
        )
        narrow_ms_file_ch = get_narrow_ms_files.out.ms_file_ch
        chrom_lib_file_json = get_narrow_ms_files.out.file_json
        all_ms_file_ch = wide_ms_file_ch.concat(narrow_ms_file_ch).map{ it -> it[1] }
        all_mzml_ch = wide_mzml_ch.concat(get_narrow_ms_files.out.converted_mzml_ch)
    } else {
        chrom_lib_file_json = Channel.value("[]")
        all_ms_file_ch = wide_ms_file_ch.map{ it -> it[1] }
        all_mzml_ch = wide_mzml_ch
    }

    // only perform msconvert and terminate
    if(params.msconvert_only) {

        // save details about this run
        input_files = all_ms_file_ch.map{ it -> ['Spectra File', it.baseName] }
        version_files = Channel.empty()
        save_run_details(input_files.collect(), version_files.collect(), [])
        run_details_file = save_run_details.out.run_details

        // if requested, upload mzMLs to panorama
        if(params.panorama.upload) {
            panorama_upload_mzmls(
                params.panorama.upload_url,
                all_ms_file_ch,
                run_details_file,
                config_file_ch,
                aws_secret_id
            )
        }

        // This mode never reaches the end of the workflow block, so say "started" here.
        slack_notify('start')
        return
    }

    get_input_files(aws_secret_id)   // get input files

    // set up some convenience variables
    if(params.pdc.study_id) {
        if(params.replicate_metadata) {
            log.warn "PDC metadata will override params.replicate_metadata"
        }
        replicate_metadata = get_pdc_files.out.annotations_csv
        replicate_metadata_report = Channel.empty()
    } else {
        get_replicate_metadata(
            quant_spectra_file_json,
            chrom_lib_file_json,
            aws_secret_id
        )
        replicate_metadata = get_replicate_metadata.out.validated_metadata
        replicate_metadata_report = get_replicate_metadata.out.validation_report
    }
    fasta = get_input_files.out.fasta
    skyline_template_zipfile = get_input_files.out.skyline_template_zipfile
    skyr_file_ch = get_input_files.out.skyr_files

    // Get input spectral library
    osprey_training_file_ch = null
    if(carafe_enabled() && search_engine == 'osprey') {
        // Osprey has Carafe's models built in, so the carafe.* file parameters name the files
        // it tunes them on, and the Carafe step does not run. See docs/source/osprey.rst.
        get_osprey_training_files(aws_secret_id, wide_ms_file_ch, quant_spectra_file_json)
        osprey_training_file_ch = get_osprey_training_files.out.training_files
        spectral_library = Channel.empty()
        carafe_version = Channel.empty()
    }
    else if(carafe_enabled()) {
        if(params.spectral_library) {
            log.warn "Carafe spectral library will override params.spectral_library"
        }
        // PDC-driven Carafe takes its files from the PDC download set; non-PDC modes
        // ignore this channel via carafe.nf's source-selection block.
        pdc_carafe_ch = (params.pdc.study_id && carafe_pdc_enabled())
            ? get_pdc_files.out.carafe_pdc_ms_file_ch
            : Channel.empty()
        carafe(fasta, aws_secret_id, pdc_carafe_ch)
        spectral_library = carafe.out.spectral_library
        carafe_version = carafe.out.carafe_version
    }
    else if(params.spectral_library) {
        spectral_library = get_input_files.out.spectral_library
        carafe_version = Channel.empty()
    } else {
        spectral_library = Channel.empty()
        carafe_version = Channel.empty()
    }

    dia_search(
        params.search_engine,
        fasta,
        spectral_library,
        narrow_ms_file_ch,
        wide_ms_file_ch,
        use_batch_mode,
        osprey_training_file_ch
    )
    search_engine_version = dia_search.out.search_engine_version
    final_speclib = dia_search.out.final_speclib

    if (search_engine == 'cascadia') {
        // Always use fasta generated by Cascadia search for Skyline
        skyline_fasta = dia_search.out.search_fasta
    } else {
        skyline_fasta = get_input_files.out.skyline_fasta
    }

    skyline (
        wide_ms_file_ch,
        skyline_template_zipfile,
        skyline_fasta,
        replicate_metadata,
        skyline_document_name,
        final_speclib,
        pdc_study_name,
        skyr_file_ch,
        use_batch_mode,
        batch_name_list
    )

    // Both are emitted by the skyline workflow but were never read back here, so they stayed
    // null from their declaration above and Channel.concat silently dropped them -- and
    // everything after them -- from the run details (audit finding C1).
    proteowizard_version = skyline.out.proteowizard_version
    dia_qc_version = skyline.out.dia_qc_version

    version_files = search_engine_version
        .concat(proteowizard_version,
                dia_qc_version,
                carafe_version,
                pdc_client_version)
        .splitText()

    input_files = fasta
        .map{ it -> ['Fasta file', it.name] }
        .concat(
            skyline_fasta.map{ it -> ['Skyline fasta file', it.name] },
            spectral_library.map{ it -> ['Spectra library', it.baseName] },
            all_ms_file_ch.map{ it -> ['Spectra file', it.baseName] }
        )
    if(osprey_training_file_ch != null) {
        input_files = input_files.mix(
            osprey_training_file_ch.flatMap{ files -> files.collect{ ['Osprey training file', it.baseName] } })
    }
    // What the search engine adds to the run details (Osprey: where it ran its prediction models).
    input_files = input_files.mix(dia_search.out.search_run_details)

    // setting_details: what was asked for and the options each program was given, a
    // plain list. It is not put into a channel here: a `concat` creates its next operator
    // while the run is going, and each one is another chance for the Nextflow defect of
    // audit item R80.
    save_run_details(input_files.collect(), version_files.collect(), setting_details)
    run_details_file = save_run_details.out.run_details

    fasta_files = fasta.concat(skyline_fasta).unique()
    combine_file_hashes(
        fasta_files, spectral_library,
        dia_search.out.search_file_stats,
        skyline.out.final_skyline_file,
        skyline.out.final_skyline_hash,
        skyline.out.skyline_reports_ch,
        skyline.out.qc_report_files,
        skyline.out.gene_reports,
        skyline.out.quant_tables,
        pdc_result_files,
        run_details_file
    )

    // upload results to Panorama
    if(params.panorama.upload) {

        // Everything a user needs to reproduce this run, uploaded to <run>/input-files.
        // The search FASTA is not used here: on Cascadia runs it is a search product, and it
        // is already uploaded to results/cascadia. What belongs here are the FASTAs the user
        // supplied -- params.fasta and, when set, params.skyline.fasta.
        panorama_input_files = get_input_files.out.fasta
            .concat(get_input_files.out.skyline_fasta)
            .unique()
            .concat(spectral_library,
                    skyr_file_ch,
                    skyline_template_zipfile)

        // The replicate metadata channel holds an empty placeholder file when no metadata was
        // supplied and the run is not a PDC study, so it is only uploaded when real metadata
        // exists. On PDC runs this is the annotations CSV generated from the study metadata.
        // Otherwise it is the file as the metadata validator cleaned it, which is what the
        // annotations were made from; the validator's report of what it repaired goes with
        // it (that channel is empty on PDC runs).
        if(params.replicate_metadata != null || params.pdc.study_id != null) {
            panorama_input_files = panorama_input_files.concat(replicate_metadata,
                                                               replicate_metadata_report)
        }

        // Study metadata fetched from the PDC API is the record of which files this run
        // downloaded, and a study's file set can change over time. It is published locally
        // only, so without this it is uploaded nowhere. When pdc.metadata_tsv was supplied
        // instead, that file is the metadata and is uploaded just below.
        if(params.pdc.study_id != null && params.pdc.metadata_tsv == null) {
            panorama_input_files = panorama_input_files.concat(pdc_study_metadata)
        }

        // PDC inputs the user authored, which shape the run but are not otherwise uploaded.
        // pdc.metadata_tsv is only included when the user supplied one; when it is null the
        // study metadata is fetched from PDC and is reproducible from pdc.study_id alone.
        ['pdc.batch_file': params.pdc.batch_file,
         'pdc.gene_level_data': params.pdc.gene_level_data,
         'pdc.metadata_tsv': params.pdc.metadata_tsv].each { label, value ->
            if(value != null) {
                panorama_input_files = panorama_input_files.concat(
                    Channel.value(resolve_user_path(value, label)))
            }
        }

        panorama_upload_results(
            params.panorama.upload_url,
            dia_search.out.all_search_files,
            search_engine,
            skyline.out.final_skyline_file,
            all_mzml_ch,
            panorama_input_files,
            config_file_ch,
            run_details_file,
            combine_file_hashes.out.output_file_hashes,
            skyline.out.skyline_reports_ch,
            skyline.out.gene_reports,
            skyline.out.quant_tables,
            use_batch_mode,
            aws_secret_id
        )
    }

    // Email notifications
    workflow.onComplete = {
        try {
            email()
        } catch (Exception e) {
            println "Warning: Error sending completion email."
        }
    }

    // Keep this the last statement of the workflow. Every parameter check above, here and in
    // the subworkflows, has passed by now, so a bad config produces a single "failed" message
    // rather than "started" followed by "failed". The msconvert_only branch returns early and
    // makes the same call just before it does.
    slack_notify('start')
}

// Convert a Nextflow-style glob (only * is a wildcard) into a regex string
def escape_regex(String str) {
    return str.replaceAll(/([.\^$+?{}\[\]\\|()])/) { match, group -> '\\' + group }
}

// Return a regex string for matching files based on glob or regex parameters
// Also check that only one of the two parameters is set
def get_file_regex(String file_glob_param, String file_regex_param, String name) {
    if (file_glob_param != null && file_regex_param != null) {
        error "Either params.${name}_glob or params.${name}_regex can be set, but not both."
    }
    if (file_regex_param != null) {
        return file_regex_param
    } else if (file_glob_param != null) {
        return '^' + escape_regex(file_glob_param).replaceAll('\\*', '.*') + '$'
    } else {
        error "Neither params.${name}_glob nor params.${name}_regex is set."
    }
}

// A path as the file system knows it, so that two spellings of one file compare equal: the
// same config file can be listed through a symlink or with `..` in its path.
def real_path(path) {
    try {
        return path.toRealPath()
    } catch (IOException e) {
        return path.toAbsolutePath().normalize()
    }
}

/**
 * The config file that describes this run, which is uploaded to Panorama with the results.
 *
 * It is the first file given with `-c`. `workflow.configFiles` lists every config file
 * Nextflow read, in this order: the user-wide `$NXF_HOME/config`, the workflow's own
 * `nextflow.config`, a `nextflow.config` in the launch directory, then the `-c` files. Those
 * first three are there or not depending on the machine and the directory, so a fixed
 * position in the list does not find the `-c` file; they are taken out instead.
 *
 * Only one file is uploaded, and on purpose: the docs tell users to keep credentials (an
 * `smtp.password`, for example) in a separate config file, and that advice only holds while
 * a second `-c` file, the launch directory's `nextflow.config` and the user-wide config
 * stay off Panorama.
 *
 * Without any `-c` file the launch directory's `nextflow.config` is the run's config, if
 * there is one. The workflow's own `nextflow.config` and the user-wide config never are.
 *
 * @return The Path of the config file, or null if the run has none.
 */
def run_config_file() {
    def nxf_home = System.getenv('NXF_HOME') ?: "${System.getProperty('user.home')}/.nextflow"
    def workflow_config = real_path(workflow.projectDir.resolve('nextflow.config'))
    def launch_config = real_path(workflow.launchDir.resolve('nextflow.config'))
    def user_config = real_path(file(nxf_home).resolve('config'))
    def read_implicitly = [workflow_config, launch_config, user_config]

    def given = workflow.configFiles.findAll { !(real_path(it) in read_implicitly) }
    if (given) {
        return given[0]
    }
    if (launch_config != workflow_config) {
        return workflow.configFiles.find { real_path(it) == launch_config }
    }
    return null
}

// return true if the URL requires panorama authentication (panorama public does not)
def panorama_auth_required_for_url(url) {
    return url.startsWith(params.panorama.domain) && !url.contains("/_webdav/Panorama%20Public/")
}

// return true if any entry in the list required panorama authentication
def any_entry_requires_panorama_auth(param) {
    def values = param_to_list(param)
    return values.any { panorama_auth_required_for_url(it) }
}

def any_map_entry_requires_panorama_auth(param) {
    if(param instanceof Map){
        return param.any{ k, v -> any_entry_requires_panorama_auth(v) }
    }
    return any_entry_requires_panorama_auth(param)
}

// return true if panoramaweb authentication will be required by this workflow run
def is_panorama_authentication_required() {

    return params.panorama.upload ||
           (params.fasta && panorama_auth_required_for_url(params.fasta)) ||
           (params.skyline.fasta && panorama_auth_required_for_url(params.skyline.fasta)) ||
           (params.spectral_library && panorama_auth_required_for_url(params.spectral_library)) ||
           (params.replicate_metadata && panorama_auth_required_for_url(params.replicate_metadata)) ||
           (params.skyline.template_file && panorama_auth_required_for_url(params.skyline.template_file)) ||
           (params.quant_spectra_dir && any_map_entry_requires_panorama_auth(params.quant_spectra_dir)) ||
           (params.chromatogram_library_spectra_dir && any_entry_requires_panorama_auth(params.chromatogram_library_spectra_dir)) ||
           (params.carafe.spectra_file && panorama_auth_required_for_url(params.carafe.spectra_file)) ||
           (params.carafe.spectra_dir && any_entry_requires_panorama_auth(params.carafe.spectra_dir)) ||
           (params.skyline.skyr_file && any_entry_requires_panorama_auth(params.skyline.skyr_file))

}

// Allowed MS-input extensions for the chosen search engine. EncyclopeDIA, Cascadia and
// Osprey cannot search Bruker .d directories, so .d.zip and pre-extracted .d are excluded for
// those engines. msconvert_only runs no search and accepts any supported input. The 'd' entry is
// a local-only, pre-extracted Bruker .d directory (enforced in get_ms_files).
def allowed_ms_extensions_for_engine(search_engine) {
    if (params.msconvert_only) {
        return ['raw', 'mzML', 'd.zip', 'd']
    }
    def normalized = search_engine == null ? null : search_engine.toString().toLowerCase().trim()
    // Osprey reads a Bruker .d with the vendor library but ignores the ion mobility of the
    // data, which leaves it no sensible way to search timsTOF data; it is refused here too.
    if (normalized == 'encyclopedia' || normalized == 'cascadia' || normalized == 'osprey') {
        return ['raw', 'mzML']
    }
    return ['raw', 'mzML', 'd.zip', 'd']
}

/**
 * Stop the run when `diann.search_params` holds a DIA-NN flag that the workflow manages, and
 * warn about tolerance parameters that will not be used.
 *
 * The three tolerance flags are a deliberate hard stop. Every DIA-NN step of a search must get
 * the same mass accuracies and scan window, and the narrow-window and wide-window searches
 * each have their own, so the values are parameters (`diann.mass_acc` and the rest) and the
 * workflow writes the flags. A config that still sets them the old way would otherwise have
 * its values passed next to the workflow's own. The other flags either belong to one step
 * only (`--use-quant`, `--gen-spec-lib`, `--reanalyse`, the profiling modes), name inputs and
 * outputs the steps rely on, or switch off something a later step reads.
 *
 * Tokens are compared whole, so `--mass-acc-ms1` is not mistaken for `--mass-acc`.
 * See docs/source/diann_design.rst.
 *
 * The modification options (`--var-mod`, `--monitor-mod` and the rest) and the digestion options
 * (`--cut` and the rest) are refused in this string as well, but not here: check_modifications()
 * does that for every option string (check_shared_options_in_strings() in
 * modules/modifications.nf), and runs first.
 */
def check_diann_search_params() {
    def tolerance_params = [
        '--mass-acc':     ['diann.mass_acc', 'diann.chrom_lib_mass_acc'],
        '--mass-acc-ms1': ['diann.mass_acc_ms1', 'diann.chrom_lib_mass_acc_ms1'],
        '--window':       ['diann.scan_window', 'diann.chrom_lib_scan_window'],
    ]
    def managed = [
        '--individual-mass-acc', '--individual-windows', '--quick-mass-acc', '--mbr-fix-settings',
        '--reanalyse', '--use-quant', '--gen-spec-lib',
        '--rt-profiling', '--id-profiling', '--smart-profiling', '--full-profiling',
        '--temp', '--out', '--out-lib', '--f', '--dir', '--lib', '--fasta', '--threads', '--cfg',
        '--predictor', '--fasta-search', '--convert',
        '--no-quant-files', '--no-main-report', '--no-skyline', '--individual-reports',
    ]
    def has_narrow = params.chromatogram_library_spectra_dir != null
    def tokens = (params.diann.search_params ?: '').toString().tokenize()

    def found_tolerances = tolerance_params.keySet().findAll { it in tokens }
    def found_managed = managed.findAll { it in tokens }
    if(found_tolerances || found_managed) {
        def found = (found_tolerances + found_managed).collect { "`${it}`" }.join(', ')
        def message = "Parameter `diann.search_params` contains ${found}, which cannot be set there.\n"
        if(found_tolerances) {
            message += "  The mass accuracies and the scan window have their own parameters, so that every\n" +
                       "  DIA-NN step of a search is given the same values. Remove the flag" +
                       "${found_tolerances.size() == 1 ? '' : 's'} and set instead:\n"
            found_tolerances.each { flag ->
                def names = tolerance_params[flag]
                message += "  - `${flag}`: `${names[0]}`" +
                           (has_narrow ? " for the wide-window search and `${names[1]}` for the narrow-window search" : '') +
                           "\n"
            }
            message += "  A value left unset is calibrated by the workflow from the largest files.\n"
        }
        if(found_managed) {
            message += "  ${found_managed.collect { "`${it}`" }.join(', ')}: the workflow passes " +
                       "${found_managed.size() == 1 ? 'this flag' : 'these flags'} itself where needed, or " +
                       "${found_managed.size() == 1 ? 'it' : 'they'} would break one of its DIA-NN steps. " +
                       "Remove ${found_managed.size() == 1 ? 'it' : 'them'}.\n"
        }
        error message.trim()
    }

    if(!has_narrow) {
        def unused = ['chrom_lib_mass_acc', 'chrom_lib_mass_acc_ms1', 'chrom_lib_scan_window']
            .findAll { params.diann[it] != null }
            .collect { "diann.${it}" }
        if(unused) {
            log.warn "${unused.join(', ')} ${unused.size() == 1 ? 'is' : 'are'} set but will be ignored: " +
                     "there is no narrow-window search because 'chromatogram_library_spectra_dir' is not set."
        }
    }
}

/**
 * Stop the run when an Osprey search is configured in a way it cannot run.
 *
 * - `osprey.search_params` must not hold an option the workflow passes itself. Every Osprey step
 *   of a search must be given the same options (Osprey stamps a hash of them into what each
 *   step writes and refuses a mismatch), so the options that have parameters of their own are
 *   written by the workflow, and the inputs, outputs and the step (`--task`) are the
 *   workflow's. `--demux`: the workflow demultiplexes with msconvert
 *   (`msconvert.do_demultiplex`); Osprey's own demultiplexer writes cache files that do not
 *   survive the hand-off between steps. `--spectra-cache` would write a cache beside each MS
 *   file that no later step reads. Prediction options belong in `osprey.library_params`.
 *   `--decoys-in-library` is allowed: it is how a library that already holds decoys (such as
 *   `osprey.predicted.blib` from an earlier run) is searched. The workflow adds it itself for
 *   the library it predicts.
 * - `osprey.library_params` must not hold an option of the search, of the tuning, or an input
 *   or output.
 * - The options that tune the prediction models belong in `osprey.training_params`, which may
 *   hold nothing else.
 * - What the carafe.* parameters mean for Osprey is checked by check_osprey_training_params().
 * - A narrow-window (chromatogram library) search is DIA-NN's and EncyclopeDIA's; Osprey has
 *   none.
 * - The spectral library must be one Osprey reads: a `.blib`, a DIA-NN `.tsv` library or a
 *   DIA-NN 2 `.parquet` library.
 *
 * - An option that is not known, or a word that belongs to none, stops the run too
 *   (check_osprey_option_syntax()), as does a FASTA name from which Osprey predicts nothing.
 *
 * Tokens are compared whole, and `--name=value` is read as `--name`.
 * See docs/source/osprey.rst.
 */
def check_osprey_params() {
    def own_params = [
        '--resolution':         'osprey.resolution',
        '--fragment-tolerance': 'osprey.fragment_tolerance',
        '--fragment-unit':      'osprey.fragment_unit',
        '--run-fdr':            'osprey.run_fdr',
        '--experiment-fdr':     'osprey.experiment_fdr',
        '--protein-fdr':        'osprey.protein_fdr',
        '--fdr-level':          'osprey.fdr_level',
        '--shared-peptides':    'osprey.shared_peptides',
    ]
    def io_and_steps = [
        '-i', '--input', '--input-list', '-l', '--library', '-o', '--output', '--fasta',
        '--task', '--task-files', '--work-dir', '--output-dir', '--cache-dir', '--threads',
        '--parallel-files', '--parallel-files-caching', '--parallel-files-scoring',
        '--parallel-files-rescoring', '--spectra-cache', '--demux', '--keep-scores-parquet',
        '--training-export', '--training-export-xics', '--training-search', '--decoy-pairing-manifest', '--culture',
        '--export-library', '--log-file', '--precursors', '--training-input',
        '--training-input-list', '--device', '--torch-runtimes', '--install-cuda-runtime', '-h', '--help', '-v', '--version',
        // Osprey 26.1.2.361: the three make Osprey look for a newer version of itself and exit.
        '--check-for-updates', '--update', '--update-notice',
    ]
    def library_only = [
        '--clip-n-m', '--min-pep-mz', '--max-pep-mz', '--i2l', '--nce', '--ms-instrument', '--rt-max', '--ccs',
        '--model', '--rt-model', '--pretrained', '--lf-frag-mz-min',
        '--lf-frag-mz-max', '--lf-top-n-frag', '--lf-min-n-frag', '--lf-frag-n-min',
        '--activation', '--analyzer', '--entrapment', '--entrapment-fasta', '--entrapment-in-targets',
    ]
    // The modification options of library prediction. The workflow writes them itself, from
    // modifications.fixed, modifications.variable and modifications.max_variable, so they are
    // refused in all three strings (in osprey.library_params by check_modifications()).
    def modification_options = ['--fix-mod', '--var-mod', '--max-var']
    // The options that say which peptides to predict. The workflow writes them too, from
    // digestion.* and precursors.*, and they are refused in the same way.
    def digestion_options = digestion_option_parameters('Osprey')
    def tuning_only = [
        '--tf', '--cor', '--n-ion-min', '--c-ion-min', '--nf', '--min-n', '--valid',
        '--no-masking', '--seed', '--rt-align', '--rt-select', '--rt-reference',
        '--training-export-max-q', '--training-export-claimant-q',
    ]
    // What may be in each parameter: the options above that belong there, and these.
    def search_only = [
        '--no-prefilter', '--reconciliation-compaction-fdr', '--protein-boost', '--protein-bonus',
        '--feature-set', '--decoys-in-library', '--strip-entrapment', '--model-diagnostics',
        '--fdrbench', '--fdrbench-per-run', '--fdrbench-pass',
    ]
    def logging = ['--verbose', '--timestamp', '--memstamp', '--diskstamp', '--perf-stats']
    def search_tokens = osprey_option_tokens(params.osprey.search_params)
    def found_own = own_params.keySet().findAll { it in search_tokens }
    def found_io = io_and_steps.findAll { it in search_tokens }
    def found_library = library_only.findAll { it in search_tokens }
    def found_tuning = tuning_only.findAll { it in search_tokens }
    def found_modifications = modification_options.findAll { it in search_tokens }
    def found_digestion = digestion_options.keySet().findAll { it in search_tokens }
    if(found_own || found_io || found_library || found_tuning || found_modifications || found_digestion) {
        def message = "Parameter `osprey.search_params` contains options that cannot be set there.\n"
        found_own.each { flag ->
            message += "  - `${flag}`: set the parameter `${own_params[flag]}` instead.\n"
        }
        found_digestion.each { flag ->
            message += "  - `${flag}`: set `${digestion_options[flag]}`; the workflow gives it to the prediction steps and to Skyline.\n"
        }
        if(found_io) {
            message += "  - ${found_io.collect { "`${it}`" }.join(', ')}: the workflow passes " +
                       "${found_io.size() == 1 ? 'this option' : 'these options'} itself, or " +
                       "${found_io.size() == 1 ? 'it' : 'they'} would break the hand-off between its Osprey steps. " +
                       "Remove ${found_io.size() == 1 ? 'it' : 'them'}." +
                       ('--demux' in found_io ? " To demultiplex overlapping windows, use msconvert.do_demultiplex." : '') +
                       "\n"
        }
        if(found_library) {
            message += "  - ${found_library.collect { "`${it}`" }.join(', ')}: " +
                       "${found_library.size() == 1 ? 'this option is' : 'these options are'} for library " +
                       "prediction; put ${found_library.size() == 1 ? 'it' : 'them'} in `osprey.library_params`.\n"
        }
        if(found_modifications) {
            message += "  - ${found_modifications.collect { "`${it}`" }.join(', ')}: the workflow writes the " +
                       "modification options itself, for the prediction steps (Osprey refuses them in a search step); " +
                       "set `modifications.fixed`, `modifications.variable` and `modifications.max_variable`.\n"
        }
        if(found_tuning) {
            message += "  - ${found_tuning.collect { "`${it}`" }.join(', ')}: " +
                       "${found_tuning.size() == 1 ? 'this option is' : 'these options are'} for tuning the prediction " +
                       "models; put ${found_tuning.size() == 1 ? 'it' : 'them'} in `osprey.training_params`.\n"
        }
        error message.trim()
    }
    check_osprey_option_syntax('osprey.search_params', params.osprey.search_params, search_only + logging)
    def unpublished = ['--model-diagnostics', '--fdrbench'].findAll { it in search_tokens }
    if(unpublished) {
        log.warn "${unpublished.join(' and ')} in osprey.search_params makes Osprey write a report that the workflow " +
                 "does not publish: look for it in the work directory of the step."
    }

    def library_tokens = osprey_option_tokens(params.osprey.library_params)
    def misplaced = (own_params.keySet() + io_and_steps + tuning_only + ['--decoys-in-library']).findAll { it in library_tokens }
    if(misplaced) {
        error "Parameter `osprey.library_params` contains ${misplaced.collect { "`${it}`" }.join(', ')}, " +
              "which cannot be set there.\n" +
              "  It holds only the options of library prediction (instrument, collision energy, fragments).\n" +
              "  Search options have parameters of their own or go in `osprey.search_params`;\n" +
              "  the options that tune the prediction models go in `osprey.training_params`;\n" +
              "  the inputs and outputs are the workflow's, and carafe.use_gpu chooses the device."
    }
    check_osprey_option_syntax('osprey.library_params', params.osprey.library_params, library_only + logging)

    def training_tokens = osprey_option_tokens(params.osprey.training_params)
    def not_tuning = (own_params.keySet() + io_and_steps + library_only + modification_options + digestion_options.keySet() + ['--decoys-in-library']).findAll { it in training_tokens }
    if(not_tuning) {
        error "Parameter `osprey.training_params` contains ${not_tuning.collect { "`${it}`" }.join(', ')}, " +
              "which cannot be set there.\n" +
              "  It holds only the options that tune the prediction models on the training files.\n" +
              "  Prediction options go in `osprey.library_params`; search options have parameters of\n" +
              "  their own or go in `osprey.search_params`; the inputs and outputs are the workflow's,\n" +
              "  and so are the modification options (`modifications.fixed`, `modifications.variable`) and\n" +
              "  the options for the peptides to look for (`digestion.*`, `precursors.*`)."
    }
    check_osprey_option_syntax('osprey.training_params', params.osprey.training_params, tuning_only + logging)

    check_osprey_training_params(library_tokens)

    if(params.chromatogram_library_spectra_dir) {
        error "Parameter `chromatogram_library_spectra_dir` cannot be used with search_engine = 'osprey'.\n" +
              "  Osprey has no narrow-window (chromatogram library) search.\n" +
              "  - Remove chromatogram_library_spectra_dir to search the files to be quantified alone.\n" +
              "  - To build a library from narrow-window data, use search_engine = 'diann'."
    }

    if(params.spectral_library) {
        def name = params.spectral_library.toString()
        if(!(name.endsWith('.blib') || name.endsWith('.tsv') || name.endsWith('.parquet'))) {
            error "Parameter `spectral_library` must be a .blib, a DIA-NN .tsv or a DIA-NN 2 .parquet library " +
                  "when search_engine = 'osprey'.\n" +
                  "  Got: ${name}\n" +
                  "  Osprey does not read EncyclopeDIA libraries (.dlib, .elib) or DIA-NN .speclib files.\n" +
                  "  - Leave spectral_library unset to have Osprey predict a library from the FASTA."
        }
        // --decoys-in-library is how the user says that the library holds its decoys.
        if(!('--decoys-in-library' in search_tokens)) {
            log.warn "Osprey will make the decoys for your spectral library itself, because --decoys-in-library is not " +
                     "in osprey.search_params. In tests that let through more false matches than the FDR thresholds " +
                     "say: an estimated 1.2 to 1.6% of the precursors at a threshold of 1%. A library that Osprey " +
                     "predicts does not have this problem: leave spectral_library unset to have it predict one from the FASTA."
        }
    }

    // Osprey predicts a library only from a file with one of these two names.
    if(params.fasta && !params.spectral_library && !(params.fasta.toString().toLowerCase() ==~ /(?s).*\.(fa|fasta)/)) {
        error "Parameter `fasta` must name a .fasta or .fa file when Osprey predicts the spectral library.\n" +
              "  Got: ${params.fasta}\n" +
              "  Osprey refuses any other name. Rename the file (and decompress it if it is compressed)."
    }

    if((params.osprey.fragment_tolerance == null) != (params.osprey.fragment_unit == null)) {
        error "Parameters `osprey.fragment_tolerance` and `osprey.fragment_unit` must be set together.\n" +
              "  With neither set, Osprey uses its default for the resolution (10 ppm for HRAM data,\n" +
              "  0.5 m/z for unit-resolution data)."
    }
}

/**
 * Check the carafe.* parameters of an Osprey search, and warn when the library will be
 * predicted for an instrument nobody chose.
 *
 * With Osprey the carafe.* file parameters name the files its own prediction models are tuned
 * on, and the Carafe step does not run. The carafe.* parameters that would change the library
 * or the training have no effect then, so a config that sets one is stopped and told where the
 * setting goes instead of being run without it. Nothing is checked without training files:
 * carafe.* parameters are ignored then, as with every search engine. The exception is
 * carafe.use_gpu, which applies to every prediction and tuning step of Osprey.
 *
 * @param library_tokens The option names in osprey.library_params.
 */
def check_osprey_training_params(library_tokens) {
    if(!carafe_library_requested()) {
        def unset = ['--ms-instrument', '--nce'].findAll { !(it in library_tokens) }
        if(!params.spectral_library && unset) {
            def assumed = ['--ms-instrument': 'the instrument (Eclipse)', '--nce': 'the collision energy (NCE 27)']
            log.warn "Osprey will predict the spectral library for a default value of " +
                     "${unset.collect { assumed[it] }.join(' and ')}, which may not be yours. " +
                     "Name a training file with carafe.spectra_file (or carafe.spectra_dir), which may be one " +
                     "of the files to be quantified: Osprey then reads both from it and tunes its prediction " +
                     "models. Without one, set ${unset.join(' and ')} in osprey.library_params."
        }
        return
    }

    if(params.spectral_library) {
        error "Parameters `spectral_library` and `${params.carafe.spectra_file != null ? 'carafe.spectra_file' : 'carafe.spectra_dir'}` " +
              "cannot both be set with search_engine = 'osprey'.\n" +
              "  With Osprey the carafe.* file parameters name the files its prediction models are tuned\n" +
              "  on, and nothing is predicted when a library is given.\n" +
              "  - To search your library, remove the carafe.* file parameters.\n" +
              "  - To have Osprey predict a library with tuned models, remove spectral_library."
    }

    def single_file = params.carafe.spectra_file?.toString()
    if(single_file != null && !(single_file.endsWith('.raw') || single_file.endsWith('.mzML'))) {
        error "Parameter `carafe.spectra_file` must be a .raw or .mzML file when search_engine = 'osprey'.\n" +
              "  Got: ${single_file}\n" +
              "  Osprey tunes its prediction models on this file, and it cannot use Bruker data."
    }

    // The defaults of nextflow.config. A copy that no longer matches stops every Osprey run
    // with training files, which the stub configs would show.
    def default_cli_options = '-fdr 0.01 -ptm_site_prob 0.75 -ptm_site_qvalue 0.01 -itol 20 -itolu ppm -rf -rf_rt_win auto -cor 0.8 -min_mz 200 -n_ion_min 2 -c_ion_min 2 -min_pep_mz 300 -max_pep_mz 1800 -lf_frag_mz_min 200 -lf_frag_mz_max 1800 -lf_top_n_frag 20 -lf_min_n_frag 2 -lf_frag_n_min 2 -tf all -nm -nf 4 -min_n 4 -valid -na 0 -ez -fast'
    def no_effect = [
        [params.carafe.peptide_results_file != null, 'carafe.peptide_results_file',
            'Osprey searches the training files itself; remove it.'],
        [params.carafe.carafe_fasta != null, 'carafe.carafe_fasta',
            'Osprey predicts the library from `fasta`.'],
        [params.carafe.diann_fasta != null, 'carafe.diann_fasta',
            'Osprey searches the training files with `fasta`.'],
        [params.carafe.cli_options != default_cli_options, 'carafe.cli_options',
            'library options go in `osprey.library_params`, training options in `osprey.training_params`.'],
    ].findAll { it[0] }
    if(no_effect) {
        error "${no_effect.size() == 1 ? 'A carafe.* parameter has' : 'Some carafe.* parameters have'} no effect with search_engine = 'osprey'.\n" +
              "  Osprey tunes its own prediction models on the files that carafe.spectra_file or\n" +
              "  carafe.spectra_dir names, and the Carafe step does not run.\n" +
              no_effect.collect { "  - `${it[1]}`: ${it[2]}" }.join('\n')
    }

    if('--nce' in library_tokens) {
        log.warn "--nce in osprey.library_params applies to the library the training files are searched with. " +
                 "Osprey predicts the final library for the normalized collision energy (NCE) recorded in the " +
                 "training files, and uses --nce there only if they record none."
    }
    if('--ms-instrument' in library_tokens) {
        log.warn "--ms-instrument in osprey.library_params is used in place of the instrument Osprey reads " +
                 "from the training files. Remove it to have Osprey use theirs."
    }
}

/**
 * Stop the run when a string of Osprey options holds one that is not known, a word that belongs
 * to no option, or an option without its value. Osprey stops at the first and the last, but for
 * the search options only after the library has been predicted, and it ignores the second with
 * no more than a warning in its log.
 *
 * @param name    The parameter, for the message.
 * @param value   Its value, or null.
 * @param allowed The option names it may hold (Osprey 26.1.2.361; add those of a newer version).
 */
def check_osprey_option_syntax(String name, value, allowed) {
    def flags = ['--clip-n-m', '--i2l', '--ccs', '--valid', '--no-masking', '--no-prefilter', '--decoys-in-library',
                 '--strip-entrapment', '--model-diagnostics', '--fdrbench-per-run', '--verbose', '--timestamp',
                 '--memstamp', '--diskstamp', '--perf-stats']
    def problems = []
    def needs_value = null      // the option whose value must come next
    def may_have_value = false  // the last option takes a value or none
    (value == null ? '' : value.toString()).tokenize().each { token ->
        def is_option = token.startsWith('-') && !(token ==~ /-[0-9.].*/)
        if(is_option) {
            if(needs_value) {
                problems << "`${needs_value}` has no value."
            }
            def option = osprey_option_tokens(token)[0]
            if(!(option in allowed)) {
                problems << "`${token}` is not an option of Osprey that can be set there. Check its spelling."
            }
            def takes_value = !(option in flags) && !token.contains('=')
            needs_value = takes_value && option in allowed && option != '--entrapment' ? option : null
            // After an unknown option, do not complain about its value as well.
            may_have_value = takes_value && needs_value == null
        } else if(needs_value || may_have_value) {
            needs_value = null
            may_have_value = false
        } else {
            problems << "`${token}` belongs to no option; Osprey would ignore it. Options start with `--`."
        }
    }
    if(needs_value) {
        problems << "`${needs_value}` has no value."
    }
    if(problems) {
        error "Parameter `${name}` is not a list of Osprey options that can be used:\n" +
              problems.collect { "  - ${it}" }.join('\n') +
              "\n  `osprey --help` in the Osprey image lists the options."
    }
}

/**
 * The option names in a string of Osprey options: `--name=value` is read as `--name`, and
 * underscores as hyphens, as Osprey reads them. (A function, not a closure in a variable:
 * Nextflow 26.04 does not compile a call of one.)
 */
def osprey_option_tokens(value) {
    return (value == null ? '' : value.toString()).tokenize()
        .findAll { it.startsWith('-') }
        .collect { it.contains('=') ? it.substring(0, it.indexOf('=')) : it }
        .collect { it.startsWith('--') ? it.replace('_', '-') : it }
}

/**
 * The resource caps in effect: a Map with `cpus`, `memory` and `time`.
 *
 * `process.resourceLimits` is a closure over `params.max_*` unless a config file replaced it
 * (conf/base.config). When it was replaced, by the config GUI's output for example, the map
 * the user wrote is the cap and `params.max_*` play no part. The session's config is not a
 * documented interface (the same caveat as `run_is_aborted()` in modules/utils.nf); if it
 * cannot be read, the caps are taken from `params.max_*`.
 */
def resource_caps_in_effect() {
    try {
        def limits = nextflow.Global.session?.config?.process?.resourceLimits
        if (limits instanceof Map) {
            return limits
        }
    } catch (Exception e) {
        log.debug "Could not read process.resourceLimits from the session (${e.class.simpleName})"
    }
    return [cpus: params.max_cpus, memory: params.max_memory, time: params.max_time]
}

/**
 * Warn when Osprey will run under a memory cap below 16 GB, which the default caps of the
 * `standard` and `slurm` profiles (12 GB) are.
 *
 * Measured on 2026-12-13: scoring a 6.3 GB Orbitrap Astral file against the library predicted
 * from the human Swiss-Prot FASTA (4.5 million precursors) ran out of memory under a 12 GB cap
 * (OutOfMemoryException, exit 1) and completed under 16 GB. Smaller files or libraries need
 * less: three Orbitrap files against a library of 1.2 million precursors peaked at 6 GB. So
 * this is a warning, not an error.
 */
def warn_about_osprey_memory_cap() {
    try {
        def caps = resource_caps_in_effect()
        if (caps.memory != null &&
                nextflow.util.MemoryUnit.of(caps.memory.toString()) < nextflow.util.MemoryUnit.of('16.GB')) {
            log.warn "The memory cap for this run is ${nextflow.util.MemoryUnit.of(caps.memory.toString())} per task. " +
                     "Osprey's scoring steps ask for at least 16 GB: re-scoring one Orbitrap Astral file " +
                     "against a library predicted from a whole human proteome ran out of memory under " +
                     "12 GB and completed under 16 GB. Raise params.max_memory (or " +
                     "process.resourceLimits) to at least 16.GB if the machine allows it."
        }
    } catch (Exception e) {
        log.debug "Could not compare the memory cap with Osprey's needs (${e.class.simpleName})"
    }
}

/**
 * Warn when a cap is lower than the workflow's default for the profile in use.
 *
 * A cap is not an error: Nextflow cuts a request down to it and the task runs. But the DIA-NN
 * search steps ask for at least 16 GB and 8 CPUs and BLIB_BUILD_LIBRARY for at least 32 GB,
 * so with a low cap they run with less than they were written for, and a step that needs the
 * memory fails with nothing pointing here. No warning at the default itself, or every
 * default run would warn. The example pipeline.config shipped 8 GB and 4 CPUs, which had no
 * effect until the caps were made to work on 2026-11-30; a config copied from it gets this
 * warning now.
 */
def warn_about_low_resource_caps() {
    try {
        def defaults = ['aws': [cpus: 32, memory: '250.GB']]
        def shipped = defaults[workflow.profile] ?: [cpus: 8, memory: '12.GB']
        def caps = resource_caps_in_effect()
        def low = []
        if (caps.cpus != null && (caps.cpus as Integer) < shipped.cpus) {
            low << "${caps.cpus} CPUs (default ${shipped.cpus})"
        }
        if (caps.memory != null &&
                nextflow.util.MemoryUnit.of(caps.memory.toString()) < nextflow.util.MemoryUnit.of(shipped.memory)) {
            low << "${nextflow.util.MemoryUnit.of(caps.memory.toString())} of memory " +
                   "(default ${nextflow.util.MemoryUnit.of(shipped.memory)})"
        }
        if (low) {
            log.warn "The resource caps for this run are lower than the default for the " +
                     "'${workflow.profile}' profile: ${low.join(' and ')} per task. Steps that ask " +
                     "for more are cut down to the cap: the DIA-NN search steps ask for at least " +
                     "16 GB and 8 CPUs, the Osprey steps for at least 16 GB and up to 16 CPUs, " +
                     "and BLIB_BUILD_LIBRARY for at least 32 GB. Raise " +
                     "params.max_cpus and params.max_memory (or process.resourceLimits) if the " +
                     "machine allows it."
        }
    } catch (Exception e) {
        log.debug "Could not compare the resource caps with the defaults (${e.class.simpleName})"
    }
}

def carafe_pdc_enabled() {
    return params.carafe.pdc_files != null || params.carafe.pdc_n_files != null
}

def carafe_enabled() {
    def sources = [
        'carafe.spectra_file': params.carafe.spectra_file != null,
        'carafe.spectra_dir':  params.carafe.spectra_dir  != null,
        'carafe.pdc_files':    params.carafe.pdc_files    != null,
        'carafe.pdc_n_files':  params.carafe.pdc_n_files  != null,
    ]
    def active = sources.findAll { k, v -> v }.collect { k, v -> k }
    if (active.size() > 1) {
        error "Only one Carafe input source may be set, found: ${active.join(', ')}.\n" +
              "  - carafe.spectra_file and carafe.spectra_dir are mutually exclusive.\n" +
              "  - carafe.pdc_files and carafe.pdc_n_files are mutually exclusive with each other and with carafe.spectra_file/carafe.spectra_dir."
    }
    if (carafe_pdc_enabled() && !params.pdc.study_id) {
        error "params.carafe.pdc_files / params.carafe.pdc_n_files require params.pdc.study_id to also be set."
    }
    if (params.carafe.pdc_n_files != null && params.pdc.n_raw_files != null &&
            params.carafe.pdc_n_files > params.pdc.n_raw_files) {
        error "params.carafe.pdc_n_files (${params.carafe.pdc_n_files}) must be <= params.pdc.n_raw_files (${params.pdc.n_raw_files})."
    }
    return active.size() == 1
}

//
// Used for email notifications
//
def email() {
    // Create the email text:
    def (subject, msg) = EmailTemplate.email(workflow, params)
    // Send the email:
    if (params.email) {
        sendMail(
            to: "$params.email",
            subject: subject,
            body: msg
        )
    }
}

//
// Used for Slack notifications. stage is 'start' or 'complete'.
//
// A Slack problem must never fail the run, so everything is inside the try, including the
// parameter and secret lookups, and any problem is logged as a warning.
//
def slack_notify(String stage) {
    try {
        if (params.slack?.enabled != true) {
            return
        }
        def warning = SlackNotifier.notify(stage, workflow, secrets.SLACK_WEBHOOK_URL?.toString())
        if (warning) {
            log.warn warning.toString()
        }
    } catch (Throwable t) {
        log.warn "Slack notification was not sent: ${t.getClass().simpleName}. The workflow is not affected."
    }
}

//
// This is a dummy workflow for testing
//
workflow dummy {
    println "This is a workflow that doesn't do anything."
}
