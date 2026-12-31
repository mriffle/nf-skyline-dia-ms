#!/usr/bin/env python3
"""
Check finished real runs, precursor by precursor, against digestion.* and precursors.*.

  Usage: test-resources/real-runs/check-digestion.py [--library FILE] <case>...

A case is a folder of $NFDIA_TEST_HOME/out. The settings are those that the run wrote into
nextflow_run_details.txt; the peptides they allow come from the reference digest of the digest test
(digest-test/reference.py), which knows nothing of the workflow. Four checks (DIGESTION-PLAN.md, section 6):

  1. predicted library: nothing in it that the settings do not allow, and nothing missing without a reason that is checked.
     DIA-NN: none may be missing. Carafe: a missing one has fewer than two usable fragments in Carafe's own prediction.
     Osprey: a missing one comes back when the library is predicted again with `--lf-min-n-frag 0`, and it or its decoy then has
     fewer than two fragments; or its peptide has no acceptable decoy (missing at every charge then too, and no more of them than Osprey's log counts).
  2. everything in the library that was handed to Skyline is in the document.
  3. nothing is in the document that the settings do not allow (the lengths only when the library was predicted).
  4. the quantity table lists the precursors of the document.

The documents of a run with batches are taken together: that one of them lacks a precursor is not seen.

A library of the user's (no prediction): checks 2 to 4. With --library FILE (.blib) that file is the library of check 2, for a
run without a search. In check 2 only what the settings allow can be asked for then; the rest is counted.

Needs Docker (DIA-NN's and Carafe's own files are read with their images) and, for Carafe and Osprey, the run's work directory in
$NFDIA_TEST_HOME/runs. Modified peptides are checked by their sequence; "missing" is about the unmodified ones, whose m/z is
known here. Exit status: 0 when every check of every case holds.
"""
import csv
import glob
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'digest-test'))
from reference import RULES, digest, is_standard, mz, read_fasta  # noqa: E402

HOME = os.environ.get('NFDIA_TEST_HOME') or sys.exit('Set NFDIA_TEST_HOME to the test cache directory (see TESTING.md)')
UNIMOD = {'4': '+57', '35': '+16', '21': '+80', '121': '+114', '1': '+42', '7': '+1'}
CARAFE_NAMES = {'Carbamidomethyl': '+57', 'Oxidation': '+16', 'Phosphorylation': '+80', 'GlyGly': '+114', 'Acetylation': '+42', 'Deamidation': '+1'}


def normalized(sequence):
    """A modified sequence with whole-number masses: K[+114]. One at the N-terminus goes on the first residue, as in a .blib."""
    sequence = re.sub(r'[(\[]UniMod:(\d+)[)\]]', lambda m: '[%s]' % UNIMOD.get(m.group(1), 'UniMod:' + m.group(1)), sequence.strip('_'))
    sequence = re.sub(r'\[(\w+) \([^)]*\)\]', lambda m: '[%s]' % CARAFE_NAMES.get(m.group(1), m.group(1)), sequence)
    sequence = re.sub(r'\[([+-]?[\d.]+)\]', lambda m: '[%+d]' % round(float(m.group(1))), sequence)
    return re.sub(r'^(\[[^\]]*\])([A-Z])', r'\2\1', sequence)


def bare(sequence):
    return re.sub(r'\[[^\]]*\]', '', sequence)


def docker(image, directory, command):
    done = subprocess.run(['docker', 'run', '--rm', '--user', '%d:%d' % (os.getuid(), os.getgid()), '-v', HOME + ':' + HOME, '-w', directory,
                           '-e', 'HOME=' + directory, '-e', 'TMPDIR=' + directory, '--entrypoint', 'bash', image, '-c', command],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if done.returncode:
        sys.exit('%s in %s failed:\n%s' % (image, directory, done.stdout[-3000:]))
    return done.stdout


class Case:
    def __init__(self, name):
        self.name = name
        self.out = os.path.join(HOME, 'out', name)
        self.results = os.path.join(self.out, 'results', 'nf-skyline-dia-ms')
        self.details = {}
        with open(os.path.join(self.results, 'nextflow_run_details.txt')) as handle:
            for line in handle:
                key, _, value = line.rstrip('\n').partition(': ')
                self.details.setdefault(key, value)
        self.enzyme = self.details['Enzyme'].split()[0]
        self.missed = int(re.search(r'\d+', self.details['Missed cleavages']).group())
        self.lengths = tuple(int(x) for x in re.findall(r'\d+', self.details['Peptide length'])[:2])
        charges = [int(x) for x in re.findall(r'\d+', self.details['Precursor charge'])]
        self.charges = (charges[0], charges[-1])
        self.predictor = next((program for program in ('Carafe', 'Osprey', 'DIA-NN')
                               if ('Digestion options of Carafe' if program == 'Carafe' else
                                   'Digestion options of %s library prediction' % program) in self.details), None)
        fasta = os.path.join(HOME, 'data', 'fasta', self.details['Fasta file'])
        if not os.path.exists(fasta):
            fasta = glob.glob(os.path.join(HOME, '*-dev', '*', '*', self.details['Fasta file']))[0]
        self.proteins = read_fasta(fasta)
        self.work = os.path.join(self.out, 'check-digestion')
        shutil.rmtree(self.work, ignore_errors=True)
        os.makedirs(self.work)
        self.problems = []

    def image(self, name):
        return self.details[name + ' docker image']

    def task(self, process):
        """The work directory of a task."""
        lane = re.search(r'lane=(\S+)', open(os.path.join(self.out, 'run-info.txt')).read()).group(1)
        with open(os.path.join(self.out, 'tasks.txt')) as handle:
            for line in handle:
                _, short, name = line.rstrip('\n').split('\t')
                if name.split(' ')[0].split(':')[-1] == process:
                    return glob.glob(os.path.join(HOME, 'runs', lane, 'work', short + '*'))[0]
        sys.exit('%s has no task %s' % (self.name, process))

    def allowed(self, any_length=False, ambiguous=False):
        """The peptides that the settings allow."""
        shortest, longest = (1, 10 ** 6) if any_length else self.lengths
        key = (any_length, ambiguous)
        self.cache = getattr(self, 'cache', {})
        if key not in self.cache:
            self.cache[key] = set().union(*(digest(s, self.enzyme, self.missed, shortest, longest, ambiguous)
                                            for s in self.proteins.values()))
        return self.cache[key]

    def is_allowed(self, sequence, charge, any_length=False):
        return self.charges[0] <= charge <= self.charges[1] and bare(sequence) in self.allowed(any_length)

    def say(self, ok, text):
        print('  %-4s %s' % ('ok' if ok else 'FAIL', text))
        if not ok:
            self.problems.append(text)

    # ---- the predicted library: precursors as (modified sequence, charge), and the m/z range of the prediction
    def predicted_diann(self):
        library = glob.glob(os.path.join(self.results, 'diann', '*.predicted.speclib'))[0]
        version = re.findall(r'\d+(?:\.\d+)+', self.image('diann').split(':')[-1])[0]
        listing = 'list.tsv' if version.startswith('1.') else 'list.parquet'
        docker(self.image('diann'), self.work, "ln -sf '%s' in.speclib; diann --lib in.speclib --threads 8 --gen-spec-lib --out-lib %s" % (library, listing))
        path = os.path.join(self.work, listing)
        found = set()
        if listing.endswith('.tsv'):
            with open(path) as handle:
                for row in csv.DictReader(handle, delimiter='\t'):
                    found.add((row.get('FullUniModPeptideName') or row['ModifiedPeptide'], row['PrecursorCharge']))
        else:
            self.python("import pyarrow.parquet as p; t=p.read_table('list.parquet',columns=['Modified.Sequence','Precursor.Charge']).to_pydict(); "
                        "open('list.txt','w').write(''.join('%s\\t%d\\n'%x for x in sorted(set(zip(*t.values())))))")
            with open(os.path.join(self.work, 'list.txt')) as handle:
                found = {tuple(line.rstrip('\n').split('\t')) for line in handle}
        return {(normalized(s), int(z)) for s, z in found}, (300.0, 1800.0)

    def python(self, code):
        """Python with pyarrow, from the Carafe image."""
        with open(os.path.join(self.work, 'code.py'), 'w') as handle:
            handle.write(code)
        return docker(self.image('carafe'), self.work, '/opt/carafe-home/.carafe/.venv/bin/python3 code.py')

    def predicted_carafe(self):
        found = set()
        with open(os.path.join(self.results, 'carafe', 'carafe_spectral_library.tsv')) as handle:
            for row in csv.DictReader(handle, delimiter='\t'):
                if row['Decoy'] == '0':
                    found.add((row['ModifiedPeptide'], row['PrecursorCharge']))
        with open(os.path.join(self.task('CARAFE'), 'meta.json')) as handle:
            meta = list(json.load(handle).values())
        return ({(normalized(s), int(z)) for s, z in found},
                (min(m['precursor_ion_mz_min'] for m in meta) - 0.5, max(m['precursor_ion_mz_max'] for m in meta) + 0.5))

    def explained_carafe(self, missing):
        """Those with fewer than two fragments that the library may hold (intensity, m/z 200 to 1800, ion number 2 or more)."""
        code = """
import glob, numpy as np, pyarrow.parquet as pq
few = set()
for path in glob.glob(%r + '/*_ms2_df.parquet'):
    d = pq.read_table(path).to_pydict()
    M, I = (pq.read_table(path.replace('_ms2_df', x)) for x in ('_ms2_mz_df', '_ms2_pred'))
    names = M.schema.names
    M, I = (np.column_stack([t[n].to_numpy() for n in names]) for t in (M, I))
    ok = (I > 0) & (M >= 200) & (M <= 1800)
    for s, z, a, b in zip(d['sequence'], d['charge'], d['frag_start_idx'], d['frag_stop_idx']):
        o = ok[a:b].copy()
        for q, n in enumerate(names):
            o[0 if n[0] == 'b' else b - a - 1, q] = False
        if o.sum() < 2:
            few.add((s, int(z)))
open('few.txt', 'w').write(''.join('%%s\\t%%d\\n' %% x for x in few))
""" % self.task('CARAFE')
        self.python(code)
        with open(os.path.join(self.work, 'few.txt')) as handle:
            few = {(s, int(z)) for s, z in (line.split('\t') for line in handle)}
        return missing & few, 'fewer than two usable fragments in Carafe\'s prediction'

    @staticmethod
    def osprey_targets(path):
        # The targets. A few rows are in no decoy pair; a decoy among them is known by its protein (`decoy_sp|...`)
        rows = sqlite3.connect('file:%s?mode=ro' % path, uri=True).execute(
            'select r.peptideModSeq, r.precursorCharge from RefSpectra r left join DecoyPairs d on d.RefSpectraID = r.id '
            'where d.IsDecoy = 0 or (d.IsDecoy is null and not exists (select 1 from RefSpectraProteins rp join Proteins p '
            "on p.id = rp.ProteinID where rp.RefSpectraID = r.id and p.accession like 'decoy!_%' escape '!'))")
        return {(normalized(s), z) for s, z in rows}

    def predicted_osprey(self):
        return self.osprey_targets(os.path.join(self.results, 'osprey', 'osprey.predicted.blib')), (300.0, 2000.0)

    def explained_osprey(self, missing):
        """The task's own prediction once more, with no minimum of fragments."""
        task = self.task('OSPREY_PREDICT_LIBRARY')
        with open(os.path.join(task, '.command.sh')) as handle:
            script = handle.read()
        command = re.search(r'osprey --task PredictLibrary.*?(?=\s+> >\()', script, re.S).group().replace('\\\n', ' ')
        fasta = os.path.realpath(glob.glob(os.path.join(task, '*.fasta'))[0])
        docker(self.image('osprey_gpu' if '--device gpu' in command else 'osprey'), self.work,
               "ln -s '%s' '%s'; export DOTNET_PROCESSOR_COUNT=16 OMP_NUM_THREADS=16; %s --lf-min-n-frag 0 > log 2>&1"
               % (fasta, self.details['Fasta file'], command))
        library = os.path.join(self.work, 'osprey.predicted.blib')
        everything = self.osprey_targets(library)
        # Coming back is not enough: every precursor that was lost for another reason would come back too
        few = {(normalized(s), z) for s, z in sqlite3.connect('file:%s?mode=ro' % library, uri=True).execute(
            'select r.peptideModSeq, r.precursorCharge from RefSpectra r left join DecoyPairs d on d.RefSpectraID = r.id '
            'where r.numPeaks < 2 or d.PairingID in (select p.PairingID from DecoyPairs p join RefSpectra x on x.id = p.RefSpectraID where x.numPeaks < 2)')}
        with open(os.path.join(self.work, 'log')) as handle:
            counted = re.search(r'([\d,]+) with no acceptable decoy', handle.read())
        counted = int(counted.group(1).replace(',', '')) if counted else 0
        back = missing & everything & few
        peptides = {s for s, _ in everything}
        gone = {x for x in missing if x[0] not in peptides}
        no_decoy = len({s for s, _ in gone})
        if no_decoy > counted:
            gone = set()
        return back | gone, 'too few fragments %d, no acceptable decoy %d (%d peptides; the log counts %d)' % (len(back), len(gone), no_decoy, counted)

    # ---- the library handed to Skyline, and the document
    def library(self, given):
        paths = [given] if given else (glob.glob(os.path.join(self.results, 'diann', '*_diann_lib.blib')) +
                                       glob.glob(os.path.join(self.results, 'osprey', 'osprey.blib')))
        if paths:
            rows = sqlite3.connect('file:%s?mode=ro' % paths[0], uri=True).execute('select peptideModSeq, precursorCharge, numPeaks from RefSpectra')
        else:
            paths = glob.glob(os.path.join(self.results, 'encyclopedia', 'create-elib', '*wide*.elib'))
            rows = sqlite3.connect('file:%s?mode=ro' % paths[0], uri=True).execute('select distinct PeptideModSeq, PrecursorCharge, -1 from entries')
        return os.path.basename(paths[0]), {(normalized(s), int(z)): n for s, z, n in rows}

    def document(self):
        """Of every document of the run: the precursors, and which peptides stand where."""
        found = set()
        for path in glob.glob(os.path.join(self.results, 'skyline', 'final_documents', '*.sky.zip')):
            with zipfile.ZipFile(path) as archive:
                with archive.open(next(n for n in archive.namelist() if n.endswith('.sky'))) as handle:
                    for _, element in ET.iterparse(handle):
                        if element.tag == 'peptide':
                            found.update((normalized(p.get('modified_sequence')), int(p.get('charge'))) for p in element.findall('precursor'))
                            element.clear()
        return found

    def check(self, given_library):
        print('== %s: %s, %d missed, %d to %d residues, charge %d to %d; library predicted by %s'
              % ((self.name, self.enzyme, self.missed) + self.lengths + self.charges + (self.predictor or 'nobody',)))
        if self.enzyme not in RULES:
            sys.exit('reference.py does not know %s' % self.enzyme)
        examples = lambda which: '' if not which else ', for example %s' % ', '.join('%s/%d' % x for x in sorted(which)[:4])
        if self.predictor:
            key = {'DIA-NN': 'diann', 'Carafe': 'carafe', 'Osprey': 'osprey'}[self.predictor]
            got, (lowest, highest) = getattr(self, 'predicted_' + key)()
            odd = {x for x in got if not is_standard(bare(x[0]))}
            got -= odd
            extra = {x for x in got if not self.is_allowed(*x)}
            self.say(not extra, '1. predicted library: %d precursors (%d more with other residues than the twenty), %d not allowed%s'
                     % (len(got), len(odd), len(extra), examples(extra)))
            carbamidomethyl = 'Carbamidomethyl' in self.details['Fixed modifications']
            want = {(p.replace('C', 'C[+57]') if carbamidomethyl else p, z)
                    for p in self.allowed(ambiguous=key != 'diann') if is_standard(p)
                    for z in range(self.charges[0], self.charges[1] + 1) if lowest <= mz(p, z) <= highest}
            missing = want - got
            if key == 'carafe':
                # Only the bare sequence is in Carafe's own files
                explained, why = self.explained_carafe({(bare(s), z) for s, z in missing}) if missing else (set(), '')
                unexplained = {x for x in missing if (bare(x[0]), x[1]) not in explained}
            else:
                explained, why = getattr(self, 'explained_' + key)(missing) if missing and key == 'osprey' else (set(), '')
                unexplained = missing - explained
            self.say(not unexplained and want, '   of %d unmodified ones that must be in it (m/z %.1f to %.1f) %d are missing, %d without a reason%s%s'
                     % (len(want), lowest, highest, len(missing), len(unexplained), examples(unexplained), ': ' + why if why else ''))
        name, library = self.library(given_library)
        document = self.document()
        lost = set(library) - document
        if self.predictor is None:
            outside = {x for x in lost if not self.is_allowed(*x, any_length=True)}
            lost -= outside
            note = '; %d more that the settings do not allow are not in it' % len(outside)
        else:
            note = ''
        self.say(not lost and len(library) > 0, '2. %s: %d precursors, %d not in the document%s%s%s'
                 % (name, len(library), len(lost), examples(lost), ' (fragments: %s)' % sorted({library[x] for x in lost}) if lost else '', note))
        wrong = {x for x in document if not self.is_allowed(*x, any_length=self.predictor is None)}
        self.say(not wrong and document, '3. document: %d precursors, %d not allowed%s' % (len(document), len(wrong), examples(wrong)))
        with open(os.path.join(self.results, 'quant_tables', 'skyline_precursors_unnormalized.tsv'), newline='') as handle:
            table = {(normalized(r['ModifiedSequence']), int(r['PrecursorCharge'])) for r in csv.DictReader(handle, delimiter='\t')}
        self.say(table == document, '4. quantity table: %d precursors, %d not in the document, %d of the document not in it'
                 % (len(table), len(table - document), len(document - table)))
        by_length = [sum(1 for s, _ in document if low <= len(bare(s)) <= high) for low, high in ((1, 7), (8, 30), (31, 999))]
        by_charge = {z: sum(1 for x in document if x[1] == z) for z in sorted({x[1] for x in document})}
        print('       document: shorter than 8, 8 to 30, longer: %s; by charge: %s' % (by_length, by_charge))
        shutil.rmtree(self.work)
        return not self.problems


def main():
    arguments = sys.argv[1:]
    given = None
    if arguments[:1] == ['--library']:
        given, arguments = os.path.abspath(arguments[1]), arguments[2:]
    if not arguments or arguments[0].startswith('-'):
        print(__doc__.strip())
        return 0 if arguments else 2
    return 0 if all([Case(name).check(given) for name in arguments]) else 1


if __name__ == '__main__':
    sys.exit(main())
