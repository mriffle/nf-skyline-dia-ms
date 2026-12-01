
include { get_total_file_sizes } from './utils.nf'
include { get_n_files } from './utils.nf'

/**
 * Join multiple MS files into a single string, skipping Bruker .d directories.
 *
 * @param ms_files MS file names. Can either be a single string or List.
 */
def join_ms_files(ms_files) {
    def ms_file_list = ms_files instanceof List ? ms_files : [ms_files]
    return ms_file_list.findAll { !it.toString().endsWith('.d') }
                       .collect { "'${it}'" }
                       .join(' ')
}

def generate_diann_output_file_stats_script(List ms_files, String report_name) {
    def command = """stat_files=()
[[ -f ${report_name}.tsv ]] && stat_files+=(${report_name}.tsv)
[[ -f ${report_name}.parquet ]] && stat_files+=(${report_name}.parquet)
[[ \${#stat_files[@]} -eq 1 ]] || \
    { echo "Expected exactly one match for precursor report, found \${#stat_files[@]}" >&2; exit 1; }

shopt -s nullglob
for f in ${join_ms_files(ms_files)} ${report_name}*.speclib *.quant ; do
    stat_files+=("\$f")
done
shopt -u nullglob

printf "%s\\n" "\${stat_files[@]}" | while IFS= read -r file; do
    md5sum "\$file" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\2\\t\\1/'
done | sort > hashes.txt
printf "%s\\n" "\${stat_files[@]}" | while IFS= read -r file; do
    stat -L --printf='%n\\t%s\\n' "\$file"
done | sort > sizes.txt

join -t\$'\\t' hashes.txt sizes.txt > output_file_stats.txt
    """
    return command
}

/**
 * The DIA-NN version named in the `images.diann` tag, as `[major, minor]`, or null when the
 * tag has no recognizable version (a locally built `diann:latest`, for example).
 *
 * `quay.io/protio/diann:1.8.1` gives [1, 8]; `...:I_agree_to_the_DiaNN_2.3.0_license` gives
 * [2, 3]. Use this only where nothing better is available at run time: a real script should
 * look at what DIA-NN wrote or at the type of the file it was given, which cannot be wrong
 * about the version that ran. (CARAFE_DIANN_SEARCH has its own parser inside its script
 * block; it is left alone because changing that block would repeat Carafe's search and
 * training on every resumed run.)
 */
def diann_image_version() {
    def image_tag = params.images.diann.toString().tokenize(':').last()
    def version_match = (image_tag =~ /(\d+)\.(\d+)/)
    if (version_match.find()) {
        return [version_match.group(1).toInteger(), version_match.group(2).toInteger()]
    }
    return null
}

/**
 * True when the DIA-NN image writes parquet reports and libraries: 1.9 and later (seen with
 * 1.9.2 and 2.3.0). DIA-NN 1.8.x writes TSV. A tag with no recognizable version counts as
 * a newer DIA-NN: the default image is the only 1.8 image in use, and it has a version tag.
 */
def diann_writes_parquet() {
    def version = diann_image_version()
    if (version == null) {
        return true
    }
    return !(version[0] < 1 || (version[0] == 1 && version[1] < 9))
}

/**
 * File names a DIA-NN search stub should emit for its precursor report and spectral library.
 *
 * DIA-NN 1.8.x writes a TSV report and a `.tsv.speclib`. Later versions (seen with 1.9.2 and
 * 2.3.0) write a parquet report and a `.parquet.skyline.speclib`. The real script blocks detect
 * which one DIA-NN produced. A stub has nothing to detect, so it goes by the version in the
 * `images.diann` tag (`diann_writes_parquet()`).
 *
 * @param output_report_name The base name of the report, e.g. 'quant'.
 * @return Map with the keys `report` and `speclib`.
 */
def diann_stub_output_names(String output_report_name) {
    if (!diann_writes_parquet()) {
        return [report: "${output_report_name}.tsv",
                speclib: "${output_report_name}.tsv.speclib"]
    }
    return [report: "${output_report_name}.parquet",
            speclib: "${output_report_name}.parquet.skyline.speclib"]
}

/**
 * Shell commands that stop the task when a `.quant` file a names-only DIA-NN step needs is
 * not in the task directory.
 *
 * DIANN_ASSEMBLE_LIBRARY and DIANN_SUMMARY give DIA-NN the MS file names without the files.
 * DIA-NN looks for `<MS file name>.quant` beside each name, and when one is missing it does
 * not fail: it tries to open the MS file, cannot, leaves that run out, and exits 0 (our
 * probes, DIA-NN 1.8.1, 1.9.2 and 2.3.0). The result would be a library or a report built
 * from fewer runs than the user gave, with nothing to show it. Used in script and stub.
 *
 * @param ms_file_names The MS file names, as given to DIA-NN with --f.
 */
def diann_quant_precheck_script(List ms_file_names) {
    def quant_names = ms_file_names.collect { "'${it}.quant'" }.join(' ')
    return """\
for quant_file in ${quant_names} ; do
    if [[ ! -e "\$quant_file" ]] ; then
        echo "The DIA-NN result '\$quant_file' of the per-file search is not in the task directory." \\
             "DIA-NN would not stop: it would leave that run out without an error." >&2
        exit 1
    fi
done
"""
}

/**
 * Shell commands that stop the task when DIA-NN's log shows that a names-only step did not
 * read every `.quant` file, the second of the two guards (see diann_quant_precheck_script).
 *
 * A healthy step prints `Reading quantification information: N files` and never tries to
 * load a run. The lines looked for are what DIA-NN 1.8.1, 1.9.2 and 2.3.0 print when a
 * `.quant` is missing or unusable: `Loading run`, `cannot load the file`, `failed to load
 * the following files`, `cannot read the .quant file` (worded slightly differently in each
 * version, hence the short pattern). DIA-NN's exit status is 0 in all of these cases.
 *
 * @param log_name Name of the file holding DIA-NN's standard output.
 * @param n_files  The number of MS file names given to DIA-NN.
 */
def diann_quant_postcheck_script(String log_name, int n_files) {
    return """\
if ! grep -q 'Reading quantification information: ${n_files} files' '${log_name}' ; then
    echo "DIA-NN did not report reading the .quant files of all ${n_files} runs" \\
         "(no 'Reading quantification information: ${n_files} files' line in its log)." \\
         "This check reads DIA-NN's log, so an option in diann.search_params that silences" \\
         "the log, such as --verbose 0, also causes it." >&2
    exit 1
fi
if grep -i -E 'Loading run|cannot load the file|failed to load the following files|cannot read the' '${log_name}' >&2 ; then
    echo "DIA-NN could not use the .quant file of at least one run (see the lines above) and" \\
         "tried to read the MS file, which this step does not have. Its exit status was 0," \\
         "but its output would be missing that run." >&2
    exit 1
fi
"""
}

/**
 * Shell commands that work out, from the file type of the empirical library DIANN_SUMMARY was
 * given, which DIA-NN wrote it and so what DIA-NN will write now. Sets:
 *
 *   summary_flags    extra DIA-NN flags (`--no-prot-inf` for a parquet library)
 *   summary_report   the report DIA-NN will write (report.parquet or report.tsv)
 *   summary_speclib  the Skyline speclib DIA-NN will write for a parquet library, else empty
 *   quant_report, quant_speclib   the names the step emits
 *
 * Decided at run time from the file, not from the image tag, and shared by script and stub,
 * so that a stub run tests the hand-off between the two halves of the search (as
 * blib_build_input_script does for BlibBuild).
 */
def diann_summary_names_script(String library_name) {
    return """\
library='${library_name}'
case "\$library" in
    *.parquet)
        # DIA-NN 1.9 and later
        summary_flags='--no-prot-inf'
        summary_report='report.parquet'
        summary_speclib="\${library}.skyline.speclib"
        quant_report='quant.parquet'
        quant_speclib='quant.parquet.skyline.speclib'
        ;;
    *.tsv.speclib)
        # DIA-NN 1.8.x
        summary_flags=''
        summary_report='report.tsv'
        summary_speclib=''
        quant_report='quant.tsv'
        quant_speclib='quant.tsv.speclib'
        ;;
    *)
        echo "Unrecognized DIA-NN empirical library name: '\$library'." \\
             "Expected '*.parquet' (DIA-NN 1.9 and later) or '*.tsv.speclib' (DIA-NN 1.8.x)." >&2
        exit 1
        ;;
esac
"""
}

/**
 * A mass accuracy or scan window as it is written on the DIA-NN command line and in
 * calibration.tsv: a plain number without trailing zeros (`10`, `4.5`, `5`).
 *
 * There is one form on purpose. The values end up in the parameter string of every DIA-NN
 * task, and that string is part of what Nextflow's resume cache is keyed on. A user who copies
 * the values from a calibration.tsv into the parameters must get exactly the string the
 * calibrated run used, or the resumed run would repeat every search step.
 */
def format_diann_tolerance(value) {
    return new BigDecimal(value.toString()).stripTrailingZeros().toPlainString()
}

/**
 * The three DIA-NN flags that fix the mass accuracies and the scan window:
 * `--mass-acc <MS2 ppm> --mass-acc-ms1 <MS1 ppm> --window <scans>`.
 *
 * Every DIA-NN step of a search gets the same three values. DIA-NN's author: "it is strongly
 * recommended to only reuse .quant files when both mass accuracies and the scan window are
 * fixed to some values (non-zero), otherwise DIA-NN will perform optimisation of these yet
 * again using the first run for which a .quant file has not been found" (README,
 * https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md, read 2026-11-30). All three are
 * always passed together: DIA-NN with only one or two of them set was never tested here.
 * See docs/source/diann_design.rst.
 */
def diann_tolerance_flags(mass_acc, mass_acc_ms1, scan_window) {
    return "--mass-acc ${format_diann_tolerance(mass_acc)} " +
           "--mass-acc-ms1 ${format_diann_tolerance(mass_acc_ms1)} " +
           "--window ${format_diann_tolerance(scan_window)}"
}

/**
 * Shell commands that read DIA-NN's log of one file and write that file's calibration record.
 *
 * The parser is the shell function in modules/diann_calibration_parser.sh. It is kept in a
 * file of its own so that test-resources/check-calibration-parser.sh can run it on saved
 * DIA-NN logs: a stub run never produces a real log.
 *
 * @param log_name    Name of the file holding DIA-NN's standard output.
 * @param ms_file_name Name of the MS file, as it should appear in the record.
 * @param record_name Name of the one-line, tab-separated file to write.
 */
def diann_calibration_parse_script(String log_name, String ms_file_name, String record_name) {
    def parser = file("${moduleDir}/diann_calibration_parser.sh").text
    return """\
${parser}
parse_diann_calibration_log '${log_name}' '${ms_file_name}' > '${record_name}'
"""
}

process DIANN_BUILD_LIB {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    label 'process_high'
    container params.images.diann
    cache 'deep' // base this on file content

    input:
        path fasta_file
        val lib_build_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${fasta_file.baseName}.predicted.speclib"), emit: speclib

    // `--out-lib ${fasta_file.baseName}.speclib` below is not quoted, and is left that way on
    // purpose. DIA-NN joins its arguments back into one string, so a FASTA name with a space
    // still gives the right library name (real runs, DIA-NN 1.8.1 and 2.3.0). Quoting it
    // would change this script, and Nextflow would then repeat library prediction and the
    // whole search for anyone resuming a run that was started before the change.
    script:
        """
        diann --fasta ${fasta_file} \
            --threads ${task.cpus} \
            ${lib_build_params} \
            --predictor --gen-spec-lib --fasta-search --out-lib ${fasta_file.baseName}.speclib \
            > >(tee "predict_lib.stdout") 2> >(tee "predict_lib.stderr" >&2)
        """

    stub:
        """
        touch "${fasta_file.baseName}.predicted.speclib" predict_lib_stub.stderr
        echo "lib_build_params: ${lib_build_params}" > predict_lib_stub.stdout
        """
}

process DIANN_SEARCH {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    label 'process_high_constant'
    container params.images.diann
    stageInMode {
        if (!params.use_vendor_raw) return 'symlink'
        if (params.vendor_raw_copy) return 'copy'
        def staged = ms_files instanceof Collection ? ms_files : [ms_files]
        staged.any { it.name.endsWith('.d') } ? 'symlink' : 'link'
    }
    cache 'lenient'

    input:
        path ms_files
        path fasta_file
        path spectral_library
        val output_report_name
        val diann_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${output_report_name}*.speclib"), emit: speclib
        path("${output_report_name}.{parquet,tsv}"), emit: precursor_report
        path("*.quant"), emit: quant_files
        path("diann_version.txt"), emit: version
        path("output_file_stats.txt"), emit: output_file_stats

    script:

        /*
         * dia-nn will produce different results if the order of the input files is different
         * sort the files to ensure they are in the same order in every run
         */
        sorted_ms_files = ms_files.toList().sort { a, b -> a.toString() <=> b.toString() }

        ms_file_args = "--f '${sorted_ms_files.join('\' --f \'')}'"

        """
        diann ${ms_file_args} \
            --threads ${task.cpus} \
            --fasta ${fasta_file} \
            --lib ${spectral_library} \
            --gen-spec-lib --reanalyse \
            ${diann_params} \
            > >(tee "diann.stdout") 2> >(tee "diann.stderr" >&2)

        # DiaNN does weird things with output file names depending on the version
        # Instead of specifying them as options to DiaNN we will rename the default output files manually
        if [[ -f report.tsv && -f lib.tsv.speclib ]] ; then
            mv -nv report.tsv ${output_report_name}.tsv
            mv -nv lib.tsv.speclib ${output_report_name}.tsv.speclib
        elif [[ -f report.parquet && -f report-lib.parquet.skyline.speclib ]] ; then
            mv -nv report.parquet ${output_report_name}.parquet
            mv -nv report-lib.parquet.skyline.speclib ${output_report_name}.parquet.skyline.speclib
        else
            echo "Missing DiaNN precursor report and/or speclib!" >&2
            exit 1
        fi

        diann_version=\$(awk 'NR > 2 { exit } match(\$0, /[0-9]+(\\.[0-9]+)+/) { print substr(\$0, RSTART, RLENGTH); exit }' diann.stdout)
        echo "diann_version=\${diann_version:-unknown}" > diann_version.txt
        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """

    stub:
        def stub_names = diann_stub_output_names(output_report_name)
        """
        touch ${stub_names.speclib} ${stub_names.report} stub.quant
        touch stub.stderr stub.stdout
        echo "diann_version=stub" > diann_version.txt

        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """
}

process CARAFE_DIANN_SEARCH {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    label 'process_high'
    container params.images.diann
    cache 'lenient'

    input:
        path ms_files
        path fasta_file
        path spectral_library
        val output_report_name
        val diann_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${output_report_name}.{parquet,tsv}"), emit: precursor_report
        path("output_file_stats.txt"), emit: output_file_stats

    script:

        /*
         * dia-nn will produce different results if the order of the input files is different
         * sort the files to ensure they are in the same order in every run
         */
        sorted_ms_files = ms_files.toList().sort { a, b -> a.toString() <=> b.toString() }

        ms_file_args = "--f '${sorted_ms_files.join('\' --f \'')}'"

        /*
         * Parse version from container image tag (e.g., "quay.io/protio/diann:1.8.1" -> "1.8.1")
         * Include --export-quant for version >= 2.0.0, or by default if version cannot be parsed
         */
        def imageTag = params.images.diann.tokenize(':').last()
        def versionParts = imageTag.tokenize('.')
        def major = versionParts[0]?.isInteger() ? versionParts[0].toInteger() : null
        def exportQuantParam = (major == null || major >= 2) ? "--export-quant" : ""

        """
        diann ${ms_file_args} \
            --threads ${task.cpus} \
            --fasta ${fasta_file} \
            --lib ${spectral_library} \
            --gen-spec-lib --reanalyse \
            ${diann_params} \
            ${exportQuantParam} \
            > >(tee "diann.stdout") 2> >(tee "diann.stderr" >&2)

        # DiaNN does weird things with output file names depending on the version
        # Instead of specifying them as options to DiaNN we will rename the default output files manually
        if [[ -f report.tsv ]] ; then
            mv -nv report.tsv ${output_report_name}.tsv
        elif [[ -f report.parquet ]] ; then
            mv -nv report.parquet ${output_report_name}.parquet
        else
            echo "Missing DiaNN precursor report and/or speclib!" >&2
            exit 1
        fi

        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """

    stub:
        def stub_names = diann_stub_output_names(output_report_name)
        """
        touch ${stub_names.speclib} ${stub_names.report} stub.quant
        touch stub.stderr
        echo "diann_params: ${diann_params}" > stub.stdout

        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """
}

// One DIA-NN run on one file, with the mass accuracies and scan window left on automatic, to
// learn what DIA-NN chooses for that file. Only run when a tolerance of the search is unset
// (subworkflows/diann/calibrate.nf); the .quant file it writes is not kept.
//
// The command is the per-file search command without any tolerance flag, the one form of an
// automatic run that was tested. The values are read from DIA-NN's log, as its README tells
// users to do ("it prints its recommendations"); 2.x READMEs name the lines: "Optimised mass
// accuracy" and "Recommended MS1 mass accuracy". When DIA-NN cannot calibrate a file it still
// exits 0, so the task succeeds and records the file as unusable. Which log lines mark a file
// as unusable is in the header of modules/diann_calibration_parser.sh.
//
// Standard output goes through a pipe to `tee`, not through `> >(tee ...)` as in the other
// DIA-NN steps: the script reads the log straight after DIA-NN exits, and bash does not wait
// for a process substitution to finish writing.
//
// See docs/source/diann_design.rst.
process DIANN_CALIBRATE {
    publishDir path: { "${params.output_directories.diann}/${publish_subdir}" },
               failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr}'
    cpus   8
    memory { Math.max(16.0, ((ms_file.size() + spectral_library.size()) / (1024 ** 3)) * 2.0).GB }
    time   { 4.h * task.attempt }
    container params.images.diann
    stageInMode {
        if (!params.use_vendor_raw) return 'symlink'
        if (params.vendor_raw_copy) return 'copy'
        ms_file.name.endsWith('.d') ? 'symlink' : 'link'
    }
    cache 'lenient'

    input:
        path ms_file
        path fasta_file
        path spectral_library
        val diann_params
        val publish_subdir

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("*.calibration.tsv"), emit: calibration

    script:
        """
        diann --f ${ms_file} \
              --fasta ${fasta_file} \
              --lib ${spectral_library} \
              --threads ${task.cpus} \
              ${diann_params} \
            2> >(tee "${ms_file.baseName}.stderr" >&2) | tee "${ms_file.baseName}.stdout"

        ${diann_calibration_parse_script("${ms_file.baseName}.stdout", ms_file.name, "${ms_file.baseName}.calibration.tsv")}
        """

    // Fixed values, so that the arithmetic done on them shows in the flags of the later
    // steps. A file whose name contains `nocal` is recorded as one DIA-NN could not
    // calibrate, which is how the stub configs reach the fallback rounds.
    stub:
        def unusable = ms_file.name.contains('nocal')
        """
        touch "${ms_file.baseName}.stderr"
        echo "diann_params: ${diann_params}" > "${ms_file.baseName}.stdout"
        if ${unusable} ; then
            printf '%s\\tunusable\\t\\t\\t\\t%s\\n' "${ms_file.name}" "stub: the file name contains nocal" \
                > "${ms_file.baseName}.calibration.tsv"
        else
            printf '%s\\tusable\\t14.6\\t4.3\\t7\\t\\n' "${ms_file.name}" > "${ms_file.baseName}.calibration.tsv"
        fi
        """
}

// The per-file DIA-NN search: one MS file against one library, with fixed mass accuracies
// and scan window, writing `<MS file name>.quant`. It is one command used in two places, and
// is included under two names so that the two uses can be told apart and configured apart:
//
//   DIANN_FIRST_PASS   the search against the starting library (predicted, user or Carafe)
//   DIANN_SECOND_PASS  the search against the empirical library, with match-between-runs off
//
// `withName: DIANN_FIRST_PASS` and `withName: DIANN_SECOND_PASS` in a config each select only
// their own tasks; `withName: DIANN_FILE_SEARCH`, this definition's own name, selects both
// (Nextflow 24.10.5, 25.10.4 and 26.04.0). One definition, so the two scripts cannot drift
// apart. Until 2026-12 this process was called DIANN_QUANT.
//
// `publish_subdir` is the directory under the DIA-NN results this use publishes to ('' for
// the top level). `hash_ms_file` makes the task record the MS file's name, md5 and size, in
// the format of output_file_stats.txt, for file_checksums.tsv: the steps that used to hash
// the MS files no longer have them. It is set for the second pass only, so each file is
// hashed once. A Bruker .d directory is skipped, as it always was. The record is not
// published.
//
// See docs/source/diann_design.rst.
process DIANN_FILE_SEARCH {
    publishDir path: { publish_subdir ? "${params.output_directories.diann}/${publish_subdir}" : params.output_directories.diann },
               failOnError: true, mode: 'copy', pattern: '*.{stdout,stderr,quant}'
    cpus   8
    memory { Math.max(16.0, ((ms_file.size() + spectral_library.size()) / (1024 ** 3)) * 2.0).GB }
    time   { 4.h * task.attempt }
    container params.images.diann
    stageInMode {
        if (!params.use_vendor_raw) return 'symlink'
        if (params.vendor_raw_copy) return 'copy'
        ms_file.name.endsWith('.d') ? 'symlink' : 'link'
    }
    cache 'lenient'

    input:
        path ms_file
        path fasta_file
        path spectral_library
        val diann_params
        val publish_subdir
        val hash_ms_file

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("*.quant"), emit: quant_file
        path("*.ms_file_stats.txt"), emit: ms_file_stats

    script:
        """
        diann --f ${ms_file} \
              --fasta ${fasta_file} \
              --lib ${spectral_library} \
              --threads ${task.cpus} \
              ${diann_params} \
            > >(tee "${ms_file.baseName}.stdout") 2> >(tee "${ms_file.baseName}.stderr" >&2)

        if [[ "${hash_ms_file}" == "true" && "${ms_file.name}" != *.d ]] ; then
            ms_file_md5=\$(md5sum < ${ms_file} | cut -d' ' -f1)
            ms_file_size=\$(stat -L --printf='%s' ${ms_file})
            printf '%s\\t%s\\t%s\\n' "${ms_file.name}" "\$ms_file_md5" "\$ms_file_size" \
                > "${ms_file.baseName}.ms_file_stats.txt"
        else
            : > "${ms_file.baseName}.ms_file_stats.txt"
        fi
        """

    // DIA-NN names its result after the whole MS file name (a.mzML.quant), and the steps
    // that read the results look for exactly that name, so the stub must write it too.
    // A file whose name contains `stubfail` makes the stub fail, which is how
    // test-diann-task-failure.config checks that a failed task ends the run.
    stub:
        def fail = ms_file.name.contains('stubfail')
        """
        if ${fail} ; then
            echo "stub: the file name contains stubfail" >&2
            exit 1
        fi
        touch "${ms_file.name}.quant" "${ms_file.baseName}.stderr"
        echo "diann_params: ${diann_params}" > "${ms_file.baseName}.stdout"

        if [[ "${hash_ms_file}" == "true" && "${ms_file.name}" != *.d ]] ; then
            ms_file_md5=\$(md5sum < ${ms_file} | cut -d' ' -f1)
            ms_file_size=\$(stat -L --printf='%s' ${ms_file})
            printf '%s\\t%s\\t%s\\n' "${ms_file.name}" "\$ms_file_md5" "\$ms_file_size" \
                > "${ms_file.baseName}.ms_file_stats.txt"
        else
            : > "${ms_file.baseName}.ms_file_stats.txt"
        fi
        """
}

// Builds the empirical library of a search from the first-pass results of every file.
//
// It gets the MS file NAMES, not the files. DIA-NN's author, on this step of his recipe for
// running DIA-NN on a cluster: "No access to the raw data is required, if DIA-NN is supplied
// with the --rt-profiling command, which I strongly recommend", and the listed files "don't
// need to be accessible, these file names are only used to infer .quant files file names"
// (https://github.com/bigbio/quantms/issues/164). Ours: it also holds with --id-profiling,
// on DIA-NN 1.8.1 and 2.3.0. So no MS file is staged here (and there is no stageInMode),
// which is what lets this step run on a small machine however many files there are.
//
// Because DIA-NN does not fail when a .quant file is missing, the script checks before
// DIA-NN runs that every one is there, and afterwards that DIA-NN read them all
// (diann_quant_precheck_script, diann_quant_postcheck_script).
//
// No --reanalyse: this step only makes the library. `--direct-quant` is passed to versions
// that write parquet. That is our choice, not the author's: it makes the library
// byte-identical to the one DIA-NN's built-in match-between-runs writes (2.3.0); it skips
// QuantUMS training, which nothing downstream uses, since Skyline does the quantification.
// DIA-NN 1.8.1 does not know the option.
//
// The file names are sorted, here and in the channel that supplies them: DIA-NN's author
// says the order of the runs affects library creation from DIA data
// (https://github.com/vdemichev/DiaNN/issues/914), and an unstable order would also make a
// resumed run repeat this step.
//
// DIA-NN 2.3.0 prints "WARNING: it is strongly recommended to enable MBR when analysing with
// a large library" here. That is expected: the second pass is a separate step.
//
// Emits the library as <output_name>.tsv.speclib (1.8.x) or <output_name>.parquet (later),
// and DIA-NN's report of this step as <output_name>_report.tsv or .parquet; told apart by
// which library DIA-NN wrote (1.9.2 writes both report.tsv and report.parquet).
//
// See docs/source/diann_design.rst.
process DIANN_ASSEMBLE_LIBRARY {
    publishDir path: { "${params.output_directories.diann}/${publish_subdir}" },
               failOnError: true, mode: 'copy'
    // This step and DIANN_SUMMARY read only the .quant files and the library. Measured on
    // six files with a 3.1-million-precursor starting library: at most 3 GB and 5 cores
    // here, under 0.8 GB and 5 cores in the summary. DIA-NN's author on steps like these:
    // "the time-limiting steps are raw data load from disk, NN training, etc - in this case
    // instances with may cores make little sense" (the typo is his;
    // https://github.com/vdemichev/DiaNN/issues/1669). Their memory with hundreds of files
    // has not been measured, hence the multiplication by the attempt number.
    cpus   8
    memory { (Math.max(16.0, ((spectral_library.size() + get_total_file_sizes(quant_files)) / (1024 ** 3)) * 2.0) * task.attempt).GB }
    time   { 4.h * task.attempt }
    container params.images.diann
    cache 'lenient'

    input:
        val ms_file_names
        path quant_files
        path fasta_file
        path spectral_library
        val output_name
        val diann_params
        val publish_subdir

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${output_name}.{tsv.speclib,parquet}"), emit: library
        path("${output_name}_report.{tsv,parquet}"), emit: report

    script:
        def sorted_names = (ms_file_names as List).collect { it.toString() }.sort()
        def ms_file_args = sorted_names.collect { "--f '${it}'" }.join(' ')
        def direct_quant = diann_writes_parquet() ? '--direct-quant' : ''
        """
        ${diann_quant_precheck_script(sorted_names)}

        diann ${ms_file_args} \
            --threads ${task.cpus} \
            --fasta ${fasta_file} \
            --lib ${spectral_library} \
            --use-quant --gen-spec-lib \
            ${diann_params} ${direct_quant} \
            2> >(tee "assemble_library.stderr" >&2) | tee "assemble_library.stdout"

        ${diann_quant_postcheck_script('assemble_library.stdout', sorted_names.size())}

        if [[ -f report-lib.parquet ]] ; then
            mv -nv report-lib.parquet "${output_name}.parquet"
            mv -nv report.parquet "${output_name}_report.parquet"
        elif [[ -f lib.tsv.speclib ]] ; then
            mv -nv lib.tsv.speclib "${output_name}.tsv.speclib"
            mv -nv report.tsv "${output_name}_report.tsv"
        else
            echo "DIA-NN did not write an empirical library (report-lib.parquet or lib.tsv.speclib)." >&2
            exit 1
        fi
        """

    stub:
        def sorted_names = (ms_file_names as List).collect { it.toString() }.sort()
        def extension = diann_writes_parquet() ? 'parquet' : 'tsv'
        def library = diann_writes_parquet() ? "${output_name}.parquet" : "${output_name}.tsv.speclib"
        """
        ${diann_quant_precheck_script(sorted_names)}

        touch "${library}" "${output_name}_report.${extension}" assemble_library.stderr
        echo "diann_params: ${diann_params}" > assemble_library.stdout
        echo "ms_file_names: ${sorted_names.join(' | ')}" >> assemble_library.stdout
        """
}

// The last DIA-NN step of a search: reads the second-pass .quant files of every file and
// writes the report, which with the library's speclib is what BlibBuild turns into the
// library for Skyline.
//
// Names only, as DIANN_ASSEMBLE_LIBRARY, and with the same two guards. DIA-NN's author on
// this step: "referencing all raw files (don't need to be present on the PC) with --f"
// (https://github.com/vdemichev/DiaNN/discussions/1414).
//
// No --reanalyse and no --gen-spec-lib. The report is paired with the speclib of the
// library that was searched, never with one generated here: BlibBuild fails with "could not
// find precursorId" when a single-pass report is paired with a library made in that same
// step (our finding). For a parquet library DIA-NN writes <library>.skyline.speclib whenever
// it loads it, and that file is emitted; for a 1.8.x library the .tsv.speclib that was
// searched is copied (`cp -L`: the staged file is a symlink).
//
// `--no-prot-inf` is passed for a parquet library. Ours entirely: with it the report is
// byte-identical to the one built-in match-between-runs writes on DIA-NN 2.3.0. On 1.8.1
// protein inference stays on; the author says it happens at this final step there
// (https://github.com/bigbio/quantms/issues/164). Which case applies is read from the type
// of the library file at run time (diann_summary_names_script), not from the image tag.
//
// DIA-NN 2.3.0 prints "WARNING: FASTA is provided while protein inference is disabled" here.
// That is expected.
//
// See docs/source/diann_design.rst.
process DIANN_SUMMARY {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    cpus   8
    memory { (Math.max(16.0, ((spectral_library.size() + get_total_file_sizes(quant_files)) / (1024 ** 3)) * 2.0) * task.attempt).GB }
    time   { 4.h * task.attempt }
    container params.images.diann
    cache 'lenient'

    input:
        val ms_file_names
        path quant_files
        path fasta_file
        path spectral_library
        val diann_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("quant.{tsv.speclib,parquet.skyline.speclib}"), emit: speclib
        path("quant.{parquet,tsv}"), emit: precursor_report
        path("diann_version.txt"), emit: version
        path("output_file_stats.txt"), emit: output_file_stats

    script:
        def sorted_names = (ms_file_names as List).collect { it.toString() }.sort()
        def ms_file_args = sorted_names.collect { "--f '${it}'" }.join(' ')
        """
        ${diann_quant_precheck_script(sorted_names)}
        ${diann_summary_names_script(spectral_library.name)}

        diann ${ms_file_args} \
            --threads ${task.cpus} \
            --fasta ${fasta_file} \
            --lib ${spectral_library} \
            --use-quant \
            ${diann_params} \$summary_flags \
            2> >(tee "diann.stderr" >&2) | tee "diann.stdout"

        ${diann_quant_postcheck_script('diann.stdout', sorted_names.size())}

        mv -nv "\$summary_report" "\$quant_report"
        if [[ -n "\$summary_speclib" ]] ; then
            mv -nv "\$summary_speclib" "\$quant_speclib"
        else
            cp -Lv "\$library" "\$quant_speclib"
        fi

        diann_version=\$(awk 'NR > 2 { exit } match(\$0, /[0-9]+(\\.[0-9]+)+/) { print substr(\$0, RSTART, RLENGTH); exit }' diann.stdout)
        echo "diann_version=\${diann_version:-unknown}" > diann_version.txt
        ${generate_diann_output_file_stats_script([], 'quant')}
        """

    // The stub goes by the library file it was given, as the script does, so that a stub run
    // fails if the assemble step and this one disagree about the library's name.
    stub:
        def sorted_names = (ms_file_names as List).collect { it.toString() }.sort()
        """
        ${diann_quant_precheck_script(sorted_names)}
        ${diann_summary_names_script(spectral_library.name)}

        touch "\$quant_report" stub.stderr
        if [[ -n "\$summary_speclib" ]] ; then
            touch "\$quant_speclib"
        else
            cp -Lv "\$library" "\$quant_speclib"
        fi
        echo "diann_params: ${diann_params} \$summary_flags" > stub.stdout
        echo "ms_file_names: ${sorted_names.join(' | ')}" >> stub.stdout
        echo "diann_version=stub" > diann_version.txt

        ${generate_diann_output_file_stats_script([], 'quant')}
        """
}


process DIANN_MBR {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    cpus   32
    memory { Math.max(32.0, (get_total_file_sizes(ms_files) / (1024 ** 3)) * 2.0).GB }
    time   { 15.m * get_n_files(ms_files) }
    container params.images.diann
    stageInMode {
        if (!params.use_vendor_raw) return 'symlink'
        if (params.vendor_raw_copy) return 'copy'
        def staged = ms_files instanceof Collection ? ms_files : [ms_files]
        staged.any { it.name.endsWith('.d') } ? 'symlink' : 'link'
    }
    cache 'lenient'

    input:
        path ms_files
        path quant_files
        path fasta_file
        path spectral_library
        val output_report_name
        val diann_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${output_report_name}*.speclib"), emit: speclib
        path("${output_report_name}.{parquet,tsv}"), emit: precursor_report
        path("diann_version.txt"), emit: version
        path("output_file_stats.txt"), emit: output_file_stats

    script:
        /*
         * dia-nn will produce different results if the order of the input files is different
         * sort the files to ensure they are in the same order in every run
         */
        sorted_ms_files = ms_files.toList().sort { a, b -> a.toString() <=> b.toString() }

        ms_file_args = "--f '${sorted_ms_files.join('\' --f \'')}'"

        """
        diann ${ms_file_args} \
            --threads ${task.cpus} \
            --fasta ${fasta_file} \
            --lib ${spectral_library} \
            --use-quant --gen-spec-lib --reanalyse \
            ${diann_params} \
            > >(tee "diann.stdout") 2> >(tee "diann.stderr" >&2)

        # DiaNN does weird things with output file names depending on the version
        # Instead of specifying them as options to DiaNN we will rename the default output files manually
        if [[ -f report.tsv && -f lib.tsv.speclib ]] ; then
            mv -nv report.tsv ${output_report_name}.tsv
            mv -nv lib.tsv.speclib ${output_report_name}.tsv.speclib
        elif [[ -f report.parquet && -f report-lib.parquet.skyline.speclib ]] ; then
            mv -nv report.parquet ${output_report_name}.parquet
            mv -nv report-lib.parquet.skyline.speclib ${output_report_name}.parquet.skyline.speclib
        else
            echo "Missing DiaNN precursor report and/or speclib!" >&2
            exit 1
        fi

        diann_version=\$(awk 'NR > 2 { exit } match(\$0, /[0-9]+(\\.[0-9]+)+/) { print substr(\$0, RSTART, RLENGTH); exit }' diann.stdout)
        echo "diann_version=\${diann_version:-unknown}" > diann_version.txt
        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """

    stub:
        def stub_names = diann_stub_output_names(output_report_name)
        """
        touch ${stub_names.speclib} ${stub_names.report}
        touch stub.stderr
        echo "diann_params: ${diann_params}" > stub.stdout
        echo "diann_version=stub" > diann_version.txt

        ${generate_diann_output_file_stats_script(ms_files.toList(), output_report_name)}
        """
}

def get_blib_name() {
    if( params.skyline.document_name != null ){
        return "${params.skyline.document_name}_diann_lib.blib"
    }
    return 'lib.blib'
}

/**
 * Shell commands that give the DIA-NN speclib and precursor report the file names BlibBuild
 * pairs up, and set the shell variable `blib_build_input` to the file to pass to BlibBuild.
 *
 * BlibBuild is given only the speclib. It derives the name of the precursor report it also
 * needs from the speclib's file name:
 *
 *   <name>-lib.parquet.skyline.speclib  ->  <name>.parquet       (DIA-NN 2.x)
 *   <name>-lib.tsv.speclib              ->  <name>-report.tsv    (DIA-NN 1.8.x)
 *
 * The search steps publish `<name>.parquet.skyline.speclib` + `<name>.parquet` for DIA-NN 2.x
 * (and 1.9.2, which uses the same names) and `<name>.tsv.speclib` + `<name>.tsv` for DIA-NN
 * 1.8.x, so the staged copies are renamed
 * here. Used by both the script and the stub of BLIB_BUILD_LIBRARY so that stub runs exercise
 * the same file handling as real runs.
 */
def blib_build_input_script(speclib, precursor_report) {
    return """\
speclib='${speclib}'
precursor_report='${precursor_report}'
case "\$speclib" in
    *.parquet.skyline.speclib)
        # DIA-NN 2.x
        blib_build_input="\${speclib%.parquet.skyline.speclib}-lib.parquet.skyline.speclib"
        expected_report="\${speclib%.parquet.skyline.speclib}.parquet"
        ;;
    *.tsv.speclib)
        # DIA-NN 1.8.x
        blib_build_input="\${speclib%.tsv.speclib}-lib.tsv.speclib"
        expected_report="\${speclib%.tsv.speclib}-report.tsv"
        ;;
    *)
        echo "Unrecognized DIA-NN spectral library name: '\$speclib'." \
             "Expected '*.parquet.skyline.speclib' (DIA-NN 2.x) or '*.tsv.speclib' (DIA-NN 1.8.x)." >&2
        exit 1
        ;;
esac
mv -v "\$speclib" "\$blib_build_input"
if [[ "\$precursor_report" != "\$expected_report" ]] ; then
    mv -v "\$precursor_report" "\$expected_report"
fi
"""
}

process BLIB_BUILD_LIBRARY {
    publishDir params.output_directories.diann, failOnError: true, mode: 'copy'
    cpus   2
    memory { Math.max(32.0, (precursor_report.size() / (1024 ** 3)) * 5 ).GB }
    time   { 2.h * task.attempt }
    label 'proteowizard'
    container params.images.proteowizard

    input:
        path speclib
        path precursor_report

    output:
        path { get_blib_name() }, emit: blib

    script:
        """
        # ensure the speclib and precursor report have filenames that will allow BlibBuild to match them
        ${blib_build_input_script(speclib, precursor_report)}

        wine BlibBuild "\$blib_build_input" "${get_blib_name()}"
        """

    stub:
        """
        ${blib_build_input_script(speclib, precursor_report)}

        touch "${get_blib_name()}"
        """
}
