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
// ends in a StackOverflowError when two modules include each other.
//
// See DIGESTION-PLAN.md.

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
 * What the run was asked for, as the functions below take it: enzyme, missed_cleavages,
 * min_length, max_length, min_charge, max_charge.
 */
def requested_digestion() {
    return [
        enzyme:           params.digestion.enzyme,
        missed_cleavages: params.digestion.missed_cleavages,
        min_length:       params.digestion.min_length,
        max_length:       params.digestion.max_length,
        min_charge:       params.precursors.min_charge,
        max_charge:       params.precursors.max_charge,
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
