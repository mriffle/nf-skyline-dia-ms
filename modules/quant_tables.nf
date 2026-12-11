/*
 * Quantity tables: one table of precursors and one of proteins, a column per replicate,
 * written for every run that makes a Skyline document.
 *
 * SKYLINE_EXPORT_QUANT_REPORT exports one report from each final document: a line per
 * precursor and replicate with Skyline's total fragment area. WRITE_QUANT_TABLES lays all
 * of them out as two tables. The values are the ones in the document: not normalized, not
 * imputed, not filtered. Neither step depends on the QC or batch report settings.
 *
 * The program is nf-skyline-dia-ms-quant-tables (its own repository and image). The
 * report definition is written by SKYLINE_EXPORT_QUANT_REPORT itself; its columns are the
 * ones the program reads, under Skyline's invariant names, so the two change together.
 *
 * The definition is in the step's script, and not a file of the workflow handed to the
 * task, on purpose. Nextflow stages a local file as a link to where the file is, and a file
 * of the workflow is in Nextflow's clone of it (~/.nextflow/assets by default): the task
 * would run only where that directory can be seen, which is not a thing a user would think
 * to check (audit item R78).
 */

include { get_total_file_sizes } from "./utils"

/**
 * The name of the view in the report definition, which is also the first part of the name
 * of the report file.
 */
def quant_report_name() {
    return 'quant_tables_precursors'
}

process SKYLINE_EXPORT_QUANT_REPORT {
    // The report is an intermediate file and is as large as the tables are when written
    // one line per value, so only the logs are published.
    publishDir params.output_directories.quant_tables_logs, pattern: '*.std{out,err}', failOnError: true, mode: 'copy'
    cpus   8
    memory { Math.max(8.0, (skyline_zipfile.size() / (1024 ** 3)) * 1.5).GB }
    time   { 4.h * task.attempt }
    label 'process_high'
    label 'error_retry'
    label 'proteowizard'
    container params.images.proteowizard

    input:
        tuple val(batch), path(skyline_zipfile)

    output:
        path("${batch == null ? '' : batch + '_'}${quant_report_name()}.report.tsv"), emit: report
        path("*.stdout"), emit: stdout
        path("*.stderr"), emit: stderr

    script:
    def prefix = batch == null ? '' : batch + '_'
    """
    unzip ${skyline_zipfile}

    # The report definition: a line per precursor and replicate
    {
        echo '<?xml version="1.0"?>'
        echo '<views>'
        echo '  <view name="${quant_report_name()}" rowsource="pwiz.Skyline.Model.Databinding.Entities.Precursor" sublist="Results!*" uimode="proteomic">'
        echo '    <column name="Peptide.Protein.Name" />'
        echo '    <column name="Peptide.Protein.Accession" />'
        echo '    <column name="Peptide.Protein.Gene" />'
        echo '    <column name="ModifiedSequence" />'
        echo '    <column name="Charge" />'
        echo '    <column name="Results!*.Value.PeptideResult.ResultFile.Replicate.Name" />'
        echo '    <column name="Results!*.Value.TotalAreaFragment" />'
        echo '  </view>'
        echo '</views>'
    } > quant_tables.skyr

    # Skyline batch file: add the report to the document and export it
    echo '--in="${skyline_zipfile.baseName}"' > export_quant_report.bat
    echo '--report-add="quant_tables.skyr" --report-conflict-resolution=overwrite' >> export_quant_report.bat
    echo '--report-name="${quant_report_name()}" --report-file="${prefix}${quant_report_name()}.report.tsv" --report-format=TSV --report-invariant' >> export_quant_report.bat

    wine SkylineCmd --batch-commands=export_quant_report.bat \
        > >(tee "${prefix}export_quant_report.stdout") 2> >(tee "${prefix}export_quant_report.stderr" >&2)

    # The unzipped document is not needed again. Left in place, the task directory would
    # keep a second copy of the document for as long as the work directory exists.
    unzip -Z1 ${skyline_zipfile} | while IFS= read -r unzipped ; do
        rm -f -- "\$unzipped" || true
    done
    """

    stub:
    def prefix = batch == null ? '' : batch + '_'
    """
    touch "${prefix}${quant_report_name()}.report.tsv"
    touch "${prefix}export_quant_report.stdout" "${prefix}export_quant_report.stderr"
    """
}

process WRITE_QUANT_TABLES {
    publishDir params.output_directories.quant_tables, pattern: '*.tsv', failOnError: true, mode: 'copy'
    publishDir params.output_directories.quant_tables_logs, pattern: '*.std{out,err}', failOnError: true, mode: 'copy'
    cpus   1
    // The program keeps 8 bytes per table cell, and a report has at least 50 bytes per
    // cell, so half the size of the reports is several times what it needs.
    memory { Math.max(2.0, (get_total_file_sizes(reports) / (1024 ** 3)) * 0.5).GB }
    time   { 2.h * task.attempt }
    container params.images.quant_tables

    input:
        // One report per Skyline document: one in all, or one per batch. They are staged
        // in a directory of their own so that the script can take whatever is there.
        path reports, stageAs: 'reports/*'

    output:
        path('skyline_precursors_unnormalized.tsv'), emit: precursors
        path('skyline_proteins_unnormalized.tsv'), emit: proteins
        path('write_quant_tables.stdout'), emit: stdout
        path('write_quant_tables.stderr'), emit: stderr

    script:
    """
    report_args=()
    for report in reports/*.report.tsv ; do
        report_args+=(--report "\$report")
    done

    quant-tables "\${report_args[@]}" --output-dir . \
        > >(tee "write_quant_tables.stdout") 2> >(tee "write_quant_tables.stderr" >&2)
    """

    // The stub writes the names of the reports it was given into its log, so that a stub
    // expectation can check that every document of the run reached the step.
    stub:
    """
    touch skyline_precursors_unnormalized.tsv skyline_proteins_unnormalized.tsv write_quant_tables.stderr
    for report in reports/*.report.tsv ; do
        echo "quant_report: \$(basename "\$report")"
    done > write_quant_tables.stdout
    """
}
