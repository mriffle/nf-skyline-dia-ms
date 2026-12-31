// Which peptides to look for: enzyme, missed cleavages, peptide length and precursor charges.
// One table of enzymes, and every program's own options written from the parameters.
//
// The user states the settings once, for every program:
//
//   digestion.enzyme           = 'trypsin'
//   digestion.missed_cleavages = 1
//   digestion.min_length       = 8
//   digestion.max_length       = 30
//   precursors.min_charge      = 2
//   precursors.max_charge      = 3
//
// Skyline drops what its own settings do not allow, without a message, so a program that
// predicts more than Skyline takes has its work thrown away, and one that predicts less finds
// less. What the functions below write was proved with every program: each must list exactly the
// peptides and charges of a digest written from the cleavage rules alone
// (test-resources/real-runs/digest-test/; run it after any change here and for every new image).
//
// This file may include modules/modifications.nf and never the other way round: Nextflow
// ends in a StackOverflowError when two modules include each other. So the functions that join
// a program's whole option string (these settings, the user's own string, the modifications)
// are here.
//
// See DIGESTION-PLAN.md.

include { carafe_training_modifications } from './modifications.nf'
include { diann_modification_digest_options } from './modifications.nf'
include { modification_library_source } from './modifications.nf'
include { modification_source_description } from './modifications.nf'
include { normalized_search_engine } from './modifications.nf'
include { option_string_words } from './modifications.nf'
include { osprey_modification_options } from './modifications.nf'
include { requested_modifications } from './modifications.nf'

/**
 * The enzymes the workflow knows: one row per enzyme.
 *
 *   name          how the user writes it (digestion.enzyme)
 *   after         it cuts after these residues
 *   before        it cuts before these residues
 *   not_before    but not when the next residue is one of these
 *   diann         DIA-NN's `--cut` value
 *   number        its number for Carafe (`-enzyme`) and for Osprey (`--enzyme`): one table
 *   skyline       Skyline's name for the enzyme with this rule
 *   encyclopedia  EncyclopeDIA's name for the enzyme with this rule, or null when it has none
 *
 * The rule decides, not the name: Skyline's `GluC` cuts after D and E, and what Carafe and
 * Osprey call Glu-C is `Staph protease` there; EncyclopeDIA's `Glu-C`, `Asp-N` and
 * `Chymotrypsin` have other rules than these.
 *
 * To add an enzyme, add a row, its rule in the digest test's reference.py, and its name in
 * nextflow_schema.json and the docs; then run the digest test.
 */
def enzyme_table() {
    return [
        [name: 'trypsin',      after: 'KR',   before: '',  not_before: 'P', diann: 'K*,R*,!*P',       number: 1,
         skyline: 'Trypsin',        encyclopedia: 'Trypsin'],
        [name: 'trypsin/p',    after: 'KR',   before: '',  not_before: '',  diann: 'K*,R*',           number: 2,
         skyline: 'Trypsin/P',      encyclopedia: 'Trypsin/p'],
        [name: 'lys-c',        after: 'K',    before: '',  not_before: 'P', diann: 'K*,!*P',          number: 7,
         skyline: 'LysC',           encyclopedia: 'Lys-C'],
        [name: 'lys-c/p',      after: 'K',    before: '',  not_before: '',  diann: 'K*',              number: 8,
         skyline: 'LysC/P',         encyclopedia: null],
        [name: 'lys-n',        after: '',     before: 'K', not_before: '',  diann: '*K',              number: 9,
         skyline: 'LysN',           encyclopedia: 'Lys-N'],
        [name: 'arg-c',        after: 'R',    before: '',  not_before: 'P', diann: 'R*,!*P',          number: 3,
         skyline: 'ArgC',           encyclopedia: 'Arg-C'],
        [name: 'asp-n',        after: '',     before: 'D', not_before: '',  diann: '*D',              number: 10,
         skyline: 'AspN',           encyclopedia: null],
        [name: 'glu-c',        after: 'E',    before: '',  not_before: '',  diann: 'E*',              number: 6,
         skyline: 'Staph protease', encyclopedia: null],
        [name: 'chymotrypsin', after: 'FWYL', before: '',  not_before: 'P', diann: 'F*,W*,Y*,L*,!*P', number: 12,
         skyline: 'Chymotrypsin',   encyclopedia: null],
    ]
}

/**
 * The row of an enzyme. The schema holds the names, so a name that is not in the table is a
 * mistake in the workflow (a name in the schema and not here).
 */
def enzyme_row(String name) {
    def row = enzyme_table().find { it.name == name }
    if (row == null) {
        error "The enzyme `${name}` is not in the workflow's table. It has: ${enzyme_table().collect { it.name }.join(', ')}."
    }
    return row
}

/**
 * The values that can be asked for, which every program can do. The schema holds a run to them; they are
 * here for the check of a template, which can have others. test-resources/check-defaults.py
 * keeps the two the same.
 */
def digestion_limits() {
    return [missed_cleavages: [0, 5], length: [7, 50], charge: [1, 4]]
}

/**
 * The default lengths, for the warning about lengths that have no effect: a run knows its
 * values and not which of them are defaults. test-resources/check-defaults.py holds them to
 * those of nextflow.config.
 */
def default_peptide_lengths() {
    return [8, 30]
}

/**
 * What the run was asked for, as the functions below take it: enzyme, missed_cleavages,
 * min_length, max_length, min_charge, max_charge.
 */
def requested_digestion() {
    return [
        enzyme:           params.digestion?.enzyme,
        missed_cleavages: params.digestion?.missed_cleavages,
        min_length:       params.digestion?.min_length,
        max_length:       params.digestion?.max_length,
        min_charge:       params.precursors?.min_charge,
        max_charge:       params.precursors?.max_charge,
    ]
}

/**
 * The digestion options of DIA-NN's library prediction (DIANN_BUILD_LIB). Its search steps
 * ignore them. The cleavage rule is quoted, because the options are written into a shell script as
 * they are and `*` is the shell's wildcard.
 *
 * With the defaults this is, character for character, what the default of
 * diann.fasta_digest_params was before these parameters existed, so a resumed run repeats
 * no prediction for it.
 */
def diann_digestion_options(Map digestion) {
    return "--cut '${enzyme_row(digestion.enzyme).diann}' --missed-cleavages ${digestion.missed_cleavages} " +
           "--min-pep-len ${digestion.min_length} --min-pr-charge ${digestion.min_charge} " +
           "--max-pr-charge ${digestion.max_charge} --max-pep-len ${digestion.max_length}"
}

/**
 * Carafe's digestion options. They go before carafe.cli_options: of an option given twice
 * Carafe uses the first.
 */
def carafe_digestion_options(Map digestion) {
    return "-enzyme ${enzyme_row(digestion.enzyme).number} -miss_c ${digestion.missed_cleavages} " +
           "-minLength ${digestion.min_length} -maxLength ${digestion.max_length} " +
           "-min_pep_charge ${digestion.min_charge} -max_pep_charge ${digestion.max_charge}"
}

/**
 * The digestion options of Osprey's prediction steps (its search steps refuse them). With the
 * defaults this is, character for character, the former default of osprey.library_params.
 */
def osprey_digestion_options(Map digestion) {
    return "--enzyme ${enzyme_row(digestion.enzyme).number} --miss-c ${digestion.missed_cleavages} " +
           "--min-length ${digestion.min_length} --max-length ${digestion.max_length} " +
           "--min-pep-charge ${digestion.min_charge} --max-pep-charge ${digestion.max_charge}"
}

/**
 * EncyclopeDIA's enzyme option, for its per-file search: it counts missed cleavages with it, for
 * one of its scoring features, and uses it for nothing else. Empty for trypsin, which is
 * its default, and for an enzyme that it does not have under the same rule.
 */
def encyclopedia_digestion_options(Map digestion) {
    def name = enzyme_row(digestion.enzyme).encyclopedia
    return name == null || name == 'Trypsin' ? '' : "-enzyme ${name}"
}

/**
 * The options that give Skyline the enzyme, the missed cleavages and the charges
 * (SKYLINE_ADD_LIB, with the default template).
 *
 * Not the lengths: Skyline does not apply its length limits when a library picks the
 * peptides, as in the default template, and giving them would only add an entry to the
 * audit log of every document. With the defaults these three options change nothing in the document.
 */
def skyline_digestion_args(Map digestion) {
    return "--pep-digest-enzyme=\"${enzyme_row(digestion.enzyme).skyline}\" " +
           "--pep-max-missed-cleavages=${digestion.missed_cleavages} " +
           "--tran-precursor-ion-charges=${(digestion.min_charge..digestion.max_charge).join(',')}"
}

// Option strings one after another, without those that are null or empty.
def join_options(List strings) {
    return strings.findAll { it != null && it.toString().trim() }.collect { it.toString().trim() }.join(' ')
}

/**
 * What DIANN_BUILD_LIB is given: the digestion options, diann.fasta_digest_params, then the
 * modification options.
 *
 * @param for_carafe_training True for the library of the search that makes Carafe's training
 *                            data, which is not given every modification
 *                            (carafe_training_modifications()).
 */
def diann_library_options(boolean for_carafe_training = false) {
    def mods = requested_modifications()
    return join_options([diann_digestion_options(requested_digestion()), params.diann.fasta_digest_params,
                         diann_modification_digest_options(for_carafe_training ? carafe_training_modifications(mods) : mods)])
}

// What CARAFE is given beside the modification options: the digestion options, then carafe.cli_options.
def carafe_library_options() {
    return join_options([carafe_digestion_options(requested_digestion()), params.carafe.cli_options])
}

/**
 * What Osprey's three prediction steps are given: the digestion options, osprey.library_params,
 * then the modification options. The search steps get none of it.
 */
def osprey_library_options() {
    return join_options([osprey_digestion_options(requested_digestion()), params.osprey.library_params,
                         osprey_modification_options(requested_modifications())])
}

/**
 * What ENCYCLOPEDIA_SEARCH_FILE is given: the user's string, then EncyclopeDIA's enzyme option, if
 * it needs one. A string that is null, as resources/pipeline.config has it, is no option at all.
 */
def encyclopedia_search_options(user_options) {
    return join_options([user_options, encyclopedia_digestion_options(requested_digestion())])
}

/**
 * What SKYLINE_ADD_LIB is given: with the default template the enzyme, the missed cleavages and
 * the charges; with a template of the user's nothing, because check_template_digestion() has
 * found it to agree, or has said that it is used as it is.
 */
def skyline_digestion_settings() {
    return params.skyline.template_file == null ? skyline_digestion_args(requested_digestion()) : ''
}

/**
 * Whether the workflow predicts nothing in this run from the peptides that the parameters
 * describe: the library is the user's, or its peptides are what Cascadia's model finds. The lengths
 * then reach no program.
 */
def lengths_have_no_effect() {
    return modification_library_source() in ['user', 'cascadia']
}

/**
 * Stop the run when the parameters for the peptides to look for cannot be used, and log what
 * each program will be given. Runs after check_modifications(), which has checked the option
 * strings. The schema has already held the values to the names and limits, but lets a null through.
 *
 * It also stops for an option in the string of the program that predicts the library which makes peptides
 * that Skyline does not, when a Skyline document will be made (measured, 2026-12-31):
 *   --semi          DIA-NN 2.3.0 predicts semi-specific peptides; 3,059 of 8,339 precursors were not in the
 *                   document. One parameter for every program is planned (CENTRAL-SETTINGS.md, case 13).
 *   -I2L, --i2l     Carafe and Osprey turn every I into L; Skyline kept 5,302 of 10,017 precursors.
 *
 * @return The lines of digestion_report(), for nextflow_run_details.txt.
 */
def check_digestion() {
    def digestion = requested_digestion()
    def source = modification_library_source()
    def names = [enzyme: 'digestion.enzyme', missed_cleavages: 'digestion.missed_cleavages',
                 min_length: 'digestion.min_length', max_length: 'digestion.max_length',
                 min_charge: 'precursors.min_charge', max_charge: 'precursors.max_charge']
    def problems = names.findAll { digestion[it.key] == null }.collect {
        "`${it.value}` is null. Remove the line, which gives the workflow's default." }
    [['min_length', 'max_length', 'the shortest peptide', 'the longest'],
     ['min_charge', 'max_charge', 'the lowest charge', 'the highest']].each { low, high, low_text, high_text ->
        if (digestion[low] != null && digestion[high] != null && digestion[low] > digestion[high]) {
            problems << "`${names[low]}` is ${digestion[low]} and `${names[high]}` is ${digestion[high]}: " +
                        "${low_text} cannot be above ${high_text}."
        }
    }
    def isoleucine = "it turns every isoleucine (I) into leucine (L)."
    def not_in_skyline = [
        diann:  [param: 'diann.fasta_digest_params', program: 'DIA-NN', option: '--semi', value: params.diann.fasta_digest_params,
                 text: "semi-specific digestion is not supported for a library that the workflow predicts. (A semi-specific " +
                       "library of your own can be used with a Skyline template that is semi-specific too.)"],
        carafe: [param: 'carafe.cli_options',    program: 'Carafe', option: '-I2L',  value: params.carafe.cli_options,    text: isoleucine],
        osprey: [param: 'osprey.library_params', program: 'Osprey', option: '--i2l', value: params.osprey.library_params, text: isoleucine],
    ][source]
    if (not_in_skyline && !params.skyline.skip && not_in_skyline.option in option_string_words(not_in_skyline.program, not_in_skyline.value)) {
        problems << "`${not_in_skyline.option}` in `${not_in_skyline.param}`: ${not_in_skyline.text} Skyline would leave those peptides out of " +
                    "the document without a message. Remove the option. It is allowed with skyline.skip = true."
    }
    if (problems) {
        error "The parameters for the peptides to look for cannot be used:\n" +
              problems.collect { "  - ${it}" }.join('\n') + "\n" +
              "  See the \"Peptides and charges\" page of the workflow documentation."
    }

    // One message, and a line break at its end: see check_modifications().
    def report = digestion_report(digestion, source)
    log.info((["Peptides of this run, and what each program is given for them:"] +
              report.collect { "  ${it[0]}: ${it[1]}" }).join('\n') + '\n')

    // With a template of the user's this comes from check_template_digestion(), which knows
    // whether the template applies its lengths.
    if (params.skyline.template_file == null) {
        warn_about_lengths_without_effect(digestion)
    }

    def methionine = [
        diann:  [param: 'diann.fasta_digest_params', program: 'DIA-NN', option: '--met-excision', value: params.diann.fasta_digest_params],
        carafe: [param: 'carafe.cli_options',        program: 'Carafe', option: '-clip_n_m',      value: params.carafe.cli_options],
        osprey: [param: 'osprey.library_params',     program: 'Osprey', option: '--clip-n-m',     value: params.osprey.library_params],
    ][source]
    if (methionine && !params.skyline.skip && methionine.option in option_string_words(methionine.program, methionine.value)) {
        log.warn "`${methionine.option}` in ${methionine.param} makes ${methionine.program} predict peptides from the start of a protein " +
                 "without its first methionine. Skyline cannot make those peptides, so they will not be in the Skyline " +
                 "document. They are in the results of the search program."
    }
    return report
}

def warn_about_lengths_without_effect(Map digestion) {
    if (lengths_have_no_effect() && [digestion.min_length, digestion.max_length] != default_peptide_lengths()) {
        log.warn "digestion.min_length and digestion.max_length (${digestion.min_length} to ${digestion.max_length} residues) have no effect in this run: " +
                 "they say which peptides to predict, and " +
                 (modification_library_source() == 'cascadia' ? "Cascadia decides by itself what it looks for. " : "the spectral library is yours. ") +
                 "Peptides of any length that are found are kept."
    }
}

// The rule of an enzyme in words: `cuts after K and R, not before P`.
def cleavage_rule_text(Map rule) {
    def sides = [[rule.after, 'after', rule.not_before, 'before'], [rule.before, 'before', rule.not_after, 'after']]
    return 'cuts ' + sides.findAll { it[0] }.collect {
        "${it[1]} ${residue_list(it[0])}" + (it[2] ? ", not ${it[3]} ${residue_list(it[2])}" : '') }.join(', and ')
}

// `KRM` as `K, R and M`
def residue_list(String residues) {
    def letters = residues.toList()
    return letters.size() == 1 ? residues : "${letters[0..-2].join(', ')} and ${letters[-1]}"
}

/**
 * What the run was asked for and what each program will be given for it, as [name, value]
 * pairs: logged at startup and written into nextflow_run_details.txt. (That file is written
 * through single quotes in a shell script, so no value may hold one; DIA-NN's `--cut` value has them.)
 */
def digestion_report(Map digestion, String source) {
    def row = enzyme_row(digestion.enzyme)
    def lines = []
    lines << ['Enzyme', "${row.name} (${cleavage_rule_text(row)})"]
    lines << ['Missed cleavages', "at most ${digestion.missed_cleavages}"]
    lines << ['Peptide length', "${digestion.min_length} to ${digestion.max_length} residues" +
        (lengths_have_no_effect() ? ' (for a library that the workflow predicts; there is none in this run)' : '')]
    lines << ['Precursor charge', digestion.min_charge == digestion.max_charge
        ? "${digestion.min_charge}" : "${digestion.min_charge} to ${digestion.max_charge}"]

    if (source == 'diann') {
        lines << ['Digestion options of DIA-NN library prediction', diann_digestion_options(digestion)]
    }
    if (source == 'carafe') {
        if (params.carafe.peptide_results_file == null) {
            lines << ['Digestion options of DIA-NN library prediction for the Carafe training search', diann_digestion_options(digestion)]
        }
        lines << ['Digestion options of Carafe', carafe_digestion_options(digestion)]
    }
    if (source == 'osprey') {
        lines << ['Digestion options of Osprey library prediction', osprey_digestion_options(digestion)]
    }
    if (normalized_search_engine() == 'encyclopedia') {
        lines << ['Digestion options of the EncyclopeDIA search', encyclopedia_digestion_options(digestion) ?:
            (row.encyclopedia == null ? 'none (it has no enzyme with this rule, and needs it for one of its scores only)'
                                      : 'none (trypsin is its default)')]
    }
    if (!params.skyline.skip) {
        lines << ['Digestion options of Skyline', skyline_digestion_settings() ?:
            'none (Skyline uses those of skyline.template_file; a warning in the log says if they differ from the ones above or were not compared)']
    }
    return lines.collect { [it[0], it[1].toString().replace("'", '')] }
}

/**
 * The settings of a Skyline template that say which peptides a document takes, or null when they
 * cannot be read, whatever the reason.
 *
 * Only the block <settings_summary> is read, with which a .sky file starts, so the size of the
 * document does not matter. What an attribute means when it is not there is what Skyline
 * takes it for (pwiz_tools/Skyline/Model/DocSettings/Enzyme.cs and PeptideSettings.cs).
 *
 * (No loop and no `finally`: Nextflow 26.04 compiles neither in workflow code.)
 */
def read_template_digestion(template) {
    try {
        def text = ''
        new java.util.zip.ZipInputStream(java.nio.file.Files.newInputStream(template)).withCloseable { zip ->
            def entry = null
            (1..10000).find { entry = zip.getNextEntry(); entry == null || entry.name.endsWith('.sky') }
            text = entry == null ? '' : new String(zip.readNBytes(5000000), 'UTF-8')
        }
        def start = text.indexOf('<settings_summary')
        def end = text.indexOf('</settings_summary>')
        if (start < 0 || end < 0) {
            return null
        }
        def settings = new groovy.xml.XmlSlurper().parseText(text.substring(start, end) + '</settings_summary>')
        def enzyme = settings.peptide_settings.enzyme[0].attributes()
        def digest = settings.peptide_settings.digest_settings[0].attributes()
        def filter = settings.peptide_settings.peptide_filter[0].attributes()
        def libraries = settings.peptide_settings.peptide_libraries[0].attributes()
        // One terminus: `cut`, `no_cut` and `sense` (C or N). Both: a pair of attributes for each.
        def cut = enzyme.cut ?: enzyme.cut_c ?: ''
        def no_cut = enzyme.no_cut ?: enzyme.no_cut_c ?: ''
        def sense_n = enzyme.sense == 'N'
        def rule = [
            after:      sense_n ? '' : cut,
            not_before: sense_n ? '' : no_cut,
            before:     sense_n ? cut : (enzyme.sense ? '' : enzyme.cut_n ?: ''),
            not_after:  sense_n ? no_cut : (enzyme.sense ? '' : enzyme.no_cut_n ?: ''),
        ]
        if (!rule.after && !rule.before) {
            return null
        }
        return [
            enzyme_name:         enzyme.name ?: '',
            rule:                rule,
            semi:                enzyme.semi == 'true',
            missed_cleavages:    digest.max_missed_cleavages as Integer,
            exclude_ragged_ends: digest.exclude_ragged_ends == 'true',
            charges:             settings.transition_settings.transition_filter[0].attributes().precursor_charges.tokenize(',').collect { it.trim() },
            lengths:             [filter.min_length as Integer, filter.max_length as Integer],
            applies_lengths:     libraries.pick in ['filter', 'both'],
        ]
    } catch (Exception e) {
        log.debug "Could not read the settings of the Skyline template ${template} (${e})"
        return null
    }
}

// The enzyme of the workflow's table that cuts by a template's rule, or null. The rule decides, not the name.
def enzyme_with_rule(Map rule) {
    return rule.not_after ? null : enzyme_table().find { row ->
        ['after', 'before', 'not_before'].every { row[it].toSet() == rule[it].toSet() } }
}

/**
 * Compare a template with the parameters: the enzyme by its rule, the missed cleavages, the
 * charges, and the lengths when the template applies them.
 *
 * @return [differences: what can be set otherwise ([text: ..., lines: the lines to write]),
 *          beyond: what no value of the parameters expresses (a list of texts)]
 */
def compare_template_digestion(Map template, Map digestion) {
    def limits = digestion_limits()
    def differences = []
    def beyond = []

    def row = enzyme_with_rule(template.rule)
    def enzyme_text = "its enzyme is `${template.enzyme_name}` (${cleavage_rule_text(template.rule)}${template.semi ? ', semi-specific' : ''})"
    if (row == null || template.semi) {
        beyond << enzyme_text
    } else if (row.name != digestion.enzyme) {
        differences << [text: "${enzyme_text}; digestion.enzyme is '${digestion.enzyme}'", lines: ["digestion.enzyme = '${row.name}'"]]
    }

    def missed_text = "it allows ${template.missed_cleavages} missed cleavage${template.missed_cleavages == 1 ? '' : 's'}"
    if (template.missed_cleavages > limits.missed_cleavages[1]) {
        beyond << missed_text
    } else if (template.missed_cleavages != digestion.missed_cleavages) {
        differences << [text: "${missed_text}; digestion.missed_cleavages is ${digestion.missed_cleavages}",
                        lines: ["digestion.missed_cleavages = ${template.missed_cleavages}"]]
    }
    if (template.exclude_ragged_ends) {
        beyond << "it excludes ragged ends (peptides beside two cleavage sites in a row)"
    }

    def charges = template.charges.every { it ==~ /\d+/ } ? template.charges.collect { it as Integer }.toSet().sort() : []
    def charge_text = "its precursor charges are ${template.charges.join(', ') ?: 'none'}"
    if (!charges || charges != (charges[0]..charges[-1]).toList() || charges[0] < limits.charge[0] || charges[-1] > limits.charge[1]) {
        beyond << charge_text
    } else if ([charges[0], charges[-1]] != [digestion.min_charge, digestion.max_charge]) {
        differences << [text: "${charge_text}; precursors.min_charge is ${digestion.min_charge} and precursors.max_charge is ${digestion.max_charge}",
                        lines: ["precursors.min_charge = ${charges[0]}", "precursors.max_charge = ${charges[-1]}"]]
    }

    if (template.applies_lengths) {
        def length_text = "it takes peptides of ${template.lengths[0]} to ${template.lengths[1]} residues"
        if (template.lengths[0] < limits.length[0] || template.lengths[1] > limits.length[1]) {
            beyond << length_text
        } else if (template.lengths != [digestion.min_length, digestion.max_length]) {
            differences << [text: "${length_text}; digestion.min_length is ${digestion.min_length} and digestion.max_length is ${digestion.max_length}",
                            lines: ["digestion.min_length = ${template.lengths[0]}", "digestion.max_length = ${template.lengths[1]}"]]
        }
    }
    return [differences: differences, beyond: beyond]
}

/**
 * Stop the run when a Skyline template of the user's (skyline.template_file) takes other
 * peptides than the parameters ask for: Skyline would leave what was found out of the document
 * without a message. The template is never changed. Called where the template is resolved
 * (subworkflows/get_input_files.nf), so for a local one or one given as a URL before any task starts. It is not a process because on
 * the `standard` profile, which runs one task at a time, a process would wait its turn.
 *
 * What the parameters cannot express (semi-specific digestion, another enzyme, charges with a
 * gap, ...) is used as it is, with a warning, when nothing is predicted: the user made the
 * template and the library for each other. When a program predicts the library, or with
 * Cascadia, it stops the run too, because no configuration could make the two agree.
 *
 * @return The template, so that the function can stand in a channel's `map`.
 */
def check_template_digestion(template) {
    if (params.skyline.skip) {
        return template
    }
    def settings = read_template_digestion(template)
    if (settings == null) {
        log.warn "The settings of the Skyline template (skyline.template_file: ${params.skyline.template_file}) could not be read, so " +
                 "it was not checked whether it takes the peptides and charges of digestion.* and precursors.*. " +
                 "What it does not take will be missing from the Skyline document without a message."
        return template
    }
    def digestion = requested_digestion()
    def source = modification_library_source()
    def result = compare_template_digestion(settings, digestion)
    def beyond_stops = result.beyond && source != 'user'

    if (result.differences || beyond_stops) {
        def message = "The Skyline template and the parameters for the peptides to look for do not agree.\n" +
                      "  `skyline.template_file`: ${params.skyline.template_file}\n" +
                      "  Skyline leaves out of the document what its settings do not take, without a message.\n"
        if (result.differences) {
            message += "  In the template:\n" + result.differences.collect { "  - ${it.text}.\n" }.join('') +
                       "  If the template is right, write in the configuration:\n" +
                       result.differences.collect { it.lines }.flatten().collect { "      ${it}\n" }.join('') +
                       "  If the parameters are right, change the template, or remove skyline.template_file to use the default one.\n"
        }
        if (beyond_stops) {
            message += "  In the template, and not possible with the parameters:\n" + result.beyond.collect { "  - ${it}.\n" }.join('') +
                       "  ${modification_source_description(source).why}\n" +
                       "  So this template cannot be used in this run. Change it, or remove skyline.template_file to use the default one.\n"
        }
        error message + "  See the \"Peptides and charges\" page of the workflow documentation."
    }
    if (result.beyond) {
        log.warn "The Skyline template has settings that digestion.* and precursors.* cannot express. They are used as they are, " +
                 "because the spectral library is yours: ${result.beyond.join('; ')}."
    }
    if (!settings.applies_lengths) {
        warn_about_lengths_without_effect(digestion)
    }
    return template
}
