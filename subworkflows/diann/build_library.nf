
// Half A of a DIA-NN search: build an empirical library from a set of MS files.
//
//   DIANN_FIRST_PASS        one task per file, against the starting library; writes .quant
//   DIANN_ASSEMBLE_LIBRARY  one task; reads every .quant and writes the empirical library
//
// The assemble step is given the MS file names, not the files (see the process).
// See docs/source/diann_design.rst.

include { DIANN_FILE_SEARCH as DIANN_FIRST_PASS } from "../../modules/diann"
include { DIANN_ASSEMBLE_LIBRARY } from "../../modules/diann"
include { diann_search_params_with_modifications } from "../../modules/modifications.nf"

workflow diann_build_library {
    take:
        ms_file_ch          // the MS files to build the library from
        fasta
        spectral_library    // the starting library: predicted, user-supplied or from Carafe
        tolerance_flags     // value channel: the --mass-acc, --mass-acc-ms1 and --window flags
        profiling           // the library profiling flag, e.g. '--rt-profiling'
        library_name        // base name of the library this half emits
        publish_subdir      // directory under the DIA-NN results for everything it publishes

    main:
        // diann.search_params (a null one is an empty string, not the word "null"), then the
        // modification options of the search steps: with DIA-NN 2 and diann.site_scoring the
        // variable modifications, which is what makes DIA-NN score their sites. Every DIA-NN
        // step of a search gets the same string (modules/modifications.nf).
        def search_params = diann_search_params_with_modifications()

        // The MS file is not hashed here: file_checksums.tsv lists the files that are
        // quantified, and those are hashed once, in the second pass.
        DIANN_FIRST_PASS(
            ms_file_ch,
            fasta,
            spectral_library,
            tolerance_flags.map { flags -> "${search_params} ${flags}".trim() },
            publish_subdir,
            false
        )

        // The names are sorted in the channel, before the process, and again in its script.
        // collect() would give the process a bag, which Nextflow hashes without regard to
        // order; but a list made from it in an operator is hashed in arrival order, and an
        // unsorted one would make -resume repeat this step, and everything after it, on
        // every run. DIA-NN's output depends on the order of the files as well.
        DIANN_ASSEMBLE_LIBRARY(
            ms_file_ch.map { it.name }.toSortedList(),
            DIANN_FIRST_PASS.out.quant_file.collect(),
            fasta,
            spectral_library,
            library_name,
            tolerance_flags.map { flags -> "${search_params} ${flags} ${profiling}".trim() },
            publish_subdir
        )

    emit:
        library     = DIANN_ASSEMBLE_LIBRARY.out.library
        report      = DIANN_ASSEMBLE_LIBRARY.out.report
        quant_files = DIANN_FIRST_PASS.out.quant_file
}
