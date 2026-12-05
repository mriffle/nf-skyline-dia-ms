// modules
include { CARAFE } from "../modules/carafe"

workflow run_carafe {

    take:
        mzml_file_ch
        fasta_file
        peptide_results_file
        carafe_params
        include_phosphorylation
        include_oxidized_methionine
        max_mod_option
        output_format

    main:
        carafe_results = CARAFE(
            mzml_file_ch,
            fasta_file,
            peptide_results_file,
            carafe_params,
            include_phosphorylation,
            include_oxidized_methionine,
            max_mod_option,
            output_format
        )

        // Carafe does not fail when it is asked to use a GPU and cannot: it runs on the CPU,
        // several times slower, and only its log says so. Say it where it will be seen.
        if (params.carafe.use_gpu) {
            carafe_results.device.subscribe { device ->
                if (device != 'gpu') {
                    log.warn "carafe.use_gpu is true, but Carafe found no GPU it could use and ran on the CPU. " +
                             "See carafe.stdout in the Carafe results, and the description of carafe.use_gpu " +
                             "in the workflow documentation for what the host must provide."
                }
            }
        }

    emit:
        carafe_version    = carafe_results.version
        speclib_tsv       = carafe_results.speclib_tsv
        stdout            = carafe_results.stdout
        stderr            = carafe_results.stderr
}