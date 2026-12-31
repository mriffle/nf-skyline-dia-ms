#!/usr/bin/env python3
"""
Check what a stub run did against the expectations written down for its config.

A positive stub job proves only that the run exits 0 and, for upload configs, that the upload
plan is the expected one. It cannot show that a step ran the expected number of times, that a
step did not run at all, or that a value reached the command of every step that needs it.
This script checks those things, from four places a stub run leaves evidence:

  * the execution trace (reports/nf-skyline-dia-ms/execution_trace_*.txt): which tasks ran;
  * the published results (results/nf-skyline-dia-ms/): every DIA-NN stub writes the
    parameter string it was given into its stub log, so the logs show what a real run would
    have put on the DIA-NN command line;
  * the run's own log (.nextflow.log): the warnings the workflow printed;
  * each task's work directory (work/<hash>/.command.sh, the rendered stub script, which
    holds that same parameter string): for steps whose published logs cannot be told apart
    because two steps publish a log of the same name to the same directory.

  Usage: test-resources/check-stub-expectations.py <config-file-name>

The config name is the bare file name, e.g. 'test-diann-fixed-tolerances.config'. Its
expectations are in test-resources/expected/<config-basename>.stub-checks.tsv. A config with
no such file is skipped, so this is safe to run after every config in the CI matrix. Run it
from the directory the stub run was launched in, after the run.

The expectations file is tab-separated, one check per line; '#' starts a comment line.
The third field runs to the end of the line, so a text to look for may contain tabs:

  tasks         <process>   <n>      exactly n tasks of that process completed. <process> is
                                     the process name as the trace shows it, or any trailing
                                     part of it that starts after a ':' ("DIANN_CALIBRATE"
                                     matches "dia_search:diann:diann_calibrate_quant:DIANN_CALIBRATE",
                                     and so does "diann_calibrate_quant:DIANN_CALIBRATE").
  trace         <process>   <column>=<value>
                                     every task of that process has that value in that trace
                                     column, and there is at least one such task. The config
                                     must name the column in `trace.fields`.
  script-contains <process> <text>   at least one task of that process ran, and the rendered
                                     stub script of every one contains the text.
  script-lacks  <process>   <text>   at least one task of that process ran, and the rendered
                                     stub script of none contains the text.
  log-contains  <glob>      <text>   at least one published file matches the glob, and every
                                     one that does contains the text.
  log-lacks     <glob>      <text>   at least one published file matches the glob, and none
                                     that does contains the text.
  file          <glob>               at least one published file matches the glob.
  no-file       <glob>               no published file matches the glob.
  run-log-contains  <text>           the run's .nextflow.log contains the text (a warning, for example).
  run-log-lacks     <text>           it does not.

Globs are relative to results/nf-skyline-dia-ms and may use '**'.

Exit status: 0 if every check passed or there is nothing to check, 1 otherwise.
"""
import csv
import glob
import os
import re
import sys

RESULTS = os.path.join('results', 'nf-skyline-dia-ms')
TRACE_GLOB = os.path.join('reports', 'nf-skyline-dia-ms', 'execution_trace_*.txt')
RAN = ('COMPLETED', 'CACHED')


def read_trace():
    """Return the rows of the newest execution trace as dicts, with a 'process' key added."""
    traces = sorted(glob.glob(TRACE_GLOB), key=os.path.getmtime)
    if not traces:
        return None
    with open(traces[-1], newline='') as handle:
        rows = list(csv.DictReader(handle, delimiter='\t'))
    for row in rows:
        # "a:b:PROCESS (tag)" -> "a:b:PROCESS"
        row['process'] = re.sub(r'\s+\(.*\)$', '', row.get('name', ''))
    return rows


def tasks_of(rows, process):
    return [row for row in rows
            if row.get('status') in RAN
            and (row['process'] == process or row['process'].endswith(':' + process))]


def task_script(row):
    """The rendered script of a task, found through the `hash` column of the trace."""
    matches = glob.glob(os.path.join('work', row.get('hash', '') + '*', '.command.sh'))
    return read_text(matches[0]) if len(matches) == 1 else None


def published(pattern):
    paths = glob.glob(os.path.join(RESULTS, pattern), recursive=True)
    return sorted(path for path in paths if os.path.isfile(path))


def read_text(path):
    with open(path, errors='replace') as handle:
        return handle.read()


def run_check(fields, rows):
    """Return a list of failure messages for one line of the expectations file."""
    kind = fields[0]
    if kind in ('tasks', 'trace'):
        if rows is None:
            return ['no execution trace found at %s' % TRACE_GLOB]
        if len(fields) != 3:
            return ['expected 3 fields']
        tasks = tasks_of(rows, fields[1])
        if kind == 'tasks':
            if not fields[2].isdigit():
                return ['the task count is not a number: %r' % fields[2]]
            if len(tasks) != int(fields[2]):
                names = ', '.join(sorted(row['name'] for row in tasks)) or 'none'
                return ['expected %s task(s) of %s, found %d (%s)'
                        % (fields[2], fields[1], len(tasks), names)]
            return []
        column, _, value = fields[2].partition('=')
        if not tasks:
            return ['no task of %s ran' % fields[1]]
        if column not in tasks[0]:
            return ['the trace has no column %r (set trace.fields in the config)' % column]
        wrong = ['%s has %s=%s' % (row['name'], column, row[column])
                 for row in tasks if row[column] != value]
        return ['expected %s=%s for every task of %s: %s'
                % (column, value, fields[1], '; '.join(wrong))] if wrong else []

    if kind in ('script-contains', 'script-lacks'):
        if rows is None:
            return ['no execution trace found at %s' % TRACE_GLOB]
        if len(fields) != 3:
            return ['expected 3 fields']
        tasks = tasks_of(rows, fields[1])
        if not tasks:
            return ['no task of %s ran' % fields[1]]
        scripts = [(row['name'], task_script(row)) for row in tasks]
        missing = [name for name, text in scripts if text is None]
        if missing:
            return ['no .command.sh found for: %s' % ', '.join(missing)]
        if kind == 'script-contains':
            bad = [name for name, text in scripts if fields[2] not in text]
            return ['%r is not in the script of: %s' % (fields[2], ', '.join(bad))] if bad else []
        bad = [name for name, text in scripts if fields[2] in text]
        return ['%r is in the script of: %s' % (fields[2], ', '.join(bad))] if bad else []

    if kind in ('log-contains', 'log-lacks'):
        if len(fields) != 3:
            return ['expected 3 fields']
        files = published(fields[1])
        if not files:
            return ['no published file matches %s' % fields[1]]
        if kind == 'log-contains':
            bad = [path for path in files if fields[2] not in read_text(path)]
            return ['%r is not in: %s' % (fields[2], ', '.join(bad))] if bad else []
        bad = [path for path in files if fields[2] in read_text(path)]
        return ['%r is in: %s' % (fields[2], ', '.join(bad))] if bad else []

    if kind in ('file', 'no-file'):
        if len(fields) != 2:
            return ['expected 2 fields']
        files = published(fields[1])
        if kind == 'file':
            return [] if files else ['no published file matches %s' % fields[1]]
        return ['published although it should not be: %s' % ', '.join(files)] if files else []

    if kind in ('run-log-contains', 'run-log-lacks'):
        if len(fields) != 2:
            return ['expected 2 fields']
        if not os.path.exists('.nextflow.log'):
            return ['there is no .nextflow.log']
        found = fields[1] in read_text('.nextflow.log')
        if kind == 'run-log-contains':
            return [] if found else ['%r is not in .nextflow.log' % fields[1]]
        return ['%r is in .nextflow.log' % fields[1]] if found else []

    return ['unknown kind of check: %r' % kind]


def main():
    if len(sys.argv) != 2:
        sys.exit('usage: check-stub-expectations.py <config-file-name>')
    config = os.path.basename(sys.argv[1])
    stem = config[:-len('.config')] if config.endswith('.config') else config
    here = os.path.dirname(os.path.abspath(__file__))
    expected = os.path.join(here, 'expected', stem + '.stub-checks.tsv')
    if not os.path.exists(expected):
        print('No stub expectations for %s; skipping.' % config)
        return 0

    rows = read_trace()
    checks = 0
    failures = []
    with open(expected) as handle:
        for number, line in enumerate(handle, 1):
            line = line.rstrip('\n')
            if not line.strip() or line.lstrip().startswith('#'):
                continue
            # The text of a check is the rest of the line, so it may contain tabs itself.
            fields = line.split('\t', 2)
            checks += 1
            for message in run_check(fields, rows):
                failures.append('%s line %d (%s): %s'
                                % (os.path.basename(expected), number, ' | '.join(fields), message))

    if checks == 0:
        failures.append('%s holds no checks' % os.path.basename(expected))
    for failure in failures:
        print('::error::' + failure)
    if failures:
        print('Stub expectations FAILED for %s: %d of %d check(s).'
              % (config, len(failures), checks))
        return 1
    print('Stub expectations met for %s (%d checks).' % (config, checks))
    return 0


if __name__ == '__main__':
    sys.exit(main())
