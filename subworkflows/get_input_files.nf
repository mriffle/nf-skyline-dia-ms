// modules
include { PANORAMA_GET_FILE as PANORAMA_GET_FASTA } from "../modules/panorama"
include { PANORAMA_GET_FILE as PANORAMA_GET_SKYLINE_FASTA } from "../modules/panorama"
include { PANORAMA_GET_FILE as PANORAMA_GET_SPECTRAL_LIBRARY } from "../modules/panorama"
include { PANORAMA_GET_FILE as PANORAMA_GET_SKYLINE_TEMPLATE } from "../modules/panorama"
include { PANORAMA_GET_SKYR_FILE } from "../modules/panorama"

include { param_to_list } from "../modules/utils.nf"
include { resolve_user_path } from "../modules/utils.nf"
include { run_is_aborted } from "../modules/utils.nf"
include { check_template_digestion } from "../modules/digestion.nf"

workflow get_input_files {

   take:
        aws_secret_id

    main:

        // get files from Panorama as necessary
        if(params.fasta) {
            if(panorama_auth_required_for_url(params.fasta)) {
                PANORAMA_GET_FASTA(params.fasta, aws_secret_id)
                fasta = PANORAMA_GET_FASTA.out.panorama_file
            } else {
                fasta = Channel.value(resolve_user_path(params.fasta, 'fasta'))
            }
        } else {
            fasta = Channel.empty()
        }

        // Decided by skyline.fasta itself, not by params.fasta, and downloaded under its own
        // process name: the two FASTAs can be on Panorama independently of each other, and
        // Nextflow refuses a second call of the same process name.
        if(params.skyline.fasta){
            if(panorama_auth_required_for_url(params.skyline.fasta)) {
                PANORAMA_GET_SKYLINE_FASTA(params.skyline.fasta, aws_secret_id)
                skyline_fasta = PANORAMA_GET_SKYLINE_FASTA.out.panorama_file
            } else {
                skyline_fasta = Channel.value(resolve_user_path(params.skyline.fasta, 'skyline.fasta'))
            }
        } else {
            skyline_fasta = fasta
        }

        if(params.spectral_library) {
            if(panorama_auth_required_for_url(params.spectral_library)) {
                PANORAMA_GET_SPECTRAL_LIBRARY(params.spectral_library, aws_secret_id)
                spectral_library = PANORAMA_GET_SPECTRAL_LIBRARY.out.panorama_file
            } else {
                spectral_library = Channel.value(resolve_user_path(params.spectral_library, 'spectral_library'))
            }
        } else {
            spectral_library = null
        }

        // Always emitted as a channel, never a bare path: the template is both a process
        // input and one of the files uploaded to Panorama, and only a channel can feed both.
        // A template of the user's must take the peptides and charges of digestion.* and
        // precursors.*, or the run stops: here, before any task starts, when the workflow can
        // read it now, and as soon as it is there when a task has to download it.
        if(params.skyline.template_file != null) {
            if(panorama_auth_required_for_url(params.skyline.template_file)) {
                PANORAMA_GET_SKYLINE_TEMPLATE(params.skyline.template_file, aws_secret_id)
                skyline_template_zipfile = PANORAMA_GET_SKYLINE_TEMPLATE.out.panorama_file.first()
                    .map { template -> run_is_aborted() ? template : check_template_digestion(template) }
            } else {
                skyline_template_zipfile = Channel.value(check_template_digestion(
                    resolve_user_path(params.skyline.template_file, 'skyline.template_file')))
            }
        } else {
            skyline_template_zipfile = Channel.value(file(params.default_skyline_template_file))
        }

        if(params.skyline.skyr_file != null) {

            // Split skyr files stored on Panorama and locally into separate channels.
            Channel.fromList(param_to_list(params.skyline.skyr_file)).branch{
                panorama_files: panorama_auth_required_for_url(it)
                local_files: true
                    return resolve_user_path(it, 'skyline.skyr_file')
                }.set{skyr_paths}

            skyr_files = skyr_paths.local_files
            PANORAMA_GET_SKYR_FILE(skyr_paths.panorama_files, aws_secret_id)
            //skyr_paths.panorama_files.map { file -> tuple(file, aws_secret_id) } | PANORAMA_GET_SKYR_FILE
            skyr_files = skyr_files.concat(PANORAMA_GET_SKYR_FILE.out.panorama_file)

        } else {
            skyr_files = Channel.empty()
        }

   emit:
       fasta
       skyline_fasta
       spectral_library
       skyline_template_zipfile
       skyr_files
}

// return true if the URL requires panorama authentication (panorama public does not)
def panorama_auth_required_for_url(url) {
    return url.startsWith(params.panorama.domain) && !url.contains("/_webdav/Panorama%20Public/")
}
