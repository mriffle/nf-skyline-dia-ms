include { VALIDATE_REPLICATE_METADATA } from "../modules/metadata"
include { PANORAMA_GET_FILE as PANORAMA_GET_REPLICATE_METADATA } from "../modules/panorama"
include { PANORAMA_PUBLIC_GET_FILE as PANORAMA_PUBLIC_GET_REPLICATE_METADATA } from "../modules/panorama"
include { MAKE_EMPTY_FILE as METADATA_PLACEHOLDER } from "../modules/qc_report"

include { panorama_auth_required_for_url } from "./get_input_files"
include { resolve_user_path } from "../modules/utils.nf"

/*
 * The replicate metadata of a run that is not a PDC study: fetched if it is on Panorama,
 * then checked against the MS files and cleaned (VALIDATE_REPLICATE_METADATA). What is
 * emitted is the cleaned file, which every later step reads in place of the user's.
 */
workflow get_replicate_metadata {
    take:
        quant_spectra_file_json
        chrom_lib_file_json
        aws_secret_id

    main:
        // The validator's report of what it repaired. Empty when there is no metadata.
        validation_report = Channel.empty()

        if(params.replicate_metadata != null) {
            def metadata_location = params.replicate_metadata.trim()
            if(panorama_auth_required_for_url(metadata_location)) {
                PANORAMA_GET_REPLICATE_METADATA(metadata_location, aws_secret_id)
                metadata_file = PANORAMA_GET_REPLICATE_METADATA.out.panorama_file
            } else if (metadata_location.startsWith(params.panorama.domain)) {
                PANORAMA_PUBLIC_GET_REPLICATE_METADATA(metadata_location)
                metadata_file = PANORAMA_PUBLIC_GET_REPLICATE_METADATA.out.panorama_file
            } else {
                metadata_file = Channel.value(
                    resolve_user_path(params.replicate_metadata, 'replicate_metadata'))
            }

            VALIDATE_REPLICATE_METADATA(
                quant_spectra_file_json, chrom_lib_file_json, metadata_file
            )
            validated_metadata = VALIDATE_REPLICATE_METADATA.out.replicate_metadata
            validation_report = VALIDATE_REPLICATE_METADATA.out.report
        } else if(params.pdc.study_id != null) {
            validated_metadata = null
        } else {
            METADATA_PLACEHOLDER('EMPTY')
            validated_metadata = METADATA_PLACEHOLDER.out
        }

    emit:
        validated_metadata
        validation_report
}
