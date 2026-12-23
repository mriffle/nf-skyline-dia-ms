#!/usr/bin/env python3
"""
Count the modified precursors of real runs, where a modification can be lost: in the library
that was handed to Skyline (the .blib) and in the Skyline document (read from the quantity
table, which lists every precursor of the document). See TESTING.md, "Modifications".

  Usage: test-resources/real-runs/modified-precursors.py <case>...
         test-resources/real-runs/modified-precursors.py --compare <case A> <case B>

A case is a folder of $NFDIA_TEST_HOME/out. For each one the script prints the number of
distinct precursors (modified sequence and charge) in the library and in the document, and
how many of them carry each kind of modification. A modification that is in the library and
not in the document was dropped by Skyline: the document does not allow it (audit item R81).

With --compare it prints instead how many precursors the two cases share, in the library and
in the document. Use it to compare a run with the commit before, or two settings.

A modification is recognized by its residue and its mass as a .blib writes it (one decimal,
`S[+80.0]`) or as Skyline's reports write it (a whole number, `S[+80]`), so acetyl and
trimethyl on lysine count as one kind. Needs Python 3 only.

Exit status: 0; 2 when a case has neither a library nor a quantity table.
"""
import csv
import glob
import os
import re
import sqlite3
import sys

KINDS = [
    ('carbamidomethyl C', r'C\[\+57'),
    ('oxidized M', r'M\[\+(16|15\.99)'),
    ('phospho S/T/Y', r'[STY]\[\+(80|79\.9)'),
    ('GG on K', r'K\[\+114'),
    ('deamidated N/Q', r'[NQ]\[\+(1|0\.98)'),
    ('+42 on the first residue (N-terminal acetyl)', r'^.\[\+42'),
    ('+42 on K (acetyl or trimethyl)', r'^.+K\[\+42'),
    ('+42 on R (trimethyl)', r'R\[\+42'),
    ('-17 on a first Q (pyro-Glu)', r'^Q\[-17'),
    ('-18 on a first E (pyro-Glu)', r'^E\[-18'),
    ('methyl K/R', r'[KR]\[\+14'),
    ('dimethyl K/R', r'[KR]\[\+28'),
]


def results_dir(case):
    home = os.environ.get('NFDIA_TEST_HOME')
    if not home:
        sys.exit('Set NFDIA_TEST_HOME to the test cache directory (see TESTING.md)')
    return os.path.join(home, 'out', case, 'results', 'nf-skyline-dia-ms')


def library(case):
    """(file name, set of (modified sequence, charge)) of the library handed to Skyline, or (None, None)."""
    base = results_dir(case)
    paths = (glob.glob(os.path.join(base, 'diann', '*_diann_lib.blib')) +
             glob.glob(os.path.join(base, 'osprey', 'osprey.blib')) +
             glob.glob(os.path.join(base, 'cascadia', '*.blib')))
    if not paths:
        return None, None
    connection = sqlite3.connect('file:%s?mode=ro' % paths[0], uri=True)
    rows = connection.execute('select peptideModSeq, precursorCharge from RefSpectra').fetchall()
    connection.close()
    return os.path.basename(paths[0]), set((sequence, int(charge)) for sequence, charge in rows)


def document(case):
    """Set of (modified sequence, charge) of the Skyline document, from the quantity table, or None."""
    path = os.path.join(results_dir(case), 'quant_tables', 'skyline_precursors_unnormalized.tsv')
    if not os.path.exists(path):
        return None
    with open(path, newline='') as handle:
        return set((row['ModifiedSequence'], int(row['PrecursorCharge']))
                   for row in csv.DictReader(handle, delimiter='\t'))


def kinds(precursors):
    found = []
    for name, pattern in KINDS:
        count = sum(1 for sequence, _ in precursors if re.search(pattern, sequence))
        if count:
            found.append('%s %d' % (name, count))
    return '; '.join(found) if found else 'no modification'


def report(case):
    name, in_library = library(case)
    in_document = document(case)
    if in_library is None and in_document is None:
        print('%s: no library for Skyline and no quantity table in %s' % (case, results_dir(case)))
        return 2
    print('== %s' % case)
    if in_library is not None:
        print('  library (%s): %d precursors: %s' % (name, len(in_library), kinds(in_library)))
    if in_document is not None:
        print('  Skyline document: %d precursors: %s' % (len(in_document), kinds(in_document)))
    return 0


def compare(first, second):
    status = 0
    for what, load in (('library handed to Skyline', lambda case: library(case)[1]),
                       ('Skyline document', document)):
        a, b = load(first), load(second)
        if a is None or b is None:
            print('%s: not in both runs' % what)
            status = 2
            continue
        print('%s:' % what)
        print('  %-40s %6d precursors: %s' % (first, len(a), kinds(a)))
        print('  %-40s %6d precursors: %s' % (second, len(b), kinds(b)))
        print('  in both %d; only in the first %d; only in the second %d%s'
              % (len(a & b), len(a - b), len(b - a), '  (the same set)' if a == b else ''))
    return status


def main():
    arguments = sys.argv[1:]
    if not arguments or arguments[0] in ('-h', '--help'):
        sys.exit(__doc__)
    if arguments[0] == '--compare':
        if len(arguments) != 3:
            sys.exit('--compare takes two cases')
        sys.exit(compare(arguments[1], arguments[2]))
    sys.exit(max(report(case) for case in arguments))


if __name__ == '__main__':
    main()
