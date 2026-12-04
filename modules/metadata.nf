/*
 * Replicate metadata: the check and clean-up made at the start of a run.
 *
 * The program is nf-skyline-dia-ms-metadata-validate (its own repository and image). It
 * compares the metadata file with the MS files of the run, repairs what is safe to repair
 * (a byte-order mark, blank rows, empty unnamed columns, spaces around names), and stops
 * the run for what is not. What it writes, the cleaned file, is what every later step
 * reads: the annotation steps, the QC report and the Panorama upload.
 */

/**
 * Options for the metadata validator from a workflow parameter that names metadata
 * columns or values.
 *
 * @param value  The parameter: null, one value, or a List of values.
 * @param option The validator's option for it, e.g. '--batch1'.
 * @return '' for null; otherwise the option once per value, each value single-quoted for
 *         the shell.
 */
def metadata_validate_options(value, String option) {
    if (value == null) {
        return ''
    }
    def values = (value instanceof List) ? value : [value]
    return values.collect { v -> "${option} '${v.toString().replace("'", "'\\''")}'" }.join(' ')
}

/**
 * The validator's options for every workflow parameter that names a metadata column or
 * value: the QC report's color variables and the batch report's batch, covariate and
 * control settings. The validator stops the run if one of them is not in the metadata.
 *
 * @return The options as shell text; '' when none of the parameters is set.
 */
def metadata_validate_report_options() {
    return [
        metadata_validate_options(params.batch_report.batch1, '--batch1'),
        metadata_validate_options(params.batch_report.batch2, '--batch2'),
        metadata_validate_options(params.qc_report.color_vars, '--color-var'),
        metadata_validate_options(params.batch_report.covariate_vars, '--covariate-var'),
        metadata_validate_options(params.batch_report.control_key, '--control-key'),
        metadata_validate_options(params.batch_report.control_values, '--control-value'),
    ].findAll { it != '' }.join(' ')
}

process VALIDATE_REPLICATE_METADATA {
    // The cleaned file and the report are written to a directory of their own, because the
    // cleaned file carries the name of the input. They are published without it.
    publishDir params.output_directories.replicate_metadata, failOnError: true, mode: 'copy', saveAs: { name -> file(name).name }
    label 'process_low'
    container params.images.metadata_validate

    input:
        val quant_files
        val chrom_lib_files
        path replicate_metadata

    output:
        path("validated/${replicate_metadata.name}"), emit: replicate_metadata
        path("validated/${replicate_metadata.baseName}.validation_report.txt"), emit: report
        path("validate_metadata.stdout"), emit: stdout
        path("validate_metadata.stderr"), emit: stderr

    script:
        """
        echo '${quant_files}' > quant_files.json
        echo '${chrom_lib_files}' > chrom_lib_files.json

        metadata-validate \
            --metadata ${replicate_metadata} \
            --quant-spectra-json quant_files.json \
            --chrom-lib-spectra-json chrom_lib_files.json \
            ${metadata_validate_report_options()} \
            --output-dir validated \
            > >(tee "validate_metadata.stdout") 2> >(tee "validate_metadata.stderr" >&2)
        """

    // The stub copies the file as the program does when nothing needs repair, so that a
    // stub run still tests that the name reaches the steps that follow. It writes the
    // options it was given into its log, as the DIA-NN stubs do, so that a stub
    // expectation can check what reaches the command line.
    stub:
        """
        mkdir validated
        cp ${replicate_metadata} "validated/${replicate_metadata.name}"
        touch "validated/${replicate_metadata.baseName}.validation_report.txt"
        echo "metadata_validate_options: ${metadata_validate_report_options()}" > validate_metadata.stdout
        touch validate_metadata.stderr
        """
}
