// How an Osprey search is run here.
//
// Osprey can search a whole experiment in one process, but it is built to be split at its own
// boundaries for a cluster or a workflow engine: `--task` runs one stage, and its author
// documents that the split gives the same library as one process (README of
// pwiz_tools/Osprey, "Notes that matter for a workflow engine"). The workflow uses the split:
//
//   OSPREY_PREDICT_LIBRARY    once, when no spectral library is given (or made by Carafe)
//   OSPREY_SCORE              per MS file: calibration, first-pass search, the run's model
//   OSPREY_FIRST_PASS_FDR     once: experiment-level first-pass FDR over every file's scores
//   OSPREY_RESCORE            per MS file: re-scores the run with the experiment's decisions
//   OSPREY_SECOND_PASS_FDR    once: second-pass FDR, proteins, and the .blib for Skyline
//
// Why the split and not one job: scoring is the long stage (about five minutes per Astral file
// on 32 threads, from the Osprey author's measurements) and here it runs for many files at
// once, across machines under SLURM; a per-file task needs the memory of one file, not of the
// experiment; and a resumed run repeats only what did not finish. Reading each MS file twice,
// once to score and once to re-score, is what one Osprey process does too since 26.1.1.346,
// which no longer writes a spectra cache by default.
//
// The library Skyline imports is the one Osprey writes. It holds a spectrum per precursor that
// passed the experiment-level FDR and each run's peak boundaries, which Skyline uses, so there
// is no BlibBuild step.
//
// See docs/source/osprey.rst.

include { OSPREY_PREDICT_LIBRARY } from "../../modules/osprey"
include { OSPREY_SCORE } from "../../modules/osprey"
include { OSPREY_FIRST_PASS_FDR } from "../../modules/osprey"
include { OSPREY_RESCORE } from "../../modules/osprey"
include { OSPREY_SECOND_PASS_FDR } from "../../modules/osprey"
include { osprey_search_flags } from "../../modules/osprey"

include { carafe_library_requested } from "../../modules/utils.nf"
include { join_or_fail } from "../../modules/utils.nf"

workflow osprey {
    take:
        fasta
        spectral_library
        ms_file_ch          // the MS files to quantify, every batch

    main:
        if (!params.fasta) {
            error "The parameter \'fasta\' is required when using osprey."
        }

        if (carafe_library_requested() || params.spectral_library) {
            // A library from Carafe or the user: searched as it is, Osprey adding a decoy for
            // each target. The prediction options do not apply. A library that holds decoys
            // already (osprey.predicted.blib from an earlier run, say) needs
            // --decoys-in-library in osprey.search_params; Osprey refuses it otherwise.
            library = spectral_library
            library_flags = ''
            predicted_library_files = Channel.empty()
        } else {
            // The predicted library holds Osprey's decoys beside the targets, which the
            // search steps must be told about.
            OSPREY_PREDICT_LIBRARY(fasta, params.osprey.library_params ?: '')
            library = OSPREY_PREDICT_LIBRARY.out.library
            library_flags = (params.osprey.search_params ?: '').toString().tokenize().contains('--decoys-in-library')
                ? '' : '--decoys-in-library'
            predicted_library_files = OSPREY_PREDICT_LIBRARY.out.library.concat(
                OSPREY_PREDICT_LIBRARY.out.stdout,
                OSPREY_PREDICT_LIBRARY.out.stderr)
        }

        def search_flags = osprey_search_flags()

        // MS file names, sorted. Osprey's result depends on the order of the runs, and both
        // FDR steps must be given the same order; a `val` list is also hashed in order, so an
        // unsorted one would make -resume repeat the steps on every run.
        ms_file_names = ms_file_ch.map { it.name }.toSortedList()

        OSPREY_SCORE(ms_file_ch, library, library_flags, search_flags)

        OSPREY_FIRST_PASS_FDR(
            ms_file_names,
            OSPREY_SCORE.out.scores.map { it[1..-1] }.flatten().collect(),
            library,
            library_flags,
            search_flags
        )
        // A value channel: every re-scoring task reads the same three files.
        first_pass_files = OSPREY_FIRST_PASS_FDR.out.first_pass_files.flatten().collect()

        // Each MS file meets its own scoring results again. A file without a partner is an
        // error on a healthy run (see join_or_fail()).
        rescore_input = join_or_fail(
            ms_file_ch.map { [it.name, it] },
            OSPREY_SCORE.out.scores,
            'MS files to re-score', 'Osprey scoring results')

        OSPREY_RESCORE(rescore_input, first_pass_files, library, library_flags, search_flags)

        OSPREY_SECOND_PASS_FDR(
            ms_file_names,
            OSPREY_RESCORE.out.reconciled_scores.mix(OSPREY_RESCORE.out.reconciliation).collect(),
            first_pass_files,
            library,
            library_flags,
            search_flags
        )

        // Files uploaded to Panorama with the search: the library for Skyline, the predicted
        // library and the logs of the steps that run once.
        search_file_ch = OSPREY_SECOND_PASS_FDR.out.blib.concat(
            OSPREY_SECOND_PASS_FDR.out.stdout,
            OSPREY_SECOND_PASS_FDR.out.stderr,
            predicted_library_files)

    emit:
        final_speclib = OSPREY_SECOND_PASS_FDR.out.blib
        osprey_version = OSPREY_SECOND_PASS_FDR.out.version
        // The library's checksum, plus one record per MS file from the re-scoring step.
        // `mix`, not `concat`: see search_and_summarise.nf in the DIA-NN subworkflow.
        search_file_stats = OSPREY_SECOND_PASS_FDR.out.output_file_stats.mix(OSPREY_RESCORE.out.ms_file_stats)
        search_files = search_file_ch
}
