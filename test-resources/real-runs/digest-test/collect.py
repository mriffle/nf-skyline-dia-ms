"""collect.py <results directory>: lists what each program predicted as <case>/precursors.tsv (peptide, charge). Runs in the Carafe
image, which has pyarrow for the .parquet files of Carafe and DIA-NN 2."""
import csv
import glob
import os
import sqlite3
import sys
import xml.etree.ElementTree as ET

import pyarrow.parquet as pq

os.chdir(sys.argv[1])


def write(directory, precursors):
    with open(directory + '/precursors.tsv', 'w') as handle:
        handle.write(''.join('%s\t%s\n' % x for x in sorted((s, int(z)) for s, z in precursors)))


def columns(path, sequence, charge):
    table = pq.read_table(path, columns=[sequence, charge]).to_pydict()
    return set(zip(table[sequence], table[charge]))


for path in glob.glob('diann-*/*/list.tsv'):
    with open(path) as handle:
        write(os.path.dirname(path), {(r['PeptideSequence'], r['PrecursorCharge']) for r in csv.DictReader(handle, delimiter='\t')})
for path in glob.glob('diann-*/*/list.parquet'):
    write(os.path.dirname(path), columns(path, 'Stripped.Sequence', 'Precursor.Charge'))
for directory in glob.glob('carafe/*'):
    forms = glob.glob(directory + '/peptide_forms_*.parquet')
    if forms:
        write(directory, set().union(*(columns(path, 'sequence', 'charge') for path in forms)))
for path in glob.glob('osprey*/*/osprey.predicted.blib'):
    # The targets, and rows that are in no decoy pair (peptides that differ from another only by I and L)
    rows = sqlite3.connect('file:%s?mode=ro' % path, uri=True).execute(
        'select r.peptideSeq, r.precursorCharge from RefSpectra r left join DecoyPairs d on d.RefSpectraID = r.id '
        'where coalesce(d.IsDecoy, 0) = 0')
    write(os.path.dirname(path), set(rows))
for path in glob.glob('skyline/*/document.sky'):
    found = set()
    for _, element in ET.iterparse(path):
        if element.tag == 'peptide':
            found.update((element.get('sequence'), precursor.get('charge')) for precursor in element.findall('precursor'))
            element.clear()
    write(os.path.dirname(path), found)
