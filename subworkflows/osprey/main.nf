// How an Osprey search is run here.
//
// Osprey can search a whole experiment in one process, but it is built to be split at its own
// boundaries for a cluster or a workflow engine: `--task` runs one stage, and its author
// documents that the split gives the same library as one process (README of
// pwiz_tools/Osprey, "Notes that matter for a workflow engine"). The workflow uses the split:
//
//   OSPREY_PREDICT_LIBRARY    once, when no spectral library is given
//   OSPREY_SCORE              per MS file: calibration, first-pass search, the run's model
//   OSPREY_FIRST_PASS_FDR     once: experiment-level first-pass FDR over every file's scores
//   OSPREY_RESCORE            per MS file: re-scores the run with the experiment's decisions
//   OSPREY_SECOND_PASS_FDR    once: second-pass FDR, proteins, and the .blib for Skyline
//
// With training files (the carafe.* file parameters), Osprey's prediction models are tuned on
// them before the library is predicted. This takes the place of the Java Carafe step, which
// does not run with Osprey:
//
//   OSPREY_PREDICT_TRAINING_LIBRARY   once: a library from the pretrained models
//   OSPREY_TUNE_MODEL                 once: searches the training files with it and tunes
//   OSPREY_PREDICT_LIBRARY            once, as above, with the tuned models
//
// With carafe.use_gpu these three, with or without training files, use a GPU.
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

include { OSPREY_PREDICT_TRAINING_LIBRARY } from "../../modules/osprey"
include { OSPREY_TUNE_MODEL } from "../../modules/osprey"
include { OSPREY_PREDICT_LIBRARY } from "../../modules/osprey"
include { OSPREY_SCORE } from "../../modules/osprey"
include { OSPREY_FIRST_PASS_FDR } from "../../modules/osprey"
include { OSPREY_RESCORE } from "../../modules/osprey"
include { OSPREY_SECOND_PASS_FDR } from "../../modules/osprey"
include { osprey_search_flags } from "../../modules/osprey"

include { join_or_fail } from "../../modules/utils.nf"
include { osprey_modification_options } from "../../modules/modifications.nf"
include { requested_modifications } from "../../modules/modifications.nf"

/**
 * Warn when a step that was to use a GPU (carafe.use_gpu) ran on the CPU. Osprey then says so
 * only in its log, and the step takes longer. `device` is `gpu`, or `cpu: <the reason>`.
 */
def warn_if_not_on_gpu(device_ch, String what) {
    if (params.carafe.use_gpu) {
        device_ch.subscribe { device ->
            if (device != 'gpu') {
                log.warn "carafe.use_gpu is true, but Osprey ${what} on the CPU: ${device.toString().replaceFirst(/^cpu:\s*/, '')}. " +
                         "See the description of carafe.use_gpu in the workflow documentation for what the host must provide."
            }
        }
    }
}

/**
 * A line of nextflow_run_details.txt that says where a step ran the prediction models: `GPU`,
 * `CPU`, or `CPU` with the reason when a GPU was asked for and not used. (The file is written
 * through single quotes in a shell script, so a quote in Osprey's reason is taken out.)
 */
def osprey_device_detail(String what, device) {
    def text = device.toString()
    def value = text == 'gpu' ? 'GPU'
              : text == 'cpu' ? 'CPU'
              : "CPU (carafe.use_gpu is true, but: ${text.replaceFirst(/^cpu:\s*/, '').replace("'", '')})"
    return [what, value]
}

workflow osprey {
    take:
        fasta
        spectral_library
        ms_file_ch          // the MS files to quantify, every batch
        training_file_ch    // one list of files to tune the prediction models on, or null

    main:
        if (!params.fasta) {
            error "The parameter \'fasta\' is required when using osprey."
        }

        def search_flags = osprey_search_flags()

        if (params.spectral_library) {
            // The user's library: searched as it is, Osprey adding a decoy for each target.
            // The prediction options do not apply, and main.nf has refused training files. A
            // library that holds decoys already (osprey.predicted.blib from an earlier run,
            // say) needs --decoys-in-library in osprey.search_params; Osprey refuses it
            // otherwise.
            library = spectral_library
            library_flags = ''
            predicted_library_files = Channel.empty()
            device_details = Channel.empty()
        } else {
            // osprey.library_params, then the modification options the workflow writes from
            // modifications.fixed and modifications.variable (modules/modifications.nf):
            // --fix-mod, --var-mod and --max-var, always all three, because Osprey's own
            // defaults are carbamidomethyl C and oxidized M. The three prediction steps get
            // the same string; the search steps get none of it, and Osprey refuses the
            // options there.
            def library_params = "${params.osprey.library_params ?: ''} ${osprey_modification_options(requested_modifications())}".trim()
            if (training_file_ch != null) {
                def training_params = params.osprey.training_params ?: ''
                training_names = training_file_ch.map { files -> files.collect { it.name } }
                OSPREY_PREDICT_TRAINING_LIBRARY(fasta, library_params, training_names, training_params)
                OSPREY_TUNE_MODEL(training_file_ch, OSPREY_PREDICT_TRAINING_LIBRARY.out.library,
                                  fasta, library_params, training_params, search_flags)
                OSPREY_PREDICT_LIBRARY(fasta, library_params, training_names, training_params,
                                       OSPREY_TUNE_MODEL.out.model, OSPREY_TUNE_MODEL.out.model_folder)
                warn_if_not_on_gpu(OSPREY_PREDICT_TRAINING_LIBRARY.out.device, 'predicted the library for the training files')
                warn_if_not_on_gpu(OSPREY_TUNE_MODEL.out.device, 'tuned its prediction models')
                tuning_device_details = OSPREY_PREDICT_TRAINING_LIBRARY.out.device
                    .map { osprey_device_detail('Osprey predicted the library for the training files on', it) }
                    .mix(OSPREY_TUNE_MODEL.out.device.map { osprey_device_detail('Osprey tuned its prediction models on', it) })
                tuning_files = OSPREY_TUNE_MODEL.out.model.concat(
                    OSPREY_TUNE_MODEL.out.stdout,
                    OSPREY_TUNE_MODEL.out.stderr)
            } else {
                OSPREY_PREDICT_LIBRARY(fasta, library_params, [], '', [], [])
                tuning_files = Channel.empty()
                tuning_device_details = Channel.empty()
            }

            warn_if_not_on_gpu(OSPREY_PREDICT_LIBRARY.out.device, 'predicted the library')
            // `mix`, not `concat`: see search_file_stats below.
            device_details = tuning_device_details.mix(
                OSPREY_PREDICT_LIBRARY.out.device.map { osprey_device_detail('Osprey predicted the library on', it) })

            // The predicted library holds Osprey's decoys beside the targets, which the
            // search steps must be told about.
            library = OSPREY_PREDICT_LIBRARY.out.library
            library_flags = (params.osprey.search_params ?: '').toString().tokenize().contains('--decoys-in-library')
                ? '' : '--decoys-in-library'
            predicted_library_files = OSPREY_PREDICT_LIBRARY.out.library.concat(
                OSPREY_PREDICT_LIBRARY.out.stdout,
                OSPREY_PREDICT_LIBRARY.out.stderr,
                tuning_files)
        }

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
        // library, the tuned model and the logs of the steps that run once.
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
        // [name, value] pairs for nextflow_run_details.txt: where each prediction or tuning
        // step ran its models. Empty when the library was given.
        run_details = device_details
}
