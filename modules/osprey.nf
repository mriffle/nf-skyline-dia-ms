include { get_total_file_sizes } from './utils.nf'
include { gpu_container_options } from './utils.nf'

// The Osprey search steps. How they fit together, and why the search is split this way, is in
// subworkflows/osprey/main.nf and docs/source/osprey.rst.
//
// Every step is one Osprey command with `--task`, run in its own work directory:
//
//   OSPREY_PREDICT_LIBRARY   --task PredictLibrary    once, only when no library is given
//   OSPREY_SCORE             --task PerFileScoring    one task per MS file
//   OSPREY_FIRST_PASS_FDR    --task FirstPassFDR      once, over every file's scores
//   OSPREY_RESCORE           --task PerFileRescoring  one task per MS file
//   OSPREY_SECOND_PASS_FDR   --task SecondPassFDR     once; writes the library for Skyline
//
// With training files (the carafe.* file parameters) two steps come first, and
// OSPREY_PREDICT_LIBRARY predicts with the models they tuned:
//
//   OSPREY_PREDICT_TRAINING_LIBRARY  --task PredictTrainingLibrary  once
//   OSPREY_TUNE_MODEL                the four search stages with --training-search over the
//                                    training files, then --task TrainModel: one task
//
// Osprey's rules for running it this way, which every script here keeps:
//
// - every step is given the same library and the same search options. Osprey stamps a hash of
//   both into each file it writes and the two FDR steps refuse a file whose hash differs;
// - Nextflow stages every input as a symlink. Osprey follows the links: since 26.1.1.348 it
//   identifies the library, its cache and the files one step hands the next by the file behind
//   the link (pwiz #5142 and #5151; before, each task saw a different library and a linked
//   intermediate file was "missing or unreadable"), so they are given to it as staged.
//   --cache-dir . keeps what Osprey derives from the library (a .tsv library is converted to a
//   .blib in each step) in the task directory, never beside the file the link resolves to.
//   Thermo's reader failed on a symlinked .raw file until 26.1.2.361 (pwiz #5143), so a .raw
//   file is given as the file the link resolves to (osprey_ms_file_path_script()); that is no
//   longer needed with the default image and is kept for now. Osprey never writes to its inputs;
// - .NET sizes its thread pool and garbage collector by the processors it can see, which under
//   Docker's CPU shares are all of the machine's: DOTNET_PROCESSOR_COUNT is set to the task's;
// - the steps that predict or tune run libtorch, whose threads (OpenMP) --threads does not
//   limit and which also counts the machine's processors: OMP_NUM_THREADS is set in those three.
//   With 16 CPUs on a 64-thread machine it made no difference to the speed, used 44% less CPU
//   time, and let two predictions side by side finish in about three quarters of the time
//   (2026-12-16);
// - those three steps, and no other, use a GPU when carafe.use_gpu is set: they run in the GPU
//   image (images.osprey_gpu), the same Osprey with the CUDA libraries added. The search steps
//   stay in the CPU image, and each image reads the files of the other (verified 2026-12-16);
// - the two FDR steps get the MS file names in the same sorted order: Osprey's result depends
//   on the order of the runs. They do not need the MS files;
// - Osprey writes its intermediate files beside the input it was given unless told otherwise:
//   --output-dir . puts them in the task directory;
// - an exit status of 2 means Osprey wrote an error and carried on; any status but 0 fails
//   the task. Osprey catches .NET's out-of-memory error and exits with 1, which would not be
//   retried, so every step turns it into 137, the status of a task killed for memory
//   (osprey_failed_script()).

/**
 * The search options of every Osprey step but library prediction, from the parameters. The
 * same string goes to every step of a search.
 */
def osprey_search_flags() {
    def flags = []
    flags << "--resolution ${params.osprey.resolution}"
    if (params.osprey.fragment_tolerance != null) {
        flags << "--fragment-tolerance ${params.osprey.fragment_tolerance}"
        flags << "--fragment-unit ${params.osprey.fragment_unit}"
    }
    flags << "--run-fdr ${params.osprey.run_fdr}"
    flags << "--experiment-fdr ${params.osprey.experiment_fdr}"
    flags << "--protein-fdr ${params.osprey.protein_fdr}"
    flags << "--fdr-level ${params.osprey.fdr_level}"
    flags << "--shared-peptides ${params.osprey.shared_peptides}"
    if (params.osprey.search_params) {
        flags << params.osprey.search_params.toString().trim()
    }
    return flags.join(' ')
}

/**
 * Shell text that sets `library_path` to the staged library and stops the task if it is missing
 * or empty.
 *
 * The library is staged in a directory of its own (`stageAs: 'library/*'`): Osprey refuses a
 * library that is also its output, which one named osprey.blib would be. Its `name` in a script
 * is then `library/<file name>`.
 *
 * Osprey identifies the library by its name, size and modification time. The links Nextflow
 * stages lead every step to one file. With stageInMode 'copy', set by the user, each task has a
 * copy with a time of its own and the first-pass FDR would stop, so a copy (no link, symbolic or
 * hard) is given a fixed time. The user's own file is never touched.
 */
def osprey_library_path_script(String library_name) {
    return """library_path="${library_name}"
if [[ ! -s "\$library_path" ]] ; then
    echo "The spectral library ${library_name} is missing or empty." >&2
    exit 1
fi
if [[ ! -L "\$library_path" && "\$(stat -c %h "\$library_path")" == 1 ]] ; then
    touch -d '2000-01-01 00:00:00 UTC' "\$library_path"
fi"""
}

/**
 * Shell text that follows `||` after an Osprey command: ends the task with the command's exit
 * status, or with 137 if Osprey ran out of memory, so that the task is retried with more (see
 * errorStrategy in conf/base.config). The second of sleep lets `tee` finish the log.
 */
def osprey_failed_script(String log_file) {
    return """{
    osprey_status=\$?
    sleep 1
    if grep -q 'System.OutOfMemoryException' "${log_file}" ; then
        echo "Osprey ran out of memory." >&2
        exit 137
    fi
    exit \$osprey_status
}"""
}

/**
 * Shell text that sets `ms_file_path` to the path Osprey is given for the staged MS file. An
 * mzML file is given as staged. A Thermo .raw file is given as the file the link resolves to,
 * because Thermo's reader could not open it through a link before Osprey 26.1.2.361 (pwiz
 * #5143; 26.1.2.361 reads a linked .raw file, checked on 2026-12-28, and this is kept for now): the file
 * itself when it has the same name (Osprey names the run after it), else a hard link (or a
 * copy) with the staged name in a directory of its own.
 */
def osprey_ms_file_path_script(String ms_file_name) {
    if (!ms_file_name.toLowerCase().endsWith('.raw')) {
        return 'ms_file_path="' + ms_file_name + '"'
    }
    return """ms_file_path=\$(readlink -f "${ms_file_name}")
if [[ "\$(basename "\$ms_file_path")" != "${ms_file_name}" ]] ; then
    mkdir -p osprey-input
    ln "\$ms_file_path" "osprey-input/${ms_file_name}" 2>/dev/null || cp -p "\$ms_file_path" "osprey-input/${ms_file_name}"
    ms_file_path="osprey-input/${ms_file_name}"
fi"""
}

/**
 * Shell text that writes `training-runs.txt`, the --training-input-list of the steps that
 * prepare a tuned library: one training file per line, sorted by name. The order matters:
 * with several training files Osprey takes the collision energy of the last one.
 *
 * The prediction steps need only the names, which Osprey does not look up. The step that
 * reads the files gives `resolve_paths`, so that a .raw file is written as the file its link
 * resolves to (osprey_ms_file_path_script()).
 */
def osprey_training_list_script(List training_file_names, boolean resolve_paths) {
    def names = training_file_names.collect { it.toString() }.sort()
    if (!resolve_paths) {
        return "cat > training-runs.txt <<'OSPREY_RUNS_EOF'\n" + names.join('\n') + "\nOSPREY_RUNS_EOF"
    }
    return ': > training-runs.txt\n' + names.collect { name ->
        osprey_ms_file_path_script(name) + '\nprintf \'%s\\n\' "$ms_file_path" >> training-runs.txt'
    }.join('\n')
}

/**
 * The options that make the library build a tuned one, for every step of it. Osprey refuses
 * the tuning options without training files, and both are left out when there are none.
 */
def osprey_tuning_flags(List training_file_names, training_params) {
    if (!training_file_names) {
        return ''
    }
    return "--training-input-list training-runs.txt ${training_params ?: ''}".trim()
}

/**
 * The image of the steps that predict or tune. Osprey is published as two images of the same
 * build: the GPU image adds NVIDIA's CUDA libraries, which make it about 6 GB larger, so it is
 * used only when carafe.use_gpu is set. See https://github.com/mriffle/osprey-docker
 */
def osprey_prediction_image() {
    return params.carafe.use_gpu ? params.images.osprey_gpu : params.images.osprey
}

/**
 * Where those steps run the models. With `auto` Osprey uses the GPU if it can and the CPU if it
 * cannot; `gpu` would stop the run instead. /opt/osprey-cuda is where the GPU image has the CUDA
 * libraries: Osprey looks in the user's home directory unless it is told.
 */
def osprey_device_flags() {
    return params.carafe.use_gpu ? '--device auto --torch-runtimes /opt/osprey-cuda' : '--device cpu'
}

/**
 * The container options of those steps. A containerOptions directive in a process replaces the
 * one conf/base.config sets for every process, so the option given there (run as the invoking
 * user, under Docker on the standard profile) is repeated here, as in modules/carafe.nf.
 */
def osprey_prediction_container_options(profile, container_engine) {
    def options = []
    if (profile == 'standard' && container_engine == 'docker') {
        options << '--user $(id -u):$(id -g)'
    }
    if (params.carafe.use_gpu) {
        options << gpu_container_options(container_engine)
    }
    return options.join(' ')
}

/**
 * Shell text that sets OSPREY_DEVICE, the `device` output of those steps: `gpu`, or `cpu`,
 * followed by the reason when a GPU was asked for and not used. With `--device auto` Osprey
 * does not say why it took the CPU; asked for the GPU and nothing else it says so and stops
 * before it does anything, so it is asked again. (`timeout` is for a GPU that has come back.)
 */
def osprey_device_report_script(String log_file, fasta) {
    if (!params.carafe.use_gpu) {
        return 'OSPREY_DEVICE=cpu'
    }
    return """OSPREY_DEVICE=gpu
if ! grep -q 'Predicting on the GPU' "${log_file}" ; then
    no_gpu_reason=\$(timeout 60 osprey --task PredictLibrary --fasta ${fasta} -o gpu-check.blib \\
        --output-dir gpu-check --cache-dir gpu-check --device gpu --torch-runtimes /opt/osprey-cuda 2>&1 \\
        | sed -n 's/.*asks for the GPU, but //p' | head -1 || true)
    rm -rf gpu-check
    OSPREY_DEVICE="cpu: \${no_gpu_reason:-Osprey gave no reason}"
fi"""
}

/** A `path` input as a list: Nextflow gives a List for several files and a Path for one. */
def osprey_file_list(files) {
    return files instanceof Collection ? files.toList() : [files]
}

/**
 * Shell text that writes `runs.txt`: one MS file name per line, sorted, for --input-list. The
 * channel sorts the names too; sorting again here keeps the order independent of the locale.
 */
def osprey_run_list_script(List ms_file_names) {
    def lines = ms_file_names.collect { it.toString() }.sort()
    return "cat > runs.txt <<'OSPREY_RUNS_EOF'\n" + lines.join('\n') + "\nOSPREY_RUNS_EOF"
}

// The Osprey version and the ProteoWizard commit it was built from, as `osprey_version=<version>`
// and `osprey_source_commit=<commit>`, for the run details. Osprey prints
// `Osprey v26.1.2.361 (289621bb99)`. The version is the day of the commit, so two builds of one
// day share it and only the commit tells them apart.
def osprey_version_script() {
    return """osprey_version_line=\$(osprey --version 2>&1 | grep -E 'v[0-9][0-9.]+' | head -1 || true)
osprey_version=\$(grep -Eo 'v[0-9][0-9.]+' <<< "\$osprey_version_line" | head -1 | sed 's/^v//' || true)
osprey_source_commit=\$(sed -n 's/.*(\\([0-9a-f]\\{7,\\}\\)).*/\\1/p' <<< "\$osprey_version_line")
echo "osprey_version=\${osprey_version:-unknown}" > osprey_version.txt
echo "osprey_source_commit=\${osprey_source_commit:-unknown}" >> osprey_version.txt"""
}

// Predicts the starting library from the FASTA: AlphaPeptDeep for the spectra and Chronologer
// for the retention times, inside Osprey, on the CPU or with carafe.use_gpu on a GPU. Writes
// `osprey.predicted.blib`, which holds the decoys Osprey made beside the targets (so the search
// steps are given --decoys-in-library). Run only when no spectral library is given.
// Resources: the human Swiss-Prot FASTA (20,429 proteins) with the default
// osprey.library_params gives 4,488,454 precursors (targets and decoys, a 6.4 GB library):
// 16.6 min with 16 CPUs, about 26 cores busy (before OMP_NUM_THREADS: libtorch ran threads of its own beside
// --threads), on 2026-12-13 with 26.1.1.346; peak 9.6 GB with 26.1.1.348 (2026-12-14), which
// no longer needs the garbage-collector setting that 26.1.1.346 needed against a crash in
// TorchSharp (pwiz #5145) and which made it peak at 21.4 GB. On an RTX 4090 (2026-12-16, 16
// CPUs under a 16 GB cap, nothing else running) the same prediction took 10 min where 16 CPUs took
// 20: the models ran 5 times as fast, and writing the library then set the pace.
//
// With training files it predicts with the tuned models instead: `tuned_model` and
// `tuned_model_folder` are the two outputs of OSPREY_TUNE_MODEL, staged where Osprey left
// them, and `training_file_names` the files they were tuned on (empty, with the other two,
// when there are none). Osprey then takes the collision energy, the instrument, the
// gradient length and the precursor m/z range of the library from the training files. Given
// the model file alone with --model it would not take the m/z range (checked on 2026-12-15).
process OSPREY_PREDICT_LIBRARY {
    publishDir params.output_directories.osprey, failOnError: true, mode: 'copy'
    cpus   16
    memory { 16.GB * task.attempt }
    time   { 8.h * task.attempt }
    container { osprey_prediction_image() }
    containerOptions { osprey_prediction_container_options(workflow.profile, workflow.containerEngine) }

    input:
        path fasta
        val library_params
        val training_file_names
        val training_params
        path tuned_model
        path tuned_model_folder, stageAs: 'osprey.predicted/model'

    output:
        path("osprey.predicted.blib"), emit: library
        path("osprey-predict-library.stderr"), emit: stderr
        path("osprey-predict-library.stdout"), emit: stdout
        env('OSPREY_DEVICE'), emit: device

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        export OMP_NUM_THREADS=${task.cpus}
        export CUDA_CACHE_DISABLE=1
        export TMPDIR="\$PWD/osprey-tmp"
        mkdir -p "\$TMPDIR"
        ${training_file_names ? osprey_training_list_script(training_file_names, false) : ''}

        osprey --task PredictLibrary \
            --fasta ${fasta} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            ${osprey_device_flags()} \
            --threads ${task.cpus} \
            ${library_params} \
            ${osprey_tuning_flags(training_file_names, training_params)} \
            > >(tee osprey-predict-library.stdout) 2> >(tee osprey-predict-library.stderr >&2) \
            || ${osprey_failed_script("osprey-predict-library.stderr")}

        ${osprey_device_report_script('osprey-predict-library.stderr', fasta)}
        rm -rf "\$TMPDIR"
        """

    stub:
        """
        ${training_file_names ? osprey_training_list_script(training_file_names, false) : ''}
        if [[ -n "${training_file_names ? 'tuned' : ''}" ]] ; then
            [[ -e osprey.model.zip && -d osprey.predicted/model ]] || { echo "No tuned model." >&2; exit 1; }
        fi
        echo "library_params: ${library_params}" > osprey-predict-library.stdout
        echo "osprey_image: ${osprey_prediction_image()}" >> osprey-predict-library.stdout
        echo "device_flags: ${osprey_device_flags()}" >> osprey-predict-library.stdout
        OSPREY_DEVICE=${params.carafe.use_gpu ? 'gpu' : 'cpu'}
        echo "tuning_flags: ${osprey_tuning_flags(training_file_names, training_params)}" >> osprey-predict-library.stdout
        touch osprey.predicted.blib osprey-predict-library.stderr
        """
}

// Predicts the library the training files are searched with: the same prediction as
// OSPREY_PREDICT_LIBRARY without training files, at Osprey's default instrument and
// collision energy unless osprey.library_params says otherwise. Run only with training
// files. Only the logs are published: the library is as large as the final one, or larger.
// Resources: as OSPREY_PREDICT_LIBRARY without training files, which is the same work.
process OSPREY_PREDICT_TRAINING_LIBRARY {
    publishDir "${params.output_directories.osprey}/logs", failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr}'
    cpus   16
    memory { 16.GB * task.attempt }
    time   { 8.h * task.attempt }
    container { osprey_prediction_image() }
    containerOptions { osprey_prediction_container_options(workflow.profile, workflow.containerEngine) }

    input:
        path fasta
        val library_params
        val training_file_names
        val training_params

    output:
        path("osprey.predicted/initial.blib"), emit: library
        path("osprey-predict-training-library.stderr"), emit: stderr
        path("osprey-predict-training-library.stdout"), emit: stdout
        env('OSPREY_DEVICE'), emit: device

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        export OMP_NUM_THREADS=${task.cpus}
        export CUDA_CACHE_DISABLE=1
        export TMPDIR="\$PWD/osprey-tmp"
        mkdir -p "\$TMPDIR"
        ${osprey_training_list_script(training_file_names, false)}

        osprey --task PredictTrainingLibrary \
            --fasta ${fasta} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            ${osprey_device_flags()} \
            --threads ${task.cpus} \
            ${library_params} \
            ${osprey_tuning_flags(training_file_names, training_params)} \
            > >(tee osprey-predict-training-library.stdout) 2> >(tee osprey-predict-training-library.stderr >&2) \
            || ${osprey_failed_script("osprey-predict-training-library.stderr")}

        ${osprey_device_report_script('osprey-predict-training-library.stderr', fasta)}
        rm -rf "\$TMPDIR"
        """

    stub:
        """
        ${osprey_training_list_script(training_file_names, false)}
        echo "library_params: ${library_params}" > osprey-predict-training-library.stdout
        echo "osprey_image: ${osprey_prediction_image()}" >> osprey-predict-training-library.stdout
        echo "device_flags: ${osprey_device_flags()}" >> osprey-predict-training-library.stdout
        OSPREY_DEVICE=${params.carafe.use_gpu ? 'gpu' : 'cpu'}
        echo "tuning_flags: ${osprey_tuning_flags(training_file_names, training_params)}" >> osprey-predict-training-library.stdout
        mkdir -p osprey.predicted
        touch osprey.predicted/initial.blib osprey-predict-training-library.stderr
        """
}

// Tunes the prediction models on the training files: searches them with the library of
// OSPREY_PREDICT_TRAINING_LIBRARY (the same four stages as the main search, with
// --training-search), then trains on what passed the run-level FDR. Writes the tuned model
// twice, which is how Osprey hands it to the prediction: `osprey.model.zip` and the folder
// `osprey.predicted/model`. Osprey keeps the pretrained spectrum model when the tuned one is
// not better on held-out spectra; its log says which it kept.
//
// One task, not one per stage and file: the usual number of training files is one, and several
// are searched one after another. A training file of which nothing passes the FDR stops the
// task ("No ... training rows").
//
// Resources: one 6.3 GB Astral .raw file and the human Swiss-Prot library took 33 min with 16
// CPUs at a peak of 16.6 GB under a 16 GB cap (file pages included), 16 of them searching and
// 17 to 19 training; one small Orbitrap mzML file with a quarter of the proteome 7 min and
// 5.8 GB (2026-12-16). It re-scores as OSPREY_RESCORE does, so it needs the same memory.
process OSPREY_TUNE_MODEL {
    publishDir params.output_directories.osprey, failOnError: true, mode: 'copy', pattern: '*.{zip,stdout,stderr}'
    cpus   16
    memory { (Math.max(16.0, ((osprey_file_list(training_files).collect { it.size() }.max() + training_library.size()) / (1024 ** 3)) * 1.25) * task.attempt).GB }
    time   { 8.h * task.attempt }
    container { osprey_prediction_image() }
    containerOptions { osprey_prediction_container_options(workflow.profile, workflow.containerEngine) }

    input:
        path training_files
        path training_library, stageAs: 'osprey.predicted/initial.blib'
        path fasta
        val library_params
        val training_params
        val search_flags

    output:
        path("osprey.model.zip"), emit: model
        path("osprey.predicted/model"), emit: model_folder
        path("osprey-tune-model.stderr"), emit: stderr
        path("osprey-tune-model.stdout"), emit: stdout
        env('OSPREY_DEVICE'), emit: device

    script:
        training_file_names = osprey_file_list(training_files).collect { it.name }
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        export OMP_NUM_THREADS=${task.cpus}
        export CUDA_CACHE_DISABLE=1
        export TMPDIR="\$PWD/osprey-tmp"
        mkdir -p "\$TMPDIR"
        ${osprey_training_list_script(training_file_names, true)}

        run_osprey() {
            osprey "\$@" \
                --fasta ${fasta} \
                -o osprey.blib \
                --output-dir . \
                --cache-dir . \
                --threads ${task.cpus} \
                ${library_params} \
                ${osprey_tuning_flags(training_file_names, training_params)} \
                ${search_flags}
        }

        # Joined with &&: a group before || does not stop at a command that fails.
        {
            run_osprey --task PerFileScoring --training-search &&
            run_osprey --task FirstPassFDR --training-search &&
            run_osprey --task PerFileRescoring --training-search &&
            run_osprey --task SecondPassFDR --training-search &&
            run_osprey --task TrainModel ${osprey_device_flags()}
        } > >(tee osprey-tune-model.stdout) 2> >(tee osprey-tune-model.stderr >&2) \
            || ${osprey_failed_script("osprey-tune-model.stderr")}

        ${osprey_device_report_script('osprey-tune-model.stderr', fasta)}
        rm -rf "\$TMPDIR"
        """

    stub:
        training_file_names = osprey_file_list(training_files).collect { it.name }
        """
        ${osprey_training_list_script(training_file_names, true)}
        echo "library_params: ${library_params}" > osprey-tune-model.stdout
        echo "osprey_image: ${osprey_prediction_image()}" >> osprey-tune-model.stdout
        echo "device_flags: ${osprey_device_flags()}" >> osprey-tune-model.stdout
        OSPREY_DEVICE=${params.carafe.use_gpu ? 'gpu' : 'cpu'}
        echo "tuning_flags: ${osprey_tuning_flags(training_file_names, training_params)}" >> osprey-tune-model.stdout
        echo "search_flags: ${search_flags}" >> osprey-tune-model.stdout
        while IFS= read -r run ; do
            [[ -e "\$run" ]] || { echo "No training file \$run" >&2; exit 1; }
            echo "training_file: \$(basename "\$run")" >> osprey-tune-model.stdout
        done < training-runs.txt
        mkdir -p osprey.predicted/model
        touch osprey.predicted/model/model.json osprey.model.zip osprey-tune-model.stderr
        """
}

// Scores one MS file against the library: calibration, the first-pass search and the run's own
// first-pass model. Writes three files named after the MS file's base name.
//
// Resources, measured on 2026-12-13 on four 6.3 GB Orbitrap Astral .raw files (2 m/z windows,
// 20 min gradient) against the 6.4 GB predicted human library: 10.6 to 12.1 min per file with
// 8 threads, 8.6 to 9.0 with 16, 7.2 to 7.9 with 32 (about 5, 9 and 13 cores busy: reading a
// .raw file is single-threaded). Unconstrained, a task peaked at about 24.5 GB; under a 16 GB
// limit it peaked at 16.5 GB and took no longer, .NET's collector working within the limit;
// under 12 GB it ran out of memory. With 26.1.1.348, which holds less per file (pwiz #5146), it
// completed under 12 GB (2026-12-14). Hence 16 CPUs, and at least 16 GB or 1.25 times the MS
// file and the library (re-scoring, which asks for the same, still needs about 15 GB).
process OSPREY_SCORE {
    publishDir "${params.output_directories.osprey}/logs", failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr}'
    cpus   16
    memory { (Math.max(16.0, ((ms_file.size() + spectral_library.size()) / (1024 ** 3)) * 1.25) * task.attempt).GB }
    time   { 8.h * task.attempt }
    container params.images.osprey

    input:
        path ms_file
        path spectral_library, stageAs: 'library/*'
        val library_flags
        val search_flags

    output:
        tuple val(ms_file.name),
              path("${ms_file.baseName}.scores.parquet"),
              path("${ms_file.baseName}.calibration.json"),
              path("${ms_file.baseName}.1st-pass.model.json"), emit: scores
        path("*.stdout"), emit: stdout
        path("*.stderr"), emit: stderr

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        ${osprey_library_path_script(spectral_library.name)}
        ${osprey_ms_file_path_script(ms_file.name)}

        osprey --task PerFileScoring \
            -i "\$ms_file_path" \
            -l "\$library_path" ${library_flags} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            --threads ${task.cpus} \
            ${search_flags} \
            > >(tee "${ms_file.baseName}.score.stdout") 2> >(tee "${ms_file.baseName}.score.stderr" >&2) \
            || ${osprey_failed_script("${ms_file.baseName}.score.stderr")}

        # Osprey exits with 0 and writes no scores when it finds nothing to score.
        if [[ ! -s "${ms_file.baseName}.scores.parquet" ]] ; then
            echo "Osprey found nothing to score in ${ms_file.name}: it may be a blank or a failed acquisition," >&2
            echo "or not match the library. Remove it from the files to be quantified and run again with -resume." >&2
            exit 1
        fi
        """

    stub:
        """
        [[ -e "${spectral_library.name}" && "${spectral_library.name}" == library/* ]] || { echo "No library." >&2; exit 1; }
        echo "search_flags: ${search_flags} library_flags: ${library_flags}" > "${ms_file.baseName}.score.stdout"
        touch "${ms_file.baseName}.score.stderr" \
              "${ms_file.baseName}.scores.parquet" \
              "${ms_file.baseName}.calibration.json" \
              "${ms_file.baseName}.1st-pass.model.json"
        """
}

// The experiment-level first-pass FDR over every file: it reads each run's three files from
// OSPREY_SCORE (not the MS files) and writes the three files every OSPREY_RESCORE task needs.
// The script checks first that every run's three files are here, so that the error names every
// missing file. (Osprey 26.1.1.346 read a run's calibration file only if it was there, and a
// missing or damaged one changed the result without an error; 26.1.1.348 stops, pwiz #5149.)
//
// Resources: on the four Astral files of OSPREY_SCORE (about 4 GB of scores) 2.3 min, peak
// 8 GB, about 4.5 cores busy (2026-12-13). It loads the whole library, which is what its memory
// follows: with a 24 GB library (15.9 million precursors) it ran out at 16 GB and completed under
// 28 GB at a peak of 20 GB; 100 runs with a small library peaked at 2.3 GB (2026-12-17).
process OSPREY_FIRST_PASS_FDR {
    publishDir "${params.output_directories.osprey}/logs", failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr}'
    cpus   8
    memory { (Math.max(16.0, ((spectral_library.size() + get_total_file_sizes(score_files)) / (1024 ** 3)) * 1.25) * task.attempt).GB }
    time   { 8.h * task.attempt }
    container params.images.osprey

    input:
        val ms_file_names
        path score_files
        path spectral_library, stageAs: 'library/*'
        val library_flags
        val search_flags

    output:
        path("osprey.1st-pass.*"), emit: first_pass_files
        path("osprey-first-pass-fdr.stdout"), emit: stdout
        path("osprey-first-pass-fdr.stderr"), emit: stderr

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        ${osprey_library_path_script(spectral_library.name)}
        ${osprey_run_list_script(ms_file_names)}
        ${osprey_run_files_check_script(['.scores.parquet', '.calibration.json', '.1st-pass.model.json'])}

        osprey --task FirstPassFDR \
            --input-list runs.txt \
            -l "\$library_path" ${library_flags} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            --threads ${task.cpus} \
            ${search_flags} \
            > >(tee osprey-first-pass-fdr.stdout) 2> >(tee osprey-first-pass-fdr.stderr >&2) \
            || ${osprey_failed_script("osprey-first-pass-fdr.stderr")}
        """

    stub:
        """
        [[ -e "${spectral_library.name}" && "${spectral_library.name}" == library/* ]] || { echo "No library." >&2; exit 1; }
        ${osprey_run_list_script(ms_file_names)}
        ${osprey_run_files_check_script(['.scores.parquet', '.calibration.json', '.1st-pass.model.json'])}
        echo "search_flags: ${search_flags} library_flags: ${library_flags}" > osprey-first-pass-fdr.stdout
        touch osprey-first-pass-fdr.stderr \
              osprey.1st-pass.consensus.json \
              osprey.1st-pass.fdr_experiment.bin \
              osprey.1st-pass.retained_base_ids.bin
        """
}

/**
 * Shell text that stops the task unless every run in runs.txt has a file with each of the given
 * suffixes in the task directory. Osprey looks for them by the run's base name.
 */
def osprey_run_files_check_script(List suffixes) {
    def checks = suffixes.collect { suffix ->
        """    [[ -e "\${stem}${suffix}" ]] || missing+=("\${stem}${suffix}")"""
    }.join('\n')
    return """missing=()
while IFS= read -r run ; do
    stem="\${run%.*}"
${checks}
done < runs.txt
if [[ \${#missing[@]} -gt 0 ]] ; then
    echo "Missing Osprey results for these runs:" >&2
    printf '  %s\\n' "\${missing[@]}" >&2
    exit 1
fi"""
}

// Re-scores one MS file with what the first-pass FDR decided for the experiment. Reads the MS
// file again (no spectra cache is written in the scoring step: Osprey's default since 26.1.1.346,
// and the cache is about 70% of the size of an Astral .raw file). Also records the MS file's
// name, md5 and size for file_checksums.tsv, as DIANN_SECOND_PASS does.
//
// Resources: on the four Astral files of OSPREY_SCORE 3.3 to 3.5 min with 8 threads and 2.8
// to 3.0 with 32 (3 to 5 cores busy), peak about 15 GB, also under a 16 GB limit (2026-12-13).
// Under a 12 GB limit it ran out of memory, also with 26.1.1.348 (2026-12-14).
process OSPREY_RESCORE {
    publishDir "${params.output_directories.osprey}/logs", failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr}'
    cpus   8
    memory { (Math.max(16.0, ((ms_file.size() + spectral_library.size()) / (1024 ** 3)) * 1.25) * task.attempt).GB }
    time   { 8.h * task.attempt }
    container params.images.osprey

    input:
        tuple val(ms_file_name), path(ms_file), path(scores), path(calibration), path(model)
        path first_pass_files
        path spectral_library, stageAs: 'library/*'
        val library_flags
        val search_flags

    output:
        path("${ms_file.baseName}.scores-reconciled.parquet"), emit: reconciled_scores
        path("${ms_file.baseName}.reconciliation.json"), emit: reconciliation
        path("${ms_file.baseName}.ms_file_stats.txt"), emit: ms_file_stats
        path("*.stdout"), emit: stdout
        path("*.stderr"), emit: stderr

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        ${osprey_library_path_script(spectral_library.name)}
        ${osprey_ms_file_path_script(ms_file.name)}

        osprey --task PerFileRescoring \
            -i "\$ms_file_path" \
            -l "\$library_path" ${library_flags} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            --threads ${task.cpus} \
            ${search_flags} \
            > >(tee "${ms_file.baseName}.rescore.stdout") 2> >(tee "${ms_file.baseName}.rescore.stderr" >&2) \
            || ${osprey_failed_script("${ms_file.baseName}.rescore.stderr")}

        ms_file_md5=\$(md5sum < ${ms_file} | cut -d' ' -f1)
        ms_file_size=\$(stat -L --printf='%s' ${ms_file})
        printf '%s\\t%s\\t%s\\n' "${ms_file.name}" "\$ms_file_md5" "\$ms_file_size" \
            > "${ms_file.baseName}.ms_file_stats.txt"
        """

    stub:
        """
        [[ -e "${spectral_library.name}" && "${spectral_library.name}" == library/* ]] || { echo "No library." >&2; exit 1; }
        echo "search_flags: ${search_flags} library_flags: ${library_flags}" > "${ms_file.baseName}.rescore.stdout"
        touch "${ms_file.baseName}.rescore.stderr" \
              "${ms_file.baseName}.scores-reconciled.parquet" \
              "${ms_file.baseName}.reconciliation.json"
        ms_file_md5=\$(md5sum < ${ms_file} | cut -d' ' -f1)
        ms_file_size=\$(stat -L --printf='%s' ${ms_file})
        printf '%s\\t%s\\t%s\\n' "${ms_file.name}" "\$ms_file_md5" "\$ms_file_size" \
            > "${ms_file.baseName}.ms_file_stats.txt"
        """
}

// The experiment-level second-pass FDR, protein parsimony and protein FDR over every file,
// and the library Skyline imports: `osprey.blib`, one entry per precursor that passed, with
// each run's peak boundaries, which Skyline uses. Reads each run's two files from
// OSPREY_RESCORE and two of the first-pass FDR's files, not the MS files.
//
// Resources: on the four Astral files 1.5 to 2.2 min, peak 8.4 GB, about 4 to 5 cores busy
// (2026-12-13). Its memory follows the library, as the first-pass step's does: the 24 GB library
// peaked at 20 GB, 100 runs with a small library at 2.1 GB (2026-12-17).
process OSPREY_SECOND_PASS_FDR {
    publishDir params.output_directories.osprey, failOnError: true, mode: 'copy'
    cpus   8
    memory { (Math.max(16.0, ((spectral_library.size() + get_total_file_sizes(reconciled_files)) / (1024 ** 3)) * 1.25) * task.attempt).GB }
    time   { 8.h * task.attempt }
    container params.images.osprey

    input:
        val ms_file_names
        path reconciled_files
        path first_pass_files
        path spectral_library, stageAs: 'library/*'
        val library_flags
        val search_flags

    output:
        path("osprey.blib"), emit: blib
        path("osprey-second-pass-fdr.stdout"), emit: stdout
        path("osprey-second-pass-fdr.stderr"), emit: stderr
        path("osprey_version.txt"), emit: version
        path("output_file_stats.txt"), emit: output_file_stats

    script:
        """
        export DOTNET_PROCESSOR_COUNT=${task.cpus}
        ${osprey_library_path_script(spectral_library.name)}
        ${osprey_run_list_script(ms_file_names)}
        ${osprey_run_files_check_script(['.scores-reconciled.parquet', '.reconciliation.json'])}

        osprey --task SecondPassFDR \
            --input-list runs.txt \
            -l "\$library_path" ${library_flags} \
            -o osprey.blib \
            --output-dir . \
            --cache-dir . \
            --threads ${task.cpus} \
            ${search_flags} \
            > >(tee osprey-second-pass-fdr.stdout) 2> >(tee osprey-second-pass-fdr.stderr >&2) \
            || ${osprey_failed_script("osprey-second-pass-fdr.stderr")}

        ${osprey_version_script()}
        ${osprey_output_file_stats_script()}
        """

    stub:
        """
        [[ -e "${spectral_library.name}" && "${spectral_library.name}" == library/* ]] || { echo "No library." >&2; exit 1; }
        ${osprey_run_list_script(ms_file_names)}
        ${osprey_run_files_check_script(['.scores-reconciled.parquet', '.reconciliation.json'])}
        echo "search_flags: ${search_flags} library_flags: ${library_flags}" > osprey-second-pass-fdr.stdout
        touch osprey.blib osprey-second-pass-fdr.stderr
        echo "osprey_version=stub" > osprey_version.txt
        echo "osprey_source_commit=stub" >> osprey_version.txt
        ${osprey_output_file_stats_script()}
        """
}

// file_checksums.tsv rows for the library this step wrote: name, md5, size.
def osprey_output_file_stats_script() {
    return """md5=\$(md5sum < osprey.blib | cut -d' ' -f1)
size=\$(stat -L --printf='%s' osprey.blib)
printf 'osprey.blib\\t%s\\t%s\\n' "\$md5" "\$size" > output_file_stats.txt"""
}
