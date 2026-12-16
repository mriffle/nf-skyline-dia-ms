// modules
include { PANORAMA_GET_MS_FILE } from "../modules/panorama"
include { PANORAMA_GET_MS_FILE_LIST } from "../modules/panorama"
include { PANORAMA_PUBLIC_GET_MS_FILE } from "../modules/panorama"
include { PANORAMA_PUBLIC_GET_MS_FILE_LIST } from "../modules/panorama"
include { MSCONVERT_MULTI_BATCH as MSCONVERT } from "../modules/msconvert"
include { UNZIP_DIRECTORY as UNZIP_BRUKER_D } from "../modules/msconvert"

// useful functions and variables
include { param_to_list } from "../modules/utils.nf"
include { list_user_dir } from "../modules/utils.nf"
include { run_is_aborted } from "../modules/utils.nf"

/**
 * Randomly sample a list and return a list with n elements.
 */
def sample_list(list, n, long seed) {
    if (n == null || n >= list.size()) {
        return list
    }
    def random = new Random(seed)
    def shuffled = list.toList()
    Collections.shuffle(shuffled, random)
    return shuffled.take(n)
}

workflow get_ms_files {
    take:
        spectra_dir
        spectra_regex
        n_files
        aws_secret_id
        allowed_extensions
        param_label
        convert_raw     // whether to convert .raw files to mzML; false hands them on as they are

    main:
        validate_allowed_extensions(allowed_extensions)

        def spectra_dirs
        def multi_batch
        if (spectra_dir instanceof Map) {
            spectra_dirs = spectra_dir.collect{ k, v -> tuple(k, param_to_list(v))}
            multi_batch = true
        } else {
            spectra_dirs = [tuple(null, param_to_list(spectra_dir))]
            multi_batch = false
        }

        spectra_dir_groups = split_spectra_dirs(spectra_dirs)
        local_matches = find_local_matches(spectra_dir_groups.local_dirs, spectra_regex, param_label)
        local_file_type = infer_local_ms_file_type(local_matches)
        expected_ms_file_type = local_file_type ?: infer_ms_file_type_from_regex(spectra_regex)

        // Synchronous early-fail when locally-resolved files are a type the caller doesn't allow
        // (e.g., Bruker .d.zip with EncyclopeDIA/Cascadia). The channel-based validation barrier
        // below catches the same case for Panorama-only inputs once listings complete.
        check_local_file_type_allowed(local_file_type, allowed_extensions, spectra_dirs, local_matches, spectra_regex)

        // Pre-extracted Bruker .d directories are only supported from local filesystems.
        // Panorama / Panorama Public resolve to single-file downloads and cannot deliver a
        // directory, so reject them up front with a clear message instead of failing during
        // an opaque single-file download attempt.
        check_d_dir_is_local_only(local_file_type, spectra_regex, spectra_dir_groups)

        // Fail fast for batches whose only configured spectra sources are local directories
        // that matched zero files. This is the most common misconfiguration (e.g., glob set
        // to `*.raw` against a directory of mzMLs) and we catch it before any process runs.
        check_local_only_batches_have_matches(spectra_dirs, spectra_dir_groups, local_matches, spectra_regex, allowed_extensions)

        // Find files in local directories matching spectra_regex
        if (local_matches) {
            sampled_local_files = local_matches
                .groupBy { it[0] }
                .collectMany { batch, entries ->
                    sample_list(entries.collectMany { it[1] }, n_files, params.random_file_seed)
                        .collect { matched_file -> [batch, matched_file] }
                }
            // Synchronous early-fail on duplicate file names, before msconvert is submitted.
            // Checked on the SAMPLED files, not every match: files_per_* may drop the duplicates,
            // and this must agree with the channel-based barrier below, which sees the sampled
            // set. That barrier repeats the check once Panorama listings complete, which is the
            // only way to catch Panorama-only inputs.
            check_unique_sampled_file_names(sampled_local_files, param_label)
            local_file_ch = sampled_local_files ? Channel.fromList(sampled_local_files) : Channel.empty()
        } else {
            local_file_ch = Channel.empty()
        }

        // List files matching spectra_regex in panorama directories
        if (spectra_dir_groups.panorama_dirs) {
            PANORAMA_GET_MS_FILE_LIST(Channel.fromList(spectra_dir_groups.panorama_dirs), spectra_regex, aws_secret_id)
            PANORAMA_GET_MS_FILE_LIST.out.ms_files
                .map{batch, file_list -> [batch, file_list.readLines().collect{ line -> line.strip() }]}
                .transpose()
                .groupTuple()
                .map{ batch, file_list ->
                    [batch, sample_list(file_list, n_files, params.random_file_seed)]
                }
                .transpose()
                .set{panorama_url_ch}
        } else {
            panorama_url_ch = Channel.empty()
        }

        // List files matching spectra_regex in panorama public directories
        if (spectra_dir_groups.panorama_public_dirs) {
            PANORAMA_PUBLIC_GET_MS_FILE_LIST(Channel.fromList(spectra_dir_groups.panorama_public_dirs), spectra_regex)
            PANORAMA_PUBLIC_GET_MS_FILE_LIST.out.ms_files
                .map{batch, file_list -> [batch, file_list.readLines().collect{ line -> line.strip() }]}
                .transpose()
                .groupTuple()
                .map{ batch, file_list ->
                    [batch, sample_list(file_list, n_files, params.random_file_seed)]
                }
                .transpose()
                .set{panorama_public_url_ch}
        } else {
            panorama_public_url_ch = Channel.empty()
        }

        panorama_url_ch
            .concat(panorama_public_url_ch)
            .concat(local_file_ch.map{ batch, file -> [batch, file.name] })
            .set{ batched_paths_ch }

        // Collapse list of files into a JSON string
        // The string is passed to VALIDATE_REPLICATE_METADATA (modules/metadata.nf)
        if (multi_batch) {
            file_json = batched_paths_ch
                .groupTuple()
                .map{ batch, file_list -> [ batch, file_list.sort() ] }
                .toList()
                .map{ items ->
                    def sorted = items.sort()
                    def parts = sorted.collect{ batch, files ->
                        def names = files.collect{ f -> "\"${new File(f).name}\"" }.join(", ")
                        "\"${batch}\":[${names}]"
                    }
                    return "{${ parts.join(", ") }}"
                }
        } else {
            file_json = batched_paths_ch
                .map{ batch, path -> new File(path).name }
                .toSortedList()
                .map{ list ->
                    def quoted = list.collect{ "\"${it}\"" }.join(", ")
                    "[${quoted}]"
                }
        }

        // Validation barrier: every expected batch must have produced at least one matched
        // file, and matched files must share a single supported MS extension. Errors raised
        // here propagate through the dataflow before downstream operators (e.g., the join
        // on Skyline-document name) can fail with confusing key-mismatch messages.
        def expected_batches = spectra_dirs.collect { it[0] } as Set
        validation_ch = batched_paths_ch
            .groupTuple()
            .toList()
            .map { entries ->
                // When the run is already being aborted, `entries` is not the listing: it is
                // what toList() had when Nextflow cut it short, which is nothing at all if the
                // error was raised while the workflow was being built. Reporting "no spectra
                // files matched" then would hide the real error (see run_is_aborted()).
                if (run_is_aborted()) {
                    return true
                }
                def found_batches = entries.collect { it[0] } as Set
                def missing = expected_batches - found_batches
                if (missing) {
                    def filtered = spectra_dirs.findAll { it[0] in missing }
                    error "No spectra files matched the glob/regex:\n" +
                          format_dir_listing(filtered, spectra_regex) +
                          "\nPlease choose a file glob/regex that will match ${format_extension_list(allowed_extensions)} files."
                }
                def all_files = entries.collectMany { it[1] }
                def extensions = all_files.collect { get_ms_file_type(it) }.unique()
                if (extensions.size() > 1) {
                    error "Matched more than 1 file type for:\n" +
                          format_dir_listing(spectra_dirs, spectra_regex) +
                          "\nFound extensions: [${extensions.join(', ')}]" +
                          "\nPlease choose a file glob/regex that will match exactly one MS file type."
                }
                if (!(extensions[0] in allowed_extensions)) {
                    error "Resolved spectra files have an extension that is not allowed in this configuration:\n" +
                          format_dir_listing(spectra_dirs, spectra_regex) +
                          "\nFound extension: '.${extensions[0]}'" +
                          "\nAllowed for this run: ${format_extension_list(allowed_extensions)}."
                }
                check_unique_file_names(entries, param_label)
                true
            }

        // Download files from panorama if applicable
        if (spectra_dir_groups.panorama_dirs) {
            PANORAMA_GET_MS_FILE(panorama_url_ch, aws_secret_id)
            panorama_file_ch = PANORAMA_GET_MS_FILE.out.panorama_file
        } else {
            panorama_file_ch = Channel.empty()
        }

        // Download files from panorama public if applicable
        if (spectra_dir_groups.panorama_public_dirs) {
            PANORAMA_PUBLIC_GET_MS_FILE(panorama_public_url_ch)
            panorama_public_file_ch = PANORAMA_PUBLIC_GET_MS_FILE.out.panorama_file
        } else {
            panorama_public_file_ch = Channel.empty()
        }

        resolved_ms_file_ch = panorama_file_ch
            .concat(panorama_public_file_ch)
            .concat(local_file_ch)

        if (expected_ms_file_type == 'mzML') {
            converted_mzml_ch = Channel.empty()
            ms_file_ch = resolved_ms_file_ch.map { batch, ms_file ->
                if (get_ms_file_type(ms_file) != 'mzML') {
                    error "Unknown file type: ${ms_file.name}"
                }
                [batch, ms_file]
            }
        } else if (expected_ms_file_type == 'raw') {
            if (!convert_raw) {
                converted_mzml_ch = Channel.empty()
                ms_file_ch = resolved_ms_file_ch.map { batch, ms_file ->
                    if (get_ms_file_type(ms_file) != 'raw') {
                        error "Unknown file type: ${ms_file.name}"
                    }
                    [batch, ms_file]
                }
            } else {
                raw_file_ch = resolved_ms_file_ch.map { batch, ms_file ->
                    if (get_ms_file_type(ms_file) != 'raw') {
                        error "Unknown file type: ${ms_file.name}"
                    }
                    [batch, ms_file]
                }
                MSCONVERT(raw_file_ch)
                converted_mzml_ch = MSCONVERT.out
                ms_file_ch = MSCONVERT.out
            }
        } else if (expected_ms_file_type == 'd.zip') {
            // An archive from Panorama arrives here already extracted: the download task
            // extracts it and keeps only the `.d` directory. An archive in a local directory
            // is the user's own file and is extracted by UNZIP_BRUKER_D.
            resolved_ms_file_ch
                .branch{
                    d_zip: it[1].name.endsWith('.d.zip')
                    d_dir: it[1].name.endsWith('.d')
                    other: true
                        error "Unknown file type: " + it[1].name
                }.set{ bruker_ms_file_ch }
            UNZIP_BRUKER_D(bruker_ms_file_ch.d_zip)
            converted_mzml_ch = Channel.empty()
            ms_file_ch = bruker_ms_file_ch.d_dir.concat(UNZIP_BRUKER_D.out)
        } else if (expected_ms_file_type == 'd') {
            // Local, pre-extracted Bruker .d directories. No conversion or extraction needed;
            // pass them straight through, matching the shape UNZIP_BRUKER_D would have emitted.
            converted_mzml_ch = Channel.empty()
            ms_file_ch = resolved_ms_file_ch.map { batch, ms_file ->
                if (get_ms_file_type(ms_file) != 'd') {
                    error "Unknown file type: ${ms_file.name}"
                }
                [batch, ms_file]
            }
        } else {
            // Fall back to runtime branching when the selector regex does not identify a single type.
            // `d_dir` is a local `.d` directory or a Panorama `.d.zip` that its download task
            // has already extracted; `d_zip` is an archive in a local directory.
            resolved_ms_file_ch
                .branch{
                    mzml:  it[1].name.endsWith('.mzML')
                    raw:   it[1].name.endsWith('.raw')
                    d_zip: it[1].name.endsWith('.d.zip')
                    d_dir: it[1].name.endsWith('.d')
                    other: true
                        error "Unknown file type:" + it[1].name
                }.set{branched_ms_file_ch}

            UNZIP_BRUKER_D(branched_ms_file_ch.d_zip)

            if (!convert_raw) {
                converted_mzml_ch = Channel.empty()
                ms_file_ch = branched_ms_file_ch.raw.concat(branched_ms_file_ch.mzml, branched_ms_file_ch.d_dir, UNZIP_BRUKER_D.out)
            } else {
                MSCONVERT(branched_ms_file_ch.raw)
                converted_mzml_ch = MSCONVERT.out
                ms_file_ch = MSCONVERT.out.concat(branched_ms_file_ch.mzml, branched_ms_file_ch.d_dir, UNZIP_BRUKER_D.out)
            }
        }

        // Force ms_file_ch to wait on validation_ch so any validation error stops the
        // workflow before downstream stages can fail with confusing messages.
        ms_file_ch = ms_file_ch.combine(validation_ch).map { entry -> entry[0..-2] }

    emit:
        ms_file_ch
        converted_mzml_ch
        file_json
}

// Every resolved MS file must have a unique base name. Nextflow stages all of a batch's
// files into one directory, so duplicates collide -- the symptom without this check is an
// opaque "input file name collision" from a DIA-NN step, long after input resolution. Duplicates
// arise when two batches point at the same directory, or when one batch lists several
// directories holding files of the same name.
// Group a flat list of (batch, file) pairs and delegate. Kept at the top level so the
// strict Nextflow 24 parser doesn't have to handle the closures inside a workflow `main:`.
def check_unique_sampled_file_names(sampled_files, String param_label) {
    def grouped = sampled_files
        .groupBy { it[0] }
        .collect { batch, pairs -> [batch, pairs.collect { it[1] }] }
    check_unique_file_names(grouped, param_label)
}

def check_unique_file_names(entries, String param_label) {
    def batches_by_name = [:]
    entries.each { batch, files ->
        files.each { f ->
            def name = new File(f.toString()).name
            batches_by_name.get(name, []) << batch
        }
    }
    def duplicates = batches_by_name.findAll { name, batches -> batches.size() > 1 }
    if (duplicates) {
        def detail = duplicates.collect { name, batches ->
            def where = batches.collect { it == null ? '(no batch)' : "batch '${it}'" }
            "  ${name} -- matched ${batches.size()} times: ${where.join(', ')}"
        }.join('\n')
        error "Parameter `${param_label}` resolved multiple spectra files with the same name:\n" +
              detail +
              "\nMS file names must be unique across all batches and directories. Nextflow stages " +
              "them into a shared directory, so duplicates collide (the search would fail later " +
              "with an opaque \"input file name collision\")."
    }
}

// Format a list of (batch, [dir, ...]) tuples as a multi-line listing of "<dir>/<regex>" lines,
// optionally prefixed with a batch label. Used to build user-facing error messages.
def format_dir_listing(spectra_dirs, spectra_regex) {
    return spectra_dirs.collect { batch, dirs ->
        def label = batch == null ? '' : "[batch '${batch}'] "
        dirs.collect { d -> "  ${label}${d}${d[-1] == '/' ? '' : '/'}${spectra_regex}" }.join('\n')
    }.join('\n')
}

// Synchronously fail when a batch's only spectra sources are local directories that matched
// zero files. Catches the common misconfiguration of a glob/regex that doesn't match any
// files in the supplied directory; raises before any process runs.
def check_local_only_batches_have_matches(spectra_dirs, spectra_dir_groups, local_matches, spectra_regex, allowed_extensions) {
    def panorama_batches = (spectra_dir_groups.panorama_dirs + spectra_dir_groups.panorama_public_dirs)
        .collect { it[0] } as Set
    def empty_batches = []
    local_matches.groupBy { it[0] }.each { batch, entries ->
        if (!entries.any { it[1] } && !panorama_batches.contains(batch)) {
            empty_batches << batch
        }
    }
    if (empty_batches) {
        def filtered = spectra_dirs.findAll { it[0] in empty_batches }
        error "No spectra files matched the glob/regex in local directories:\n" +
              format_dir_listing(filtered, spectra_regex) +
              "\nPlease choose a file glob/regex that will match ${format_extension_list(allowed_extensions)} files."
    }
}

// Validate the caller-supplied allowed_extensions allow-list. Defined at the top level so
// strict Nextflow 24 parsing of `def x = list.findAll { ... }` inside a workflow `main:`
// scope is sidestepped (the same pattern works fine in helper functions).
def validate_allowed_extensions(allowed_extensions) {
    if (!(allowed_extensions instanceof List) || allowed_extensions.isEmpty()) {
        error "get_ms_files: allowed_extensions must be a non-empty list."
    }
    def disallowed = allowed_extensions - ['raw', 'mzML', 'd.zip', 'd']
    if (disallowed) {
        error "get_ms_files: unrecognized allowed_extensions entries: ${disallowed}. Valid values are 'raw', 'mzML', 'd.zip', 'd'."
    }
}

// Synchronous early-fail when locally-resolved files have a type the caller doesn't allow.
// `local_file_type` may be null when no local files matched (only Panorama listings); in that
// case the channel-based validation barrier handles enforcement once listings complete.
def check_local_file_type_allowed(local_file_type, allowed_extensions, spectra_dirs, local_matches, spectra_regex) {
    if (local_file_type == null || local_file_type in allowed_extensions) {
        return
    }
    def matched_batches = local_matches.collect { it[0] } as Set
    def filtered_dirs = spectra_dirs.findAll { it[0] in matched_batches }
    error "Resolved local spectra files have an extension that is not allowed in this configuration:\n" +
          format_dir_listing(filtered_dirs, spectra_regex) +
          "\nFound extension: '.${local_file_type}'" +
          "\nAllowed for this run: ${format_extension_list(allowed_extensions)}."
}

// Reject pre-extracted Bruker .d directory inputs that resolve to a Panorama / Panorama Public
// source. The .d type can be requested via a `*.d` glob (regex inference) or detected from
// locally-matched files; in either case it is only valid for local directories.
def check_d_dir_is_local_only(local_file_type, spectra_regex, spectra_dir_groups) {
    def requested_d = local_file_type == 'd' || infer_ms_file_type_from_regex(spectra_regex) == 'd'
    if (!requested_d) {
        return
    }
    if (spectra_dir_groups.panorama_dirs || spectra_dir_groups.panorama_public_dirs) {
        error "Unzipped Bruker '.d' directories are only supported for local filesystem inputs, " +
              "not Panorama or Panorama Public. Use '.d.zip' archives for Panorama-hosted Bruker data."
    }
}

// Format an extension allow-list for user-facing error messages, e.g.
// ['raw', 'mzML'] -> "'.raw' or '.mzML'"; ['raw', 'mzML', 'd.zip'] -> "'.raw', '.mzML', or '.d.zip'".
def format_extension_list(extensions) {
    def quoted = extensions.collect { "'.${it}'" }
    if (quoted.size() == 1) return quoted[0]
    if (quoted.size() == 2) return "${quoted[0]} or ${quoted[1]}"
    return quoted[0..-2].join(', ') + ", or ${quoted[-1]}"
}

def is_panorama_url(url) {
    return url.startsWith(params.panorama.domain)
}

def panorama_auth_required_for_url(url) {
    return is_panorama_url(url) && !url.contains("/_webdav/Panorama%20Public/")
}

def split_spectra_dirs(spectra_dirs) {
    def split = [local_dirs: [], panorama_dirs: [], panorama_public_dirs: []]
    spectra_dirs.each { batch, dirs ->
        dirs.each { dir ->
            if (is_panorama_url(dir) && !panorama_auth_required_for_url(dir)) {
                split.panorama_public_dirs << tuple(batch, dir)
            } else if (panorama_auth_required_for_url(dir)) {
                split.panorama_dirs << tuple(batch, dir)
            } else {
                split.local_dirs << tuple(batch, dir)
            }
        }
    }
    return split
}

def find_local_matches(local_dirs, spectra_regex, param_label) {
    return local_dirs.collect { batch, dir ->
        [
            batch,
            list_user_dir(dir, param_label)
                .findAll { it.name ==~ spectra_regex }
        ]
    }
}

def infer_local_ms_file_type(local_matches) {
    def local_types = local_matches
        .collectMany { it[1] }
        .collect { get_ms_file_type(it) }
        .unique()

    if (!local_types) {
        return null
    }
    if (local_types.size() > 1) {
        error "Matched more than 1 file type in local spectra directories. Found extensions: [${local_types.join(', ')}]"
    }
    return local_types[0]
}

def infer_ms_file_type_from_regex(String file_regex) {
    if (file_regex == null) {
        return null
    }

    def normalized_regex = file_regex.trim()
    if (normalized_regex ==~ /.*\\\.d\\\.zip\$$/) {
        return 'd.zip'
    }
    if (normalized_regex ==~ /.*\\\.mzML\$$/) {
        return 'mzML'
    }
    if (normalized_regex ==~ /.*\\\.raw\$$/) {
        return 'raw'
    }
    // Pre-extracted Bruker .d directory regex (e.g. from a `*.d` glob -> `^.*\.d$`).
    // Checked after the .d.zip pattern so a `*.d.zip` glob is not misclassified.
    if (normalized_regex ==~ /.*\\\.d\$$/) {
        return 'd'
    }
    return null
}

def get_ms_file_type(path_or_name) {
    def file_name = path_or_name instanceof File ? path_or_name.name : path_or_name.toString()
    if (file_name.endsWith('.d.zip')) {
        return 'd.zip'
    }
    if (file_name.endsWith('.mzML')) {
        return 'mzML'
    }
    if (file_name.endsWith('.raw')) {
        return 'raw'
    }
    // A local, pre-extracted Bruker .d directory. Checked after .d.zip so the longer
    // extension wins; this is the same directory shape UNZIP_BRUKER_D produces.
    if (file_name.endsWith('.d')) {
        return 'd'
    }
    return file_name.substring(file_name.lastIndexOf('.') + 1)
}
