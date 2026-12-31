// Post-translational modifications: one table, and everything that is derived from it.
//
// The user states the modifications once, for every program:
//
//   modifications.fixed        = ['Carbamidomethyl@C']
//   modifications.variable     = ['Oxidation@M', 'Phospho@STY']
//   modifications.max_variable = 2
//
// and the workflow writes each program's own options: DIA-NN's `--var-mod`, Carafe's
// `-varMod`, Osprey's `--var-mod` and Skyline's `--pep-add-mod`. A request that the program
// which makes this run's spectral library cannot honour stops the run at startup, because
// every one of those programs fails silently or after the search when it is asked for a
// modification it does not know.
//
// The table below is the only place that knows a modification. The parser, the startup
// check, the translators and the list printed in an error message read it; the table in
// docs/source/modifications.rst is a copy of it. To add a modification, add a row here (with
// its UniMod id and mass, and a real run that shows Skyline takes the name) and to that page.
//
// See docs/source/modifications.rst and SPECIFICATION.md, "Modifications".

include { diann_image_version } from './diann.nf'
include { carafe_library_requested } from './utils.nf'

/**
 * The modifications the workflow knows: one row per modification and site.
 *
 *   entry           how the user writes it: <UniMod title>@<site>
 *   unimod, mass    the UniMod id and monoisotopic mass (the text given to DIA-NN)
 *   diann_site      DIA-NN's site code for `--var-mod` (`*n` is the protein N-terminus), or null
 *                   when DIA-NN has no code for the site
 *   diann_predicts  whether DIA-NN's library predictor knows the modification. For one it does
 *                   not know, 1.8.1 leaves the peptides out and 2.3.0 predicts them as if
 *                   unmodified, both with exit status 0
 *   diann_builtin   whether DIA-NN knows the name `UniMod:<id>` without being told
 *   carafe, osprey  the number of the modification in that program's table, or null
 *   cascadia        whether Cascadia's model always searches it (the model cannot be told)
 *   skyline         Skyline's name for it, given with `--pep-add-mod`. One Skyline name can
 *                   stand for several rows: `Phospho (ST)`, `Deamidated (NQ)`
 *
 * Checked by runs (2026-12-21 and 22; nf-skyline-dia-ms-test/ptm-dev/): DIA-NN 1.8.1 and 2.3.0,
 * Carafe 2.2.0, Osprey 26.1.1.348, Cascadia 0.0.8, SkylineCmd 26.1.1.120.
 */
def modification_table() {
    return [
        [entry: 'Carbamidomethyl@C', name: 'Carbamidomethyl', site: 'C', unimod: 4, mass: '57.021464',
         diann_site: 'C', diann_predicts: true, diann_builtin: true, carafe: 1, osprey: 1, cascadia: true,
         skyline: 'Carbamidomethyl (C)'],
        [entry: 'Oxidation@M', name: 'Oxidation', site: 'M', unimod: 35, mass: '15.994915',
         diann_site: 'M', diann_predicts: true, diann_builtin: true, carafe: 2, osprey: 2, cascadia: true,
         skyline: 'Oxidation (M)'],
        [entry: 'Phospho@S', name: 'Phospho', site: 'S', unimod: 21, mass: '79.966331',
         diann_site: 'S', diann_predicts: true, diann_builtin: true, carafe: 7, osprey: 7, cascadia: false,
         skyline: 'Phospho (ST)'],
        [entry: 'Phospho@T', name: 'Phospho', site: 'T', unimod: 21, mass: '79.966331',
         diann_site: 'T', diann_predicts: true, diann_builtin: true, carafe: 8, osprey: 8, cascadia: false,
         skyline: 'Phospho (ST)'],
        [entry: 'Phospho@Y', name: 'Phospho', site: 'Y', unimod: 21, mass: '79.966331',
         diann_site: 'Y', diann_predicts: true, diann_builtin: true, carafe: 9, osprey: 9, cascadia: false,
         skyline: 'Phospho (Y)'],
        [entry: 'GG@K', name: 'GG', site: 'K', unimod: 121, mass: '114.042927',
         diann_site: 'K', diann_predicts: true, diann_builtin: true, carafe: 10, osprey: 10, cascadia: false,
         skyline: 'GG (K)'],
        [entry: 'Deamidated@N', name: 'Deamidated', site: 'N', unimod: 7, mass: '0.984016',
         diann_site: 'N', diann_predicts: true, diann_builtin: true, carafe: 3, osprey: 3, cascadia: true,
         skyline: 'Deamidated (NQ)'],
        [entry: 'Deamidated@Q', name: 'Deamidated', site: 'Q', unimod: 7, mass: '0.984016',
         diann_site: 'Q', diann_predicts: true, diann_builtin: true, carafe: 4, osprey: 4, cascadia: true,
         skyline: 'Deamidated (NQ)'],
        // Cascadia's model has an N-terminal acetyl, but the workflow deletes those rows before
        // the library is built (audit item R84), so it is refused there for now. Carafe stops
        // when it writes one in EncyclopeDIA's library format (modification_supported()).
        [entry: 'Acetyl@Protein_N-term', name: 'Acetyl', site: 'Protein_N-term', unimod: 1, mass: '42.010565',
         diann_site: '*n', diann_predicts: true, diann_builtin: true, carafe: 5, osprey: 5, cascadia: false,
         skyline: 'Acetyl (N-term)'],
        [entry: 'Acetyl@K', name: 'Acetyl', site: 'K', unimod: 1, mass: '42.010565',
         diann_site: 'K', diann_predicts: false, diann_builtin: true, carafe: 6, osprey: 6, cascadia: false,
         skyline: 'Acetyl (K)'],
        // DIA-NN cannot limit a modification of a residue to the peptide N-terminus (`nQ` is
        // every N-terminus and every Q), so it has no site code for these two.
        [entry: 'Gln->pyro-Glu@N-term:Q', name: 'Gln->pyro-Glu', site: 'N-term:Q', unimod: 28, mass: '-17.026549',
         diann_site: null, diann_predicts: false, diann_builtin: true, carafe: null, osprey: 28, cascadia: false,
         skyline: 'Gln->pyro-Glu (N-term Q)'],
        [entry: 'Glu->pyro-Glu@N-term:E', name: 'Glu->pyro-Glu', site: 'N-term:E', unimod: 27, mass: '-18.010565',
         diann_site: null, diann_predicts: false, diann_builtin: true, carafe: null, osprey: 27, cascadia: false,
         skyline: 'Glu->pyro-Glu (N-term E)'],
        [entry: 'Methyl@K', name: 'Methyl', site: 'K', unimod: 34, mass: '14.015650',
         diann_site: 'K', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Methyl (K)'],
        [entry: 'Methyl@R', name: 'Methyl', site: 'R', unimod: 34, mass: '14.015650',
         diann_site: 'R', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Methyl (R)'],
        [entry: 'Dimethyl@K', name: 'Dimethyl', site: 'K', unimod: 36, mass: '28.031300',
         diann_site: 'K', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Dimethyl (K)'],
        [entry: 'Dimethyl@R', name: 'Dimethyl', site: 'R', unimod: 36, mass: '28.031300',
         diann_site: 'R', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Dimethyl (R)'],
        [entry: 'Trimethyl@K', name: 'Trimethyl', site: 'K', unimod: 37, mass: '42.046950',
         diann_site: 'K', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Trimethyl (K)'],
        [entry: 'Trimethyl@R', name: 'Trimethyl', site: 'R', unimod: 37, mass: '42.046950',
         diann_site: 'R', diann_predicts: false, diann_builtin: false, carafe: null, osprey: null, cascadia: false,
         skyline: 'Trimethyl (R)'],
    ]
}

/**
 * Where each Skyline modification sits, for the check of a template that already has
 * modifications (skyline_template_check_lines()): the residues, and `N` for a modification of
 * the peptide N-terminus. Skyline has no protein terminus: `Acetyl (N-term)` is any peptide's.
 */
def skyline_modification_sites() {
    return [
        'Carbamidomethyl (C)':      [residues: 'C',  terminus: ''],
        'Oxidation (M)':            [residues: 'M',  terminus: ''],
        'Phospho (ST)':             [residues: 'ST', terminus: ''],
        'Phospho (Y)':              [residues: 'Y',  terminus: ''],
        'GG (K)':                   [residues: 'K',  terminus: ''],
        'Deamidated (NQ)':          [residues: 'NQ', terminus: ''],
        'Acetyl (N-term)':          [residues: '',   terminus: 'N'],
        'Acetyl (K)':               [residues: 'K',  terminus: ''],
        'Gln->pyro-Glu (N-term Q)': [residues: 'Q',  terminus: 'N'],
        'Glu->pyro-Glu (N-term E)': [residues: 'E',  terminus: 'N'],
        'Methyl (K)':               [residues: 'K',  terminus: ''],
        'Methyl (R)':               [residues: 'R',  terminus: ''],
        'Dimethyl (K)':             [residues: 'K',  terminus: ''],
        'Dimethyl (R)':             [residues: 'R',  terminus: ''],
        'Trimethyl (K)':            [residues: 'K',  terminus: ''],
        'Trimethyl (R)':            [residues: 'R',  terminus: ''],
    ]
}

// Names that are accepted for a UniMod title.
def modification_name_aliases() {
    return ['GlyGly': 'GG']
}

/**
 * The rows of the table that a list of entries asks for, in the order of the table and each
 * once, so that two ways of writing one request (`Phospho@STY`; `Phospho@S`, `Phospho@T`,
 * `Phospho@Y`; either in any order) give the same options, and a resumed run repeats nothing.
 *
 * Grammar of an entry: `<name>@<sites>`. The name is the UniMod title, case as written there.
 * The sites are residue letters (`M`, `STY`), `Protein_N-term`, `N-term` (any peptide
 * N-terminus) or `N-term:<letter>` (that residue at a peptide N-terminus).
 *
 * Stops the run with one message for every entry that is not written that way or is not in
 * the table.
 *
 * @param entries    The parameter's value: a list of strings, or null.
 * @param param_name The parameter, for the message.
 */
def parse_modification_entries(entries, String param_name) {
    if (entries == null) {
        return []
    }
    if (!(entries instanceof List)) {
        error "Parameter `${param_name}` must be a list, as in ${param_name} = ['Oxidation@M', 'Phospho@STY'].\n" +
              "  Got: ${entries}"
    }
    def table = modification_table()
    def known_names = table.collect { it.name }.unique()
    def aliases = modification_name_aliases()
    def wanted = []
    def problems = []
    entries.each { raw ->
        def text = raw == null ? '' : raw.toString()
        def matcher = (text =~ /^([^@\s]+)@(\S+)$/)
        if (!matcher.matches()) {
            problems << "`${text}` is not written as <name>@<sites>."
            return
        }
        def given_name = matcher.group(1)
        def site_text = matcher.group(2)
        def name = aliases.containsKey(given_name) ? aliases[given_name] : given_name
        def sites
        if (site_text ==~ /[A-Z]+/) {
            sites = site_text.toList().collect { it.toString() }.unique()
        } else if (site_text == 'Protein_N-term' || site_text == 'N-term' || site_text ==~ /N-term:[A-Z]/) {
            sites = [site_text]
        } else {
            problems << "`${text}`: `${site_text}` is not a site. Sites are residue letters (`M`, `STY`), " +
                        "`Protein_N-term`, `N-term` or `N-term:<letter>`."
            return
        }
        if (!(name in known_names)) {
            def same_letters = known_names.find { it.equalsIgnoreCase(name) }
            problems << "`${text}`: no modification named `${given_name}` is in the workflow's table." +
                        (same_letters ? " Names are written as UniMod writes them: `${same_letters}`." : '')
            return
        }
        sites.each { site ->
            def row = table.find { it.name == name && it.site == site }
            if (row == null) {
                def has = table.findAll { it.name == name }.collect { "`${it.entry}`" }.join(', ')
                problems << "`${text}`: the workflow's table has no `${name}@${site}`. It has ${has}."
            } else {
                wanted << row.entry
            }
        }
    }
    if (problems) {
        error "Parameter `${param_name}` holds ${problems.size() == 1 ? 'an entry' : 'entries'} that cannot be used:\n" +
              problems.collect { "  - ${it}" }.join('\n') + "\n" +
              "  An entry is <name>@<sites>, as in ${param_name} = ['Oxidation@M', 'Phospho@STY'].\n" +
              "  The modifications of the workflow's table: ${table.collect { it.entry }.join(', ')}.\n" +
              "  See the \"Modifications\" page of the workflow documentation."
    }
    return table.findAll { it.entry in wanted }
}

/**
 * What the run was asked for: the rows of the fixed and of the variable modifications, and
 * the most variable modifications on one peptide (all of them together).
 *
 * Stops the run when modifications.fixed is null (see below).
 */
def requested_modifications() {
    def settings = params.modifications ?: [:]
    // null is "not set, use the default" for most parameters of this workflow and would be
    // "no fixed modification" here, which changes the whole search. It is refused, so that
    // neither reading is taken by mistake. (For modifications.variable both readings are the
    // same: none.)
    if (settings.fixed == null) {
        error "Parameter `modifications.fixed` is null, which could mean the default or none.\n" +
              "  Write one of the two:\n" +
              "  - modifications.fixed = ['Carbamidomethyl@C']   (the default: carbamidomethylated cysteine)\n" +
              "  - modifications.fixed = []                      (no fixed modification)\n" +
              "  or remove the line, which gives the default."
    }
    return [
        fixed:        parse_modification_entries(settings.fixed, 'modifications.fixed'),
        variable:     parse_modification_entries(settings.variable, 'modifications.variable'),
        max_variable: settings.max_variable == null ? 1 : (settings.max_variable as Integer),
    ]
}

// The search engine as the checks compare it: lower case, 'null' for a run without a search.
def normalized_search_engine() {
    return params.search_engine == null ? 'null' : params.search_engine.toString().toLowerCase().trim()
}

/**
 * What makes the spectral library of this run, which decides whose list a request must be in:
 *
 *   'diann'     DIA-NN's predictor: a DIA-NN search with no library given and no Carafe input
 *   'carafe'    Carafe: its inputs are set, with a DIA-NN or an EncyclopeDIA search
 *   'osprey'    Osprey's predictor: an Osprey search with no library given
 *   'cascadia'  Cascadia's model
 *   'user'      nothing predicts: a library of the user's, with any search engine or none
 *
 * Skyline is asked in every case, unless skyline.skip is set.
 */
def modification_library_source() {
    def engine = normalized_search_engine()
    if (engine == 'cascadia') {
        return 'cascadia'
    }
    if (engine == 'osprey') {
        return params.spectral_library ? 'user' : 'osprey'
    }
    if (carafe_library_requested()) {
        return 'carafe'
    }
    if (engine == 'diann' && !params.spectral_library) {
        return 'diann'
    }
    return 'user'
}

// The program of a library source, as an error message names it, and why it is this run's.
def modification_source_description(String source) {
    def descriptions = [
        diann:    [program: "DIA-NN's library predictor",
                   why: "In this run DIA-NN predicts the spectral library from the FASTA " +
                        "(search_engine = 'diann', no spectral_library, no Carafe input)."],
        carafe:   [program: 'Carafe',
                   why: "In this run Carafe makes the spectral library (a carafe.* input is set)."],
        osprey:   [program: "Osprey's library predictor",
                   why: "In this run Osprey predicts the spectral library from the FASTA " +
                        "(search_engine = 'osprey', no spectral_library)."],
        cascadia: [program: "Cascadia's model",
                   why: "Cascadia cannot be told what to search: its model decides (search_engine = 'cascadia')."],
    ]
    return descriptions[source]
}

/**
 * Whether the program that makes the library can do a row. A library of the user's is searched
 * as it is, so every row of the table is accepted for it.
 */
def modification_supported(row, String source) {
    if (source == 'diann') {
        return row.diann_predicts
    }
    if (source == 'carafe') {
        // Carafe crashes writing a protein N-terminal acetyl in EncyclopeDIA's library format.
        if (row.entry == 'Acetyl@Protein_N-term' && normalized_search_engine() == 'encyclopedia') {
            return false
        }
        return row.carafe != null
    }
    if (source == 'osprey') {
        return row.osprey != null
    }
    if (source == 'cascadia') {
        return row.cascadia
    }
    return true
}

// True for DIA-NN 2 and later. A tag with no recognizable version counts as one, as it does
// wherever the workflow has to guess the version from the image tag (modules/diann.nf).
def diann_is_version_2() {
    def version = diann_image_version()
    return version == null || version[0] >= 2
}

// The DIA-NN version as the image tag writes it (`1.8.1`), for a message; the tag itself when
// it has no recognizable version.
def diann_version_text() {
    def image_tag = params.images.diann.toString().tokenize(':').last()
    def version_match = (image_tag =~ /\d+(\.\d+)+/)
    return version_match.find() ? version_match.group(0) : image_tag
}

// A modification's mass as Skyline's reports write it: a whole number.
def rounded_modification_mass(row) {
    return Math.round(row.mass as double)
}

/**
 * The residue that two sites of the table share, or null when they share none: the same
 * residue; a residue and that residue at the peptide N-terminus (`Q`, `N-term:Q`); a residue
 * and the protein N-terminus, which to Skyline and in a .blib is the first residue of any
 * peptide, so it shares every residue.
 *
 * With the table as it is, only two of these ways lead to a refusal (the same residue, and
 * the protein N-terminus as the first of the two sites, because the rows are compared in the
 * order of the table). The others are for rows to come.
 */
def shared_modification_residue(String first, String second) {
    def first_residue = first.startsWith('N-term:') ? first.substring(7) : first
    def second_residue = second.startsWith('N-term:') ? second.substring(7) : second
    if (first == 'Protein_N-term' && second == 'Protein_N-term') {
        return null
    }
    if (first == 'Protein_N-term') {
        return second_residue
    }
    if (second == 'Protein_N-term') {
        return first_residue
    }
    return first_residue == second_residue ? first_residue : null
}

/**
 * Stop the run when the modification parameters ask for something that cannot be done, and
 * log what each program will be given.
 *
 * Refused whatever the program: an entry that is not in the table or not written as
 * `<name>@<sites>`; a fixed modification other than `Carbamidomethyl@C`; one entry as fixed
 * and as variable; two modifications of the same whole-number mass on one residue, which a
 * `.blib` and Skyline's reports cannot tell apart (the protein N-terminus counts as the first
 * residue of any peptide); `modifications.max_variable` outside 1 to 5.
 * Refused for this run: a modification that the program which makes the library cannot do
 * (modification_library_source()); trimethylation, or pyro-Glu from glutamic acid, with a
 * .blib library that is converted for a DIA-NN or an EncyclopeDIA search; more than five
 * variable modifications for the library prediction of DIA-NN 1.x.
 * Refused first: one of the three Carafe parameters that these replaced
 * (check_removed_carafe_modification_parameters()), then a modification option written into
 * one of the option strings (check_shared_options_in_strings()), then a
 * modifications.fixed that is null (requested_modifications()).
 *
 * @return The lines of modification_report(), for nextflow_run_details.txt.
 */
def check_modifications() {
    check_removed_carafe_modification_parameters()
    check_shared_options_in_strings()

    def mods = requested_modifications()
    def source = modification_library_source()
    def table = modification_table()

    def other_fixed = mods.fixed.findAll { it.entry != 'Carbamidomethyl@C' }
    if (other_fixed) {
        error "Parameter `modifications.fixed` asks for ${other_fixed.collect { "`${it.entry}`" }.join(', ')}, " +
              "which is not supported as a fixed modification yet.\n" +
              "  In this version a fixed modification is carbamidomethylated cysteine or none:\n" +
              "  - modifications.fixed = ['Carbamidomethyl@C']   (the default)\n" +
              "  - modifications.fixed = []                      (cysteine is not alkylated)\n" +
              "  A modification that is on some copies of a residue only goes in modifications.variable."
    }

    def both = mods.fixed.findAll { row -> mods.variable.any { it.entry == row.entry } }
    if (both) {
        error "${both.collect { "`${it.entry}`" }.join(', ')} ${both.size() == 1 ? 'is' : 'are'} in both " +
              "`modifications.fixed` and `modifications.variable`.\n" +
              "  A modification is one or the other: fixed is on every copy of the residue, variable on some.\n" +
              "  - To search the residue with and without it, set modifications.fixed = [] and keep it in\n" +
              "    modifications.variable.\n" +
              "  - Otherwise remove it from modifications.variable."
    }

    // A .blib writes a mass with one decimal and Skyline's reports write a whole number, so two
    // modifications of one residue with the same whole-number mass (acetyl and trimethyl K,
    // both K[+42]) become one in the document: Skyline lists every such peptide twice and the
    // quantity table step stops on it.
    //
    // The protein N-terminus counts as every residue here. Skyline has no protein terminus:
    // its `Acetyl (N-term)` is the first residue of any peptide, and a .blib writes a terminal
    // modification on that residue. So a library peptide that starts with a trimethylated K
    // or R (K[+42.0]...) is taken for both, and was in the document twice in a run
    // (2026-12-23, a hand-made library). The same name on both (Acetyl@Protein_N-term with
    // Acetyl@K) is one mass and one peptide, and is allowed.
    def collisions = []
    def all_rows = mods.fixed + mods.variable
    all_rows.eachWithIndex { first, index ->
        all_rows.drop(index + 1).each { second ->
            def residue = shared_modification_residue(first.site, second.site)
            if (residue != null && first.name != second.name &&
                    rounded_modification_mass(first) == rounded_modification_mass(second)) {
                def mass = rounded_modification_mass(first)
                def written = "${residue}[${mass >= 0 ? '+' : ''}${mass}]"
                collisions << "`${first.entry}` and `${second.entry}` (both ${written}" +
                              (first.site == second.site ? '' : ' at the start of a peptide') + ")"
            }
        }
    }
    if (collisions) {
        error "The modification parameters ask for two modifications of the same whole-number mass on one residue: " +
              "${collisions.join('; ')}.\n" +
              "  The spectral library given to Skyline (.blib) and Skyline's reports write a modification as\n" +
              "  its rounded mass, so the two cannot be told apart there: every such peptide would be in\n" +
              "  the document twice. Remove one of them.\n" +
              "  (A modification of the protein N-terminus is one of the first residue of any peptide to\n" +
              "  Skyline and in a .blib, so it meets a modification of that residue there.)"
    }

    if (mods.max_variable < 1 || mods.max_variable > 5) {
        error "Parameter `modifications.max_variable` must be from 1 to 5. Got: ${mods.max_variable}\n" +
              "  It is the most variable modifications on one peptide, all kinds together. The spectral\n" +
              "  library grows with it very fast: phosphorylation with 3 is about 12 times the library\n" +
              "  without modifications."
    }

    // The converter that a .blib goes through before a DIA-NN or an EncyclopeDIA search reads
    // the one-decimal masses of the .blib and puts exact ones back from a fixed list. Two
    // modifications of the table come out of it with the wrong mass, and the peptides would be
    // searched with it and be in the document under the name that was asked for:
    //   - trimethyl: in the list [+42.0] is acetyl, 0.036 too light (24 ppm for a peptide of
    //     the test library; 2026-12-23, audit item R88);
    //   - pyro-Glu from glutamic acid: E[-18.0] is not in the list and stays -18.0 for
    //     -18.010565, 0.011 too heavy (7 ppm for a doubly charged precursor of m/z 741;
    //     2026-12-24). Pyro-Glu from glutamine, Q[-17.0], is in the list and comes out exact.
    // A .dlib keeps the mass, and Osprey and Skyline read a .blib themselves.
    def not_from_blib = (mods.fixed + mods.variable).findAll {
        it.name == 'Trimethyl' || it.entry == 'Glu->pyro-Glu@N-term:E' }
    if (not_from_blib && source == 'user' && normalized_search_engine() in ['diann', 'encyclopedia'] &&
            params.spectral_library.toString().endsWith('.blib')) {
        def formats = normalized_search_engine() == 'diann'
            ? "a .dlib, a DIA-NN .tsv or, with DIA-NN 2, a .parquet" : 'a .dlib or an .elib'
        def reasons = ''
        if (not_from_blib.any { it.name == 'Trimethyl' }) {
            reasons += "  A .blib writes trimethyl and acetyl alike ([+42.0]), and the conversion before the search\n" +
                       "  reads both as acetyl, so the peptides would be searched with the wrong mass.\n"
        }
        if (not_from_blib.any { it.entry == 'Glu->pyro-Glu@N-term:E' }) {
            reasons += "  A .blib writes pyro-Glu from glutamic acid as E[-18.0], and the conversion before the search\n" +
                       "  keeps that number for -18.010565, so the peptides would be searched with the wrong mass.\n"
        }
        error "`modifications.variable` asks for ${not_from_blib.collect { "`${it.entry}`" }.join(', ')}, which cannot be searched " +
              "with a .blib library and search_engine = '${normalized_search_engine()}'.\n" +
              "  `spectral_library`: ${params.spectral_library}\n" +
              reasons +
              "  - Give the library in another format: ${formats}.\n" +
              "  See the \"Modifications\" page of the workflow documentation."
    }

    if (source != 'user') {
        def description = modification_source_description(source)

        // Cascadia's model treats every cysteine as carbamidomethylated.
        if (source == 'cascadia' && !mods.fixed.any { it.entry == 'Carbamidomethyl@C' }) {
            error "Parameter `modifications.fixed` must be ['Carbamidomethyl@C'] with search_engine = 'cascadia'.\n" +
                  "  ${description.why}\n" +
                  "  It reads every cysteine as carbamidomethylated, so the Skyline document must as well."
        }

        def refused = (mods.fixed + mods.variable).findAll { !modification_supported(it, source) }
        if (refused) {
            def which_param = refused.every { row -> mods.variable.any { it.entry == row.entry } }
                ? '`modifications.variable`' : 'The modification parameters'
            def asks = which_param.startsWith('`') ? 'asks' : 'ask'
            def can_do = table.findAll { modification_supported(it, source) }.collect { it.entry }
            def message = "${which_param} ${asks} for ${refused.collect { "`${it.entry}`" }.join(', ')}, " +
                          "which ${description.program} cannot do.\n" +
                          "  ${description.why}\n" +
                          "  It can do: ${can_do.join(', ')}.\n"
            if (source == 'carafe' && refused.any { it.entry == 'Acetyl@Protein_N-term' && it.carafe != null }) {
                message += "  Carafe can do Acetyl@Protein_N-term for a DIA-NN search only: it stops when it writes\n" +
                           "  one in the library format of EncyclopeDIA.\n"
            }
            if (source == 'cascadia' && refused.any { it.entry == 'Acetyl@Protein_N-term' }) {
                message += "  Cascadia's model also searches an N-terminal acetyl, but the workflow removes those\n" +
                           "  peptides before the library for Skyline is built, so it cannot be asked for yet.\n"
            }
            def elsewhere = ['diann', 'carafe', 'osprey'].findAll { other ->
                other != source && refused.every { row ->
                    other == 'diann' ? row.diann_predicts : (other == 'carafe' ? row.carafe != null : row.osprey != null) }
            }
            if (elsewhere) {
                def names = [diann: "DIA-NN's library predictor", carafe: 'Carafe', osprey: "Osprey's library predictor"]
                def others = elsewhere.collect { names[it] }
                message += "  - ${others.size() > 1 ? others[0..-2].join(', ') + ' and ' + others[-1] : others[0]} can do " +
                           "${refused.size() == 1 ? 'it' : 'all of them'}.\n"
            }
            if (source == 'carafe') {
                // A library given beside a Carafe input is ignored: Carafe's takes its place.
                message += "  - Without the Carafe input (the carafe.* file parameters) and with a spectral library of\n" +
                           "    your own (spectral_library), every modification of the workflow's table is accepted,\n" +
                           "    because nothing is predicted.\n"
            } else if (source != 'cascadia') {
                message += "  - With a spectral library of your own (spectral_library) every modification of the\n" +
                           "    workflow's table is accepted, because nothing is predicted.\n"
            }
            message += "  See the \"Modifications\" page of the workflow documentation."
            error message
        }
    }

    // DIA-NN 1.8.1 uses the first five --var-mod options and drops the rest with a warning.
    // Counted on what DIA-NN's library prediction is given in this run: every variable
    // modification when DIA-NN predicts the library of the search (six with
    // Carbamidomethyl@C as a variable one beside the five others its predictor knows); for
    // a Carafe library what the training search is given, which is never GG@K; nothing when
    // Carafe is handed a search result (carafe.peptide_results_file) and DIA-NN predicts
    // no library at all.
    //
    // The Carafe branch cannot stop a run with the table as it is: the training search is
    // given at most five names (Carbamidomethyl, Oxidation, Phospho, Deamidated, Acetyl). It
    // is here for the next row of the table that DIA-NN's predictor knows.
    def diann_predicted_rows = []
    if (source == 'diann') {
        diann_predicted_rows = mods.variable
    } else if (source == 'carafe' && params.carafe.peptide_results_file == null) {
        diann_predicted_rows = carafe_training_modifications(mods).variable
    }
    def diann_options = diann_var_mod_options(diann_predicted_rows)
    if (!diann_is_version_2() && diann_options.size() > 5) {
        error "`modifications.variable` asks for ${diann_options.size()} modifications" +
              (source == 'carafe' ? " in the search that makes Carafe's training data" : '') +
              ", and DIA-NN ${diann_version_text()} takes at most five.\n" +
              "  It would search the first five and drop the rest with a warning in its log.\n" +
              "  - Ask for five or fewer, or use a DIA-NN 2 image (images.diann)."
    }

    def report = modification_report(mods, source)
    def startup_lines = ["Modifications of this run, and what each program is given for them:"] +
                        report.collect { "  ${it[0]}: ${it[1]}" }
    if (mods.variable && normalized_search_engine() == 'diann' && params.diann.site_scoring && !diann_is_version_2()) {
        startup_lines << "diann.site_scoring is true, but DIA-NN ${diann_version_text()} cannot score the " +
                         "sites of a modification in this workflow; that needs a DIA-NN 2 image (images.diann). " +
                         "The modified peptides are searched all the same, and positional isomers stay separate peptides."
    }
    // One message, and a line break at its end: Nextflow 26.04 prints two messages in a row,
    // and the line that follows a message, on the end of the last line of the first.
    log.info startup_lines.join('\n') + '\n'
    return report
}

/**
 * What the run was asked for and what each program will be given for it, as [name, value]
 * pairs: logged at startup and written into nextflow_run_details.txt. (That file is written
 * through single quotes in a shell script, so no value may hold one.)
 */
def modification_report(Map mods, String source) {
    def engine = normalized_search_engine()
    def lines = []
    lines << ['Fixed modifications', mods.fixed ? mods.fixed.collect { it.entry }.join(', ') : 'none']
    lines << ['Variable modifications', mods.variable
        ? "${mods.variable.collect { it.entry }.join(', ')} (at most ${mods.max_variable} on one peptide)" : 'none']

    if (source == 'diann') {
        lines << ['Modification options of DIA-NN library prediction', diann_modification_digest_options(mods) ?: 'none']
    }
    if (source == 'carafe') {
        if (params.carafe.peptide_results_file == null) {
            def training = carafe_training_modifications(mods)
            lines << ['Modification options of DIA-NN library prediction for the Carafe training search',
                      diann_modification_digest_options(training) ?: 'none']
            lines << ['Modification options of the Carafe training search',
                      diann_modification_search_options(training) ?: 'none']
        }
        lines << ['Modification options of Carafe', carafe_modification_options(mods)]
    }
    if (source == 'osprey') {
        lines << ['Modification options of Osprey library prediction', osprey_modification_options(mods)]
    }
    if (engine == 'diann') {
        lines << ['Modification options of the DIA-NN search steps', diann_modification_search_options(mods) ?: 'none']
    }
    if (!params.skyline.skip) {
        lines << ['Modification options of Skyline', skyline_modification_args(mods) ?: 'none']
    }
    // nextflow_run_details.txt is written through single quotes, so the quotes around a
    // DIA-NN option with `*n` are left out here.
    return lines.collect { [it[0], it[1].toString().replace("'", '')] }
}

/**
 * DIA-NN's `--var-mod UniMod:<id>,<mass>,<sites>` options for a list of rows, one option per
 * modification with its sites joined (`STY`; `*nK`): DIA-NN ignores a second option of the
 * same name without a message. Rows for which DIA-NN has no site code are left out
 * (pyro-Glu, which only a library of the user's can hold: DIA-NN knows its name, searches it
 * as the library has it, and does not score its site, which is the peptide's first residue).
 */
def diann_var_mod_options(List rows) {
    def sites_by_name = [:]
    rows.findAll { it.diann_site != null }.each { row ->
        if (!sites_by_name.containsKey(row.name)) {
            sites_by_name[row.name] = [unimod: row.unimod, mass: row.mass, sites: []]
        }
        sites_by_name[row.name].sites << row.diann_site
    }
    // The protein N-terminus is `*n`: quoted, because the options are written into a shell
    // script as they are, and `*` is the shell's wildcard.
    return sites_by_name.collect { name, mod ->
        def value = "UniMod:${mod.unimod},${mod.mass},${mod.sites.join('')}"
        "--var-mod ${value.contains('*') ? "'${value}'" : value}"
    }
}

/**
 * The modification options of DIA-NN's library prediction (DIANN_BUILD_LIB), which are added
 * to diann.fasta_digest_params: `--unimod4` for carbamidomethylated cysteine, one `--var-mod`
 * per modification, `--var-mods <most per peptide>`, and with GG@K the option that stops
 * DIA-NN from cutting after a lysine that carries it (what DIA-NN's own GUI adds).
 *
 * Without a variable modification nothing but `--unimod4` is written: `--var-mods 0` does not
 * mean none to DIA-NN, declaring none does.
 */
def diann_modification_digest_options(Map mods) {
    def options = []
    if (mods.fixed.any { it.entry == 'Carbamidomethyl@C' }) {
        options << '--unimod4'
    }
    def var_mods = diann_var_mod_options(mods.variable)
    if (var_mods) {
        options.addAll(var_mods)
        options << "--var-mods ${mods.max_variable}"
    }
    if (mods.variable.any { it.entry == 'GG@K' }) {
        options << '--no-cut-after-mod UniMod:121'
    }
    return options.join(' ')
}

/**
 * The modification options of every DIA-NN search step (calibration, both passes, library
 * assembly, summary), which are added to diann.search_params.
 *
 * - DIA-NN 1.8.1: nothing. `--var-mod` in a search step does nothing there, and the option
 *   that switches its modification scoring on, `--monitor-mod`, changes the q-value BlibBuild
 *   filters on and left the library for Skyline without a modified peptide in a test. Never
 *   add `--monitor-mod`.
 * - DIA-NN 2 with diann.site_scoring: the `--var-mod` options again, which is what makes
 *   DIA-NN 2 score peptidoforms and localize sites. It reports fewer modified precursors that
 *   way, and fewer positional isomers of one peptide.
 * - DIA-NN 2 without it: only `--mod` for a modification whose name DIA-NN does not know
 *   (methylation, from a library of the user's). Without the declaration DIA-NN reports an
 *   unknown modification and switches part of its scoring off.
 */
def diann_modification_search_options(Map mods) {
    if (!mods.variable || !diann_is_version_2()) {
        return ''
    }
    if (params.diann.site_scoring) {
        return diann_var_mod_options(mods.variable).join(' ')
    }
    return mods.variable.findAll { !it.diann_builtin }
        .collect { "--mod UniMod:${it.unimod},${it.mass}" }.unique().join(' ')
}

/**
 * The request as the DIA-NN search that makes Carafe's training data is given it: without
 * the modifications DIA-NN's predictor does not know (Acetyl@K), and without GG@K, on which
 * Carafe stops when it reads the training report.
 */
def carafe_training_modifications(Map mods) {
    return [fixed: mods.fixed,
            variable: mods.variable.findAll { it.diann_predicts && it.entry != 'GG@K' },
            max_variable: mods.max_variable]
}

/**
 * Carafe's modification options: `-fixMod` and `-varMod` with the numbers of its table,
 * `-maxVar`, and `-mode phosphorylation` when phosphorylation is asked for. "None" is written
 * out as `0`: Carafe's own default for `-varMod` is oxidized methionine (audit item R82).
 */
def carafe_modification_options(Map mods) {
    def fixed = mods.fixed.collect { it.carafe }.sort()
    def variable = mods.variable.collect { it.carafe }.sort()
    def mode = mods.variable.any { it.name == 'Phospho' } ? 'phosphorylation' : 'general'
    return "-fixMod ${fixed ? fixed.join(',') : '0'} -varMod ${variable ? variable.join(',') : '0'} " +
           "-maxVar ${mods.max_variable} -mode ${mode}"
}

/**
 * Osprey's modification options, for its prediction steps only (the search steps refuse
 * them): `--fix-mod` and `--var-mod` with the numbers of its table, `0` for none, and
 * `--max-var`. All three are always written, because Osprey's own defaults are carbamidomethyl
 * C and oxidized M.
 */
def osprey_modification_options(Map mods) {
    def fixed = mods.fixed.collect { it.osprey }.sort()
    def variable = mods.variable.collect { it.osprey }.sort()
    return "--fix-mod ${fixed ? fixed.join(',') : '0'} --var-mod ${variable ? variable.join(',') : '0'} " +
           "--max-var ${mods.max_variable}"
}

/**
 * The options that give Skyline the modifications (SKYLINE_ADD_LIB): for each Skyline name
 * `--pep-add-mod="<name>"` with `--pep-add-mod-variable=True` or `False`.
 *
 * Always the full name. `--pep-add-unimod-aa` uses only the first of its letters without a
 * message (`STY` adds phospho on S and T, not on Y), so it is never used. Whether a
 * modification is variable is always written, because Skyline's default depends on the
 * modification.
 */
def skyline_modification_args(Map mods) {
    def args = []
    mods.fixed.collect { it.skyline }.unique().each {
        args << "--pep-add-mod=\"${it}\" --pep-add-mod-variable=False"
    }
    mods.variable.collect { it.skyline }.unique().each {
        args << "--pep-add-mod=\"${it}\" --pep-add-mod-variable=True"
    }
    return args.join(' ')
}

/**
 * The modifications that skyline_modification_args() adds, as SKYLINE_ADD_LIB writes them
 * down for the check of the template (modules/skyline_template_modifications.sh): one line
 * per Skyline name, tab-separated: name, residues, `N` for the peptide N-terminus, whether it
 * is variable, mass.
 */
def skyline_template_check_lines(Map mods) {
    def sites = skyline_modification_sites()
    def lines = []
    [[mods.fixed, 'false'], [mods.variable, 'true']].each { rows, variable ->
        rows.collect { it.skyline }.unique().each { name ->
            def row = rows.find { it.skyline == name }
            lines << [name, sites[name].residues, sites[name].terminus, variable, row.mass].join('\t')
        }
    }
    return lines.join('\n')
}

/**
 * What SKYLINE_ADD_LIB is given for the modifications:
 *
 *   args            the --pep-add-mod options (skyline_modification_args())
 *   template_check  the lines of skyline_template_check_lines()
 *   own_template    whether the template is the user's (skyline.template_file): the template
 *                   check stops on a fixed modification that the parameters do not name in a
 *                   template of the user's only (the default one is cleared instead)
 *   predicted_library whether the workflow predicts the library of this run, so that it is
 *                   known to hold no modification but those of the parameters. With a library
 *                   of the user's the template may be right, and a fixed modification that
 *                   does not meet one of the parameters' is left to it
 *   max_variable    the most variable modifications on one peptide, to which the document's
 *                   own limit is raised when it is lower (never lowered); 0 without a variable
 *                   modification, which leaves the document's limit alone
 *   clear_template  whether the template's modifications are removed first. Only for
 *                   `modifications.fixed = []` with the default template, which has
 *                   carbamidomethyl C as a fixed modification: modifications are otherwise
 *                   added to a template and never taken from one
 */
def skyline_modification_settings() {
    def mods = requested_modifications()
    return [
        args:           skyline_modification_args(mods),
        template_check: skyline_template_check_lines(mods),
        own_template:   params.skyline.template_file != null,
        predicted_library: modification_library_source() != 'user',
        max_variable:   mods.variable ? mods.max_variable : 0,
        clear_template: params.skyline.template_file == null &&
                        !mods.fixed.any { it.entry == 'Carbamidomethyl@C' },
    ]
}

/**
 * What every DIA-NN search step is given before the tolerance flags: diann.search_params,
 * then the modification options of the search steps, if there are any. Without a variable
 * modification this is diann.search_params as it is (an empty string when it is null).
 */
def diann_search_params_with_modifications() {
    def options = diann_modification_search_options(requested_modifications())
    return "${params.diann.search_params ?: ''} ${options}".trim()
}

/**
 * The sed expressions that give the requested modifications their UniMod names in a library
 * table converted from the user's .dlib or .blib (ENCYCLOPEDIA_DLIB_TO_TSV), one per line;
 * empty without a variable modification.
 *
 * EncyclopeDIA writes a modification into that table as a whole number (`K[+114]`). DIA-NN
 * knows a few of the numbers (+16, +57, +80), but not GlyGly, methyl, dimethyl or pyro-Glu:
 * DIA-NN 2.3.0 calls them unknown, although it was given the UniMod names with --var-mod or
 * --mod, does not score them, and switches off the algorithms that rely on peptide fragments
 * for the whole search. It reads +42 as acetyl, also when it is trimethyl (2026-12-23 and 24).
 *
 * A modification of the protein N-terminus (acetyl) has no residue to go by and is left to
 * DIA-NN, which knows its number. Pyro-Glu is at the start of the sequence, so only a residue
 * at the start of a column is renamed.
 */
def diann_library_name_script() {
    return requested_modifications().variable.findAll { it.site != 'Protein_N-term' }.collect { row ->
        def at_start = row.site.startsWith('N-term:')
        def residue = at_start ? row.site.substring(7) : row.site
        def mass = rounded_modification_mass(row)
        def before = at_start ? '\\t' : ''
        "s/${before}${residue}\\[${mass >= 0 ? '+' : ''}${mass}\\]/${before}${residue}(UniMod:${row.unimod})/g"
    }.join('\n')
}

// True when the Carafe step runs: its inputs are set, and the search engine is not Osprey,
// which tunes its own models on those files instead.
def carafe_step_runs() {
    return carafe_library_requested() && normalized_search_engine() != 'osprey'
}

/**
 * The options that say which peptides to look for, in each program's spelling, and the parameter
 * that each has become (modules/digestion.nf writes them). It is here and not there because
 * check_shared_options_in_strings() needs it and this file cannot include that one.
 */
def digestion_option_parameters(String program) {
    def names = [
        'DIA-NN':       ['--cut': 'digestion.enzyme', '--missed-cleavages': 'digestion.missed_cleavages',
                         '--min-pep-len': 'digestion.min_length', '--max-pep-len': 'digestion.max_length',
                         '--min-pr-charge': 'precursors.min_charge', '--max-pr-charge': 'precursors.max_charge'],
        'Carafe':       ['-enzyme': 'digestion.enzyme', '-miss_c': 'digestion.missed_cleavages',
                         '-minLength': 'digestion.min_length', '-maxLength': 'digestion.max_length',
                         '-min_pep_charge': 'precursors.min_charge', '-max_pep_charge': 'precursors.max_charge'],
        'Osprey':       ['--enzyme': 'digestion.enzyme', '--miss-c': 'digestion.missed_cleavages',
                         '--min-length': 'digestion.min_length', '--max-length': 'digestion.max_length',
                         '--min-pep-charge': 'precursors.min_charge', '--max-pep-charge': 'precursors.max_charge'],
        'EncyclopeDIA': ['-enzyme': 'digestion.enzyme'],
    ]
    return names[program]
}

/**
 * The words of an option string, with each option in the spelling the workflow's lists have: for
 * Osprey `--name=value` is read as `--name` and an underscore as a hyphen, as Osprey reads them,
 * and for Carafe `-name=value` and `--name` are read as `-name` (its option parser, Apache
 * Commons CLI, takes all three spellings).
 */
def option_string_words(String program, value) {
    def words = (value == null ? '' : value.toString()).tokenize()
    if (program == 'Osprey') {
        words = words.collect { it.contains('=') ? it.substring(0, it.indexOf('=')) : it }
                     .collect { it.startsWith('--') ? it.replace('_', '-') : it }
    }
    if (program == 'Carafe') {
        words = words.collect { it.contains('=') ? it.substring(0, it.indexOf('=')) : it }
                     .collect { it.startsWith('--') ? it.substring(1) : it }
    }
    return words
}

/**
 * Stop the run when one of the option strings holds an option that the workflow writes itself
 * for every program: a modification option (from modifications.*) or one that says which
 * peptides to look for (from digestion.* and precursors.*). An option written by hand reaches
 * one program only, and the others, Skyline above all, then leave the peptides out without a
 * message.
 *
 * Checked for a string only when the run has the program it belongs to (the two DIA-NN
 * strings in every DIA-NN search, also one of a library of the user's, in which
 * DIANN_BUILD_LIB does not run; osprey.library_params in every Osprey search; the two of
 * EncyclopeDIA in every EncyclopeDIA search); a string of a
 * program the run does not have is left alone, whatever it holds. Tokens are compared whole, in
 * the spellings each program reads (option_string_words()).
 *
 * The options for the peptides are refused in diann.search_params too: DIA-NN's search steps
 * ignore them without a message. The message names the parameter each option has become and does
 * not work out values: a string replaces the workflow's whole default, so what an old one left out
 * came from the program's own defaults, and lines made from what it holds would change the
 * search without a word. Removal of the first methionine (`--met-excision`, `-clip_n_m`, `--clip-n-m`) has no
 * parameter and stays possible in the strings (check_digestion() warns about it).
 *
 * Refused beside the options that name a modification (2026-12-23, after a second review):
 * the two of DIA-NN 1.8.1 for acetylation of the protein N-terminus (`--unimod1-var`,
 * `--unimod1-fixed`), `--lib-fixed-mod`, which changes the modifications of a library, the two
 * that switch DIA-NN 2's peptidoform scoring on and off whatever diann.site_scoring says
 * (`--peptidoforms`, `--no-peptidoforms`: with the second one in diann.search_params and site
 * scoring asked for, DIA-NN logged "Peptidoform scoring will not be enabled automatically" in
 * a run), its two others that change that scoring (`--proteoforms`, another scoring mode, and
 * `--mod-no-scoring`, with which DIA-NN no longer listed the modification among those it
 * localises, 2026-12-23), and Carafe's two for a modification of the user's own
 * (`-user_var_mods`, which the search engine and Skyline would not know, and `-mod2mass`, which
 * changes the mass of one of the table).
 *
 * diann.search_params is the fourth string. An option there reaches every search step:
 * `--var-mod` would switch site scoring on whatever diann.site_scoring says, and stand beside
 * the workflow's own (DIA-NN uses the first of two with one name); `--monitor-mod` is the
 * option that left the library for Skyline without a modified peptide with DIA-NN 1.8.1.
 * `--mod`, which only declares a name to DIA-NN, is allowed in that string and in no other:
 * a library of the user's with a modification that is not in the workflow's table (a run
 * without the modification parameters, with a Skyline template that has the modification)
 * needs it with DIA-NN 2.
 */
def check_shared_options_in_strings() {
    def engine = normalized_search_engine()
    def fixed_hint = "carbamidomethylated cysteine is the default of `modifications.fixed`; for none, set modifications.fixed = []."
    def variable_hint = "name the modifications in `modifications.variable`, as in ['Oxidation@M', 'Phospho@STY']."
    def max_hint = "set `modifications.max_variable`."
    def acetyl_hint = "write 'Acetyl@Protein_N-term' in `modifications.variable`; it is not supported as a fixed modification."
    def library_hint = "the workflow does not change the modifications of a library. A fixed modification goes in `modifications.fixed`."
    def site_scoring_hint = "set `diann.site_scoring`: the workflow switches the site scoring of DIA-NN 2 on and off itself. " +
                            "It scores the modifications of `modifications.variable`; there is no such scoring for a " +
                            "modification outside the workflow's table."
    def no_scoring_hint = "set `diann.site_scoring`, which is for all modifications of the run together: DIA-NN would not score " +
                          "this one while the workflow says that it does."
    def proteoforms_hint = "the workflow has no setting for DIA-NN 2's proteoform mode, which takes the place of the scoring " +
                           "that `diann.site_scoring` switches on."
    def builder_hint = " A configuration made with the configuration builder before this change has it in this line: delete it there."
    def strings = [
        [param: 'diann.fasta_digest_params', value: params.diann.fasta_digest_params,
         used: engine == 'diann' || carafe_step_runs(), program: 'DIA-NN',
         options: ['--unimod4': fixed_hint + " A configuration written before this change, by hand or by the configuration " +
                               "builder, has `--unimod4` in this line: delete it there.",
                   '--fixed-mod': "a fixed modification goes in `modifications.fixed`.",
                   '--var-mod': variable_hint,
                   '--unimod35': "write 'Oxidation@M' in `modifications.variable`.",
                   '--var-mods': max_hint,
                   '--monitor-mod': "the workflow never gives DIA-NN this option: with DIA-NN 1.8.1 it left the library for " +
                                    "Skyline without a modified peptide. DIA-NN 2 scores sites with `diann.site_scoring`.",
                   '--unimod1-var': acetyl_hint,
                   '--unimod1-fixed': acetyl_hint,
                   '--lib-fixed-mod': library_hint,
                   '--peptidoforms': site_scoring_hint,
                   '--no-peptidoforms': site_scoring_hint,
                   '--proteoforms': proteoforms_hint,
                   '--mod-no-scoring': no_scoring_hint,
                   '--mod': "the workflow declares a modification to DIA-NN itself where that is needed."]],
        [param: 'diann.search_params', value: params.diann.search_params,
         used: engine == 'diann', program: 'DIA-NN',
         options: ['--unimod4': fixed_hint,
                   '--fixed-mod': "a fixed modification goes in `modifications.fixed`.",
                   '--var-mod': variable_hint + " With DIA-NN 2 and `diann.site_scoring` (the default) the workflow " +
                                "gives them to every search step itself, which is what makes DIA-NN score their sites.",
                   '--unimod35': "write 'Oxidation@M' in `modifications.variable`.",
                   '--var-mods': max_hint,
                   '--monitor-mod': "the workflow never gives DIA-NN this option: with DIA-NN 1.8.1 it left the library for " +
                                    "Skyline without a modified peptide. DIA-NN 2 scores sites with `diann.site_scoring`.",
                   '--unimod1-var': acetyl_hint,
                   '--unimod1-fixed': acetyl_hint,
                   '--lib-fixed-mod': library_hint,
                   '--peptidoforms': site_scoring_hint,
                   '--no-peptidoforms': site_scoring_hint,
                   '--proteoforms': proteoforms_hint,
                   '--mod-no-scoring': no_scoring_hint]],
        [param: 'carafe.cli_options', value: params.carafe.cli_options,
         used: carafe_step_runs(), program: 'Carafe',
         options: ['-fixMod': fixed_hint + builder_hint,
                   '-varMod': variable_hint,
                   '-maxVar': max_hint,
                   '-mode': "the workflow chooses Carafe's phosphorylation mode when `modifications.variable` holds 'Phospho@...'.",
                   '-user_var_mods': "a modification outside the workflow's table cannot be given to Carafe alone: the search " +
                                     "engine and Skyline would not know it.",
                   '-mod2mass': "the masses of the modifications are those of the workflow's table, for every program."]],
        [param: 'osprey.library_params', value: params.osprey.library_params,
         used: engine == 'osprey', program: 'Osprey',
         options: ['--fix-mod': fixed_hint,
                   '--var-mod': variable_hint,
                   '--max-var': max_hint]],
        [param: 'encyclopedia.quant.params', value: params.encyclopedia.quant.params,
         used: engine == 'encyclopedia', program: 'EncyclopeDIA', options: [:]],
        [param: 'encyclopedia.chromatogram.params', value: params.encyclopedia.chromatogram.params,
         used: engine == 'encyclopedia', program: 'EncyclopeDIA', options: [:]],
    ]
    strings.findAll { it.used }.each { string ->
        def tokens = option_string_words(string.program, string.value)
        def found = string.options.keySet().findAll { it in tokens }
        def digestion_parameters = digestion_option_parameters(string.program)
        def found_digestion = digestion_parameters.keySet().findAll { it in tokens }
        def all_found = found + found_digestion
        if (all_found) {
            def one = all_found.size() == 1
            def message = "Parameter `${string.param}` contains ${all_found.collect { "`${it}`" }.join(', ')}, " +
                          "which cannot be set there.\n" +
                          "  The workflow writes ${one ? 'this option' : 'these options'} of ${string.program} itself, from parameters that are stated once,\n" +
                          "  so that every program of the run and Skyline are given the same. Remove " +
                          "${one ? 'the option' : 'the options'} from\n" +
                          "  ${string.param} (with ${one ? 'its value' : 'their values'}):\n" +
                          found.collect { "  - `${it}`: ${string.options[it]}\n" }.join('') +
                          found_digestion.collect { "  - `${it}`: set `${digestion_parameters[it]}`.\n" }.join('')
            if (found_digestion) {
                message += "  A configuration from before these parameters existed should be made again, with the\n" +
                           "  configuration builder or from resources/pipeline.config. Each of digestion.enzyme,\n" +
                           "  digestion.missed_cleavages, digestion.min_length, digestion.max_length, precursors.min_charge\n" +
                           "  and precursors.max_charge that is not set has the workflow's default, whatever the string held.\n"
            }
            def pages = (found ? ['"Modifications"'] : []) + (found_digestion ? ['"Peptides and charges"'] : [])
            error message + "  See the ${pages.join(' and ')} page${pages.size() == 1 ? '' : 's'} of the workflow documentation."
        }
    }
}

/**
 * Stop the run when the config still sets one of the three Carafe modification parameters
 * that the modification parameters replaced in 2026-12: carafe.include_phosphorylation,
 * carafe.include_oxidized_methionine and carafe.max_mod_option. nf-schema only warns about a
 * parameter it does not know, and the run would go on without the modification.
 *
 * They are not in nextflow.config any more, so one that is in `params.carafe` was set by the
 * user. The message has the lines to write instead.
 */
def check_removed_carafe_modification_parameters() {
    def carafe = params.carafe instanceof Map ? params.carafe : [:]
    def removed = ['include_phosphorylation', 'include_oxidized_methionine', 'max_mod_option']
        .findAll { carafe.containsKey(it) }
    if (!removed) {
        return
    }
    def variable = []
    if (carafe.include_oxidized_methionine == true) {
        variable << "'Oxidation@M'"
    }
    if (carafe.include_phosphorylation == true) {
        variable << "'Phospho@STY'"
    }
    def max_match = carafe.max_mod_option == null ? null : (carafe.max_mod_option.toString() =~ /-maxVar\s+(\d+)/)
    def max_variable = (max_match != null && max_match.find()) ? max_match.group(1) : null
    def instead = []
    if (variable) {
        instead << "modifications.variable = [${variable.join(', ')}]"
        if (max_variable != null && max_variable != '1') {
            instead << "modifications.max_variable = ${max_variable}"
        }
    }
    error "${removed.size() == 1 ? 'The parameter' : 'The parameters'} " +
          "${removed.collect { "`carafe.${it}`" }.join(', ')} ${removed.size() == 1 ? 'was' : 'were'} removed.\n" +
          "  Modifications are stated once now, for Carafe, the search engine and Skyline together:\n" +
          "  modifications.fixed, modifications.variable and modifications.max_variable.\n" +
          "  Remove ${removed.size() == 1 ? 'it' : 'them'} from the config" +
          (instead ? ", and write instead:\n" + instead.collect { "      ${it}" }.join('\n')
                   : ". Nothing has to be written instead: no variable modification is the default.") + "\n" +
          "  See the \"Modifications\" page of the workflow documentation."
}
