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
#   check_skyline_template_modifications <template.sky> <wanted.tsv>
#
# returns 1, with a message on standard error, when adding the wanted modifications to the
# template would put one modification into the document twice. <wanted.tsv> has one line per
# modification that SKYLINE_ADD_LIB will add with --pep-add-mod, tab-separated:
#
#   <Skyline name>  <residues, e.g. ST; empty for any>  <N for the peptide N-terminus, else empty>  <true if variable, else false>  <monoisotopic mass>
#
# Why: SkylineCmd adds a modification to whatever the template has. The same modification
# under Skyline's own name, with the same fixed or variable state, is left alone ("Document
# unchanged"). But
#
#   - under another name (a "My phospho (STY)" made in the Skyline GUI, beside the workflow's
#     "Phospho (ST)"), every modified peptide of the library enters the document twice: once
#     for each name. Two phosphorylation sites give four peptides. Seen with SkylineCmd
#     26.1.1.120.
#   - under the same name with the other state (carbamidomethyl C as a variable modification
#     in the template, asked for as fixed), Skyline keeps both, without a message.
#
# "The same modification" means: on the same terminus, with a residue in common, and with the
# same mass when both are written with one decimal. One decimal, because that is how a .blib
# writes a mass and how Skyline then matches the library to the document: at that precision
# the two are one modification to Skyline (sulfation and phosphorylation of one residue would
# collide in the same way).
#
# A template modification whose mass cannot be worked out (a formula with an element that is
# not in the list below) is not compared; a line on standard error says so.

skyline_template_max_variable_mods() {
    local value
    value=$(sed -n 's/.*<peptide_modifications[^>]* max_variable_mods="\([0-9][0-9]*\)".*/\1/p' "$1" | head -n 1)
    echo "${value:-3}"
}

check_skyline_template_modifications() {
    awk -v wanted_file="$2" '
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
    # Only the structural modifications: <heavy_modifications> holds elements of the same name.
    /<static_modifications>/  { inside = 1 }
    /<\/static_modifications>/ { inside = 0 }
    inside && /<static_modification / {
        name = attribute($0, "name")
        residues = attribute($0, "aminoacid")
        gsub(/[^A-Z]/, "", residues)
        terminus = attribute($0, "terminus")
        variable = attribute($0, "variable") == "true" ? "true" : "false"
        mass_text = attribute($0, "massdiff_monoisotopic")
        formula = attribute($0, "formula")
        mass_known = 1
        if (mass_text != "") {
            mass = mass_text + 0
        } else if (formula != "") {
            mass = formula_mass(formula)
            mass_known = !unknown_element
        } else {
            mass_known = 0
        }
        for (w = 1; w <= n_wanted; w++) {
            if (name == wanted_name[w]) {
                if (variable != wanted_variable[w]) {
                    printf "The Skyline template has the modification \"%s\" as a %s modification, and the workflow was asked for it as a %s one (%s).\n  Skyline would keep both in the document, without a message.\n", \
                        name, (variable == "true" ? "variable" : "fixed"), (wanted_variable[w] == "true" ? "variable" : "fixed"), \
                        (wanted_variable[w] == "true" ? "modifications.variable" : "modifications.fixed") > "/dev/stderr"
                    problems++
                }
                continue
            }
            if (terminus != wanted_terminus[w] || !shares_a_residue(residues, wanted_residues[w])) {
                continue
            }
            if (!mass_known) {
                printf "Note: the mass of the template modification \"%s\" could not be worked out from its formula (%s), so it was not compared with \"%s\".\n", \
                    name, formula, wanted_name[w] > "/dev/stderr"
                continue
            }
            if (sprintf("%.1f", mass) == sprintf("%.1f", wanted_mass[w] + 0)) {
                printf "The Skyline template already has the modification \"%s\" (%s, %+.4f), and the workflow was asked to add \"%s\" (%s), which is the same modification under another name.\n  With both in the document, every peptide of the library that carries it would be in the document twice.\n", \
                    name, where(residues, terminus), mass, wanted_name[w], \
                    (wanted_variable[w] == "true" ? "modifications.variable" : "modifications.fixed") > "/dev/stderr"
                problems++
            }
        }
    }
    END {
        if (problems > 0) {
            print "  Skyline is given the modifications of modifications.fixed and modifications.variable in addition to" > "/dev/stderr"
            print "  those of the template (skyline.template_file). Take the modification out of the template, or out of" > "/dev/stderr"
            print "  the two parameters, so that it is named once." > "/dev/stderr"
            exit 1
        }
    }
    ' "$1"
}
