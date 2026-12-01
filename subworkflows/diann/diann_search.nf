
include { DIANN_SEARCH } from "../../modules/diann"
include { DIANN_BUILD_LIB } from "../../modules/diann"
include { DIANN_QUANT } from "../../modules/diann"
include { DIANN_MBR } from "../../modules/diann"

workflow diann_search_serial {
    take:
        fasta
        spectral_library
        ms_file_ch
        speclib_only

    main:
        def search_params = params.diann.search_params + (speclib_only == true ? " --id-profiling" : " --rt-profiling")

        diann_results = DIANN_SEARCH (
            ms_file_ch.collect(),
            fasta,
            spectral_library,
            (speclib_only == true ? "subset_library" : "quant"),
            search_params
        )

        quant_files       = diann_results.quant_files
        speclib           = diann_results.speclib
        precursor_report  = diann_results.precursor_report
        stdout            = diann_results.stdout
        stderr            = diann_results.stderr
        diann_version     = diann_results.version
        output_file_stats = diann_results.output_file_stats

    emit:
        quant_files
        speclib
        precursor_report
        stdout
        stderr
        diann_version
        output_file_stats
}

workflow diann_search_parallel {
    take:
        fasta
        spectral_library
        ms_file_ch
        speclib_only
        tolerance_flags     // value channel: the --mass-acc, --mass-acc-ms1 and --window flags

    main:
        // The same fixed mass accuracies and scan window go to every DIA-NN step of a search.
        // With them left on automatic, each DIANN_QUANT task optimised for its own file and
        // DIANN_MBR optimised again on the alphabetically first file, which DIA-NN's author
        // advises against whenever .quant files are reused (README: "it is strongly
        // recommended to only reuse .quant files when both mass accuracies and the scan
        // window are fixed"). With fixed values this two-step structure gives a report and a
        // library byte-identical to one DIA-NN job (our own comparison, DIA-NN 1.8.1 and
        // 2.3.0). The values come from the user or from subworkflows/diann/calibrate.nf.
        // See docs/source/diann_design.rst.
        //
        // A null diann.search_params is an empty string here; it used to reach the command
        // line as the word "null".
        def search_params = params.diann.search_params ?: ''
        def profiling = speclib_only == true ? '--id-profiling' : '--rt-profiling'

        DIANN_QUANT(
            ms_file_ch,
            fasta,
            spectral_library,
            tolerance_flags.map { flags -> "${search_params} ${flags}".trim() }
        )

        DIANN_MBR(
            ms_file_ch.collect(),
            DIANN_QUANT.out.quant_file.collect(),
            fasta,
            spectral_library,
            (speclib_only == true ? "subset_library" : "quant"),
            tolerance_flags.map { flags -> "${search_params} ${flags} ${profiling}".trim() }
        )

    emit:
        quant_files       = DIANN_QUANT.out.quant_file
        speclib           = DIANN_MBR.out.speclib
        precursor_report  = DIANN_MBR.out.precursor_report
        stdout            = DIANN_MBR.out.stdout
        stderr            = DIANN_MBR.out.stderr
        diann_version     = DIANN_MBR.out.version
        output_file_stats = DIANN_MBR.out.output_file_stats
}