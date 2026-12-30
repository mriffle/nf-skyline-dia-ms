#!/usr/bin/env python3
"""compare.py <results directory>: every program's list of precursors against the reference digest. Exit status 0 only when every
case of every program is there and right. What has to hold for each program is in DIGESTION-PLAN.md, section 6, layer 2."""
import os
import re
import sys

from reference import RULES, digest, is_standard, mz, read_fasta

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1]
# Each program's own range of precursor m/z in this test, and whether it reads X, B and Z as every residue they can be
PROGRAMS = {'diann': (300.0, 1800.0, False), 'skyline': (50.0, 1500.0, False),
            'carafe': (398.5, 1000.5, True), 'osprey': (300.0, 2000.0, True)}

proteins = read_fasta(HERE + '/digest.fasta')
with open(OUT + '/options.tsv') as handle:
    cases = sorted({line.split('\t')[1] for line in handle})
folders = sorted(name for name in os.listdir(OUT) if name.split('-')[0] in PROGRAMS and name != 'osprey-no-minimum')
problems = []


def precursors(folder, case):
    path = '%s/%s/%s/precursors.tsv' % (OUT, folder, case)
    if not os.path.exists(path):
        return None
    with open(path) as handle:
        return {(peptide, int(charge)) for peptide, charge in (line.rstrip('\n').split('\t') for line in handle)}


def settings(case):
    match = re.fullmatch(r'(.+)\.mc(\d+)\.len(\d+)-(\d+)\.z(\d+)-(\d+)', case)
    return (match.group(1).replace('_', '/'),) + tuple(int(x) for x in match.groups()[1:])


def explained_by_osprey(case, missing):
    """The missing precursors that Osprey leaves out for a known reason: it, or its decoy, has too few predicted fragments (it is
    there when Osprey is told of no minimum), or no acceptable decoy can be made of the peptide (missing at every charge
    then too; the log counts these peptides)."""
    everything = precursors('osprey-no-minimum', case)
    log_path = '%s/osprey-no-minimum/%s/log' % (OUT, case)
    if everything is None or not os.path.exists(log_path):
        return set()
    with open(log_path) as handle:
        counted = re.search(r'(\d+) with no acceptable decoy', handle.read())
    there = {peptide for peptide, _ in everything}
    gone = {peptide for peptide, _ in missing if peptide not in there}
    explained = missing & everything
    if counted and len(gone) <= int(counted.group(1)):
        explained |= {x for x in missing if x[0] in gone}
    return explained


enzymes = {settings(case)[0] for case in cases}
if enzymes != set(RULES):
    problems.append("the workflow's table and reference.py have different enzymes: %s" % sorted(enzymes ^ set(RULES)))
absent = set(PROGRAMS) - {name.split('-')[0] for name in folders}
if absent:
    problems.append('no results for %s' % ', '.join(sorted(absent)))

for folder in folders:
    lowest, highest, ambiguous = PROGRAMS[folder.split('-')[0]]
    total = left_out = other = 0
    problems_before = len(problems)
    for case in cases:
        enzyme, missed, shortest, longest, first, last = settings(case)
        if enzyme not in RULES:
            continue
        got = precursors(folder, case)
        if got is None:
            problems.append('%s %s: no result' % (folder, case))
            continue
        peptides = set().union(*(digest(s, enzyme, missed, shortest, longest, ambiguous) for s in proteins.values()))
        want = {(p, z) for p in peptides if is_standard(p) for z in range(first, last + 1) if lowest <= mz(p, z) <= highest}
        standard = {x for x in got if is_standard(x[0])}
        missing, extra = want - standard, standard - want
        if folder == 'osprey':
            explained = explained_by_osprey(case, missing)
            left_out += len(explained)
            missing -= explained
        other += len(got) - len(standard)
        total += len(want)
        if not want:
            problems.append('%s %s: the reference has no precursor, so nothing was tested' % (folder, case))
        for what, which in (('missing', missing), ('extra', extra)):
            if which:
                problems.append('%s %s: %d %s (of %d expected), for example %s'
                                % (folder, case, len(which), what, len(want), sorted(which)[:3]))
    if folder == 'osprey':
        note = ', %d left out by Osprey for a known reason' % left_out
    else:
        note = '' if ambiguous else ', %d with other residues not compared' % other
    print('%-4s %-14s %d cases, %d precursors%s' % ('ok' if len(problems) == problems_before else 'FAIL', folder, len(cases), total, note))

for problem in problems:
    print('  - ' + problem)
print('The digest test failed.' if problems else 'Every program makes exactly the peptides and charges that the cleavage rules say.')
sys.exit(1 if problems else 0)
