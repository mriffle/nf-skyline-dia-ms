
// Half B of a DIA-NN search: search a set of MS files against an empirical library, once,
// and write the report.
//
//   DIANN_SECOND_PASS  one task per file, against the empirical library; writes .quant
//   DIANN_SUMMARY      one task; reads every .quant and writes the report
//
// There is no --reanalyse anywhere in this half: the library is already an empirical one.
// The summary step is given the MS file names, not the files (see the process).
// See docs/source/diann_design.rst.

// The second pass is a per-file step, under its own name so that it can be given its own
// resources (`withName: DIANN_SECOND_PASS`); the same process is DIANN_FIRST_PASS in
// build_library.nf.
include { DIANN_FILE_SEARCH as DIANN_SECOND_PASS } from "../../modules/diann"
include { DIANN_SUMMARY } from "../../modules/diann"
include { diann_search_params_with_modifications } from "../../modules/modifications.nf"

workflow diann_search_and_summarise {
    take:
        ms_file_ch          // the MS files to quantify
        fasta
        spectral_library    // the empirical library
        tolerance_flags     // value channel: the --mass-acc, --mass-acc-ms1 and --window flags

    main:
        // diann.search_params (a null one is an empty string, not the word "null"), then the
        // modification options of the search steps: with DIA-NN 2 and diann.site_scoring the
        // variable modifications, which is what makes DIA-NN score their sites. Every DIA-NN
        // step of a search gets the same string (modules/modifications.nf).
        def search_params = diann_search_params_with_modifications()
        def diann_params = tolerance_flags.map { flags -> "${search_params} ${flags}".trim() }

        // Publishes to the top level of the DIA-NN results. Each task also records its MS
        // file's md5 and size: the summary step has no MS file to hash.
        DIANN_SECOND_PASS(
            ms_file_ch,
            fasta,
            spectral_library,
            diann_params,
            '',
            true
        )

        // Names sorted in the channel and in the script; see build_library.nf.
        DIANN_SUMMARY(
            ms_file_ch.map { it.name }.toSortedList(),
            DIANN_SECOND_PASS.out.quant_file.collect(),
            fasta,
            spectral_library,
            diann_params
        )

    emit:
        quant_files       = DIANN_SECOND_PASS.out.quant_file
        speclib           = DIANN_SUMMARY.out.speclib
        precursor_report  = DIANN_SUMMARY.out.precursor_report
        stdout            = DIANN_SUMMARY.out.stdout
        stderr            = DIANN_SUMMARY.out.stderr
        diann_version     = DIANN_SUMMARY.out.version
        // The summary's own outputs, plus one record per MS file from the second pass.
        // `mix`, not `concat`: concat subscribes to its second channel only when the first
        // has ended, and when a task elsewhere fails before the second pass has run, that
        // second channel is never closed. This removes one way for a failed task to leave
        // Nextflow waiting instead of exiting; it does not remove them all (audit item R46).
        // The order of the rows does not matter to combine_file_hashes.
        output_file_stats = DIANN_SUMMARY.out.output_file_stats.mix(DIANN_SECOND_PASS.out.ms_file_stats)
}
