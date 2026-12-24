# Shell functions that read the modification settings of a Skyline template (.sky). Bash; they
# use sed, head and awk (POSIX awk: no gawk extension).
#
# This file is not run on its own. SKYLINE_ADD_LIB (modules/skyline.nf) pastes it into its task
# script, and test-resources/check-template-modifications.sh sources it to run it on saved
# templates. It is kept apart from the process so that it can be tested without Nextflow and
# without Skyline: a stub run never opens a template.
#
#   skyline_template_max_variable_mods <template.sky>
#
# prints the most variable modifications the template allows on one peptide (Skyline's own
# default, 3, when the template does not say).
#
#   check_skyline_template_modifications <template.sky> <wanted.tsv> [<own: true|false> [<predicted: true|false>]]
#
# returns 1, with a message on standard error, when the modifications of the template and the
# ones the workflow adds do not go together. <wanted.tsv> has one line per modification that
# SKYLINE_ADD_LIB will add with --pep-add-mod, tab-separated:
#
#   <Skyline name>  <residues, e.g. ST; empty for any>  <N for the peptide N-terminus, else empty>  <true if variable, else false>  <monoisotopic mass>
#
# Why: SkylineCmd adds a modification to whatever the template has, and nothing is taken out of
# a template. The same modification under Skyline's own name, with the same fixed or variable
# state, is left alone ("Document unchanged"). But
#
#   - under another name (a "My phospho (STY)" made in the Skyline GUI, beside the workflow's
#     "Phospho (ST)"), every modified peptide of the library enters the document twice: once
#     for each name. Two phosphorylation sites give four peptides. Seen with SkylineCmd
#     26.1.1.120.
#   - under the same name with the other state (carbamidomethyl C as a variable modification
#     in the template, asked for as fixed), Skyline keeps both, without a message.
#   - two modifications that are not the same but have the same mass at one decimal (acetyl
#     and trimethyl, both [+42.0]) are one to a spectral library, and a peptide that carries
#     one of them enters the document twice. That holds across places as well: a modification
#     of the peptide N-terminus is written on the first residue, so `Acetyl (N-term)` meets a
#     `Trimethyl (K)` on a peptide that starts with K. Seen with SkylineCmd 26.1.1.120.
#
# "The same modification" means: in the same place (the same terminus, a residue in common),
# and with the same mass when both are written with one decimal. One decimal, because that is
# how a .blib writes a mass and how Skyline then matches the library to the document: at that
# precision the two are one modification to Skyline (sulfation and phosphorylation of one
# residue would collide in the same way). A modification of a terminus and one of a residue are
# compared too, but refused only when their exact masses differ: `Acetyl (N-term)` beside
# `Acetyl (K)` is one mass and one peptide of the document.
#
# With <own> true, for a template of the user's (skyline.template_file), a fixed modification
# of the template that the parameters do not name stops the task in two more cases. A fixed
# modification is on every copy of its residue in the document, so in both every peptide of
# the library with the residue would be left out of the document without a message (seen with
# SkylineCmd 26.1.1.120, 2026-12-23 and 24):
#
#   - with <predicted> true, when the workflow predicted the library of this run: whatever the
#     residue. The library holds the modifications of the parameters and no other, so it is
#     known to be without this one (carbamidomethyl C with modifications.fixed = [];
#     N-ethylmaleimide on C; a TMT label on K).
#   - with <predicted> false, when the library is the user's: only on a residue for which the
#     workflow adds another fixed modification (N-ethylmaleimide on C in the template,
#     carbamidomethyl C asked for), because the document would have both on every copy.
#     Otherwise the template may be right, and leaving the fixed modification to it is allowed.
#
# The default template is never refused for these two: the workflow clears it when no fixed
# modification is asked for.
#
# Three kinds of modification are not read at all, because Skyline never puts them on a peptide
# by itself (seen with SkylineCmd 26.1.1.120, 2026-12-23): one that was put on single peptides
# by hand, which has explicit_decl="true"; a crosslinker, which has a <crosslinker /> child; and
# one that is a neutral loss only, which has neither a formula nor a mass of its own.
#
# A template modification whose mass cannot be worked out (a formula with an element that is
# not in the list below) is not compared by mass; a line on standard error says so.

skyline_template_max_variable_mods() {
    local value
    value=$(sed -n 's/.*<peptide_modifications[^>]* max_variable_mods="\([0-9][0-9]*\)".*/\1/p' "$1" | head -n 1)
    echo "${value:-3}"
}

check_skyline_template_modifications() {
    awk -v wanted_file="$2" -v own_template="${3:-false}" -v predicted_library="${4:-false}" '
    # The value of an attribute of an XML element written on one line, or "" if it has none.
    function attribute(line, name,    key, start, rest, stop) {
        key = " " name "=\""
        start = index(line, key)
        if (start == 0) {
            return ""
        }
        rest = substr(line, start + length(key))
        stop = index(rest, "\"")
        return unescape(substr(rest, 1, stop - 1))
    }
    function unescape(text) {
        gsub(/&gt;/, ">", text)
        gsub(/&lt;/, "<", text)
        gsub(/&quot;/, "\"", text)
        gsub(/&apos;/, "\047", text)
        gsub(/&amp;/, "\\&", text)
        return text
    }
    # The mass of one side of a Skyline formula (H3C2NO; a heavy atom is its symbol and a prime). Sets
    # unknown_element when it holds a symbol that is not in the table.
    function side_mass(text,    total, i, n, c, symbol, count) {
        gsub(/ /, "", text)
        total = 0
        i = 1
        n = length(text)
        while (i <= n) {
            c = substr(text, i, 1)
            if (c !~ /[A-Z]/) {
                unknown_element = 1
                return 0
            }
            symbol = c
            i++
            while (i <= n && substr(text, i, 1) ~ /[a-z]/) {
                symbol = symbol substr(text, i, 1)
                i++
            }
            if (i <= n && (substr(text, i, 1) == "\047" || substr(text, i, 1) == "\"")) {
                symbol = symbol substr(text, i, 1)
                i++
            }
            count = ""
            while (i <= n && substr(text, i, 1) ~ /[0-9]/) {
                count = count substr(text, i, 1)
                i++
            }
            if (!(symbol in element)) {
                unknown_element = 1
                return 0
            }
            total += element[symbol] * (count == "" ? 1 : count)
        }
        return total
    }
    # A Skyline formula is "<gained>", "<gained> - <lost>" or "-<lost>".
    function formula_mass(formula,    minus) {
        unknown_element = 0
        minus = index(formula, "-")
        if (minus == 0) {
            return side_mass(formula)
        }
        return side_mass(substr(formula, 1, minus - 1)) - side_mass(substr(formula, minus + 1))
    }
    function shares_a_residue(first, second,    i) {
        if (first == "" || second == "") {
            return 1
        }
        for (i = 1; i <= length(first); i++) {
            if (index(second, substr(first, i, 1)) > 0) {
                return 1
            }
        }
        return 0
    }
    # A mass as a spectral library (.blib) writes it: one decimal.
    function library_mass(mass) {
        return sprintf("[%+.1f]", mass)
    }
    function parameter_of(variable) {
        return variable == "true" ? "modifications.variable" : "modifications.fixed"
    }
    function where(residues, terminus,    text) {
        text = residues == "" ? "any residue" : residues
        return terminus == "" ? text : text " at the peptide " terminus "-terminus"
    }
    BEGIN {
        element["H"] = 1.007825035;  element["C"] = 12.0;          element["N"] = 14.003074
        element["O"] = 15.99491463;  element["P"] = 30.973762;     element["S"] = 31.9720707
        element["Se"] = 79.9165196;  element["Na"] = 22.9897677;   element["Cl"] = 34.96885272
        element["Br"] = 78.9183361;  element["F"] = 18.99840322;   element["I"] = 126.904473
        element["K"] = 38.9637074;   element["Li"] = 7.016003;     element["B"] = 11.0093055
        element["H\047"] = 2.014101779;  element["C\047"] = 13.00335483
        element["N\047"] = 15.00010897;  element["O\047"] = 17.9991603;  element["O\""] = 16.9991315
        n_wanted = 0
        while ((getline line < wanted_file) > 0) {
            if (line == "") {
                continue
            }
            split(line, field, "\t")
            n_wanted++
            wanted_name[n_wanted] = field[1]
            wanted_residues[n_wanted] = field[2]
            wanted_terminus[n_wanted] = field[3]
            wanted_variable[n_wanted] = field[4]
            wanted_mass[n_wanted] = field[5]
        }
        problems = 0
    }
    # Compare one modification of the template, read into the variables below, with every one
    # that will be added.
    function check_modification(    w, mass_known, mass, same_place, two_fixed, same_library_mass, same_exact_mass, problems_before) {
        problems_before = problems
        named = 0
        mass_known = 1
        if (mass_text != "") {
            mass = mass_text + 0
        } else {
            mass = formula_mass(formula)
            mass_known = !unknown_element
        }
        for (w = 1; w <= n_wanted; w++) {
            if (name == wanted_name[w]) {
                if (variable != wanted_variable[w]) {
                    printf "The Skyline template has the modification \"%s\" as a %s modification, and the workflow was asked for it as a %s one (%s).\n  Skyline would keep both in the document, without a message.\n  Take it out of the template, or ask for it in the state the template has, so that it is named once.\n", \
                        name, (variable == "true" ? "variable" : "fixed"), (wanted_variable[w] == "true" ? "variable" : "fixed"), \
                        parameter_of(wanted_variable[w]) > "/dev/stderr"
                    problems++
                }
                named = 1
                continue
            }
            if (!shares_a_residue(residues, wanted_residues[w])) {
                continue
            }
            same_place = (terminus == wanted_terminus[w])
            if (!same_place && terminus != "" && wanted_terminus[w] != "") {
                # One at the N-terminus and one at the C-terminus never meet.
                continue
            }
            # With a predicted library the rule at the end says it, for every residue.
            two_fixed = (same_place && variable == "false" && wanted_variable[w] == "false" && \
                own_template == "true" && predicted_library != "true")
            if (!mass_known) {
                if (two_fixed) {
                    report_two_fixed(where(residues, terminus), wanted_name[w])
                    continue
                }
                printf "Note: the mass of the template modification \"%s\" could not be worked out from its formula (%s), so it was not compared with \"%s\".\n", \
                    name, formula, wanted_name[w] > "/dev/stderr"
                continue
            }
            same_library_mass = (library_mass(mass) == library_mass(wanted_mass[w] + 0))
            same_exact_mass = (sprintf("%.3f", mass) == sprintf("%.3f", wanted_mass[w] + 0))
            if (same_place && same_library_mass && same_exact_mass) {
                printf "The Skyline template already has the modification \"%s\" (%s, %+.4f), and the workflow was asked to add \"%s\" (%s), which is the same modification under another name.\n  With both in the document, every peptide of the library that carries it would be in the document twice.\n  Take it out of the template, or out of the parameter, so that it is named once.\n", \
                    name, where(residues, terminus), mass, wanted_name[w], parameter_of(wanted_variable[w]) > "/dev/stderr"
                problems++
            } else if (same_place && same_library_mass) {
                printf "The Skyline template has the modification \"%s\" (%s, %+.4f), and the workflow was asked to add \"%s\" (%s, %+.4f).\n  A spectral library writes both as %s, so every peptide of the library that carries one of them would be in the document twice.\n  Take one of the two out: of the template, or of the parameter.\n", \
                    name, where(residues, terminus), mass, wanted_name[w], parameter_of(wanted_variable[w]), wanted_mass[w] + 0, \
                    library_mass(mass) > "/dev/stderr"
                problems++
            } else if (two_fixed) {
                report_two_fixed(sprintf("%s, %+.4f", where(residues, terminus), mass), wanted_name[w])
            } else if (!same_place && same_library_mass && !same_exact_mass) {
                # A modification of the peptide terminus is written on the first (or last)
                # residue, where it meets a modification of that residue. The same exact mass
                # (Acetyl (N-term) beside Acetyl (K)) is one peptide of the document.
                printf "The Skyline template has the modification \"%s\" (%s, %+.4f), and the workflow was asked to add \"%s\" (%s; %s, %+.4f).\n  On the %s residue of a peptide a spectral library writes both as %s, so a peptide of the library that carries one of them there would be in the document twice.\n  Take one of the two out: of the template, or of the parameter.\n", \
                    name, where(residues, terminus), mass, wanted_name[w], parameter_of(wanted_variable[w]), \
                    where(wanted_residues[w], wanted_terminus[w]), wanted_mass[w] + 0, \
                    ((terminus wanted_terminus[w]) == "N" ? "first" : "last"), library_mass(mass) > "/dev/stderr"
                problems++
            }
        }
        # A fixed modification of the template that the parameters do not name, in a run whose
        # library the workflow predicted without it. Not said again of one reported above.
        if (variable == "false" && !named && own_template == "true" && predicted_library == "true" && problems == problems_before) {
            printf "The Skyline template has \"%s\" as a fixed modification (%s), and modifications.fixed does not name it, so the spectral library that the workflow predicted for this run is without it.\n  A fixed modification is on every copy of the residue in the document, so no peptide of the library with that residue would be in it.\n  Take the modification out of the template. If it is carbamidomethylated cysteine and the samples have it, add \047Carbamidomethyl@C\047 to modifications.fixed instead. Any other fixed modification needs a spectral library of your own that holds it (spectral_library).\n", \
                name, (mass_known ? sprintf("%s, %+.4f", where(residues, terminus), mass) : where(residues, terminus)) > "/dev/stderr"
            problems++
        }
    }
    # Two fixed modifications on one residue, with a library of the user\047s.
    function report_two_fixed(what, wanted) {
        printf "The Skyline template has \"%s\" as a fixed modification (%s), and the workflow was asked to add \"%s\" as a fixed modification of the same residue (modifications.fixed).\n  A fixed modification is on every copy of the residue, so the document would have both on each one, and no peptide of the library with that residue would be in it.\n  Take the modification out of the template, or, if it is the one your spectral library has, set modifications.fixed = [].\n", \
            name, what, wanted > "/dev/stderr"
        problems++
    }
    # Only the structural modifications: <heavy_modifications> holds elements of the same name.
    /<static_modifications>/  { inside = 1 }
    /<\/static_modifications>/ { inside = 0 }
    inside && /<static_modification / {
        # Skyline writes every element on a line of its own, children too.
        name = attribute($0, "name")
        residues = attribute($0, "aminoacid")
        gsub(/[^A-Z]/, "", residues)
        terminus = attribute($0, "terminus")
        variable = attribute($0, "variable") == "true" ? "true" : "false"
        mass_text = attribute($0, "massdiff_monoisotopic")
        formula = attribute($0, "formula")
        # The kinds that Skyline never puts on a peptide by itself. A crosslinker is known only
        # when its child element has been read.
        skip = (variable == "false" && attribute($0, "explicit_decl") == "true") || (formula == "" && mass_text == "")
        open_element = 1
    }
    open_element && /<crosslinker/ { skip = 1 }
    open_element && (/<\/static_modification>/ || /<static_modification .*\/>/) {
        open_element = 0
        if (!skip) {
            check_modification()
        }
    }
    END {
        if (problems > 0) {
            print "  Skyline is given the modifications of modifications.fixed and modifications.variable in addition to" > "/dev/stderr"
            print "  those of the template (skyline.template_file); nothing is taken out of a template." > "/dev/stderr"
            exit 1
        }
    }
    ' "$1"
}
