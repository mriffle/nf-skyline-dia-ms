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
# What a real SkylineCmd does with the same templates and options (the doubling this check
# exists to prevent) was established with real runs, not here: SPECIFICATION.md,
# "Modifications".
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
)

# check <template> <accepted|refused> <text the message must hold, or ''> <wanted modification>...
check() {
    local template="$1" expected="$2" text="$3" answer message status
    shift 3
    : > "$work/wanted.tsv"
    for key in "$@"; do
        printf '%s\n' "${wanted_line[$key]}" >> "$work/wanted.tsv"
    done
    status=0
    message="$(check_skyline_template_modifications "$templates/$template" "$work/wanted.tsv" 2>&1)" || status=$?
    answer=accepted
    [[ "$status" -eq 0 ]] || answer=refused
    if [[ "$answer" == "$expected" && ( -z "$text" || "$message" == *"$text"* ) ]] ; then
        echo "ok    $template + $* -> $answer"
    else
        echo "FAIL  $template + $*"
        echo "  expected: $expected${text:+, with the text: $text}"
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

check_max default.sky 3
check_max own-names.sky 4
check_max carbamidomethyl-variable.sky 3

if [[ "$failed" -ne 0 ]] ; then
    echo "The template modification check did not give the expected answer for every case." >&2
    exit 1
fi
echo "The template modification check gave the expected answer for every case."
