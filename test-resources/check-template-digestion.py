#!/usr/bin/env python3
"""
Test how the workflow reads a Skyline template and compares it with digestion.* and precursors.*.

A stub run of the workflow shows that a template that disagrees stops it (test-template-*.config). This
shows, for every enzyme of Skyline and every setting that is compared, what the functions of
modules/digestion.nf find: read_template_digestion() and compare_template_digestion(). The
templates are the default one with other settings, written as Skyline writes them.

  Usage: test-resources/check-template-digestion.py          # NXF_VER picks the Nextflow version

One Nextflow run and no task, a few seconds. KEEP=1 keeps the folder of templates. Needs nextflow
on PATH. Exit status: 0 if every case is as expected, 1 otherwise.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with zipfile.ZipFile(os.path.join(REPO, 'resources/template.sky.zip')) as archive:
    TEMPLATE = archive.read('template.sky').decode('utf-8')
DEFAULTS = dict(enzyme='trypsin', missed_cleavages=1, min_length=8, max_length=30, min_charge=2, max_charge=3)

# Skyline's own list of enzymes (Properties/Settings.cs, EnzymeList), and the workflow's name for the
# rule or None. name, cuts at, not beside, terminus
ENZYMES = [
    ('Trypsin', 'KR', 'P', 'C', 'trypsin'), ('Trypsin/P', 'KR', '', 'C', 'trypsin/p'), ('TrypsinK', 'K', 'P', 'C', 'lys-c'),
    ('TrypsinR', 'R', 'P', 'C', 'arg-c'), ('Chymotrypsin', 'FWYL', 'P', 'C', 'chymotrypsin'), ('ArgC', 'R', 'P', 'C', 'arg-c'),
    ('AspN', 'D', '', 'N', 'asp-n'), ('Clostripain', 'R', '', 'C', None), ('CNBr', 'M', 'P', 'C', None),
    ('Elastase', 'GVLIA', 'P', 'C', None), ('Formic Acid', 'D', 'P', 'C', None), ('GluC', 'DE', 'P', 'C', None),
    ('GluC bicarb', 'E', 'P', 'C', None), ('Iodosobenzoate', 'W', '', 'C', None), ('LysC', 'K', 'P', 'C', 'lys-c'),
    ('LysC/P', 'K', '', 'C', 'lys-c/p'), ('LysN', 'K', '', 'N', 'lys-n'), ('LysN promisc', 'KASR', '', 'N', None),
    ('PepsinA', 'FL', '', 'C', None), ('Protein endopeptidase', 'P', '', 'C', None), ('Staph protease', 'E', '', 'C', 'glu-c'),
    ('Trypsin-CNBr', 'KRM', 'P', 'C', None), ('Trypsin-GluC', 'DEKR', 'P', 'C', None),
]


def enzyme_element(name, cut, no_cut, terminus, semi=False):
    return '<enzyme name="%s" cut="%s" no_cut="%s" sense="%s"%s />' % (name, cut, no_cut, terminus, ' semi="true"' if semi else '')


def template(enzyme=None, digest=None, charges=None, lengths=None, pick=None):
    """The default template with other settings."""
    text = TEMPLATE
    for pattern, replacement in (
            (r'<enzyme [^>]*/>', enzyme),
            (r'<digest_settings [^>]*/>', digest and '<digest_settings %s />' % digest),
            (r'precursor_charges="[^"]*"', charges is not None and 'precursor_charges="%s"' % charges),
            (r'min_length="8" max_length="40"', lengths and 'min_length="%d" max_length="%d"' % lengths),
            (r'<peptide_libraries pick="library" />', pick is not None and '<peptide_libraries %s/>' % pick)):
        if replacement:
            text, n = re.subn(pattern, lambda _: replacement, text, count=1)
            assert n == 1, pattern
    return text


cases = []      # name, the bytes of the file, the parameters, what is expected


def case(name, text, lines=(), beyond=(), applies_lengths=False, **digestion):
    cases.append((name, text, dict(DEFAULTS, **digestion), dict(lines=list(lines), beyond=list(beyond), applies_lengths=applies_lengths)))


case('default', TEMPLATE)
for name, cut, no_cut, terminus, ours in ENZYMES:
    element = enzyme_element(name, cut, no_cut, terminus)
    if ours is None:
        case('enzyme ' + name, template(enzyme=element), beyond=['its enzyme is `%s`' % name])
    else:
        case('enzyme ' + name, template(enzyme=element), enzyme=ours)
        if ours != 'trypsin':
            case('enzyme differs ' + name, template(enzyme=element), lines=["digestion.enzyme = '%s'" % ours])
case('enzyme differs from the default template', TEMPLATE, lines=["digestion.enzyme = 'trypsin'"], enzyme='lys-n')
case('rule under another name and in another order', template(enzyme=enzyme_element('My enzyme', 'RK', 'P', 'C')))
case('same name, another rule', template(enzyme=enzyme_element('Trypsin', 'KR', '', 'C')), lines=["digestion.enzyme = 'trypsin/p'"])
case('cuts before K, but not after P', template(enzyme=enzyme_element('Odd', 'K', 'P', 'N')), beyond=['its enzyme is `Odd` (cuts before K, not after P)'])
case('semi-specific', template(enzyme=enzyme_element('Trypsin (semi)', 'KR', 'P', 'C', True)),
     beyond=['its enzyme is `Trypsin (semi)` (cuts after K and R, not before P, semi-specific)'])
BOTH = '<enzyme name="Both" cut_c="KR" no_cut_c="P" cut_n="D" no_cut_n="" />'
case('cuts at both termini', template(enzyme=BOTH), beyond=['its enzyme is `Both` (cuts after K and R, not before P, and before D)'])

for missed in (0, 2, 5):
    case('missed cleavages %d' % missed, template(digest='max_missed_cleavages="%d"' % missed), missed_cleavages=missed)
    case('missed cleavages differ %d' % missed, template(digest='max_missed_cleavages="%d"' % missed),
         lines=['digestion.missed_cleavages = %d' % missed])
case('missed cleavages 6', template(digest='max_missed_cleavages="6"'), beyond=['it allows 6 missed cleavages'])
case('ragged ends', template(digest='max_missed_cleavages="1" exclude_ragged_ends="true"'), beyond=['it excludes ragged ends'])
case('ragged ends, and missed cleavages differ', template(digest='max_missed_cleavages="2" exclude_ragged_ends="true"'),
     lines=['digestion.missed_cleavages = 2'], beyond=['it excludes ragged ends'])

for charges, low, high in (('2', 2, 2), ('2,3,4', 2, 4), ('1,2,3,4', 1, 4), ('4,3', 3, 4), ('2, 3, 4', 2, 4)):
    case('charges ' + charges, template(charges=charges), min_charge=low, max_charge=high)
    case('charges differ ' + charges, template(charges=charges), lines=['precursors.min_charge = %d' % low, 'precursors.max_charge = %d' % high])
for charges in ('2,4', '2,3,4,5', '5', '[M+2H],[M+3H]', ''):
    case('charges beyond %s' % charges, template(charges=charges), beyond=['its precursor charges are '])

# The lengths count only when the template applies them: `library` (also when nothing is written) and `either` do not
for pick in ('pick="library" ', 'pick="either" ', ''):
    case('lengths not applied, %s' % (pick or 'no pick'), template(lengths=(5, 60), pick=pick), min_length=9, max_length=20)
for pick in ('filter', 'both'):
    case('lengths ' + pick, template(lengths=(9, 20), pick='pick="%s" ' % pick), applies_lengths=True, min_length=9, max_length=20)
    case('lengths differ ' + pick, template(lengths=(8, 40), pick='pick="%s" ' % pick), applies_lengths=True,
         lines=['digestion.min_length = 8', 'digestion.max_length = 40'])
    for lengths in ((6, 30), (8, 51)):
        case('lengths beyond %s %d-%d' % ((pick,) + lengths), template(lengths=lengths, pick='pick="%s" ' % pick), applies_lengths=True,
             beyond=['it takes peptides of %d to %d residues' % lengths])
case('everything differs', template(enzyme=enzyme_element('LysC', 'K', 'P', 'C'), digest='max_missed_cleavages="3"', charges='1,2', lengths=(7, 50),
                                    pick='pick="filter" '), applies_lengths=True,
     lines=["digestion.enzyme = 'lys-c'", 'digestion.missed_cleavages = 3', 'precursors.min_charge = 1', 'precursors.max_charge = 2',
            'digestion.min_length = 7', 'digestion.max_length = 50'])
case('everything beyond', template(enzyme=enzyme_element('GluC', 'DE', 'P', 'C'), digest='max_missed_cleavages="9"', charges='2,4', lengths=(6, 60),
                                   pick='pick="both" '), applies_lengths=True,
     beyond=['its enzyme is `GluC` (cuts after D and E, not before P)', 'it allows 9 missed cleavages', 'its precursor charges are 2, 4',
             'it takes peptides of 6 to 60 residues'])

folder = tempfile.mkdtemp(prefix='template-digestion-')
inputs = []
for number, (name, text, digestion, _) in enumerate(cases):
    path = os.path.join(folder, '%d.sky.zip' % number)
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as archive:
        if number % 2:     # a template with results: the chromatograms may come first, and are not XML
            archive.writestr('template.skyd', os.urandom(200000))
        archive.writestr('template.sky', text.encode('utf-8'))
    inputs.append(dict(name=name, template=path, digestion=digestion))

# What cannot be read: the workflow warns and goes on
UNREADABLE = {'not a ZIP': b'<srm_settings>' * 100, 'empty file': b'', 'no .sky in it': None, 'cut short': None, 'not XML': None, 'no enzyme': None}
for name, content in UNREADABLE.items():
    path = os.path.join(folder, name.replace(' ', '_') + '.sky.zip')
    if content is not None:
        with open(path, 'wb') as handle:
            handle.write(content)
    else:
        text = {'no .sky in it': None, 'cut short': TEMPLATE[:2000], 'not XML': TEMPLATE.replace('<digest_settings', '<<digest_settings'),
                'no enzyme': re.sub('<enzyme [^>]*/>', '', TEMPLATE)}[name]
        with zipfile.ZipFile(path, 'w') as archive:
            archive.writestr('template.sky' if text else 'notes.txt', text or 'nothing')
    inputs.append(dict(name=name, template=path, digestion=DEFAULTS))
inputs.append(dict(name='no such file', template=os.path.join(folder, 'missing.sky.zip'), digestion=DEFAULTS))
expected = {name: result for name, _, _, result in cases}
assert len(expected) == len(cases), 'two cases have the same name'
expected.update({name: None for name in list(UNREADABLE) + ['no such file']})

with open(os.path.join(folder, 'cases.json'), 'w') as handle:
    json.dump(inputs, handle)
run = subprocess.run(['nextflow', 'run', os.path.join(REPO, 'test-resources/template-digestion/main.nf'), '--cases', os.path.join(folder, 'cases.json')],
                     cwd=folder, env=dict(os.environ, NXF_ANSI_LOG='false'), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=600)
found = {}
for line in run.stdout.splitlines():
    if line.startswith('CASE\t'):
        _, name, result = line.split('\t', 2)
        found[name] = json.loads(result)

if run.returncode != 0:
    sys.exit('FAIL the Nextflow run ended with exit status %d (kept: %s):\n%s' % (run.returncode, folder, run.stdout))
failures = []
for name, wanted in expected.items():
    if name not in found:
        failures.append('%s: no result' % name)
        continue
    got = found[name]
    # Of a text only the start is given above
    same = got is None and wanted is None or got is not None and wanted is not None and (
        got['lines'] == wanted['lines'] and got['applies_lengths'] == wanted['applies_lengths'] and
        len(got['beyond']) == len(wanted['beyond']) and all(g.startswith(w) for g, w in zip(got['beyond'], wanted['beyond'])))
    if not same:
        failures.append('%s:\n      expected %s\n      found    %s' % (name, wanted, got))
for failure in failures:
    print('FAIL ' + failure)
if os.environ.get('KEEP') == '1':
    print('kept: ' + folder)
else:
    shutil.rmtree(folder)
if failures:
    sys.exit(1)
print('A template is read and compared with the parameters as expected (%d cases).' % len(expected))
