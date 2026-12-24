#!/usr/bin/env python3
"""
Check that every copy of the default of carafe.cli_options is the one in nextflow.config.

The config GUI reads the default from nextflow_schema.json and writes it into every
configuration with Carafe; main.nf compares the parameter with it in an Osprey search with
training files; the example configuration shows it. A copy that lags behind goes wrong without
a message (until 2026-12 the schema said "", so the GUI kept a copy of its own, which still had
an option the workflow had come to refuse).

  Usage: test-resources/check-carafe-defaults.py

Exit status: 0 if the copies agree, 1 otherwise. Needs Python 3 only.
"""
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def text_of(name):
    with open(os.path.join(REPO, name)) as handle:
        return handle.read()


def find(name, pattern):
    match = re.search(pattern, text_of(name), re.M)
    return match.group(1) if match else None


default = find('nextflow.config', r"^\s*cli_options = '([^']*)'")
if not default:
    sys.exit('No default of carafe.cli_options found in nextflow.config.')
schema = json.loads(text_of('nextflow_schema.json'))
copies = {
    'nextflow_schema.json': schema['properties']['carafe']['properties']['cli_options'].get('default'),
    'main.nf': find('main.nf', r"^\s*def default_cli_options = '([^']*)'"),
    'resources/pipeline.config': find('resources/pipeline.config', r"^\s*//carafe\.cli_options = '([^']*)'"),
}
wrong = {name: value for name, value in copies.items() if value != default}
for name, value in wrong.items():
    print('%s has another default of carafe.cli_options than nextflow.config:\n  %s\n  %s' % (name, value, default))
if wrong:
    sys.exit(1)
print('The default of carafe.cli_options is the same in nextflow.config and its %d copies.' % len(copies))
