#!/usr/bin/env bash
#
# Run the DIA-NN calibration log parser on saved DIA-NN logs and compare what it reads with
# what the logs say. A stub run never produces a real DIA-NN log, so this is the only
# automated test of the parser that DIANN_CALIBRATE pastes into its task script
# (modules/diann_calibration_parser.sh). It needs bash, sed, grep and tail; no Nextflow and
# no DIA-NN.
#
#   Usage: test-resources/check-calibration-parser.sh
#
# The logs in test-resources/diann-logs/ are real: the standard output of DIA-NN 1.8.1 and
# 2.3.0 searching one mzML file each, cut off after "Finished" (the citation list is left
# out). Two are ordinary runs. Four are runs against a 120-precursor library: two in which
# DIA-NN said it could not calibrate, and two in which it did not say so and printed values
# all the same. One is an ordinary narrow-window file for which DIA-NN 1.8.1 could not
# calibrate MS1 only. To add a case, add the log there and a line below.
#
# Exit status: 0 if every case gives the expected record, 1 otherwise.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../modules/diann_calibration_parser.sh
source "$here/../modules/diann_calibration_parser.sh"

not_calibrated='DIA-NN could not calibrate this file (too few confidently identified precursors)'
too_few='DIA-NN found too few confident identifications in this file to calibrate from'
failed=0

# check <log file> <expected status> <MS2 ppm> <MS1 ppm> <scan window> <note>
check() {
    local log="$here/diann-logs/$1" expected actual
    expected="$(printf 'the file.mzML\t%s\t%s\t%s\t%s\t%s' "$2" "$3" "$4" "$5" "$6")"
    actual="$(parse_diann_calibration_log "$log" 'the file.mzML')"
    if [[ "$actual" == "$expected" ]] ; then
        echo "ok    $1"
    else
        echo "FAIL  $1"
        echo "  expected: ${expected//$'\t'/ | }"
        echo "  actual:   ${actual//$'\t'/ | }"
        failed=1
    fi
}

# DIA-NN 1.8.1 prints decimals; 2.3.0 prints whole numbers.
check diann-1.8.1-calibrated.stdout      usable   20.6393 4.28304 5 ''
check diann-2.3.0-calibrated.stdout      usable   12      4       5 ''
# Both of these still print a "Scan window radius set to" line. It must not be used.
check diann-1.8.1-not-calibrated.stdout  unusable ''      ''      '' "$not_calibrated"
check diann-2.3.0-not-calibrated.stdout  unusable ''      ''      '' "$not_calibrated"
# Same library, other files: no "Cannot perform mass calibration" line. The 1.8.1 log has all
# three values (7.16193, 3.84002, 5, from 14 identifications); the 2.3.0 log has an MS2 value
# and a scan window. "Too few confident identifications" is what marks them.
check diann-1.8.1-too-few-identifications.stdout  unusable '' '' '' "$too_few"
check diann-2.3.0-too-few-identifications.stdout  unusable '' '' '' "$too_few"
# "Cannot perform MS1 mass calibration" alone does not make a file unusable (404
# identifications here; the MS1 value is the outlier of its set, which the median absorbs).
check diann-1.8.1-ms1-not-calibrated.stdout       usable   10.6309 17.5657 8 ''

# A log with none of the three lines (for example --verbose 0) is unusable too, and the
# record says which lines are missing.
empty_log="$(mktemp)"
trap 'rm -f "$empty_log"' EXIT
echo 'DIA-NN 2.3.0 Academia' > "$empty_log"
expected="$(printf 'x.raw\tunusable\t\t\t\tthe DIA-NN log has no line with: "Optimised mass accuracy" "Recommended MS1 mass accuracy setting" "Scan window radius set to"')"
actual="$(parse_diann_calibration_log "$empty_log" 'x.raw')"
if [[ "$actual" == "$expected" ]] ; then
    echo "ok    a log without the three lines"
else
    echo "FAIL  a log without the three lines"
    echo "  actual:   ${actual//$'\t'/ | }"
    failed=1
fi

if [[ "$failed" -ne 0 ]] ; then
    echo "The calibration log parser gave an unexpected record."
    exit 1
fi
echo "The calibration log parser read every saved log as expected."
