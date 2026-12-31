//
// The cases of the digest test, and for each the options that the workflow's own translators
// (modules/digestion.nf) write for every program. Not part of the workflow; run by digest-test.sh.
//
// Prints one line per case and program, tab-separated:
//   CASE  <case>  <program>  <options>
// The name of a case holds its settings, and is all that compare.py is told:
//   <enzyme, `/` as `_`>.mc<missed cleavages>.len<shortest>-<longest>.z<lowest>-<highest charge>
//
include { enzyme_table; digestion_limits; diann_digestion_options; carafe_digestion_options; osprey_digestion_options;
          encyclopedia_digestion_options; skyline_digestion_args } from '../../../modules/digestion.nf'

def digestion_case(String enzyme, int missed, int min_length, int max_length, int min_charge, int max_charge) {
    return [enzyme: enzyme, missed_cleavages: missed, min_length: min_length, max_length: max_length,
            min_charge: min_charge, max_charge: max_charge]
}

workflow {
    def cases = []
    def limits = digestion_limits()
    enzyme_table().each { row ->
        // around the defaults, and the corner of what the schema allows
        [0, 1, 2].each { missed -> cases << digestion_case(row.name, missed, 8, 30, 2, 3) }
        cases << digestion_case(row.name, limits.missed_cleavages[1], limits.length[0], limits.length[1], limits.charge[0], limits.charge[1])
    }
    // each other setting on its own
    cases << digestion_case('trypsin', 3, 8, 30, 2, 3)
    cases << digestion_case('trypsin', 4, 8, 30, 2, 3)
    cases << digestion_case('trypsin', 1, 7, 35, 2, 4)
    cases << digestion_case('trypsin', 1, 20, 20, 2, 3)
    [1, 2, 3, 4].each { charge -> cases << digestion_case('trypsin', 1, 8, 30, charge, charge) }

    cases.each { c ->
        def name = "${c.enzyme.replace('/', '_')}.mc${c.missed_cleavages}.len${c.min_length}-${c.max_length}.z${c.min_charge}-${c.max_charge}"
        println(['CASE', name, 'diann', diann_digestion_options(c)].join('\t'))
        println(['CASE', name, 'carafe', carafe_digestion_options(c)].join('\t'))
        println(['CASE', name, 'osprey', osprey_digestion_options(c)].join('\t'))
        println(['CASE', name, 'encyclopedia', encyclopedia_digestion_options(c)].join('\t'))
        println(['CASE', name, 'skyline', skyline_digestion_args(c)].join('\t'))
    }
}
