#!/usr/bin/env python3
"""
Check that every copy of a default is the one in nextflow.config.

1. The parameters that several programs share (digestion.*, precursors.*, modifications.*): the
   schema, the example configuration (where they are live lines, so a copy that lags behind
   would change every run of a user who starts from it) and docs/source/workflow_parameters.rst.
2. The default Skyline template: enzyme, missed cleavages and charges must be those defaults, and a
   library must pick the peptides (Skyline then ignores its own length limits). What the
   template does not allow is dropped from the document without a message.
3. The enzymes: the schema's list is that of the table in modules/digestion.nf.
4. carafe.cli_options: the config GUI reads the default from nextflow_schema.json; main.nf compares the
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

# The table of enzymes: name, after, before, not_before, Skyline's name
enzymes = {row[0]: row[1:] for row in re.findall(
    r"\[name: '([^']+)',\s*after: '(\w*)',\s*before: '(\w*)',\s*not_before: '(\w*)'.*?skyline: '([^']+)'", text_of('modules/digestion.nf'), re.S)}
in_schema = schema.get('digestion', {}).get('properties', {}).get('enzyme', {}).get('enum', [])
if not enzymes or sorted(enzymes) != sorted(in_schema):
    problems.append('nextflow_schema.json has the enzymes %s, and modules/digestion.nf %s' % (sorted(in_schema), sorted(enzymes)))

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
