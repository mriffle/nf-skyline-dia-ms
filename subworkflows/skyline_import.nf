// Modules
include { SKYLINE_ADD_LIB } from "../modules/skyline"
include { SKYLINE_IMPORT_MS_FILE } from "../modules/skyline"
include { SKYLINE_MERGE_RESULTS } from "../modules/skyline"
include { ANNOTATION_TSV_TO_CSV } from "../modules/skyline"
include { SKYLINE_MINIMIZE_DOCUMENT } from "../modules/skyline"
include { SKYLINE_ANNOTATE_DOCUMENT } from "../modules/skyline"

// functions
include { annotated_basename } from "../modules/skyline"
include { minimized_basename } from "../modules/skyline"
include { join_or_fail } from "../modules/utils.nf"
include { skyline_modification_settings } from "../modules/modifications.nf"
include { skyline_digestion_settings } from "../modules/digestion.nf"

def get_skyline_doc_name_per_batch(document_basename, batch_name) {
    return "${document_basename}${batch_name == null ? '' : '_' + batch_name}"
}

// Annotation runs when replicate metadata or PDC annotations are available.
def skyline_annotation_enabled() {
    return params.replicate_metadata != null || params.pdc.study_id != null
}

// Base name of the final document of a batch: the merged document name followed by the
// suffix of each optional step that runs. It is built with the helpers that name the
// outputs of those steps, so it is always the name of the file the last step writes. The
// workflow matches final documents to batches by this name; it does not take file names
// apart to guess which document they belong to.
def get_final_skyline_doc_name(document_basename, batch_name) {
    def name = get_skyline_doc_name_per_batch(document_basename, batch_name)
    if(skyline_annotation_enabled()) {
        name = annotated_basename(name)
    }
    if(params.skyline.minimize) {
        name = minimized_basename(name)
    }
    return name
}

// Two batches must not end up with the same final document name: their documents are
// published to the same directory and one would overwrite the other. The annotate and
// minimize suffixes replace a trailing underscore, so batches 'A' and 'A_' collide when one
// of those steps runs. Which batches collide does not depend on the document name, so this
// can be checked before the name is known (on PDC runs it is only known once the study
// metadata has been fetched).
def check_final_skyline_doc_names(batch_name_list) {
    batch_name_list
        .findAll{ it != null }
        .groupBy{ get_final_skyline_doc_name('<document_name>', it) }
        .each{ name, batches ->
            if(batches.size() > 1) {
                error "Batch names ${batches.collect{ "'${it}'" }.join(' and ')} would produce the same " +
                      "Skyline document name (${name}.sky.zip).\n" +
                      "  A trailing underscore in a batch name is dropped when the annotation or " +
                      "minimize suffix is added. Rename one of the batches."
            }
        }
}

workflow skyline_import {

    take:
        skyline_template_zipfile
        fasta
        library
        ms_file_ch
        replicate_metadata
        skyline_document_name

    main:

        // add library to skyline file, and the modifications of modifications.fixed and
        // modifications.variable to the template's (see the process, and modules/modifications.nf);
        // the default template is also given the enzyme, the missed cleavages and the charges
        // (modules/digestion.nf)
        def modifications = skyline_modification_settings()
        SKYLINE_ADD_LIB(skyline_template_zipfile, fasta, library,
                        modifications.args, modifications.template_check,
                        modifications.max_variable, modifications.clear_template,
                        modifications.own_template, modifications.predicted_library,
                        skyline_digestion_settings())
        skyline_zipfile = SKYLINE_ADD_LIB.out.skyline_zipfile

        // import spectra into skyline file
        SKYLINE_IMPORT_MS_FILE(skyline_zipfile, ms_file_ch)

        batched_skyd_file_ch = SKYLINE_IMPORT_MS_FILE.out.skyd_file.groupTuple()
        batched_ms_file_ch = ms_file_ch.groupTuple()

        batched_input_files = join_or_fail(batched_skyd_file_ch, batched_ms_file_ch,
                                           'imported chromatograms of each batch', 'MS files of each batch')
            .combine(skyline_document_name)
            .map{ batch_name, ms_files, skyd_files, document_name ->
                    [ms_files, skyd_files, get_skyline_doc_name_per_batch(document_name, batch_name)]
                }

        // Each Skyline step shares (zips) the document only when it is the last one. Between
        // adjacent steps the document is handed off as a directory, so the chromatogram
        // cache is not zipped and unzipped again at every step.
        def annotate = skyline_annotation_enabled()
        def minimize = params.skyline.minimize

        SKYLINE_MERGE_RESULTS(
            skyline_zipfile,
            fasta,
            batched_input_files,
            annotate || minimize,
        )
        loose_document = SKYLINE_MERGE_RESULTS.out.loose_document
        skyline_results = SKYLINE_MERGE_RESULTS.out.final_skyline_zipfile
        skyline_results_hash = SKYLINE_MERGE_RESULTS.out.output_file_hashes

        if(annotate) {
            ANNOTATION_TSV_TO_CSV(replicate_metadata)

            // The size of the chromatogram cache sets the memory request. It is read here
            // because a process directive only sees the staged name of a directory input.
            sized_document = loose_document.map { name, directory ->
                tuple(name, directory, directory.resolve("${name}.skyd").size())
            }
            SKYLINE_ANNOTATE_DOCUMENT(sized_document,
                                      ANNOTATION_TSV_TO_CSV.out.annotation_csv,
                                      ANNOTATION_TSV_TO_CSV.out.annotation_definitions,
                                      minimize)

            loose_document = SKYLINE_ANNOTATE_DOCUMENT.out.loose_document
            skyline_results = SKYLINE_ANNOTATE_DOCUMENT.out.final_skyline_zipfile
            skyline_results_hash = SKYLINE_ANNOTATE_DOCUMENT.out.output_file_hashes
        }

        if(minimize) {
            SKYLINE_MINIMIZE_DOCUMENT(loose_document)
            skyline_results = SKYLINE_MINIMIZE_DOCUMENT.out.final_skyline_zipfile
            skyline_results_hash = SKYLINE_MINIMIZE_DOCUMENT.out.output_file_hashes
        }

    emit:
        skyline_results
        skyline_results_hash
        proteowizard_version = SKYLINE_ADD_LIB.out.version
}
