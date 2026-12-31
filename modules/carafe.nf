include { gpu_container_options } from "./utils.nf"

// Carafe is published as two images that differ only in their PyTorch build: the GPU image
// holds the CUDA libraries, which make it more than 4 GB larger, so it is used only when
// carafe.use_gpu is set. See https://github.com/mriffle/carafe-docker
def carafe_image() {
    return params.carafe.use_gpu ? params.images.carafe_gpu : params.images.carafe
}

// What Carafe is given as -device. With "gpu" Carafe uses a GPU if PyTorch finds one it can
// use and otherwise runs on the CPU; it does not fail.
def carafe_device() {
    return params.carafe.use_gpu ? 'gpu' : 'cpu'
}

// The images set CARAFE_VERSION, so the path of the JAR follows the image in use.
def exec_java_command(mem) {
    def xmx = "-Xmx${mem.toGiga()-1}G"
    return "java -Djava.awt.headless=true ${xmx} -jar /opt/carafe/carafe-\${CARAFE_VERSION}/carafe-\${CARAFE_VERSION}.jar"
}

process CARAFE {
    publishDir "${params.result_dir}/carafe", failOnError: true, mode: 'copy'
    label 'process_high_constant'
    container { carafe_image() }

    // A containerOptions directive in a process replaces the one conf/base.config sets for
    // every process, so the option given there (run as the invoking user, under Docker on
    // the standard profile) is repeated here. With carafe.use_gpu the options that give the
    // container the host's GPU are added; without them the GPU image runs on the CPU.
    containerOptions {
        def options = []
        if (workflow.profile == 'standard' && workflow.containerEngine == 'docker') {
            options << '--user $(id -u):$(id -g)'
        }
        if (params.carafe.use_gpu) {
            options << gpu_container_options(workflow.containerEngine)
        }
        return options.join(' ')
    }

    input:
        path mzml_files
        path fasta_file
        path peptide_results_file
        // -fixMod, -varMod, -maxVar and -mode, written by the workflow from the modification
        // parameters (carafe_modification_options() in modules/modifications.nf). "No variable
        // modification" is written out as -varMod 0: left unsaid, Carafe's own default applies,
        // which is oxidized methionine (audit item R82).
        val modification_options
        // The digestion options written from digestion.* and precursors.*, then carafe.cli_options
        // (carafe_library_options() in modules/digestion.nf).
        val carafe_params
        val output_format

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("carafe_spectral_library.tsv"), emit: speclib_tsv
        path("carafe_version.txt"), emit: version
        path("parameter.txt"), emit: carafe_parameter_file
        env('CARAFE_DEVICE'), emit: device

    script:

        lf_type_param = output_format == 'diann' ? 'diann' : 'encyclopedia'

        """
        export HOME=\$PWD
        export HF_HOME=\$PWD/.hf_cache

        # On a GPU the NVIDIA runtime makes a cache directory, .nv, in HOME, which is this
        # task directory. Under Docker it belongs to root and nobody else can read it, and
        # Nextflow then fails when it looks through the directory for the outputs.
        export CUDA_CACHE_DISABLE=1

        ${exec_java_command(task.memory)} \\
            -ms "." \\
            -db ${fasta_file} \\
            -i ${peptide_results_file} \\
            -se "DIA-NN" \\
            -lf_type ${lf_type_param} \\
            -device ${carafe_device()} \\
            ${modification_options} \\
            ${carafe_params} \\
        > >(tee "carafe.stdout") 2> >(tee "carafe.stderr" >&2)

        # move SkylineAI_spectral_library.tsv if it exists (legacy compatibility)
        [ -e SkylineAI_spectral_library.tsv ] && mv -v SkylineAI_spectral_library.tsv carafe_spectral_library.tsv

        echo "carafe_version=\$CARAFE_VERSION" > carafe_version.txt

        # Carafe does not fail when it cannot use a GPU: it runs on the CPU and says so in
        # its log. Record which one it used, so that the workflow can warn about it.
        CARAFE_DEVICE=cpu
        if grep -q 'GPU is enabled' carafe.stdout carafe.stderr; then CARAFE_DEVICE=gpu; fi
        """

    stub:
        """
        echo "carafe_version=stub" > carafe_version.txt
        touch carafe_spectral_library.tsv
        touch stub.stderr
        touch parameter.txt

        # What a stub run can show of the device choice: the image and the -device value.
        echo "carafe_image: ${carafe_image()}" > stub.stdout
        echo "carafe_options: -device ${carafe_device()}" >> stub.stdout
        echo "carafe_modification_options: ${modification_options}" >> stub.stdout
        echo "carafe_params: ${carafe_params}" >> stub.stdout
        CARAFE_DEVICE=${carafe_device()}
        """
}
