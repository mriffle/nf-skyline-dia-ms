# Shell function that reads, from the log of one DIA-NN run on one MS file, the mass accuracies
# and scan window DIA-NN chose for that file. Bash; uses sed, grep and tail only.
#
# This file is not run on its own. DIANN_CALIBRATE (modules/diann.nf) pastes it into its task
# script, and test-resources/check-calibration-parser.sh sources it to run it on saved logs.
# It is kept apart from the process so that it can be tested without Nextflow and without
# DIA-NN: a stub run never sees a real DIA-NN log.
#
#   parse_diann_calibration_log <DIA-NN stdout log> <MS file name>
#
# prints one tab-separated line:
#
#   <MS file name>  usable    <MS2 ppm>  <MS1 ppm>  <scan window>  (empty)
#   <MS file name>  unusable  (empty)    (empty)    (empty)        <why>
#
# The three lines read (the wording is the same in DIA-NN 1.8.1 and 2.3.0; 1.8.1 prints
# decimals, 2.3.0 whole numbers for MS2):
#
#   Optimised mass accuracy: 12 ppm                      MS2, what --mass-acc takes
#   Recommended MS1 mass accuracy setting: 4 ppm         MS1, what --mass-acc-ms1 takes
#   Scan window radius set to 5                          what --window takes
#
# The last occurrence of each is used. A file is usable only if all three are there and the
# log has neither of these lines:
#
#   Cannot perform mass calibration, too few confidently identified precursors
#   Too few confident identifications, neural networks will not be used
#
# When DIA-NN cannot calibrate a file it still exits 0 and still prints a scan window, which
# is not to be trusted, so an unusable file contributes none of its values. The second line is
# needed because the first is not always printed: against a 120-precursor library DIA-NN 1.8.1
# printed all three values for two of three files, from 14 and 10 identifications (7.2 and
# 4.1 ppm for MS2, where the real library gives 9 to 17). It was in every log of a search that
# could not be calibrated and in none of 27 ordinary ones, on 1.8.1 and 2.3.0.
#
# "Cannot perform MS1 mass calibration" on its own does NOT make a file unusable. DIA-NN 1.8.1
# printed it for an ordinary narrow-window file with 404 identifications, and the maintainer
# decided on 2026-12-01 to keep such a file (the median copes with one odd MS1 value).
# See docs/source/diann_design.rst.
parse_diann_calibration_log() {
    local log="$1" ms_file_name="$2"
    local mass_acc mass_acc_ms1 scan_window note='' missing=()

    mass_acc=$(sed -n 's/.*Optimised mass accuracy: \([0-9][0-9.]*\) ppm.*/\1/p' "$log" | tail -n 1)
    mass_acc_ms1=$(sed -n 's/.*Recommended MS1 mass accuracy setting: \([0-9][0-9.]*\) ppm.*/\1/p' "$log" | tail -n 1)
    scan_window=$(sed -n 's/.*Scan window radius set to \([0-9][0-9]*\).*/\1/p' "$log" | tail -n 1)

    if grep -q 'Cannot perform mass calibration' "$log" ; then
        note='DIA-NN could not calibrate this file (too few confidently identified precursors)'
    elif grep -q 'Too few confident identifications' "$log" ; then
        note='DIA-NN found too few confident identifications in this file to calibrate from'
    else
        [[ -n "$mass_acc" ]] || missing+=('"Optimised mass accuracy"')
        [[ -n "$mass_acc_ms1" ]] || missing+=('"Recommended MS1 mass accuracy setting"')
        [[ -n "$scan_window" ]] || missing+=('"Scan window radius set to"')
        if [[ ${#missing[@]} -gt 0 ]] ; then
            note="the DIA-NN log has no line with: ${missing[*]}"
        fi
    fi

    if [[ -n "$note" ]] ; then
        printf '%s\tunusable\t\t\t\t%s\n' "$ms_file_name" "$note"
    else
        printf '%s\tusable\t%s\t%s\t%s\t\n' "$ms_file_name" "$mass_acc" "$mass_acc_ms1" "$scan_window"
    fi
}
