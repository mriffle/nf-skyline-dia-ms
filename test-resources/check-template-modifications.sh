#!/usr/bin/env bash
#
# Run the functions that read a Skyline template's modification settings on saved templates
# and compare what they say with what the templates hold. A stub run never opens a template,
# so this is the only automated test of the shell functions that SKYLINE_ADD_LIB pastes into
# its task script (modules/skyline_template_modifications.sh). It needs bash, sed, head and
# awk; no Nextflow and no Skyline.
#
#   Usage: test-resources/check-template-modifications.sh
#
# The templates are in test-resources/skyline-templates/ (its README.md says what each is).
# To add a case, add a line below; for a new kind of template, add its .sky there.
#
# What a real SkylineCmd does with the same templates and options (the doubled
# and the lost peptides this check exists to prevent) was established with real runs, not here:
# SPECIFICATION.md, "Modifications".
#
# Exit status: 0 if every case gives the expected answer, 1 otherwise.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../modules/skyline_template_modifications.sh
source "$here/../modules/skyline_template_modifications.sh"

templates="$here/skyline-templates"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0

# One line of the list SKYLINE_ADD_LIB writes: name, residues, terminus, variable, mass.
declare -A wanted_line=(
    [cam-fixed]=$'Carbamidomethyl (C)\tC\t\tfalse\t57.021464'
    [cam-variable]=$'Carbamidomethyl (C)\tC\t\ttrue\t57.021464'
    [oxidation]=$'Oxidation (M)\tM\t\ttrue\t15.994915'
    [phospho-st]=$'Phospho (ST)\tST\t\ttrue\t79.966331'
    [phospho-y]=$'Phospho (Y)\tY\t\ttrue\t79.966331'
    [acetyl-nterm]=$'Acetyl (N-term)\t\tN\ttrue\t42.010565'
    [acetyl-k]=$'Acetyl (K)\tK\t\ttrue\t42.010565'
    [gg-k]=$'GG (K)\tK\t\ttrue\t114.042927'
    [pyro-glu-q]=$'Gln->pyro-Glu (N-term Q)\tQ\tN\ttrue\t-17.026549'
    [trimethyl-k]=$'Trimethyl (K)\tK\t\ttrue\t42.046950'
)
# check <template> <accepted|refused> <text the message must hold, or ''> <wanted modification>...
#
# The template is the default one unless `own=true` is set for the call (a template of the
# user's, skyline.template_file); `predicted=true` says that the workflow predicted the library.
# `lacks=<text>` is a text the message must not hold.
check() {
    local template="$1" expected="$2" text="$3" answer message status label
    shift 3
    : > "$work/wanted.tsv"
    for key in "$@"; do
        printf '%s\n' "${wanted_line[$key]}" >> "$work/wanted.tsv"
    done
    label="$template${own:+ (as the template of the user)} + ${*:-nothing}${predicted:+, library predicted}"
    status=0
    message="$(check_skyline_template_modifications "$templates/$template" "$work/wanted.tsv" "${own:-false}" "${predicted:-false}" 2>&1)" || status=$?
    answer=accepted
    [[ "$status" -eq 0 ]] || answer=refused
    if [[ "$answer" == "$expected" && ( -z "$text" || "$message" == *"$text"* ) \
            && ( -z "${lacks:-}" || "$message" != *"$lacks"* ) ]] ; then
        echo "ok    $label -> $answer"
    else
        echo "FAIL  $label"
        echo "  expected: $expected${text:+, with the text: $text}${lacks:+, without the text: $lacks}"
        echo "  actual:   $answer (status $status)"
        echo "$message" | sed 's/^/    /'
        failed=1
    fi
}

# check_max <template> <expected number>
check_max() {
    local actual
    actual="$(skyline_template_max_variable_mods "$templates/$1")"
    if [[ "$actual" == "$2" ]] ; then
        echo "ok    $1: at most $actual variable modifications"
    else
        echo "FAIL  $1: expected a maximum of $2 variable modifications, read '$actual'"
        failed=1
    fi
}

# The default template has carbamidomethyl C as a fixed modification: asking for it again,
# and adding variable modifications, is what every default run does.
check default.sky accepted '' cam-fixed
check default.sky accepted '' cam-fixed oxidation phospho-st phospho-y acetyl-nterm gg-k pyro-glu-q
# ... but as a variable modification beside the template's fixed one, Skyline keeps both.
check default.sky refused 'has the modification "Carbamidomethyl (C)" as a fixed modification, and the workflow was asked for it as a variable one (modifications.variable)' cam-variable

# A template that already has the modifications under Skyline's own names, in the same state.
check oxidation-phospho.sky accepted '' cam-fixed oxidation phospho-st phospho-y

# Modifications under names of the user's own: the same site and mass is refused, and the
# message names both; another site or mass is not.
check own-names.sky refused 'already has the modification "My phospho (STY)" (STY, +79.9663), and the workflow was asked to add "Phospho (ST)" (modifications.variable)' cam-fixed oxidation phospho-st
check own-names.sky refused 'and the workflow was asked to add "Phospho (Y)"' cam-fixed phospho-y
check own-names.sky refused 'already has the modification "My protein N-term acetyl" (any residue at the peptide N-terminus, +42.0106)' cam-fixed acetyl-nterm
check own-names.sky accepted '' cam-fixed oxidation acetyl-k gg-k pyro-glu-q

# The same name in the other state, and heavy modifications, which are not read: the heavy
# oxygen on M has the mass of an oxidation, and is no reason to refuse one.
check carbamidomethyl-variable.sky refused 'as a variable modification, and the workflow was asked for it as a fixed one (modifications.fixed)' cam-fixed
check carbamidomethyl-variable.sky accepted '' cam-variable oxidation gg-k

# Two modifications that are not the same but that a spectral library writes alike, [+42.0]:
# on one residue, and where a modification of the peptide N-terminus meets one of a residue.
# The same exact mass in two places (Acetyl (N-term) beside Acetyl (K)) is one peptide of the
# document and is accepted.
check other-fixed.sky refused 'has the modification "Trimethyl (K)" (K, +42.0470), and the workflow was asked to add "Acetyl (K)" (modifications.variable, +42.0106)' acetyl-k
check other-fixed.sky refused 'asked to add "Acetyl (N-term)" (modifications.variable; any residue at the peptide N-terminus, +42.0106).
  On the first residue of a peptide a spectral library writes both as [+42.0]' acetyl-nterm
check own-names.sky refused 'has the modification "My protein N-term acetyl" (any residue at the peptide N-terminus, +42.0106), and the workflow was asked to add "Trimethyl (K)"' cam-fixed trimethyl-k
check acetyl-k.sky accepted '' cam-fixed acetyl-nterm
check acetyl-k.sky accepted '' cam-fixed acetyl-k

# A template of the user's with another fixed modification on the residue of a fixed one that
# the workflow adds: both would be on every cysteine. Only for a template of the user's.
own=true check other-fixed.sky refused 'has "Nethylmaleimide (C)" as a fixed modification (C, +125.0477), and the workflow was asked to add "Carbamidomethyl (C)" as a fixed modification of the same residue' cam-fixed
check other-fixed.sky accepted '' cam-fixed
own=true check other-fixed.sky accepted '' oxidation gg-k
own=true check other-fixed.sky accepted '' cam-variable
# The fixed modification under an older name is the same modification under another name.
own=true check carbamidomethyl-old-name.sky refused 'already has the modification "Carbamidomethyl Cysteine" (C, +57.0215)' cam-fixed

# With a library of the user's, setting modifications.fixed = [] leaves a fixed modification
# to the template, also one on cysteine beside a variable carbamidomethyl C. One on another
# residue or on the terminus, and a variable one on cysteine, are left to it as well.
own=true check default.sky accepted '' oxidation
own=true check fixed-label.sky accepted '' cam-fixed
own=true check c-terminal.sky accepted '' cam-fixed

# A template of the user's with a fixed modification that the parameters do not name, and a
# library that the workflow predicted, which is then without it: whatever the residue, and
# whether the modification is written as a formula, a mass, or with an unknown element. One
# message for one modification.
own=true predicted=true check default.sky refused 'has "Carbamidomethyl (C)" as a fixed modification (C, +57.0215), and modifications.fixed does not name it' oxidation
own=true predicted=true check carbamidomethyl-old-name.sky refused "add 'Carbamidomethyl@C' to modifications.fixed" oxidation
own=true predicted=true check other-fixed.sky refused 'has "Nethylmaleimide (C)" as a fixed modification (C, +125.0477), and modifications.fixed does not name it' oxidation
own=true predicted=true lacks='set modifications.fixed = []' check other-fixed.sky refused 'needs a spectral library of your own' cam-fixed
own=true predicted=true check other-fixed.sky refused 'modifications.fixed does not name it' cam-variable
own=true predicted=true check fixed-label.sky refused 'has "My label (K)" as a fixed modification (K, +229.1629), and modifications.fixed does not name it' cam-fixed
own=true predicted=true check fixed-label.sky refused 'has "My label (N-term)" as a fixed modification (any residue at the peptide N-terminus, +229.1629)' cam-fixed
own=true predicted=true check unknown-element.sky refused 'has "Cadmium (C)" as a fixed modification (C), and modifications.fixed does not name it' oxidation
# ... reported once when it is the modification asked for under another name,
own=true predicted=true lacks='does not name it' check carbamidomethyl-old-name.sky refused 'already has the modification "Carbamidomethyl Cysteine" (C, +57.0215)' cam-fixed
# ... never for the default template, a variable modification, or one the parameters name.
predicted=true check default.sky accepted '' oxidation
own=true predicted=true check default.sky accepted '' cam-fixed oxidation
own=true predicted=true check carbamidomethyl-variable.sky accepted '' oxidation
own=true predicted=true check own-names.sky accepted '' cam-fixed gg-k
own=true predicted=true check c-terminal.sky accepted '' cam-fixed

# A fixed modification with an element whose mass the check does not know. With a library of
# the user's it stops on the residue of a fixed one that is added, in the user's template only;
# elsewhere a note says that it was not compared.
own=true check unknown-element.sky refused 'has "Cadmium (C)" as a fixed modification (C), and the workflow was asked to add "Carbamidomethyl (C)"' cam-fixed
check unknown-element.sky accepted 'Note: the mass of the template modification "Cadmium (C)" could not be worked out from its formula (Cd-H2), so it was not compared with "Carbamidomethyl (C)"' cam-fixed
own=true check unknown-element.sky accepted 'Note: the mass' cam-variable

# Modifications that Skyline never puts on a peptide by itself: put on single peptides by hand
# (explicit_decl), crosslinkers, and neutral losses alone, on residues where a modification
# applied to every copy would be refused. SkylineCmd made the right document of this template.
own=true predicted=true lacks=Skyline check not-applied.sky accepted '' cam-fixed oxidation phospho-st gg-k
own=true lacks=Skyline check not-applied.sky accepted '' cam-fixed oxidation phospho-st

# A modification of the C-terminus given as a mass, [+42.0] as acetyl is: it meets one of a
# residue on the last residue of a peptide, and never one of the N-terminus.
check c-terminal.sky refused 'has the modification "My ester (C-term)" (any residue at the peptide C-terminus, +42.0470), and the workflow was asked to add "Acetyl (K)" (modifications.variable; K, +42.0106).
  On the last residue of a peptide a spectral library writes both as [+42.0]' cam-fixed acetyl-k
check c-terminal.sky accepted '' cam-fixed acetyl-nterm
check c-terminal.sky accepted '' cam-fixed trimethyl-k

check_max default.sky 3
check_max own-names.sky 4
check_max carbamidomethyl-variable.sky 3

if [[ "$failed" -ne 0 ]] ; then
    echo "The template modification check did not give the expected answer for every case." >&2
    exit 1
fi
echo "The template modification check gave the expected answer for every case."
