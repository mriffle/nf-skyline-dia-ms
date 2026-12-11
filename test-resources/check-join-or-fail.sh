#!/usr/bin/env bash
#
# Test join_or_fail() (modules/utils.nf), the join the workflow uses where every key must be
# on both sides (audit item R23).
#
#   test-resources/check-join-or-fail.sh          # NXF_VER picks the Nextflow version
#
# It runs the small pipeline in test-resources/join-or-fail/ once per case and checks that
#
#   - matched rows come out exactly as Nextflow's own join emits them;
#   - a key on one side only stops a healthy run with "Join mismatch ...", one error that
#     names every such key and the side it was on (audit item R77), so the
#     protection against a wiring defect is still there;
#   - a duplicate key still stops the run;
#   - when the run is being stopped for another reason (an error raised in a channel, a
#     task that fails under 'terminate', a task that fails under 'finish'), the run fails
#     with that reason and "Join mismatch" is neither printed nor logged.
#
# The last three are the regression test for R23: with Nextflow's failOnMismatch each of them
# logs "Join mismatch" (`--nextflow_join true` shows it; NEXTFLOW_JOIN=1 runs them that way
# and expects the mismatch, which is how the test was checked to fail on the old behaviour).
#
# No Docker, no stub mode: the three tasks are `sleep` and `exit 1`. About a minute.
# KEEP=1 keeps the launch directories. Needs nextflow on PATH and a Java it runs on.
#
set -u

repo=$(cd "$(dirname "$0")/.." && pwd)
pipeline="$repo/test-resources/join-or-fail/main.nf"
base=$(mktemp -d "${TMPDIR:-/tmp}/join-or-fail.XXXXXX")
failures=0

# run <case>: sets $status, $output (console) and $log (the .nextflow.log text)
run() {
    local dir="$base/$1"
    mkdir -p "$dir"
    local extra=()
    if [ "${NEXTFLOW_JOIN:-}" = "1" ]; then extra=(--nextflow_join true); fi
    output=$(cd "$dir" && NXF_ANSI_LOG=false timeout 300 nextflow run "$pipeline" \
                 --test_case "$1" "${extra[@]}" 2>&1)
    status=$?
    log=$(cat "$dir/.nextflow.log" 2>/dev/null)
}

fail() {
    echo "::error::join-or-fail [$1]: $2"
    echo "$output" | sed 's/^/    | /'
    failures=$((failures + 1))
}

expect_failure_with() {    # <case> <text that must be printed>
    run "$1"
    if [ "$status" -eq 0 ]; then fail "$1" "expected a non-zero exit"; return; fi
    if [ "$status" -eq 124 ]; then fail "$1" "the run did not end in 300 seconds"; return; fi
    if ! echo "$output" | grep -qF -- "$2"; then fail "$1" "did not print: $2"; return; fi
    echo "ok   $1: failed with '$2'"
}

expect_stop_without_mismatch() {    # <case> <text of the real reason>
    run "$1"
    if [ "$status" -eq 0 ]; then fail "$1" "expected a non-zero exit"; return; fi
    if [ "$status" -eq 124 ]; then fail "$1" "the run did not end in 300 seconds"; return; fi
    if ! echo "$output" | grep -qF -- "$2"; then fail "$1" "did not print the real reason: $2"; return; fi
    if [ "${NEXTFLOW_JOIN:-}" = "1" ]; then
        if ! echo "$log" | grep -qF 'Join mismatch'; then
            fail "$1" "NEXTFLOW_JOIN=1: expected Nextflow's join to log 'Join mismatch'"; return
        fi
        echo "ok   $1: Nextflow's own join logs 'Join mismatch' here, as expected with NEXTFLOW_JOIN=1"
        return
    fi
    # Nextflow 25 and later print only the first error on the console, so read the log too.
    if echo "$output" | grep -qF 'Join mismatch' || echo "$log" | grep -qF 'Join mismatch'; then
        fail "$1" "'Join mismatch' was printed or logged on a run that was stopping for another reason"
        return
    fi
    echo "ok   $1: stopped with '$2' and no 'Join mismatch'"
}

if ! command -v nextflow >/dev/null; then
    echo "::error::nextflow is not on PATH"; exit 2
fi

if [ "${NEXTFLOW_JOIN:-}" != "1" ]; then
    run matched
    rows=$(echo "$output" | grep '^ROW ' | sort)
    wanted=$(printf 'ROW [a, 1, x, A]\nROW [b, 2, y, B]\nROW [null, 3, z, N]')
    if [ "$status" -ne 0 ]; then fail matched "expected exit status 0, got $status"
    elif [ "$rows" != "$wanted" ]; then fail matched "the joined rows are not the expected ones"
    elif ! echo "$output" | grep -qF 'END after 3 rows'; then fail matched "the joined channel did not end after its three rows"
    else echo "ok   matched: three rows, as Nextflow's join emits them"; fi

    expect_failure_with left-only  '- key=c values=4, w: among the left rows, with no partner among the right rows'
    expect_failure_with right-only '- key=d values=D: among the right rows, with no partner among the left rows'
    # One error names every key without a partner, the first input's first (audit item R77).
    expect_failure_with both-sides 'Join mismatch for the following entries:'
    for line in '- key=c values=4, w: among the left rows' '- key=e values=5, v: among the left rows' \
                '- key=d values=D: among the right rows'; do
        if ! echo "$output" | grep -qF -- "$line"; then fail both-sides "did not print: $line"; fi
    done
    if [ "$(echo "$output" | grep -c 'Join mismatch for the following entries')" -ne 1 ]; then
        fail both-sides "expected the mismatch to be reported once"
    fi
    # The joined channel must not end before the mismatch is reported: a step after the
    # join would take the end for "nothing more to do" and start on what it has.
    for mismatch_case in left-only right-only both-sides; do
        run "$mismatch_case"
        if echo "$output" | grep -q '^END after'; then
            fail "$mismatch_case" "the joined channel ended before the mismatch was reported"
        else
            echo "ok   $mismatch_case: the joined channel did not end before the error"
        fi
    done
    expect_failure_with duplicate  'Detected join operation duplicate emission'
fi

expect_stop_without_mismatch stop-channel-error 'join-or-fail test: an error raised in a channel'
expect_stop_without_mismatch stop-terminate     'join-or-fail test: this task fails on purpose'
expect_stop_without_mismatch stop-finish        'join-or-fail test: this task fails on purpose'

if [ "${KEEP:-}" = "1" ]; then echo "kept: $base"; else rm -rf "$base"; fi

if [ "$failures" -ne 0 ]; then
    echo "$failures case(s) failed."
    exit 1
fi
echo "join_or_fail() behaves as expected."
