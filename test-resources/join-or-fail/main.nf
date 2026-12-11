//
// Test pipeline for join_or_fail() in modules/utils.nf (audit item R23).
// Not part of the workflow. Run by test-resources/check-join-or-fail.sh, which has the
// expectations; see TESTING.md.
//
//   --test_case matched | left-only | right-only | both-sides | duplicate |
//               stop-channel-error | stop-terminate | stop-finish
//   --nextflow_join true    use Nextflow's own join(failOnMismatch: true) in place of
//                           join_or_fail(), to see what the function is there to prevent
//
include { join_or_fail; run_is_stopping } from '../../modules/utils.nf'

// Emits its key after a few seconds, long enough for the run to be stopped first.
process SLOW {
    input: val key
    output: val key
    script:
    """
    sleep 20
    """
}

// Fails. The error strategy comes from the test case.
process FAIL {
    errorStrategy { params.test_case == 'stop-finish' ? 'finish' : 'terminate' }
    input: val key
    output: val key
    script:
    """
    echo "join-or-fail test: this task fails on purpose" >&2
    exit 1
    """
}

workflow {
    def test_case = params.test_case
    def left_rows = [['a', 1, 'x'], ['b', 2, 'y'], [null, 3, 'z']]
    def right_rows = [[null, 'N'], ['b', 'B'], ['a', 'A']]

    if (test_case == 'matched') {
        left = Channel.fromList(left_rows)
        right = Channel.fromList(right_rows)
    }
    else if (test_case == 'left-only') {
        left = Channel.fromList(left_rows + [['c', 4, 'w']])
        right = Channel.fromList(right_rows)
    }
    else if (test_case == 'right-only') {
        left = Channel.fromList(left_rows)
        right = Channel.fromList(right_rows + [['d', 'D']])
    }
    else if (test_case == 'both-sides') {
        // Two keys without a partner on the first side, one on the second: one error must
        // name all three and say where each was (audit item R77).
        left = Channel.fromList(left_rows + [['e', 5, 'v'], ['c', 4, 'w']])
        right = Channel.fromList(right_rows + [['d', 'D']])
    }
    else if (test_case == 'duplicate') {
        left = Channel.fromList(left_rows)
        right = Channel.fromList(right_rows + [['a', 'A2']])
    }
    else if (test_case == 'stop-channel-error') {
        // Key 'c' waits for a task that is still running when an operator raises an error.
        left = Channel.fromList(left_rows + [['c', 4, 'w']])
        right = Channel.fromList(right_rows).mix(SLOW(Channel.of('c')).map { key -> [key, 'C'] })
        Channel.of(1).map { Thread.sleep(3000); error "join-or-fail test: an error raised in a channel" }
    }
    else if (test_case == 'stop-terminate' || test_case == 'stop-finish') {
        // Key 'c' waits for a task that fails.
        left = Channel.fromList(left_rows + [['c', 4, 'w']])
        right = Channel.fromList(right_rows).mix(FAIL(Channel.of('c')).map { key -> [key, 'C'] })
    }
    else {
        error "Unknown --test_case '${test_case}'"
    }

    // Compared as text: Nextflow 26.04 hands `--nextflow_join true` on as a string.
    if (params.nextflow_join.toString() == 'true') {
        joined = left.join(right, failOnMismatch: true, failOnDuplicate: true)
    } else {
        joined = join_or_fail(left, right, 'left rows', 'right rows')
    }
    // println, not view: Nextflow 26.04 prints what view emits without line breaks.
    joined.subscribe { row -> println "ROW ${row}" }
    // What a step after the join sees when the joined channel ends. On a healthy run with a
    // mismatch it must not see that while the run is healthy: the error has to come first,
    // or the step would start on the rows it has (audit item R77). Once the run is being
    // stopped every channel ends, this one too, and nothing can start any more; that end
    // is not reported here.
    joined.toList().subscribe { rows ->
        if (!run_is_stopping()) { println "END after ${rows.size()} rows" }
    }
}
