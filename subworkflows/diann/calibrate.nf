
// Fixed mass accuracies and scan window for one DIA-NN search.
//
// Every DIA-NN step of a search is given the same three values (--mass-acc, --mass-acc-ms1,
// --window). DIA-NN's author: "it is strongly recommended to only reuse .quant files when both
// mass accuracies and the scan window are fixed to some values (non-zero), otherwise DIA-NN
// will perform optimisation of these yet again using the first run for which a .quant file
// has not been found" (README, https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md). Left
// on automatic, each per-file task optimised for its own file and the multi-file step then
// optimised again on the alphabetically first file.
//
// A value the user set is used as it is. For the others this workflow does what the README
// tells users to do by hand: run DIA-NN on several acquisitions, see what it sets, and use an
// average. Our own choices, not the author's: the median rather than the mean, the largest
// files (to keep blanks and failed injections out), and skipping a file DIA-NN could not
// calibrate.
//
// A separate calibration step was chosen over the author's cheaper route (first pass with
// --individual-mass-acc --individual-windows, then read "Averaged recommended settings for
// this experiment" from the library step's log): with that route the first pass still runs
// with a different tolerance per file, and only the fixed-everywhere setup was shown to give
// the same output as a single DIA-NN job. The cost: the calibration files are searched twice,
// and no first-pass search starts until every file of the search has been converted.
//
// See docs/source/diann_design.rst.

include { DIANN_CALIBRATE } from "../../modules/diann"
include { DIANN_CALIBRATE as DIANN_CALIBRATE_ROUND_2 } from "../../modules/diann"
include { DIANN_CALIBRATE as DIANN_CALIBRATE_ROUND_3 } from "../../modules/diann"

include { diann_tolerance_flags } from "../../modules/diann"
include { format_diann_tolerance } from "../../modules/diann"
include { run_is_aborted } from "../../modules/utils.nf"
include { get_ms_input_size } from "../../modules/utils.nf"
include { diann_search_params_with_modifications } from "../../modules/modifications.nf"

/**
 * One record of a per-file calibration table written by DIANN_CALIBRATE:
 * file, status, mass_acc, mass_acc_ms1, scan_window, note (tab-separated, one line).
 */
def parse_calibration_record(String text) {
    def fields = text.readLines().find { it.trim() }?.split('\t', -1)
    if (fields == null || fields.size() < 6) {
        error "A DIA-NN calibration task wrote a record this workflow cannot read: '${text.trim()}'"
    }
    def usable = fields[1] == 'usable'
    return [
        file: fields[0],
        usable: usable,
        mass_acc: usable ? new BigDecimal(fields[2]) : null,
        mass_acc_ms1: usable ? new BigDecimal(fields[3]) : null,
        scan_window: usable ? new BigDecimal(fields[4]) : null,
        note: fields[5]
    ]
}

/**
 * The median of a list of numbers: the middle one, or the mean of the two middle ones.
 */
def median_of(List values) {
    def sorted = values.collect { new BigDecimal(it.toString()) }.sort()
    def middle = sorted.size().intdiv(2)
    if (sorted.size() % 2 == 1) {
        return sorted[middle]
    }
    return (sorted[middle - 1] + sorted[middle]).divide(new BigDecimal(2))
}

/**
 * Round half-up to a multiple of `step` (1 or 0.5), and never below one step: DIA-NN reads
 * a tolerance of 0 as "choose automatically", which is what the fixed values are there to
 * prevent.
 */
def round_to_step(BigDecimal value, BigDecimal step) {
    return value.divide(step).setScale(0, java.math.RoundingMode.HALF_UP).multiply(step).max(step)
}

/**
 * The files each calibration round is given, from the ranked files and the records of the
 * rounds before it. Round 1 takes the first `n_files`; each later round takes as many of the
 * next files as the round before it found unusable. One function, so that the rounds and
 * the summary cannot disagree about which files were handed out.
 *
 * @param files   The files of the search, in the order they are to be tried.
 * @param n_files `diann.calibration_n_files`.
 * @param earlier The record lists of the rounds already run, in order.
 */
def calibration_round_files(List files, int n_files, List earlier) {
    def start = 0
    def count = n_files
    earlier.each { records ->
        start += count
        count = records.count { !it.usable }
    }
    return files.drop(start).take(count)
}

/**
 * Turn the per-file calibration records of one search into the values that search uses.
 *
 * A value the user set is used unchanged. An unset one is the median over the usable files,
 * in one canonical form: MS2 mass accuracy rounded half-up to a whole ppm, MS1 to the nearest
 * 0.5 ppm, the scan window to a whole number. Finer rounding would be false precision for a
 * number that differs by several ppm between files, and would make a resumed run miss the
 * cache more often. Both rules are this workflow's, not DIA-NN's.
 *
 * @param records Per-file records, in the order the files were tried (largest first).
 * @param setup   Map: `values` (mass_acc, mass_acc_ms1, scan_window; null when unset),
 *                `params` (the parameter name of each), `search` (words naming the search).
 * @return Map with `flags` (the DIA-NN flags) and `table` (the text of calibration.tsv).
 */
def summarize_calibration(List records, Map setup) {
    def keys = ['mass_acc', 'mass_acc_ms1', 'scan_window']
    def steps = [mass_acc: new BigDecimal('1'), mass_acc_ms1: new BigDecimal('0.5'),
                 scan_window: new BigDecimal('1')]
    def usable = records.findAll { it.usable }
    def param_list = keys.collect { "`${setup.params[it]}`" }.join(', ')

    if (usable.isEmpty()) {
        error "DIA-NN could not calibrate any file of the ${setup.search}, so the mass accuracies " +
              "and scan window for it cannot be chosen automatically.\n" +
              "Files tried:\n" +
              records.collect { "  - ${it.file}: ${it.note}" }.join('\n') + "\n" +
              "Set ${param_list} to run this search without calibration.\n" +
              "A very small spectral library, or `--verbose 0` in `diann.search_params` " +
              "(calibration reads DIA-NN's log), also causes this."
    }

    def medians = keys.collectEntries { key -> [key, median_of(usable.collect { it[key] })] }
    def used = keys.collectEntries { key ->
        def user_value = setup.values[key]
        [key, format_diann_tolerance(user_value != null ? user_value : round_to_step(medians[key], steps[key]))]
    }
    def sources = keys.collect { key ->
        "${key}: ${setup.values[key] != null ? "set with ${setup.params[key]}" : 'calibrated'}"
    }.join('; ')

    def lines = []
    lines << "# Calibration of the ${setup.search}: the MS2 and MS1 mass accuracies (ppm) and the scan window"
    lines << "# DIA-NN chose for each calibration file, their median, and the values passed to every DIA-NN"
    lines << "# step of this search. Files are listed in the order they were tried: largest first when"
    lines << "# the search has more files than diann.calibration_n_files, by name when all were used."
    lines << ['file', 'status', 'mass_acc', 'mass_acc_ms1', 'scan_window', 'note'].join('\t')
    records.each { record ->
        lines << [record.file, record.usable ? 'usable' : 'unusable',
                  record.usable ? format_diann_tolerance(record.mass_acc) : '',
                  record.usable ? format_diann_tolerance(record.mass_acc_ms1) : '',
                  record.usable ? format_diann_tolerance(record.scan_window) : '',
                  record.note].join('\t')
    }
    lines << ["(median of ${usable.size()} usable file${usable.size() == 1 ? '' : 's'})", 'median',
              format_diann_tolerance(medians.mass_acc), format_diann_tolerance(medians.mass_acc_ms1),
              format_diann_tolerance(medians.scan_window), ''].join('\t')
    lines << ['(passed to DIA-NN)', 'used', used.mass_acc, used.mass_acc_ms1, used.scan_window,
              sources].join('\t')
    lines << "# To run this search again with the same values and no calibration, put these lines"
    lines << "# (without the #) inside params { } of the config file:"
    keys.each { lines << "#   ${setup.params[it]} = ${used[it]}" }

    return [flags: diann_tolerance_flags(used.mass_acc, used.mass_acc_ms1, used.scan_window),
            table: lines.join('\n') + '\n']
}

workflow diann_calibrate {
    take:
        ms_file_ch          // the MS files of this search
        fasta
        spectral_library    // the library this search uses
        setup               // Map: values, params, search (see summarize_calibration)
        publish_subdir      // directory under the DIA-NN results for the logs and calibration.tsv

    main:
        def user_values = setup.values
        def all_set = user_values.mass_acc != null && user_values.mass_acc_ms1 != null &&
                      user_values.scan_window != null

        if (all_set) {
            // Nothing to calibrate. A value channel, not Channel.of(): a queue channel with
            // one item would let the per-file search run on one file and then stop, without
            // an error.
            tolerance_flags = Channel.value(
                diann_tolerance_flags(user_values.mass_acc, user_values.mass_acc_ms1,
                                      user_values.scan_window))
        } else {
            def n_files = params.diann.calibration_n_files as Integer
            // As the search steps: diann.search_params and the modification options.
            def search_params = diann_search_params_with_modifications()

            // The files of this search, largest first. Sizes are known only once every file
            // has been downloaded and converted, so calibration starts after that. When the
            // search has no more files than are wanted, all of them are used and no size is
            // read. Each list is wrapped in a list because `combine` flattens its items.
            ranked_files = ms_file_ch.toList().map { files ->
                if (run_is_aborted()) {
                    return [[]]
                }
                def by_name = files.sort(false) { a, b -> a.name <=> b.name }
                if (by_name.size() <= n_files) {
                    return [by_name]
                }
                def sized = by_name.collect { [file: it, size: get_ms_input_size(it)] }
                return [sized.sort(false) { a, b -> b.size <=> a.size ?: a.file.name <=> b.file.name }
                             .collect { it.file }]
            }

            // Round 1: the N largest files.
            DIANN_CALIBRATE(
                ranked_files.flatMap { calibration_round_files(it[0], n_files, []) },
                fasta, spectral_library, search_params, publish_subdir
            )
            round_1 = DIANN_CALIBRATE.out.calibration
                .map { parse_calibration_record(it.text) }.toList().map { [it] }

            // Nextflow has no loops, so "replace an unusable file by the next-largest one" is
            // done in a fixed number of rounds. Round 2 takes as many of the next-largest
            // files as round 1 found unusable, round 3 the same for round 2. A round with
            // nothing to do emits no file and starts no task.
            //
            // A round's records are complete only if there is one for every file the round
            // was given. When a task anywhere in the run fails, Nextflow closes the channels
            // after it a moment before it marks the run as aborted, and under the `finish`
            // error strategy (not the default any more, but a configuration can set it) it
            // never marks it. `toList` then hands on whatever had arrived, possibly nothing. So each step below
            // counts the records first and does nothing when some are missing; asking
            // run_is_aborted() is not enough here.
            DIANN_CALIBRATE_ROUND_2(
                ranked_files.combine(round_1).flatMap { files, first ->
                    if (run_is_aborted() ||
                            first.size() != calibration_round_files(files, n_files, []).size()) {
                        return []
                    }
                    calibration_round_files(files, n_files, [first])
                },
                fasta, spectral_library, search_params, publish_subdir
            )
            round_2 = DIANN_CALIBRATE_ROUND_2.out.calibration
                .map { parse_calibration_record(it.text) }.toList().map { [it] }

            DIANN_CALIBRATE_ROUND_3(
                ranked_files.combine(round_1).combine(round_2).flatMap { files, first, second ->
                    if (run_is_aborted() ||
                            first.size() != calibration_round_files(files, n_files, []).size() ||
                            second.size() != calibration_round_files(files, n_files, [first]).size()) {
                        return []
                    }
                    calibration_round_files(files, n_files, [first, second])
                },
                fasta, spectral_library, search_params, publish_subdir
            )
            round_3 = DIANN_CALIBRATE_ROUND_3.out.calibration
                .map { parse_calibration_record(it.text) }.toList().map { [it] }

            // The medians over every usable file found. In a `map`, so that its error is
            // printed as written, and silent when the run is being stopped, where the lists
            // hold only what had arrived (SPECIFICATION.md, "Checks inside channels").
            //
            // When the records are incomplete this yields no flags at all (see the filter
            // below), never an empty flag string. Records are also incomplete in a run that
            // is not being stopped: a calibration task that failed under
            // `errorStrategy = 'ignore'` returns nothing and the run carries on. Nothing
            // here can tell the two cases apart (Nextflow's session flags are set too late
            // to rely on), so neither may let a search start: an empty string would run
            // every DIA-NN step of the search with no tolerance flag, which is the
            // behaviour the fixed values exist to prevent.
            calibration = ranked_files.combine(round_1).combine(round_2).combine(round_3)
                .map { files, first, second, third ->
                    def records = first + second + third
                    def complete =
                        first.size() == calibration_round_files(files, n_files, []).size() &&
                        second.size() == calibration_round_files(files, n_files, [first]).size() &&
                        third.size() == calibration_round_files(files, n_files, [first, second]).size()
                    if (run_is_aborted() || files.isEmpty() || !complete) {
                        return [flags: '', table: '']
                    }
                    // In the order the files were tried.
                    def position = [:]
                    files.eachWithIndex { file, index -> position[file.name] = index }
                    records = records.sort(false) { a, b ->
                        (position[a.file] ?: 0) <=> (position[b.file] ?: 0) }
                    summarize_calibration(records, setup)
                }.first()

            calibration
                .filter { it.table }
                .map { it.table }
                .collectFile(name: 'calibration.tsv',
                             storeDir: "${params.output_directories.diann}/${publish_subdir}")

            // No flags when calibration did not produce them: the value channel then stays
            // empty and no search task of this search is created.
            tolerance_flags = calibration.filter { it.flags }.map { it.flags }
        }

    emit:
        tolerance_flags     // value channel: '--mass-acc A --mass-acc-ms1 B --window W'
}
