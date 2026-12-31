//
// The pipeline of test-resources/check-template-digestion.py, which describes it. Not part of the workflow.
//
// For each case it prints what the workflow's own functions (modules/digestion.nf) find in a
// Skyline template, and how that compares with the parameters:
//   CASE <name> <JSON: null when the template cannot be read, or differences and beyond>
//
include { compare_template_digestion; read_template_digestion } from '../../modules/digestion.nf'

workflow {
    new groovy.json.JsonSlurper().parse(new File(params.cases.toString())).each { test_case ->
        def template = read_template_digestion(file(test_case.template))
        def result = template == null ? null : compare_template_digestion(template, test_case.digestion)
        println "CASE\t${test_case.name}\t${groovy.json.JsonOutput.toJson(result == null ? null : [
            lines: result.differences.collect { it.lines }.flatten().collect { it.toString() },
            beyond: result.beyond.collect { it.toString() }, applies_lengths: template.applies_lengths])}"
    }
}
