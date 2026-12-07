include { GET_STUDY_METADATA } from "../modules/pdc.nf"
include { METADATA_TO_SKY_ANNOTATIONS } from "../modules/pdc.nf"
include { GET_FILE } from "../modules/pdc.nf"
include { MSCONVERT_MULTI_BATCH as MSCONVERT } from "../modules/msconvert.nf"
include { param_to_list } from "../modules/utils.nf"
include { resolve_user_path } from "../modules/utils.nf"
include { parse_batch_file } from "../modules/utils.nf"
include { run_is_aborted } from "../modules/utils.nf"

workflow get_pdc_study_metadata {
    main:
        if(params.pdc.metadata_tsv == null) {
            GET_STUDY_METADATA(params.pdc.study_id)
            metadata = GET_STUDY_METADATA.out.metadata
            annotations_csv = GET_STUDY_METADATA.out.skyline_annotations
            study_name = GET_STUDY_METADATA.out.study_name
            pdc_client_version = GET_STUDY_METADATA.out.version
            pdc_files = metadata.concat(annotations_csv, pdc_client_version)
        } else {
            metadata_file = resolve_user_path(params.pdc.metadata_tsv, 'pdc.metadata_tsv')
            metadata = Channel.fromPath(metadata_file)
            METADATA_TO_SKY_ANNOTATIONS(metadata_file)
            annotations_csv = METADATA_TO_SKY_ANNOTATIONS.out.skyline_annotations
            study_name = params.pdc.study_name == null ? params.pdc.study_id : params.pdc.study_name
            // The metadata here is the user's own input file, not something this run produced,
            // so only the derived annotations belong in the pdc results directory.
            pdc_client_version = Channel.empty()
            pdc_files = annotations_csv
        }

    emit:
        study_name
        metadata
        annotations_csv
        pdc_client_version
        pdc_files           // everything published to <result_dir>/pdc
}

// Random sample helper. Defined at top-level (not inside workflow `main:`) so the strict
// Nextflow 24 parser does not reject `def x = list.findAll{}` patterns inside a workflow scope.
def sample_entries(list, n, long seed) {
    if (n == null || n >= list.size()) {
        return list
    }
    def random = new Random(seed)
    def shuffled = list.toList()
    Collections.shuffle(shuffled, random)
    return shuffled.take(n)
}

// Stem of a PDC file_name. Used to match a converted or extracted output (whose name has the
// .raw, .mzML, or .d.zip suffix stripped) back to its original PDC entry by role.
def pdc_file_stem(name) {
    if (name.endsWith('.d.zip')) return name[0..-7]
    if (name.endsWith('.mzML'))  return name[0..-6]
    if (name.endsWith('.raw'))   return name[0..-5]
    return name
}

// Validate the PDC metadata file list against the requested partitioning. Call it from a
// map on the channel that feeds the downloads, not from a subscribe block: when it was
// called from one, its errors reached the console only as
// "Unexpected error [InvocationTargetException]", with the message written here hidden in
// .nextflow.log (audit item R21).
def validate_pdc_partition(entries) {
    if (entries.size() == 0) {
        error "No files returned by PDC_client metadata for study '${params.pdc.study_id}'."
    }
    def total = entries.size()

    def n_quant = params.pdc.n_raw_files == null ? total : (params.pdc.n_raw_files as int)
    if (n_quant > total) {
        error "params.pdc.n_raw_files (${n_quant}) exceeds the total number of files in PDC study '${params.pdc.study_id}' (${total})."
    }

    if (params.carafe.pdc_files != null) {
        def requested = param_to_list(params.carafe.pdc_files) as Set
        def all_names = entries.collect { it[1] } as Set
        def missing = requested - all_names
        if (missing) {
            error "params.carafe.pdc_files entries not found in PDC study '${params.pdc.study_id}': ${missing.toList().sort().join(', ')}"
        }
    } else if (params.carafe.pdc_n_files != null) {
        def n_carafe = params.carafe.pdc_n_files as int
        if (n_carafe > total) {
            error "params.carafe.pdc_n_files (${n_carafe}) exceeds the total number of files in PDC study '${params.pdc.study_id}' (${total})."
        }
        // n_carafe <= n_quant is enforced upstream in main.nf carafe_enabled().
    }
}

// Partition the full PDC study file list into a quant set (size = pdc.n_raw_files, or all
// files when null) and an optional Carafe set (named via carafe.pdc_files, or randomly
// sampled via carafe.pdc_n_files). Returns a list of [role, url, file_name, md5, file_size]
// tuples to download. role ∈ {'quant', 'carafe', 'both'}. Validation lives in
// validate_pdc_partition; this function assumes inputs are valid.
def partition_pdc_entries(entries) {
    def total = entries.size()
    def n_quant = params.pdc.n_raw_files == null ? total : (params.pdc.n_raw_files as int)
    def quant_entries = entries.take(n_quant)
    def quant_names = quant_entries.collect { it[1] } as Set

    def carafe_names = [] as Set
    if (params.carafe.pdc_files != null) {
        carafe_names = param_to_list(params.carafe.pdc_files) as Set
    } else if (params.carafe.pdc_n_files != null) {
        def sampled = sample_entries(quant_entries, params.carafe.pdc_n_files as int, params.random_file_seed as long)
        carafe_names = sampled.collect { it[1] } as Set
    }

    def needed_names = (quant_names + carafe_names) as Set
    def to_download = entries.findAll { it[1] in needed_names }

    return to_download.collect { entry ->
        def in_q = entry[1] in quant_names
        def in_c = entry[1] in carafe_names
        def role = (in_q && in_c) ? 'both' : (in_q ? 'quant' : 'carafe')
        [role, entry[0], entry[1], entry[2], entry[3]]
    }
}

workflow get_pdc_files {
    main:
        get_pdc_study_metadata()
        def metadata_ch = get_pdc_study_metadata.out.metadata

        // Handle both tsv and json metadata files
        def meta_split = metadata_ch.branch {
            tsv:   it.name.toLowerCase().endsWith('.tsv')
            json:  it.name.toLowerCase().endsWith('.json')
            other: true
                error "Unsupported metadata file type: ${it.name} (must be .tsv or .json)"
        }
        tsv_entries = meta_split.tsv
            .splitCsv(header:true, sep:'\t')
            .map { row ->
                tuple(row.url, row.file_name, row.md5sum, row.file_size)
            }
        json_entries = meta_split.json
            .splitJson()
            .map { row ->
               tuple(row['url'], row['file_name'], row['md5sum'], row['file_size'])
            }

        // Full PDC study file list -> role-tagged download set. The list is checked in a map
        // on the way to partition_pdc_entries, which assumes valid input: nothing is
        // downloaded from a study the request does not fit, and the error is printed as
        // written (see validate_pdc_partition).
        all_entries_ch = tsv_entries.mix(json_entries).toList()
            .map { entries ->
                // Not when the run is already being aborted: the list is then cut short, and
                // empty if the error was raised while the workflow was being built (see
                // run_is_aborted()).
                if (!run_is_aborted()) {
                    validate_pdc_partition(entries)
                }
                entries
            }
        tagged_entries = all_entries_ch.flatMap { entries -> partition_pdc_entries(entries) }

        // Per-file (file_name, role) and (stem, role) lookups, used to re-tag downloaded
        // files and to split the post-conversion channel into quant and Carafe subsets.
        name_role_ch = tagged_entries.map { role, url, name, md5, size -> tuple(name, role) }
        stem_role_ch = tagged_entries.map { role, url, name, md5, size -> tuple(pdc_file_stem(name), role) }

        // Strip role for the GET_FILE input. GET_FILE's per-file PDC_client invocation is
        // unchanged; we just hand it the partitioned union of quant + Carafe-only files.
        //
        // GET_FILE emits (PDC file name, path). The two names differ for a Bruker archive:
        // the task extracts `x.d.zip` and emits the directory `x.d`, and the archive is not
        // kept. Roles, batches and the checks below are keyed on the PDC's name.
        GET_FILE(tagged_entries.map { role, url, name, md5, size -> tuple(url, name, md5, size) })
        downloaded_ch = GET_FILE.out.downloaded_file

        // Parse batch file if provided
        def batch_map = params.pdc.batch_file != null ? parse_batch_file(params.pdc.batch_file) : null

        // Tag downloaded files with role. Apply batch_map only to files that participate
        // in the main quant set; Carafe-only files (role 'carafe') don't require a batch
        // entry in the user's batch file.
        labeled_files_ch = downloaded_ch
            .join(name_role_ch)
            .map { name, file, role ->
                def batch_name = null
                if (batch_map != null && (role == 'quant' || role == 'both')) {
                    batch_name = batch_map[name]
                    if (batch_name == null) {
                        error "PDC file '${name}' is not present in batch file '${params.pdc.batch_file}'."
                    }
                }
                [batch_name, file]
            }

        // `d_dir` is a Bruker `.d` directory, already extracted by GET_FILE.
        labeled_files_ch
            .branch{
                raw:   it[1].name.endsWith('.raw')
                d_dir: it[1].name.endsWith('.d')
                other: true
                    error "Unknown file type: " + it[1].name
            }
            .set{ ms_file_ch }

        // Validate that all files in the batch file are present in the downloaded files.
        // batch_map only describes the main quant set; the union download set is a superset,
        // so this check still holds.
        if (batch_map != null) {
            downloaded_ch.map { name, file -> name }.collect().subscribe{ nameList ->
                def downloaded_names = nameList as Set
                def batch_file_names = batch_map.keySet()
                def missing_from_downloads = batch_file_names - downloaded_names
                if (missing_from_downloads) {
                    error "The following files are in the batch file but were not downloaded from PDC: " +
                          missing_from_downloads.join(", ")
                }
            }
        }

        downloaded_ch.map { name, file -> name }.collect().subscribe{ nameList ->
            // Check that we have exactly 1 MS file extension
            def extensions = nameList.collect { it.substring(it.lastIndexOf('.') + 1) }.unique()
            if (extensions.size() == 0) {
                error "No MS files found in study:\n" + params.pdc.study_id
            }
            if (extensions.size() > 1) {
                error "Matched more than 1 MS file type for study:\n" + params.pdc.study_id +
                      "\nFound extensions: [" + extensions.join(", ") + "]"
            }
        }

        // Convert the union; we'll split into quant and Carafe channels post-conversion.
        // The `.d` directories need nothing more.
        def msconvert_out_ch = Channel.empty()
        if (params.use_vendor_raw) {
            full_converted_ch = ms_file_ch.raw.concat(ms_file_ch.d_dir)
        } else {
            MSCONVERT(ms_file_ch.raw)
            msconvert_out_ch = MSCONVERT.out
            full_converted_ch = MSCONVERT.out.concat(ms_file_ch.d_dir)
        }

        // Split converted files into the main quant channel (kept as (batch, file) tuples
        // for downstream Skyline import) and a flat Carafe channel (consumed directly by
        // the Carafe workflow's branch operator).
        tagged_converted_ch = full_converted_ch
            .map { batch, file -> tuple(file.baseName, batch, file) }
            .join(stem_role_ch)

        wide_ms_file_ch = tagged_converted_ch
            .filter { stem, batch, file, role -> role == 'quant' || role == 'both' }
            .map { stem, batch, file, role -> tuple(batch, file) }

        carafe_pdc_ms_file_ch = tagged_converted_ch
            .filter { stem, batch, file, role -> role == 'carafe' || role == 'both' }
            .map { stem, batch, file, role -> file }

        // converted_mzml_ch feeds the main run-details / Panorama upload paths. Restrict
        // to the quant subset so Carafe-only PDC files don't appear in the main analysis
        // manifest. Stays empty when use_vendor_raw is true (no msconvert ran).
        converted_mzml_ch = msconvert_out_ch
            .map { batch, file -> tuple(file.baseName, batch, file) }
            .join(stem_role_ch)
            .filter { stem, batch, file, role -> role == 'quant' || role == 'both' }
            .map { stem, batch, file, role -> tuple(batch, file) }

    emit:
        study_name = get_pdc_study_metadata.out.study_name
        metadata = metadata_ch
        annotations_csv = get_pdc_study_metadata.out.annotations_csv
        pdc_client_version = get_pdc_study_metadata.out.pdc_client_version
        pdc_files = get_pdc_study_metadata.out.pdc_files
        wide_ms_file_ch
        converted_mzml_ch
        carafe_pdc_ms_file_ch
}
