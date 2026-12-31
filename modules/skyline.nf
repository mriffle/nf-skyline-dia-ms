
include { get_total_file_sizes } from './utils.nf'

// Names of the documents produced by the optional steps. A trailing underscore on the
// incoming name is dropped so the suffix is not doubled up.
def annotated_basename(document_basename) {
    return document_basename.replaceAll(/_$/, '') + '_annotated'
}

def minimized_basename(document_basename) {
    return document_basename.replaceAll(/_$/, '') + '_minimized'
}

// The options that tell Skyline how to associate the peptides of the document with the
// entries of the FASTA, as SKYLINE_MERGE_RESULTS passes them. Each parameter adds its own
// options and none of them depends on another:
//   skyline.protein_parsimony  the parsimony options
//   skyline.group_by_gene      peptides are associated with genes instead of proteins: one
//                              target per gene name, whatever the accessions
//   skyline.group_proteins     proteins that match the same set of peptides become one target
// With none of the three, Skyline is still told to associate, with the one option that
// changes nothing about the association itself: a peptide found in several proteins is kept
// under each of them, which is what Skyline does when the option is not given. Any
// --associate-proteins option makes SkylineCmd run its association step, and without that
// step the proteins are the ones the FASTA import left: no accession, gene, species or
// preferred name on any of them, and a peptide that occurs twice in a protein's sequence
// listed twice, which the QC step then counted twice (audit item R74). The same proteins
// hold the same peptides either way.
// Until 2026-12 the gene option was only passed when parsimony was on as well, while the QC
// step was told `--groupBy=gene` whenever skyline.group_by_gene was true. A protein-level
// document was then read as a gene-level one, and `dia_qc parse` stopped on the first gene
// name that two proteins shared (audit item R71).
//
// The values are arguments, and the process names the parameters itself, so that Nextflow
// sees them in the process body and a resumed run repeats the merge when one of them is
// changed. The stub writes the same string to its log, which is how a stub config can check
// what a real run would put on the command line (test-resources/expected/*.stub-checks.tsv).
def skyline_associate_proteins_args(protein_parsimony, group_by_gene, group_proteins) {
    def args = []
    if(protein_parsimony) {
        args << '--associate-proteins-shared-peptides=DuplicatedBetweenProteins --associate-proteins-min-peptides=1 --associate-proteins-remove-subsets --associate-proteins-minimal-protein-list'
    }
    if(group_by_gene) {
        args << '--associate-proteins-gene-level-parsimony'
    }
    if(group_proteins) {
        args << '--associate-proteins-group-proteins'
    }
    if(args.isEmpty()) {
        args << '--associate-proteins-shared-peptides=DuplicatedBetweenProteins'
    }
    return args.join(' ')
}

/**
 * The shell functions that read a template's modification settings, for the script of
 * SKYLINE_ADD_LIB. They are kept in a file of their own so that
 * test-resources/check-template-modifications.sh can run them on saved templates: a stub run
 * never opens a template. The text is pasted into the task script; the task is not handed
 * the file.
 */
def skyline_template_modifications_script() {
    // Without the file's own header: Nextflow prints the whole script of a task that fails.
    return file("${moduleDir}/skyline_template_modifications.sh").readLines()
        .findAll { !it.startsWith('#') }.join('\n')
}

// Makes the document: the template, with the modifications of modifications.fixed and
// modifications.variable added, the FASTA and the spectral library. This is the only Skyline
// step that is told about modifications; the later ones open the document it writes.
//
// Until 2026-12 it was given no modification, and with the default template (carbamidomethyl
// C and nothing else) every library peptide with another modification was left out of the
// document without a message: 4,105 of 4,448 precursors of a phospho search (audit item R81).
// The options are Skyline's full modification names from the workflow's table
// (modules/modifications.nf); see docs/source/modifications.rst.
process SKYLINE_ADD_LIB {
    // The document this step writes (results.sky.zip) is not published (since 2026-12-09,
    // audit item R68): it is the template with the library added, the import step takes it
    // from the work directory, and no user reads it. The logs and the version file are.
    publishDir params.output_directories.skyline.add_lib, pattern: '*.{stdout,stderr,txt}', failOnError: true, mode: 'copy'
    cpus   8
    memory { Math.max(8.0, ( elib.size() / (1024 ** 3)) * 10 ).GB }
    time   { 4.h * task.attempt }
    label 'error_retry'
    label 'proteowizard'
    container params.images.proteowizard

    input:
        // Staged in a subdirectory: this step always writes `results.sky.zip`, and a template
        // that happens to have that file name would otherwise be replaced by it. Under symlink
        // staging Skyline also deletes the file the staged name links to, which for a local
        // template is the user's own file.
        path skyline_template_zipfile, stageAs: 'template-document/*'
        path fasta
        path elib
        // The modifications, from modifications.fixed and modifications.variable
        // (skyline_modification_settings() in modules/modifications.nf): the --pep-add-mod
        // options, the same list as lines for the check of the template, the most variable
        // modifications on one peptide (0: leave the template's limit alone), and whether the
        // template's own modifications are removed first. For a template of the user's the
        // check also stops on a fixed modification that the parameters do not name: it is told
        // whether the template is the user's, and whether the workflow predicted the library.
        val modification_args
        val template_check_lines
        val max_variable_mods
        val clear_template_modifications
        val own_template
        val predicted_library
        // The enzyme, the missed cleavages and the precursor charges, from digestion.* and
        // precursors.* (skyline_digestion_settings() in modules/digestion.nf); empty with a
        // template of the user's, which was compared with them instead.
        val digestion_args

    output:
        path("results.sky.zip"), emit: skyline_zipfile
        path("skyline_add_library.stdout"), emit: stdout
        path("skyline_add_library.stderr"), emit: stderr
        path("pwiz_versions.txt"), emit: version

    script:
    // The library is passed as "${elib.name}", not "${elib}". Nextflow backslash-escapes a
    // path variable so that it can be used unquoted (my\ doc.blib); inside double quotes the
    // backslash is not removed by the shell and Skyline is given a file name that does not
    // exist. On the DIA-NN path the library is named after the document
    // (<document_name>_diann_lib.blib), so this is where a document name with a space fails.
    """
    unzip ${skyline_template_zipfile}

    # Handle case where the skyline_template_zipfile basename does not match the .sky file inside.
    # This can happen when a .sky.zip file shared to Panorama from the Skyline GUI
    mapfile -t sky_files < <(unzip -Z1 ${skyline_template_zipfile} | grep -E '\\.sky\$')
    if [ "\${#sky_files[@]}" -ne 1 ]; then
        echo "Error: expected exactly one .sky in ${skyline_template_zipfile.name}, found \${#sky_files[@]}" >&2
        printf '%s\n' "\${sky_files[@]}" >&2
        exit 1
    fi
    skyfile="\${sky_files[0]}"

    ${skyline_template_modifications_script()}

    : > skyline_add_library.stdout
    : > skyline_add_library.stderr
    if [ "${clear_template_modifications}" = true ]; then
        # modifications.fixed is empty and this is the default template, which has
        # carbamidomethyl C as a fixed modification: remove it. A call of its own, because
        # --pep-clear-mods before --pep-add-mod in one call clears nothing, and after it
        # clears what was just added (SkylineCmd 26.1.1.120).
        wine SkylineCmd --in="\$skyfile" --pep-clear-mods --save \
            > >(tee -a 'skyline_add_library.stdout') 2> >(tee -a 'skyline_add_library.stderr' >&2)
    fi

    # Stop when adding the modifications would put one into the document twice: the template
    # has it under another name, or as fixed where it is asked for as variable. And, for a
    # template of the user's, when every library peptide with a residue would be left out of
    # the document: the template has a fixed modification that the library was predicted
    # without, or another one on the residue of a fixed one that is added.
    cat > wanted_modifications.tsv <<'WANTED_MODIFICATIONS'
${template_check_lines}
WANTED_MODIFICATIONS
    check_skyline_template_modifications "\$skyfile" wanted_modifications.tsv "${own_template}" "${predicted_library}"

    # The document must allow as many variable modifications on a peptide as were searched,
    # or Skyline drops the peptides that have more, without a message. Raised, never lowered.
    max_variable_arg=''
    if [ "${max_variable_mods}" -gt "\$(skyline_template_max_variable_mods "\$skyfile")" ]; then
        max_variable_arg='--pep-max-variable-mods=${max_variable_mods}'
    fi

    wine SkylineCmd \
        --in="\$skyfile" \
        ${digestion_args} ${modification_args} \$max_variable_arg \
        --import-fasta="${fasta.name}" \
        --add-library-path="${elib.name}" \
        --out="results.sky" \
        --save \
        --share-zip="results.sky.zip" \
        --share-type="complete" \
        > >(tee -a 'skyline_add_library.stdout') 2> >(tee -a 'skyline_add_library.stderr' >&2)

    # parse Skyline version info
    wine SkylineCmd --version > version.txt
    vars=(\$(cat version.txt | \
            tr -cd '\\11\\12\\15\\40-\\176' | \
            egrep -o 'Skyline.*' | \
            sed -E "s/(Skyline[-a-z]*) \\((.*)\\) ([.0-9]+) \\(([A-Za-z0-9]{7})\\)/\\1 \\3 \\4/"))
    skyline_build="\${vars[0]}"
    skyline_version="\${vars[1]}"
    skyline_commit="\${vars[2]}"

    # parse msconvert info
    msconvert_version=\$(cat version.txt | \
                        tr -cd '\\11\\12\\15\\40-\\176' | \
                        egrep -o 'Proteo[a-zA-Z0-9\\. ]+' | \
                        egrep -o [0-9].*)

    echo "skyline_build=\${skyline_build}" > pwiz_versions.txt
    echo "skyline_version=\${skyline_version}" >> pwiz_versions.txt
    echo "skyline_commit=\${skyline_commit}" >> pwiz_versions.txt
    echo "msconvert_version=\${msconvert_version}" >> pwiz_versions.txt
    """

    stub:
    def template_check_log = template_check_lines.toString().readLines().findAll { it }
        .collect { "skyline_template_check: ${it.replace('\t', ' | ')}" }.join('\n')
    """
    # Skyline writes a new file here. If a staged input already had this name, a real run
    # would replace it and delete the file it links to, while touch would quietly pass,
    # so fail instead (see the note on the skyline_template_zipfile input).
    if [ -e "results.sky.zip" ] || [ -L "results.sky.zip" ]; then
        echo "ERROR: results.sky.zip is already present in the task directory as a staged input." >&2
        exit 1
    fi
    touch "results.sky.zip"
    touch "skyline_add_library.stderr"
    # What a real run would give Skyline for the modifications, for the stub expectations,
    # and the lines a real run writes for the check of the template (a tab shown as " | ").
    cat > skyline_add_library.stdout <<'STUB_LOG'
skyline_modification_args: ${modification_args}
skyline_max_variable_mods: ${max_variable_mods}
skyline_clear_template_modifications: ${clear_template_modifications}
skyline_own_template: ${own_template}
skyline_predicted_library: ${predicted_library}
skyline_digestion_args: ${digestion_args}
${template_check_log}
STUB_LOG

    echo "skyline_build=stub"     >  pwiz_versions.txt
    echo "skyline_version=stub"   >> pwiz_versions.txt
    echo "skyline_commit=stub"    >> pwiz_versions.txt
    echo "msconvert_version=stub" >> pwiz_versions.txt
    """
}

process SKYLINE_IMPORT_MS_FILE {
    publishDir params.output_directories.skyline.import_spectra, pattern: '*.std[oe][ur][tr]', failOnError: true, mode: 'copy'
    cpus   8
    memory { Math.max(16.0, ((skyline_zipfile.size() + ms_file.size()) / (1024 ** 3)) * 6 ).GB }
    time   { 2.h * task.attempt }
    label 'error_retry'
    label 'proteowizard'
    cache 'lenient'
    container params.images.proteowizard
    stageInMode {
        def hardlink_ok = params.skyline.use_hardlinks && task.executor != 'awsbatch'
        if (!hardlink_ok) return 'symlink'
        ms_file.name.endsWith('.d') ? 'symlink' : 'link'
    }

    input:
        path skyline_zipfile
        tuple val(batch_name), path(ms_file)

    output:
        tuple val(batch_name), path("*.skyd"), emit: skyd_file
        path("${ms_file.baseName}.stdout"), emit: stdout
        path("${ms_file.baseName}.stderr"), emit: stderr

    script:
    """
    unzip ${skyline_zipfile}

    # Skyline is given the MS file as /tmp/<name>: the same path in this task and in
    # SKYLINE_MERGE_RESULTS, whose task directories differ. Links, not a copy, so that the
    # task does not hold the MS file twice: `cp -s` makes a symbolic link for a file, and
    # for a Bruker .d directory a real directory tree whose files are links. The directory
    # itself must not be a link: Skyline then refuses it ("Specified path is not a
    # directory"). `cp -s` needs an absolute source, hence readlink.
    ms_file_path=\$(readlink -f ${ms_file})
    cp -rsfT "\$ms_file_path" "/tmp/${ms_file.name}"

    wine SkylineCmd \
        --in="${skyline_zipfile.baseName}" \
        --import-no-join \
        --import-file="/tmp/${ms_file.name}" \
        > >(tee '${ms_file.baseName}.stdout') 2> >(tee '${ms_file.baseName}.stderr' >&2)
    """

    stub:
    """
    touch "${ms_file.baseName}.stdout" "${ms_file.baseName}.stderr" "${ms_file.baseName}.skyd"
    """
}

process SKYLINE_MERGE_RESULTS {
    // The merged document is the final one only when neither the annotate nor the minimize
    // step follows. Annotation runs when replicate metadata or PDC annotations are available;
    // this mirrors the branch in subworkflows/skyline_import.nf.
    // The merge logs are published on every run. The ZIP and its hash only exist when merge
    // is the last Skyline step; otherwise the document is handed on as a directory.
    publishDir params.output_directories.skyline.final_documents, pattern: '*.sky.zip', enabled: params.replicate_metadata == null && params.pdc.study_id == null && !params.skyline.minimize, failOnError: true, mode: 'copy'
    publishDir params.output_directories.skyline.import_spectra, pattern: '*.{stdout,stderr,txt}', failOnError: true, mode: 'copy'
    cpus   32
    memory {
        def bytes   = get_total_file_sizes(skyd_files)
        // println "DEBUG: bytes = ${bytes}"

        def gib     = bytes / (1024 ** 3)
        def scaled  = gib * 6
        def wineOh  = 8

        def totalGb = (scaled + wineOh).toInteger()
        // println "DEBUG: gib=${gib}, scaled=${scaled}, totalGb=${totalGb}"

        Math.max(16, totalGb).GB
    }
    time   { 8.h * task.attempt }
    label 'error_retry'
    label 'proteowizard'
    cache 'lenient'
    container params.images.proteowizard
    stageInMode "${params.skyline.use_hardlinks && task.executor != 'awsbatch' ? 'link' : 'symlink'}"

    input:
        // Staged in a subdirectory so that no file this task writes can have the same path as
        // the staged document. SKYLINE_ADD_LIB always names its document `results.sky.zip`;
        // staged in the task directory itself, that is also the name of this step's own ZIP
        // when skyline.document_name is 'results'. Skyline then replaces the staged file and,
        // under symlink staging, deletes the SKYLINE_ADD_LIB output it points to.
        path skyline_zipfile, stageAs: 'add-lib-document/*'
        path fasta
        tuple path(skyd_files), val(ms_files), val(skyline_document_name)
        val(handoff)

    output:
        path("${skyline_document_name}.sky.zip"), optional: true, emit: final_skyline_zipfile
        tuple val(skyline_document_name), path('skyline-document', type: 'dir'), optional: true, emit: loose_document
        path("${skyline_document_name}.skyline-merge.stdout"), emit: stdout
        path("${skyline_document_name}.skyline-merge.stderr"), emit: stderr
        path("${skyline_document_name}.output_file_hashes.txt"), optional: true, emit: output_file_hashes

    script:

    import_files_params = "--import-file=\"${(ms_files as List).collect{ "/tmp/" + file(it).name }.join('\" --import-file=\"')}\""
    def associate_proteins_args = skyline_associate_proteins_args(
        params.skyline.protein_parsimony, params.skyline.group_by_gene, params.skyline.group_proteins)

    // When another Skyline step follows (handoff), the document is not shared as a ZIP.
    // Instead the merged .sky, its .skyd and every sidecar (libraries, audit log) are left
    // together in skyline-document/, which is handed to the next step as a directory.
    def document_directory = handoff ? 'skyline-document/' : ''
    def share_zip = handoff ? '' : "--share-zip=\"${skyline_document_name}.sky.zip\" --share-type=complete"
    def template_basename = skyline_zipfile.baseName.replaceAll(/\.sky$/, '')

    """
    ${handoff ? 'mkdir skyline-document' : ''}
    unzip ${skyline_zipfile} ${handoff ? '-d skyline-document' : ''}

    # Skyline only finds the per-file .skyd caches when they are in the same directory as
    # the document it opens, so they have to move with it.
    ${handoff ? "mv ${skyd_files} skyline-document/" : ''}

    wine SkylineCmd \
        --in="${document_directory}${skyline_zipfile.baseName}" \
        ${import_files_params} \
        --import-fasta=${fasta} \
        ${associate_proteins_args} \
        --out="${document_directory}${skyline_document_name}.sky" \
        --save \
        ${share_zip} \\
        > >(tee '${skyline_document_name}.skyline-merge.stdout') 2> >(tee '${skyline_document_name}.skyline-merge.stderr' >&2)

    if [ "${handoff}" = true ]; then
        # Hand off only what the next step needs. Skyline leaves the template document and a
        # second full-size copy of the chromatogram cache (<template>.skyd) behind, along
        # with whatever is left of the per-file caches.
        if [ "${template_basename}" != "${skyline_document_name}" ]; then
            rm -f "skyline-document/${template_basename}.sky" "skyline-document/${template_basename}.skyl" \\
                  "skyline-document/${template_basename}.sky.view"
        fi
        for f in skyline-document/*.skyd; do
            if [ "\$f" != "skyline-document/${skyline_document_name}.skyd" ]; then
                rm -f -- "\$f"
            fi
        done

        test -s "skyline-document/${skyline_document_name}.sky"
        test -s "skyline-document/${skyline_document_name}.skyd"
    else
        test -s "${skyline_document_name}.sky.zip"
        md5sum "${skyline_document_name}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${skyline_document_name}.output_file_hashes.txt"
    fi
    """

    // The stub log holds the association options a real run would give Skyline.
    stub:
    def associate_proteins_args = skyline_associate_proteins_args(
        params.skyline.protein_parsimony, params.skyline.group_by_gene, params.skyline.group_proteins)
    """
    touch "${skyline_document_name}.skyline-merge.stderr"
    echo "skyline_associate_proteins_args: ${associate_proteins_args}" > "${skyline_document_name}.skyline-merge.stdout"
    if [ "${handoff}" = true ]; then
        mkdir skyline-document
        touch "skyline-document/${skyline_document_name}.sky" "skyline-document/${skyline_document_name}.skyd"
    else
        # Skyline writes a new file here. If a staged input already had this name, a real run
        # would replace it and delete the file it links to, while touch would quietly pass,
        # so fail instead (see the note on the skyline_zipfile input).
        if [ -e "${skyline_document_name}.sky.zip" ] || [ -L "${skyline_document_name}.sky.zip" ]; then
            echo "ERROR: ${skyline_document_name}.sky.zip is already present in the task directory as a staged input." >&2
            exit 1
        fi
        touch "${skyline_document_name}.sky.zip"
        md5sum "${skyline_document_name}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${skyline_document_name}.output_file_hashes.txt"
    fi
    """
}

process ANNOTATION_TSV_TO_CSV {
    publishDir params.output_directories.skyline.import_spectra, failOnError: true, mode: 'copy'
    label 'process_low'
    container params.images.qc_pipeline

    input:
        path replicate_metadata

    output:
        path("${replicate_metadata.baseName}.annotations.csv"), emit: annotation_csv
        path("${replicate_metadata.baseName}.definitions.bat"), emit: annotation_definitions

    script:
    """
    dia_qc metadata_convert -o skyline ${replicate_metadata}
    """

    stub:
    """
    touch "${replicate_metadata.baseName}.definitions.bat" "${replicate_metadata.baseName}.annotations.csv"
    """
}

process SKYLINE_MINIMIZE_DOCUMENT {
    publishDir params.output_directories.skyline.final_documents, pattern: '*.sky.zip', failOnError: true, mode: 'copy'
    publishDir params.output_directories.skyline.minimize, pattern: '*.{stdout,stderr,txt}', failOnError: true, mode: 'copy'
    label 'error_retry'
    label 'process_high'
    label 'proteowizard'
    container params.images.proteowizard

    input:
        tuple val(document_basename), path(skyline_document)

    output:
        path("${minimized_basename(document_basename)}.sky.zip"), emit: final_skyline_zipfile
        path("${minimized_basename(document_basename)}.minimize_skyline.stdout"), emit: stdout
        path("${minimized_basename(document_basename)}.minimize_skyline.stderr"), emit: stderr
        path("${minimized_basename(document_basename)}.output_file_hashes.txt"), emit: output_file_hashes

    script:
        // Every published file is named after the document it describes. In batch mode this
        // process runs once per batch and all of them publish into the same directory, so
        // fixed file names would overwrite each other.
        out_basename = minimized_basename(document_basename)

        """
        wine SkylineCmd \
            --in="${skyline_document.name}/${document_basename}.sky" \
            --chromatograms-discard-unused \
            --chromatograms-limit-noise=1 \
            --out="${out_basename}.sky" \
            --save \
            --share-zip="${out_basename}.sky.zip" \
            --share-type="minimal" \
        > >(tee '${out_basename}.minimize_skyline.stdout') 2> >(tee '${out_basename}.minimize_skyline.stderr' >&2)

        test -s "${out_basename}.sky.zip"
        md5sum "${out_basename}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${out_basename}.output_file_hashes.txt"
        """

    stub:
        out_basename = minimized_basename(document_basename)

        """
        touch "${out_basename}.sky.zip"
        touch "${out_basename}.minimize_skyline.stdout" "${out_basename}.minimize_skyline.stderr"
        md5sum "${out_basename}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${out_basename}.output_file_hashes.txt"
        """
}

process SKYLINE_ANNOTATE_DOCUMENT {
    publishDir params.output_directories.skyline.final_documents, pattern: '*.sky.zip', enabled: !params.skyline.minimize, failOnError: true, mode: 'copy'
    publishDir params.output_directories.skyline.import_spectra, pattern: '*.{stdout,stderr,txt}', failOnError: true, mode: 'copy'
    cpus   8
    memory { Math.max(12.0, (chromatogram_bytes / (1024 ** 3)) * 2).GB }
    time   { 4.h * task.attempt }
    label 'proteowizard'
    container params.images.proteowizard

    input:
        tuple val(document_basename), path(skyline_document), val(chromatogram_bytes)
        path annotation_csv
        path annotation_definitions
        val(handoff)

    output:
        path("${annotated_basename(document_basename)}.sky.zip"), optional: true, emit: final_skyline_zipfile
        tuple val("${annotated_basename(document_basename)}"), path('annotated-document', type: 'dir'), optional: true, emit: loose_document
        path("${annotated_basename(document_basename)}.annotate_doc.stdout"), emit: stdout
        path("${annotated_basename(document_basename)}.annotate_doc.stderr"), emit: stderr
        path("${annotated_basename(document_basename)}.output_file_hashes.txt"), optional: true, emit: output_file_hashes

    script:
    // Every published file is named after the document it describes. In batch mode this
    // process runs once per batch and all of them publish into the same directory, so
    // fixed file names would overwrite each other.
    out_basename = annotated_basename(document_basename)
    // When the minimize step follows (handoff), the annotated document is passed on as a
    // directory instead of being shared as a ZIP. The input directory belongs to the merge
    // task and is never written to; libraries and other sidecars are copied next to the new
    // document so it still resolves them.
    def out_directory = handoff ? 'annotated-document/' : ''

    """
    if [ "${handoff}" = true ]; then
        mkdir annotated-document
        for f in "${skyline_document.name}"/*; do
            case "\$(basename "\$f")" in
                "${document_basename}.sky"|"${document_basename}.skyd"|"${document_basename}.skyl"|"${document_basename}.sky.view")
                    ;;
                *)
                    if [ -f "\$f" ]; then
                        cp "\$f" annotated-document/
                    fi
                    ;;
            esac
        done
    fi

    # Create Skyline batch file with annotation definitions
    echo '--in="${skyline_document.name}/${document_basename}.sky"' > add_annotations.bat
    cat ${annotation_definitions} >> add_annotations.bat
    echo '--import-annotations="${annotation_csv.name}"' >> add_annotations.bat
    echo '--save --out="${out_directory}${out_basename}.sky"' >> add_annotations.bat
    ${handoff ? '' : "echo '--share-zip=\"${out_basename}.sky.zip\"' >> add_annotations.bat"}

    wine SkylineCmd --batch-commands=add_annotations.bat \
        > >(tee '${out_basename}.annotate_doc.stdout') 2> >(tee '${out_basename}.annotate_doc.stderr' >&2)

    if [ "${handoff}" = true ]; then
        test -s "annotated-document/${out_basename}.sky"
        test -s "annotated-document/${out_basename}.skyd"
    else
        test -s "${out_basename}.sky.zip"
        md5sum "${out_basename}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${out_basename}.output_file_hashes.txt"
    fi
    """

    stub:
    out_basename = annotated_basename(document_basename)

    """
    touch "${out_basename}.annotate_doc.stdout" "${out_basename}.annotate_doc.stderr"
    if [ "${handoff}" = true ]; then
        mkdir annotated-document
        touch "annotated-document/${out_basename}.sky" "annotated-document/${out_basename}.skyd"
    else
        touch "${out_basename}.sky.zip"
        md5sum "${out_basename}.sky.zip" | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\1\\t\\2/' > "${out_basename}.output_file_hashes.txt"
    fi
    """
}

process SKYLINE_RUN_REPORTS {
    publishDir params.output_directories.skyline.reports, failOnError: true, mode: 'copy'
    cpus   8
    memory { Math.max(8.0, (skyline_zipfile.size() / (1024 ** 3)) * 1.5).GB }
    time   { 4.h * task.attempt }
    label 'process_high'
    label 'error_retry'
    label 'proteowizard'
    container params.images.proteowizard

    input:
        tuple val(batch), path(skyline_zipfile)
        path skyr_files

    output:
        tuple val(batch), path("*.report.tsv"), emit: skyline_report_files
        path("*.stdout"), emit: stdout
        path("*.stderr"), emit: stderr

    script:
    """
    unzip ${skyline_zipfile}

    # generate skyline batch file to export reports
    echo '--in="${skyline_zipfile.baseName}"' > export_reports.bat

    for skyrfile in ./*.skyr; do
        # Add report to document
        echo "--report-add=\\"\${skyrfile}\\" --report-conflict-resolution=overwrite" >> export_reports.bat

        # Export report
        awk -F'"' '/<view name=/ { print \$2 }' "\$skyrfile" | while read reportname; do
            echo "--report-name=\\"\${reportname}\\" \
                  --report-file=\\"${batch == null ? '' : batch + '_'}\${reportname}.report.tsv\\" \
                  --report-format=TSV --report-invariant" \
                  >> export_reports.bat
        done
    done

    # Run batch commands
    wine SkylineCmd --batch-commands=export_reports.bat \
        > >(tee 'export_reports.stdout') 2> >(tee 'export_reports.stderr' >&2)
    """

    stub:
    """
    for skyrfile in ./*.skyr; do
        awk -F'"' '/<view name=/ { print \$2 }' "\$skyrfile" | while read reportname; do
            touch "${batch == null ? '' : batch + '_'}\${reportname}.report.tsv"
        done
    done

    if [ \$(ls *.report.tsv|wc -l) -eq 0 ] ; then
        touch stub.report.tsv
    fi

    touch stub.stdout stub.stderr
    """
}
