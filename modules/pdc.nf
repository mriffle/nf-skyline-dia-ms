
include { format_flag } from "./utils.nf"
include { bruker_d_name } from "./utils.nf"
include { extract_bruker_d_script } from "./utils.nf"

process GET_STUDY_METADATA {
    publishDir "${params.result_dir}/pdc", failOnError: true, mode: 'copy'
    errorStrategy { sleep(Math.pow(2, task.attempt) * 15 as long); return 'retry' }
    maxRetries 5
    label 'process_low_constant'
    container params.images.pdc_client

    input:
        val pdc_study_id

    output:
        path('*_flat.json'), emit: metadata
        path('*_skyline_annotations.csv'), emit: skyline_annotations
        env('study_id'), emit: study_id
        env('study_name'), emit: study_name
        path('pdc_client_version.txt'), emit: version

    script:
        pdc_client_args = params.pdc.client_args == null ? "" : params.pdc.client_args

        """
        export study_id=\$(PDC_client studyID ${pdc_client_args} ${pdc_study_id} | tee study_id.txt)
        if [ -z "\$study_id" ]; then
            echo "Failed to retrieve study_id"
            exit 1
        fi

        export study_name=\$(PDC_client studyName --normalize ${pdc_client_args} \$study_id | tee study_name.txt)
        if [ -z "\$study_name" ]; then
            echo "Failed to retrieve study_name"
            exit 1
        fi

        PDC_client metadata ${pdc_client_args} \
            --flatten -f json --skylineAnnotations \$study_id \
            ${params.pdc.s3_download ? "--s3Path" : ""}

        echo "pdc_client_git_repo='\$GIT_REPO - \$GIT_BRANCH [\$GIT_SHORT_HASH]'" > pdc_client_version.txt
        """

    stub:
        """
        export study_id="${pdc_study_id}"
        export study_name="stub_study"
        printf '%s\\n' \
            '[' \
            '{"url":"https://example.com/stub1.raw","file_name":"stub_pdc_file1.raw","md5sum":"d41d8cd98f00b204e9800998ecf8427e","file_size":1000},' \
            '{"url":"https://example.com/stub2.raw","file_name":"stub_pdc_file2.raw","md5sum":"d41d8cd98f00b204e9800998ecf8427e","file_size":1000}' \
            ']' \
            > "\${study_id}_flat.json"
        touch "\${study_id}_skyline_annotations.csv"
        echo "pdc_client_git_repo=stub" > pdc_client_version.txt
        """
}

process METADATA_TO_SKY_ANNOTATIONS {
    // Published to the same directory as GET_STUDY_METADATA's annotations so that the two
    // metadata branches leave the same footprint in the results.
    publishDir "${params.result_dir}/pdc", failOnError: true, mode: 'copy'
    label 'process_low_constant'
    container params.images.pdc_client

    input:
        path pdc_study_metadata

    output:
        path('skyline_annotations.csv'), emit: skyline_annotations

    script:
        """
        PDC_client metadataToSky ${pdc_study_metadata}
        """

    stub:
        """
        touch skyline_annotations.csv
        """
}

/*
 * Download one MS file of a PDC study into the download cache.
 *
 * A Thermo `.raw` file is stored as it is. A Bruker `.d.zip` is extracted here, in the task
 * that downloaded it, and only the `.d` directory is declared as an output, so only the
 * directory reaches the cache. Nothing reads the archive after it has been extracted, and
 * kept beside the directory it doubled what a Bruker study takes in the cache (until
 * 2026-12 this step stored the archive and UNZIP_DIRECTORY stored the directory).
 *
 * The storeDir makes Nextflow skip the task when the output is already in the cache: the
 * `.raw` file, or for an archive the `.d` directory. An archive left in the cache by an
 * earlier version is not looked at and can be deleted.
 *
 * The PDC's name of the file is emitted beside the path, because the two differ for an
 * archive and the roles and batches of get_pdc_files are keyed on the PDC's name.
 */
process GET_FILE {
    storeDir "${params.panorama_cache_directory}"
    cpus 1
    memory 8.GB
    time 2.h
    maxForks 10
    errorStrategy { sleep(Math.pow(2, task.attempt) * 200 as long); return 'retry' }
    maxRetries 3
    container params.images.pdc_client

    input:
        tuple val(url), val(file_name), val(md5), val(file_size)

    output:
        tuple val(file_name), path("${bruker_d_name(file_name)}"), emit: downloaded_file

    script:
        is_bruker_archive = file_name.endsWith('.d.zip')
        """
        PDC_client file -o '${file_name}' \
            --size '${file_size}' --md5sum '${md5}' --url '${url}' \
            ${ params.pdc.s3_download ? format_flag(params.aws.batch.cliPath, '--aws-cli') : '' }

        ${ is_bruker_archive ? extract_bruker_d_script(file_name) : '' }
        ${ is_bruker_archive ? "rm -f -- '${file_name}'" : '' }
        """

    stub:
        """
        ${ file_name.endsWith('.d.zip') ? "mkdir '${bruker_d_name(file_name)}'" : "touch '${file_name}'" }
        """
}
