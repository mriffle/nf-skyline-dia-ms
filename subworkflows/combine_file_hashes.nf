
include { CALCULATE_MD5 } from "../modules/file_stats"
include { WRITE_FILE_STATS } from "../modules/file_stats"
include { join_or_fail } from "../modules/utils.nf"

def get_search_file_dir() {
    def search_engine = params.search_engine.toLowerCase().trim()
    if(search_engine == 'encyclopedia') {
        return params.output_directories.encyclopedia.search_file
    }
    if(search_engine == 'diann') {
        return params.output_directories.diann
    }
    if(search_engine == 'cascadia') {
        return params.output_directories.cascadia
    }
    if(search_engine == 'osprey') {
        return params.output_directories.osprey
    }
    return 'UNKNOWN_SEARCH_ENGINE'
}

// Parse one line of md5sum output into [file name, hash].
def parse_md5sum_line(line) {
    def m = (line =~ /^([a-f0-9]{32}) [ *](.*?)\r?\n?$/)
    if (!m.matches()) {
        error "Could not parse md5sum output: '${line}'"
    }
    return tuple(m.group(2), m.group(1))
}

workflow combine_file_hashes {
    take:
        fasta_files
        spectral_library

        search_file_stats

        final_skyline_file
        final_skyline_hash
        skyline_reports

        qc_report_files
        gene_reports
        quant_tables
        pdc_files

        workflow_versions

    main:

        // process hash text files produced by search
        search_file_data = search_file_stats
            .splitText()
            .map{ it -> tuple(it.split('\\t')) }
            .branch{
                mzml_files: it[0].endsWith("mzML")
                    tuple(it[0], "${params.mzml_cache_directory}", it[1], it[2])
                raw_files: it[0].endsWith("raw")
                    tuple(it[0], "${params.panorama_cache_directory}", it[1], it[2])
                search_files: true
                    tuple(it[0], get_search_file_dir(), it[1], it[2])
            }

        // process skyline hash text files
        skyline_doc_data = join_or_fail(
                final_skyline_file
                    .map{ it -> tuple(it.name, params.output_directories.skyline.final_documents, it.size()) },
                final_skyline_hash.splitText().map{ it ->
                    def elems = it.trim().split('\t')
                    tuple(elems[1], elems[0])
                },
                'final Skyline documents', 'hashes of final Skyline documents')
            .map{ it -> tuple(it[0], it[1], it[3], it[2]) }

        // Combine files we need to calculate the hash of into a single channel
        file_stat_files = fasta_files
            .concat(spectral_library)
            .map{ it -> tuple(it.name, it, params.result_dir, it.size()) }
            .concat(
                skyline_reports.map{ tuple(it.name, it, params.output_directories.skyline.reports, it.size()) },
                qc_report_files.map{ tuple(it.name, it, params.output_directories.qc_report, it.size()) },
                gene_reports.map{ tuple(it.name, it, params.output_directories.gene_reports, it.size()) },
                quant_tables.map{ tuple(it.name, it, params.output_directories.quant_tables, it.size()) },
                pdc_files.map{ tuple(it.name, it, "${params.result_dir}/pdc", it.size()) },
                workflow_versions.map{ tuple(it.name, it, params.result_dir, it.size()) }
            )

        md5_input = file_stat_files.map{ it -> it[1] }
        CALCULATE_MD5(md5_input)

        // md5sum prints "<hash>  <file name>". Only that first separator is split on: the
        // file name can contain spaces (a document or batch name with a space ends up in
        // the names of the QC and Skyline reports).
        calc_md5_hashes = CALCULATE_MD5.out
            .splitText()
            .map{ it -> parse_md5sum_line(it) }

        // Combine all file hashes into a single channel
        output_file_hash_ch = search_file_data.mzml_files
            .concat(search_file_data.raw_files)
            .concat(
                join_or_fail(file_stat_files, calc_md5_hashes, 'result files', 'MD5 hashes of result files')
                    .map{ it -> tuple(it[0], it[2], it[4], it[3]) }
            )
            .concat(search_file_data.search_files, skyline_doc_data)
            .map{ it -> it.join('\\t') }

        WRITE_FILE_STATS(output_file_hash_ch.collect())

    emit:
        output_file_hashes = WRITE_FILE_STATS.out
}

