#!/usr/bin/env python3
"""
Check that every copy of a default is the one in nextflow.config.

1. The parameters that several programs share (digestion.*, precursors.*, modifications.*): the
   schema, the example configuration (where they are live lines, so a copy that lags behind
   would change every run of a user who starts from it), docs/source/workflow_parameters.rst, and for
   digestion.* and precursors.* the example and the table of docs/source/digestion.rst.
2. The default Skyline template: enzyme, missed cleavages and charges must be those defaults, and a
   library must pick the peptides (Skyline then ignores its own length limits). What the
   template does not allow is dropped from the document without a message.
3. modules/digestion.nf: its table of enzymes is the schema's list, its limits are the schema's (and so are
   those of the two pages of the docs), its copy of the default lengths is right, and DIA-NN's `--cut` value of
   an enzyme says the rule of its row.
4. No default option string holds an option that the workflow refuses there (every default run would
   stop), or one that removes the first methionine (Skyline drops those peptides).
5. carafe.cli_options: the config GUI reads the default from nextflow_schema.json; main.nf compares the
   parameter with it in an Osprey search with training files; the example configuration shows it.

  Usage: test-resources/check-defaults.py

Exit status: 0 if everything agrees, 1 otherwise. Needs Python 3 only.
"""
import ast
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHARED = {
    'modifications': ['fixed', 'variable', 'max_variable'],
    'digestion': ['enzyme', 'missed_cleavages', 'min_length', 'max_length'],
    'precursors': ['min_charge', 'max_charge'],
}
problems = []


def text_of(name):
    with open(os.path.join(REPO, name)) as handle:
        return handle.read()


def find(text, pattern):
    match = re.search(pattern, text, re.M)
    return match.group(1) if match else None


def value(literal):
    """A Groovy literal of the kinds used here (a number, a quoted text, a list of them), or None."""
    try:
        return ast.literal_eval(literal)
    except (ValueError, SyntaxError, TypeError):
        return None


def compare(where, name, found, default):
    if found is None:
        problems.append('%s: no default of %s found' % (where, name))
    elif found != default:
        problems.append('%s: the default of %s is %r, and %r in nextflow.config' % (where, name, found, default))


config = text_of('nextflow.config')
example = text_of('resources/pipeline.config')
docs = text_of('docs/source/workflow_parameters.rst')
page = text_of('docs/source/digestion.rst')
schema = json.loads(text_of('nextflow_schema.json'))['properties']
defaults = {}
LITERAL = r"('[^'\n]*'|\[[^\]\n]*\]|\d+)"

for group, names in SHARED.items():
    block = re.search(r'^    %s \{\n(.*?)^    \}' % group, config, re.M | re.S)
    for name in names:
        full = '%s.%s' % (group, name)
        default = value(find(block.group(1), r'^\s*%s\s*=\s*%s' % (name, LITERAL))) if block else None
        if default is None:
            problems.append('nextflow.config: no default of %s found' % full)
            continue
        defaults[full] = default
        compare('nextflow_schema.json', full, schema.get(group, {}).get('properties', {}).get(name, {}).get('default'), default)
        compare('resources/pipeline.config (a live line)', full, value(find(example, r'^\s*%s\s*=\s*%s' % (re.escape(full), LITERAL))), default)
        row = re.search(r'^   \* - ``%s``\n(.*?)(?=^   \* - |^\S)' % re.escape(full), docs, re.M | re.S)
        compare('docs/source/workflow_parameters.rst', full,
                value(find(row.group(1), r'Default: ``([^`]+)``')) if row else None, default)
        if group == 'modifications':
            continue
        compare('docs/source/digestion.rst (the example)', full, value(find(page, r'^\s*%s\s*=\s*%s' % (re.escape(full), LITERAL))), default)
        cells = re.search(r'^   \* - ``%s``\n     - (\S+)\n     - (.*)\n' % re.escape(full), page, re.M)
        compare('docs/source/digestion.rst (the table)', full, value(cells.group(1).strip('`')) if cells else None, default)
        entry = schema.get(group, {}).get('properties', {}).get(name, {})
        if 'minimum' in entry:
            limits = '%s to %s' % (entry['minimum'], entry.get('maximum'))
            if not cells or cells.group(2) != limits:
                problems.append('docs/source/digestion.rst: the limits of %s are not %s' % (full, limits))
            if not row or 'from %s.' % limits not in row.group(1):
                problems.append('docs/source/workflow_parameters.rst: the limits of %s are not %s' % (full, limits))

# The table of enzymes: name, after, before, not_before, Skyline's name
enzymes = {row[0]: row[1:] for row in re.findall(
    r"\[name: '([^']+)',\s*after: '(\w*)',\s*before: '(\w*)',\s*not_before: '(\w*)'.*?skyline: '([^']+)'", text_of('modules/digestion.nf'), re.S)}
DIGESTION = text_of('modules/digestion.nf')
cuts = dict(re.findall(r"\[name: '([^']+)',.*?diann: '([^']+)'", DIGESTION, re.S))
for name, (after, before, not_before, _) in enzymes.items():
    rule = ','.join([x + '*' for x in after] + ['*' + x for x in before] + ['!*' + x for x in not_before])
    if cuts.get(name) != rule:
        problems.append("modules/digestion.nf: DIA-NN's value for %s is %s, and its rule is %s" % (name, cuts.get(name), rule))
in_schema = schema.get('digestion', {}).get('properties', {}).get('enzyme', {}).get('enum', [])
if not enzymes or sorted(enzymes) != sorted(in_schema):
    problems.append('nextflow_schema.json has the enzymes %s, and modules/digestion.nf %s' % (sorted(in_schema), sorted(enzymes)))

# The limits and the default lengths that modules/digestion.nf has copies of
for key, names in (('missed_cleavages', ['digestion.missed_cleavages']), ('length', ['digestion.min_length', 'digestion.max_length']),
                   ('charge', ['precursors.min_charge', 'precursors.max_charge'])):
    found = value(find(DIGESTION, r'^    return \[missed_cleavages: .*?\b%s: (\[\d+, \d+\])' % key)
                  or find(DIGESTION, r'^    return \[%s: (\[\d+, \d+\])' % key))
    for full in names:
        group, name = full.split('.')
        entry = schema[group]['properties'][name]
        if found != [entry.get('minimum'), entry.get('maximum')]:
            problems.append('modules/digestion.nf: digestion_limits() has %s for %s, and the schema %s to %s'
                            % (found, full, entry.get('minimum'), entry.get('maximum')))
lengths = value(find(DIGESTION, r'^def default_peptide_lengths\(\) \{\n    return (\[\d+, \d+\])'))
if lengths != [defaults.get('digestion.min_length'), defaults.get('digestion.max_length')]:
    problems.append('modules/digestion.nf: default_peptide_lengths() has %s' % lengths)

# The option strings: every option named in a list of modules/modifications.nf is refused in some string, and the
# names of different programs do not overlap in a way that matters for the defaults
refused = set(re.findall(r"'(--?[A-Za-z][\w-]*)':", text_of('modules/modifications.nf')))
if not {'--cut', '-enzyme', '--enzyme', '--unimod4', '-fixMod', '--fix-mod'} <= refused:
    problems.append('modules/modifications.nf: the lists of refused options were not found')
refused |= {'--met-excision', '-clip_n_m', '--clip-n-m'}
for full, pattern in (('diann.fasta_digest_params', r"^\s*diann\.fasta_digest_params\s*=\s*(.*)$"),
                      ('diann.search_params', r"^\s*diann\.search_params\s*=\s*(.*)$"),
                      ('carafe.cli_options', r"^\s*cli_options\s*=\s*(.*)$"),
                      ('osprey.library_params', r"^\s*osprey\.library_params\s*=\s*(.*)$"),
                      ('encyclopedia.quant.params', r"^\s*encyclopedia\.quant\.params\s*=\s*(.*)$"),
                      ('encyclopedia.chromatogram.params', r"^\s*encyclopedia\.chromatogram\.params\s*=\s*(.*)$")):
    default = find(config, pattern)
    if default is None:
        problems.append('nextflow.config: no default of %s found' % full)
        continue
    default = None if default.strip() == 'null' else default.strip().strip("'")
    held = sorted(refused & set((default or '').split()))
    if held:
        problems.append('nextflow.config: the default of %s holds %s' % (full, ', '.join(held)))
    entry = schema
    for part in full.split('.'):
        entry = entry[part] if entry is schema else entry['properties'][part]
    if entry.get('default') != default:
        problems.append('nextflow_schema.json: the default of %s is %r, and %r in nextflow.config' % (full, entry.get('default'), default))

with zipfile.ZipFile(os.path.join(REPO, 'resources/template.sky.zip')) as archive:
    names = [name for name in archive.namelist() if name.endswith('.sky')]
    template = ET.fromstring(archive.read(names[0])).find('settings_summary')
WHERE = 'resources/template.sky.zip'
enzyme = template.find('peptide_settings/enzyme')
after, before, not_before, skyline_name = enzymes.get(defaults.get('digestion.enzyme'), ('', '', '', ''))
if ((enzyme.get('name'), enzyme.get('cut'), enzyme.get('no_cut') or '', enzyme.get('sense')) !=
        (skyline_name, after or before, not_before, 'C' if after else 'N') or enzyme.get('semi') == 'true'):
    problems.append('%s: the enzyme is %s, and %s is the default' % (WHERE, dict(enzyme.attrib), defaults.get('digestion.enzyme')))
compare(WHERE, 'digestion.missed_cleavages',
        int(template.find('peptide_settings/digest_settings').get('max_missed_cleavages')), defaults.get('digestion.missed_cleavages'))
charges = template.find('transition_settings/transition_filter').get('precursor_charges')
wanted = ','.join(str(z) for z in range(defaults.get('precursors.min_charge', 0), defaults.get('precursors.max_charge', 0) + 1))
if charges != wanted:
    problems.append('%s: the charges are %s, and %s are the defaults' % (WHERE, charges, wanted))
if template.find('peptide_settings/peptide_libraries').get('pick') != 'library':
    problems.append('%s: the library does not pick the peptides, so Skyline applies its own length limits' % WHERE)

carafe = find(config, r"^\s*cli_options = '([^']*)'")
if not carafe:
    problems.append('nextflow.config: no default of carafe.cli_options found')
else:
    compare('nextflow_schema.json', 'carafe.cli_options', schema['carafe']['properties']['cli_options'].get('default'), carafe)
    compare('main.nf', 'carafe.cli_options', find(text_of('main.nf'), r"^\s*def default_cli_options = '([^']*)'"), carafe)
    compare('resources/pipeline.config', 'carafe.cli_options', find(example, r"^\s*//carafe\.cli_options = '([^']*)'"), carafe)

for problem in problems:
    print(problem)
if problems:
    sys.exit(1)
print('Every copy of the shared defaults and of carafe.cli_options is the one of nextflow.config, and the default Skyline template agrees.')
