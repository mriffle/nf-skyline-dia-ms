
/**
* Process a parameter variable which is specified as either a single value or List.
* If param_variable has multiple lines, each line with text is returned as an
* element in a List.
*
* @param param_variable A parameter variable which can either be a single value or List.
* @return param_variable as a List with 1 or more values.
*/
def param_to_list(param_variable) {
    if(param_variable instanceof List) {
        return param_variable
    }
    if(param_variable instanceof String) {
        // Split string by new line, remove whitespace, and skip empty lines
        return param_variable.split('\n').collect{ it.trim() }.findAll{ it }
    }
    return [param_variable]
}

/**
 * Format a variable with a flag.
 *
 * If the variable is null, an empty string is returned.
 * Otherwise, the variable is formatted as "${flag} ${var}".
 *
 * @param var The variable to format.
 * @param flag The flag to prepend to the variable.
 * @return The formatted string.
 */
def format_flag(var, flag) {
    def ret = (var == null ? "" : "${flag} ${var}")
    return ret
}

/**
 * Format a variable with a flag.
 *
 * If the variable is null, an empty string is returned.
 * If the variable is a List, each element is formatted with the flag and joined by spaces.
 * Otherwise, the variable is formatted as "${flag} ${var}".
 *
 * @param vars The variable or List of variables to format.
 * @param flag The flag to prepend to each variable.
 * @return The formatted string.
 */
def format_flags(vars, flag) {
    if(vars instanceof List) {
        return (vars == null ? "" : "${flag} \'${vars.join('\' ' + flag + ' \'')}\'")
    }
    return format_flag(vars, flag)
}

/**
 * Get the total size of files in the files variable.
 *
 * If the collect() opperator is called on a Channel of Paths,
 * it will emit a List<Path> if there is more than one file,
 * but a single Path object if there is only one file in the channel.
 * This function handles both variable types.
 *
 * @param files A List<Path> or a single Path.
 * @return The total size of the files as an integer.
 */
def get_total_file_sizes(files) {
    if(files instanceof List<Path>) {
        return files*.size().sum()
    } else if(files instanceof Path) {
        return files.size()
    } else {
        error "Unknown type: ${files.getClass()}"
    }
}

/**
 * Get the number of files in the files variable.
 *
 * @param files A List<Path> or a single Path.
 * @return The number of files as an integer.
 */
def get_n_files(files) {
    if(files instanceof List<Path>) {
        return files.size()
    } else if(files instanceof Path){
        return 1
    } else {
        error "Unknown type: ${files.getClass()}"
    }
}

/**
 * Size in bytes of one MS input: the size of a file, or the total size of the files inside a
 * directory.
 *
 * A Bruker `.d` input is a directory, and `Path.size()` on a directory gives the size of the
 * directory entry, not of what it holds. The walk goes through Nextflow's file system layer,
 * so it also covers a `.d` directory in S3, where the unzipped directories live on the aws
 * profile. That case has not been run; see TESTING.md, "Known gaps".
 *
 * @param path A file or a directory.
 * @return The size in bytes as a long.
 */
def get_ms_input_size(path) {
    if (!java.nio.file.Files.isDirectory(path)) {
        return path.size()
    }
    // withCloseable closes the directory stream. (Nextflow 26.04's parser has no `finally`.)
    return java.nio.file.Files.walk(path).withCloseable { entries ->
        def total = 0L
        entries.iterator().each { entry ->
            if (java.nio.file.Files.isRegularFile(entry)) {
                total += java.nio.file.Files.size(entry)
            }
        }
        total
    }
}

/**
 * Shell-quote a value for safe use in generated Bash.
 */
def shell_quote(value) {
    return "'" + value.toString().replace("'", "'\"'\"'") + "'"
}

/**
 * The name of the directory a Bruker archive holds: `sample.d.zip` -> `sample.d`. Any other
 * name is returned as it is.
 *
 * The steps that download MS files (GET_FILE for the PDC, the two Panorama MS-file
 * downloads) extract a `.d.zip` themselves and keep only the `.d` directory, so this is the
 * name of what they emit and store.
 */
def bruker_d_name(file_name) {
    def name = file_name.toString()
    return name.endsWith('.d.zip') ? name[0..-5] : name
}

/**
 * Shell text that extracts a Bruker `.d.zip` archive in the task directory.
 *
 * It leaves `./<name>.d` and nothing else: the extraction happens in a directory made inside
 * the task directory, not in /tmp. /tmp can be another file system (the container's own
 * layer under Docker, the host's /tmp under Apptainer), where the extracted files would be
 * written once and then copied again by `mv`, and where a temporary directory outlives the
 * task. The archive itself is left alone; a caller that downloaded it removes it.
 *
 * The `.d` directory may be at any depth in the archive; it must have the archive's name
 * without `.zip`.
 *
 * `unzip` is used where the image has it (the ProteoWizard image of UNZIP_DIRECTORY). The
 * PDC and Panorama client images have none, so Python's zipfile module is the fallback
 * (Python 3.11 in the PDC image, 2.7 in the Panorama image; both read ZIP64 archives).
 *
 * @param zip_name The archive's file name in the task directory (`sample.d.zip`). It is
 *        written into the script in single quotes, so a space in it is safe.
 * @return Shell text. It defines the variables `bruker_d`, `extract_dir` and `found`.
 */
def extract_bruker_d_script(zip_name) {
    def zip_arg = shell_quote(zip_name)
    return """
        bruker_d=${shell_quote(bruker_d_name(zip_name))}
        extract_dir=\$(mktemp -d -p . .extract.XXXXXX)

        if command -v unzip > /dev/null 2>&1; then
            unzip -q ${zip_arg} -d "\$extract_dir"
        elif command -v python3 > /dev/null 2>&1; then
            python3 -m zipfile -e ${zip_arg} "\$extract_dir"
        elif command -v python > /dev/null 2>&1; then
            python -m zipfile -e ${zip_arg} "\$extract_dir"
        else
            echo "ERROR: this container image has neither unzip nor python, so the archive cannot be extracted:" ${zip_arg} >&2
            exit 1
        fi

        found=\$(find "\$extract_dir" -type d -name "\$bruker_d" -print -quit)
        if [ -z "\$found" ]; then
            echo "ERROR: Could not locate directory '\$bruker_d' inside archive" ${zip_arg} >&2
            echo "Archive contents (first 50 entries):" >&2
            find "\$extract_dir" -mindepth 1 | head -n 50 >&2
            exit 1
        fi

        mv "\$found" "./\$bruker_d"
        rm -rf "\$extract_dir"
    """.stripIndent()
}

/**
 * True when the run asks Carafe to make the spectral library: one of the four Carafe input
 * parameters is set. main.nf's carafe_enabled() tests the same parameters and also checks
 * that they do not contradict each other; this is for the search-engine branches, which
 * only need to know that the library they are handed is Carafe's and not
 * params.spectral_library.
 */
def carafe_library_requested() {
    return params.carafe.spectra_file != null || params.carafe.spectra_dir != null ||
           params.carafe.pdc_files != null || params.carafe.pdc_n_files != null
}

/**
 * The container options that give a task the host's NVIDIA GPU.
 *
 * Docker needs `--gpus all` (and the NVIDIA Container Toolkit on the host), Apptainer and
 * Singularity need `--nv`. Under WSL2 `--nv` is not enough: the driver libraries are in
 * /usr/lib/wsl/lib, which `--nv` does not bind, so PyTorch finds no GPU and the tool falls
 * back to the CPU without an error. Binding that directory and putting it on the library
 * path fixes it. WSL2 is recognised by that directory, looked for on the machine Nextflow
 * runs on, which under WSL2 is also the machine the task runs on.
 *
 * @param container_engine `workflow.containerEngine`
 * @return The options, or an empty string for an engine with no known GPU option (or none).
 */
def gpu_container_options(container_engine) {
    if (container_engine == 'docker') {
        return '--gpus all'
    }
    if (container_engine == 'apptainer' || container_engine == 'singularity') {
        def options = '--nv'
        if (file('/usr/lib/wsl/lib').isDirectory()) {
            options += ' --bind /usr/lib/wsl:/usr/lib/wsl --env LD_LIBRARY_PATH=/usr/lib/wsl/lib'
        }
        return options
    }
    return ''
}

/**
 * True when Nextflow is already stopping the run because of an earlier error.
 *
 * A check that runs inside a channel operator must stay silent when this is true, because
 * what it is looking at is then not the input but whatever had arrived when the run was cut
 * short. When a run is aborted, Nextflow terminates every operator, and a collecting operator
 * (`toList`, `groupTuple`, `ifEmpty`, ...) answers that by emitting what it has gathered so
 * far. If the abort came from an error raised while the workflow was still being built, no
 * channel has emitted anything yet, so every one of them emits an empty result, and a check
 * for "no files" fires although nothing was ever listed. Its error is logged in a race with
 * the real one, and from Nextflow 25 on the console shows only whichever is logged first, so
 * a bad config could be reported with the wrong message (audit item R20).
 *
 * The session's flag is set before the operators are terminated, so a check that asks here
 * first cannot run ahead of it. A check that fails on its own, on a healthy run, is asked
 * before anything has aborted and is not affected.
 *
 * `nextflow.Global.session` is not part of Nextflow's documented interface. It behaves this
 * way on 24.10, 25.10 and 26.04. Should a later version move it, this warns and returns
 * false, and the checks speak as they did before R20 was fixed: a bad config may again be
 * reported with the wrong message, but no run fails here.
 *
 * @return true if the session has been aborted.
 */
def run_is_aborted() {
    try {
        return nextflow.Global.session?.aborted == true
    } catch (Exception e) {
        log.warn "Could not read the run's state (${e.class.simpleName}). If this run stops on an error, " +
                 "a second, misleading error may be printed with it or instead of it."
        return false
    }
}

/**
 * True when Nextflow is stopping the run for any reason: aborted, or cancelled.
 *
 * A run is *aborted* by an error raised in the workflow script or in a channel operator, by a
 * task that fails under the `terminate` error strategy, and by a signal. It is *cancelled* by
 * a task that fails under `finish`, which was this workflow's default until 2026-12 and
 * which a configuration can still set (the default is `terminate` now, conf/base.config):
 * Nextflow lets the running tasks end, and does not set the flag `run_is_aborted()` reads.
 * In both cases it terminates every channel operator, and an operator that collects or pairs
 * its input (`toList`, `groupTuple`, `join`, ...) answers by emitting what it holds, as if its
 * input had ended. Both flags are set before the operators are terminated.
 *
 * The same caveat as `run_is_aborted()`: the session object is not a documented interface.
 *
 * @return true if the session has been aborted or cancelled.
 */
def run_is_stopping() {
    try {
        def session = nextflow.Global.session
        return session?.aborted == true || session?.cancelled == true
    } catch (Exception e) {
        log.warn "Could not read the run's state (${e.class.simpleName}). If this run stops on an error, " +
                 "a second, misleading error may be printed with it or instead of it."
        return false
    }
}

/**
 * Join two channels on their first element, where every key must be on both sides.
 *
 * It is `left.join(right, failOnMismatch: true, failOnDuplicate: true)` with one difference:
 * a key that is on one side only stops the run when the run is healthy
 * (`test-diann-calibration-failure-ignored-skyline.config`), and is dropped without a word
 * when the run is already stopping. Nextflow's own `failOnMismatch` cannot
 * tell the two apart. When a run stops, every operator is terminated, a `join` then looks at
 * the keys it has from one side only, and it printed `Join mismatch for the following
 * entries: key=... values=` under the real error (audit item R23). It did so after an error
 * raised in a channel, after a failed task under `terminate`, and after a failed task under
 * `finish`; in the last case that second error was also what aborted the session.
 *
 * How: the values of each side are wrapped in one list and the join is made with
 * `remainder: true`, which hands on an unmatched key with `null` for the missing side.
 * Wrapping makes the test exact, because a value may itself be null (the batch name of a
 * run without batches is). The rows that have both sides go on. The others are collected
 * and judged together by `report_join_mismatches()` once both inputs have ended, so that
 * one error names every key without a partner and the side it was on, as Nextflow's own
 * message named them all (audit item R77: judged one by one, only the first was reported,
 * and a document under an unexpected name no longer showed both names). The channel that
 * is returned ends only when that judgement has been made.
 *
 * Both channels must emit lists whose first element is the key.
 *
 * @param left       The first channel.
 * @param right      The second channel.
 * @param left_name  What the first channel holds, in the plural, for the error message
 *                   ("batches").
 * @param right_name What the second channel holds ("final Skyline documents").
 * @return A channel of [key, left values..., right values...], as `join` emits.
 */
def join_or_fail(left, right, String left_name, String right_name) {
    def wrap_values = { row -> [row[0], row.size() > 1 ? row[1..-1] : []] }
    def joined = left.map(wrap_values)
        .join(right.map(wrap_values), remainder: true, failOnDuplicate: true)
        .branch { row ->
            matched: row[1] != null && row[2] != null
            unmatched: true
        }
    // The verdict emits nothing. It is mixed into the result so that the result does not end
    // before the verdict is in: the steps after the join must not take "no more rows" for
    // "nothing to do" and start on what they have while a mismatch is about to stop the run.
    // (Seen when this was a side branch: with an ignored calibration failure a later step
    // was started on an empty input and its error was printed in place of the mismatch.)
    // `mix`, not `concat`: see "When a run stops" in SPECIFICATION.md.
    def verdict = joined.unmatched.toList()
        .flatMap { rows -> report_join_mismatches(rows, left_name, right_name); [] }
    return joined.matched.map { row -> [row[0]] + row[1] + row[2] }.mix(verdict)
}

/**
 * One line of the message of `report_join_mismatches()`. (A function, not a closure in a
 * variable: Nextflow 26.04 does not compile a call of one.)
 */
def join_mismatch_line(key, List values, String here, String there) {
    return "- key=${key} values=${values.join(', ')}: among the ${here}, with no partner among the ${there}".toString()
}

/**
 * Judge the rows of `join_or_fail()` that have one side only: nothing to do when there are
 * none or when the run is stopping, an error that names them all on a healthy run.
 *
 * A task that fails ends its process, and with it the channels after it, a moment *before*
 * Nextflow flags the run as stopping (in `TaskPollingMonitor.finalizeTask`, Nextflow 24.10 to
 * 26.04). A mismatch seen in that moment is therefore given a few seconds for the flag to
 * appear before it is believed. A real mismatch is reported that much later, which costs
 * nothing: it can only be seen once both inputs have ended.
 *
 * @param rows       Rows of [key, left values or null, right values or null].
 * @param left_name  What the first input holds.
 * @param right_name What the second input holds.
 * @return true if there was nothing to report.
 */
def report_join_mismatches(List rows, String left_name, String right_name) {
    if (!rows) {
        return true
    }
    // Up to five seconds. (No loop statement: Nextflow 26.04's parser has none.)
    def stopping
    try {
        stopping = (1..20).any { attempt ->
            if (run_is_stopping()) {
                return true
            }
            Thread.sleep(250)
            return false
        } || run_is_stopping()
    } catch (InterruptedException e) {
        // The operator is being terminated: the run is stopping.
        stopping = true
    }
    if (stopping) {
        return false
    }
    // The first input's keys first, each side in the order of its keys, so that the message
    // is the same from run to run.
    def left_only = rows.findAll { row -> row[1] != null }
        .collect { row -> join_mismatch_line(row[0], row[1], left_name, right_name) }.sort()
    def right_only = rows.findAll { row -> row[1] == null }
        .collect { row -> join_mismatch_line(row[0], row[2], right_name, left_name) }.sort()
    error "Join mismatch for the following entries:\n" +
          (left_only + right_only).join('\n') + "\n" +
          "  An earlier step did not produce what this one needs. If the failure of a task was " +
          "ignored (errorStrategy 'ignore'), that is the reason. Otherwise this is a defect in " +
          "the workflow: please report it."
}

/**
 * Resolve a user-supplied path parameter to a Path with clear, parameter-attributed
 * error messages instead of bare NIO exceptions (e.g. an opaque `ERROR ~ /root`).
 *
 * Local paths only: remote/URL values (Panorama Public, http(s), etc.) keep Nextflow's
 * native `checkIfExists` handling, since they are fetched rather than read from disk.
 *
 * @param value The configured path value.
 * @param label The parameter name shown in error messages (e.g. 'spectral_library').
 * @param opts  Optional flags. Supported: [dir: true] to require a directory.
 * @return The resolved Path.
 */
def resolve_user_path(value, String label, Map opts = [:]) {
    def s = value?.toString()
    if (s == null || s.trim().isEmpty()) {
        // Checked before file(), which throws its own unattributed error on an empty string.
        error "Parameter `${label}` is set but empty. Set it to an actual path or remove it."
    }
    if (s.contains('://')) {
        // Remote input -- preserve Nextflow's existing behavior.
        return file(value, checkIfExists: true)
    }
    def p = file(value)
    if (p.toAbsolutePath().normalize().nameCount == 0) {
        // Resolves to a filesystem root ('/', '//', ...): almost always an empty placeholder.
        error "Parameter `${label}` resolved to the filesystem root (value: \"${value}\"). " +
              "This usually means an empty or placeholder value -- set it to an actual path or remove it."
    }
    if (!p.exists()) {
        error "Parameter `${label}` points to a path that does not exist (value: \"${value}\")."
    }
    if (opts.dir && !p.isDirectory()) {
        error "Parameter `${label}` is not a directory (value: \"${value}\")."
    }
    return p
}

/**
 * Reject a user-supplied file whose own name contains whitespace.
 *
 * Input files may have spaces in their names (see "Input file names" in SPECIFICATION.md).
 * This is for the rare input that cannot, so that the run stops before the first task with
 * a message naming the parameter instead of failing in the step that reads the file. Only
 * the file name is checked: a space in a directory on the way to the file is harmless,
 * because a task only ever sees the name the file is staged under.
 *
 * @param value The configured path value. Null is ignored.
 * @param label The parameter name shown in the error message.
 * @param reason Why this input cannot have a space in its name.
 */
def reject_whitespace_in_file_name(value, String label, String reason) {
    if (value == null) {
        return
    }
    def text = value.toString()
    def name = text.substring(Math.max(text.lastIndexOf('/'), text.lastIndexOf('\\')) + 1)
    if (name.any { Character.isWhitespace(it as char) }) {
        error "Parameter `${label}` points to a file with whitespace in its name (value: \"${text}\").\n" +
              "  ${reason}\n" +
              "  Rename the file so that its name has no spaces; spaces in the directories " +
              "leading to it are fine."
    }
}

// True when a spectra directory value (one path, a list of paths, or a multi-line string)
// names no directory, or has an entry that is null or blank.
def spectra_dir_value_is_blank(dirs) {
    def entries = dirs == null ? [] : param_to_list(dirs)
    return entries.isEmpty() || entries.any { it == null || it.toString().trim().isEmpty() }
}

/**
 * Stop the run when a spectra directory parameter that this run needs names no directory.
 *
 * Without it such a value reaches input resolution, which answers with whatever breaks
 * first: `Cannot invoke method startsWith() on null object` for an unset parameter or a
 * batch mapped to null, "No spectra files matched the glob/regex:" followed by an empty
 * list for an empty string or list, "Found extension: '.null'" for an empty map (audit
 * item R22). None of those names the parameter.
 *
 * @param value The configured value: a path, a list of paths, or a Map of batch name to
 *              either. The raw parameter will do; batch names are only quoted, not used.
 * @param label The parameter name shown in the error message.
 * @param what  What the parameter is for, completing "Set it to ...".
 */
def require_spectra_dir(value, String label, String what) {
    def how = "Set it to ${what}, or to a map of batch name to directory."
    if (value == null) {
        error "Parameter `${label}` is not set.\n  ${how}"
    }
    if (value instanceof Map) {
        if (value.isEmpty()) {
            error "Parameter `${label}` is an empty map, so it names no directory.\n  ${how}"
        }
        def without_dir = value.findAll { k, v -> spectra_dir_value_is_blank(v) }.collect { k, v -> "'${k}'" }
        if (without_dir) {
            error "Parameter `${label}` has no directory for batch ${without_dir.join(', ')}.\n" +
                  "  Every batch needs a directory (or a list of directories)."
        }
    } else if (spectra_dir_value_is_blank(value)) {
        error "Parameter `${label}` is set but names no directory.\n  ${how}"
    }
}

/**
 * List the entries of a user-supplied directory parameter, attributing the common
 * failure modes (missing, not a directory, unreadable) to the parameter name.
 *
 * @param value The configured directory value.
 * @param label The parameter name shown in error messages.
 * @return An array of entries in the directory.
 */
def list_user_dir(value, String label) {
    def dir = resolve_user_path(value, label, [dir: true])
    try {
        return dir.listFiles()
    } catch (java.nio.file.AccessDeniedException e) {
        error "Parameter `${label}` could not be listed -- permission denied at ${e.message} (value: \"${value}\")."
    }
}

/**
 * Validate user-supplied batch names.
 *
 * Batch names become filename components (`<document_name>_<batch>.sky.zip`), so a name
 * containing a path separator produces an unwritable path and fails deep inside a Skyline
 * process. Reject the shapes that break rather than silently rewriting the user's names.
 * Spaces inside a name are allowed; callers trim surrounding whitespace before validating
 * (see normalize_batch_map and parse_batch_file), so it never reaches here.
 *
 * @param names The batch names to check.
 * @param label The parameter the names came from, shown in error messages.
 */
def validate_batch_names(names, String label) {
    names.each { name ->
        if (name == null || name.toString().trim().isEmpty()) {
            error "Parameter `${label}` contains an empty batch name. Every batch must have a name."
        }
        def n = name.toString()
        if (n.contains('/') || n.contains('\\')) {
            error "Parameter `${label}` contains an invalid batch name: \"${n}\".\n" +
                  "  Batch names become part of a file name (e.g. `final_${n}.sky.zip`), so they " +
                  "cannot contain '/' or '\\'."
        }
        if (n.any { Character.isISOControl(it as char) }) {
            error "Parameter `${label}` contains a batch name with control characters (value: \"${n}\").\n" +
                  "  Batch names become part of a file name and must be printable text."
        }
    }
}

/**
 * Characters that cannot appear in the name of a Skyline document.
 *
 * / and \ are path separators; : * ? " < > | cannot be in a Windows file name, so Skyline
 * cannot save the document; ' ` and $ end or expand the quoted strings the name is written
 * into in the task scripts.
 */
def document_name_forbidden_chars() {
    return '/\\:*?"<>|\'`$'
}

/**
 * @param name A document name, or a part of one such as a batch name.
 * @return The distinct forbidden characters found in the name, in order of appearance.
 */
def forbidden_document_name_chars(String name) {
    def forbidden = document_name_forbidden_chars()
    return name.toList().findAll { forbidden.contains(it) }.unique()
}

/**
 * Check batch names against the characters a Skyline document name cannot contain.
 *
 * In multi-batch mode the batch name is part of the document name
 * (`<document_name>_<batch>.sky.zip`), so a character that cannot be in a document name
 * cannot be in a batch name either. Call this only when a Skyline document will be made:
 * validate_batch_names applies to every run, and a batch name with one of these characters
 * can work when no document is written (msconvert_only, skyline.skip).
 *
 * Only the forbidden characters are checked. validate_batch_names already rejects control
 * characters, surrounding whitespace is trimmed before this point, and a leading '-' is not
 * at the start of the document name.
 *
 * @param names The batch names, already trimmed.
 * @param label The parameter the names came from, shown in error messages.
 */
def validate_batch_names_for_documents(names, String label) {
    names.each { name ->
        if (name == null) {
            return
        }
        def n = name.toString()
        def found = forbidden_document_name_chars(n)
        if (found) {
            error "Parameter `${label}` contains a batch name with characters that cannot be used in a " +
                  "Skyline document name: ${found.join(' ')} (batch name: \"${n}\").\n" +
                  "  The batch name becomes part of the document name (`<document_name>_<batch>.sky.zip`), " +
                  "which is written by Skyline, a Windows program, from shell scripts.\n" +
                  "  Spaces are allowed, but none of: ${document_name_forbidden_chars().toList().join(' ')}"
        }
    }
}

/**
 * Validate the base name of the Skyline document (params.skyline.document_name, or the PDC
 * study name that replaces the default on PDC runs).
 *
 * The name becomes the start of file names (`<name>.sky.zip`, `<name>_diann_lib.blib`,
 * `<name>_qc_report.html`), is written into the task scripts inside quotes, and is passed
 * to Skyline, a Windows program run under wine. Spaces are fine, as is most punctuation.
 * Like validate_batch_names, this rejects only the shapes that cannot produce a document,
 * so that they stop the run before the first task instead of deep inside a Skyline step,
 * and it never rewrites the name. A null or empty name is left alone.
 *
 * This is the single startup check on the document name: any further rule about what the
 * name may be (reserved names, suffixes) belongs here.
 *
 * @param name The document base name.
 * @param label The parameter the name came from, shown in error messages.
 */
def validate_document_name(name, String label) {
    if (name == null || name.toString().isEmpty()) {
        return
    }
    def n = name.toString()
    def explain = "\n  The document name becomes part of file names (e.g. `<name>.sky.zip`) that are written " +
                  "by Skyline, a Windows program, from shell scripts."

    if (n.any { Character.isISOControl(it as char) }) {
        error "Parameter `${label}` contains control characters (value: \"${n}\").${explain}"
    }
    def found = forbidden_document_name_chars(n)
    if (found) {
        error "Parameter `${label}` contains characters that cannot be used in a Skyline document name: " +
              "${found.join(' ')} (value: \"${n}\").${explain}\n" +
              "  Spaces are allowed, but none of: ${document_name_forbidden_chars().toList().join(' ')}"
    }
    if (Character.isWhitespace(n.charAt(0))) {
        // Skyline drops leading whitespace from the name of the .sky.zip it shares, so the
        // file the workflow expects is never written.
        error "Parameter `${label}` starts with whitespace (value: \"${n}\").${explain}\n" +
              "  Spaces inside the name are allowed, but it cannot start with one."
    }
    if (n.startsWith('-')) {
        // The file names are handed to command-line tools, which read a leading '-' as an option.
        error "Parameter `${label}` starts with '-' (value: \"${n}\").${explain}\n" +
              "  It cannot start with '-', which command-line tools read as an option."
    }
}

/**
 * Normalize a batch map (e.g. params.quant_spectra_dir given as a Map): trim surrounding
 * whitespace from every batch name and validate the result. Non-Map values pass through
 * untouched, so callers can hand this any accepted quant_spectra_dir shape.
 *
 * Must be applied once and the result shared by every consumer of the map. get_ms_files keys
 * its channels off these names and the Skyline document join matches on them, so trimming in
 * one place and not another would surface as a join mismatch rather than a clear error.
 *
 * @param value The configured parameter value.
 * @param label The parameter name shown in error messages.
 * @return The map with trimmed batch names, or the original value if it is not a Map.
 */
def normalize_batch_map(value, String label) {
    if (!(value instanceof Map)) {
        return value
    }
    def normalized = [:]
    value.each { k, v ->
        def name = k == null ? '' : k.toString().trim()
        if (name.isEmpty()) {
            error "Parameter `${label}` contains an empty batch name. Every batch must have a name."
        }
        if (normalized.containsKey(name)) {
            error "Parameter `${label}` contains the batch name '${name}' more than once. " +
                  "Batch names are compared after trimming surrounding whitespace, so " +
                  "'${name}' and ' ${name} ' are the same batch."
        }
        normalized[name] = v
    }
    validate_batch_names(normalized.keySet().toList(), label)
    return normalized
}

/**
 * Parse a batch file: a TSV with `file_name` and `batch` columns assigning each file to a
 * named batch. Blank lines are ignored so a trailing newline in a hand-edited file is not
 * an error. Short or partially-filled rows are reported with their line number instead of
 * failing with an IndexOutOfBoundsException.
 *
 * @param batch_file_path The configured path to the batch file.
 * @param label The parameter the path came from, shown in error messages.
 * @return A Map of file_name -> batch_name, in file order.
 */
def parse_batch_file(batch_file_path, String label = 'pdc.batch_file') {
    def f = resolve_user_path(batch_file_path, label)
    def lines = f.readLines()
    def data_lines = []
    lines.eachWithIndex { line, idx ->
        // idx is 0-based over all lines; report 1-based line numbers to the user.
        if (line != null && !line.trim().isEmpty()) {
            data_lines << [idx + 1, line]
        }
    }
    if (data_lines.size() < 2) {
        error "Parameter `${label}` points to a batch file with no data rows " +
              "(value: \"${batch_file_path}\"). It must have a header row and at least one data row."
    }

    def header = data_lines[0][1].split('\t')
    def file_name_idx = header.findIndexOf { it.trim() == 'file_name' }
    def batch_idx = header.findIndexOf { it.trim() == 'batch' }
    if (file_name_idx < 0 || batch_idx < 0) {
        error "Parameter `${label}` points to a batch file missing required columns " +
              "(value: \"${batch_file_path}\"). It must have both a 'file_name' and a 'batch' column, " +
              "found: [${header.collect{ it.trim() }.join(', ')}]."
    }
    def required_fields = Math.max(file_name_idx, batch_idx) + 1

    def batch_map = [:]
    data_lines.drop(1).each { entry ->
        def line_no = entry[0]
        def fields = entry[1].split('\t')
        if (fields.size() < required_fields) {
            error "Parameter `${label}`: line ${line_no} of \"${batch_file_path}\" has " +
                  "${fields.size()} column(s) but ${required_fields} are required.\n" +
                  "  Line: \"${entry[1]}\""
        }
        def fname = fields[file_name_idx].trim()
        def batch = fields[batch_idx].trim()
        if (fname.isEmpty()) {
            error "Parameter `${label}`: line ${line_no} of \"${batch_file_path}\" has an empty 'file_name'."
        }
        if (batch.isEmpty()) {
            error "Parameter `${label}`: line ${line_no} of \"${batch_file_path}\" has an empty 'batch' " +
                  "for file '${fname}'."
        }
        if (batch_map.containsKey(fname) && batch_map[fname] != batch) {
            error "Parameter `${label}`: file '${fname}' is assigned to more than one batch " +
                  "('${batch_map[fname]}' and '${batch}') in \"${batch_file_path}\"."
        }
        batch_map[fname] = batch
    }

    // .toList() first: values() is an unmodifiable view and Groovy's unique() mutates in place.
    validate_batch_names(batch_map.values().toList().unique(), label)
    return batch_map
}
