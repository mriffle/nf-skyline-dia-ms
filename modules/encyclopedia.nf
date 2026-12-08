include { get_n_files } from './utils.nf'
def exec_java_command(mem) {
    def xmx = "-Xmx${mem.toGiga()-1}G"
    return "java -Djava.aws.headless=true ${xmx} -jar /usr/local/bin/encyclopedia.jar"
}

process ENCYCLOPEDIA_SEARCH_FILE {
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.stderr", failOnError: true, mode: 'copy'
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.stdout", failOnError: true, mode: 'copy'
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.elib", failOnError: true, mode: 'copy', enabled: params.encyclopedia.save_output
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.features.txt", failOnError: true, mode: 'copy', enabled: params.encyclopedia.save_output
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.encyclopedia.txt", failOnError: true, mode: 'copy', enabled: params.encyclopedia.save_output
    publishDir params.output_directories.encyclopedia.search_file, pattern: "*.encyclopedia.decoy.txt", failOnError: true, mode: 'copy', enabled: params.encyclopedia.save_output
    cpus   8
    memory { 16.GB * task.attempt }
    time   { 4.h  * task.attempt }
    container params.images.encyclopedia

    input:
        path mzml_file
        path fasta
        path spectra_library_file
        val encyclopedia_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${mzml_file}.elib"), emit: elib
        path("${mzml_file.baseName}.dia"),  emit: dia
        path("${mzml_file}.features.txt"), emit: features
        path("${mzml_file}.encyclopedia.txt"), emit: results_targets
        path("${mzml_file}.encyclopedia.decoy.txt"), emit: results_decoys
        path("output_file_stats.txt"), emit: output_file_stats


    script:
    """
    ${exec_java_command(task.memory)} \\
        -numberOfThreadsUsed ${task.cpus} \\
        -i ${mzml_file} \\
        -f ${fasta} \\
        -l ${spectra_library_file} \\
        -percolatorVersion /usr/local/bin/percolator \\
        ${encyclopedia_params} \\
        > >(tee "encyclopedia-${mzml_file.baseName}.stdout") 2> >(tee "encyclopedia-${mzml_file.baseName}.stderr" >&2)

    md5sum *.elib *.features.txt *.encyclopedia.txt *.encyclopedia.decoy.txt *.mzML | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\2\\t\\1/' | sort > hashes.txt
    stat -L --printf='%n\\t%s\\n' *.elib *.features.txt *.encyclopedia.txt *.encyclopedia.decoy.txt *.mzML | sort > sizes.txt
    join -t\$'\\t' hashes.txt sizes.txt > output_file_stats.txt
    """

    // The stub log names the library the search was given, so that
    // test-resources/check-stub-expectations.py can tell which library reached it.
    stub:
    """
    touch stub.stderr
    echo "library: ${spectra_library_file.name}" > stub.stdout
    touch ${mzml_file}.elib
    touch "${mzml_file.baseName}.dia"
    touch ${mzml_file}.features.txt
    touch ${mzml_file}.encyclopedia.txt
    touch ${mzml_file}.encyclopedia.decoy.txt

    md5sum *.elib *.features.txt *.encyclopedia.txt *.encyclopedia.decoy.txt *.mzML | sed -E 's/([a-f0-9]{32}) [ \\*](.*)/\\2\\t\\1/' | sort > hashes.txt
    stat -L --printf='%n\\t%s\\n' *.elib *.features.txt *.encyclopedia.txt *.encyclopedia.decoy.txt *.mzML | sort > sizes.txt
    join -t\$'\\t' hashes.txt sizes.txt > output_file_stats.txt
    """
}

process ENCYCLOPEDIA_CREATE_ELIB {
    publishDir params.output_directories.encyclopedia.create_elib, failOnError: true, mode: 'copy'
    cpus  32
    // 4 GB per searched file, at least 32 GB. The files are counted with get_n_files():
    // with a single MS file `search_elib_files` is one path, not a list, and its size()
    // is the size of that file in bytes, which asked for the whole memory cap.
    memory { Math.max(32, get_n_files(search_elib_files) * 4).GB }
    time   { 24.h  * task.attempt }
    container params.images.encyclopedia

    input:
        path search_elib_files
        path search_dia_files
        path search_feature_files
        path search_encyclopedia_targets
        path search_encyclopedia_decoys
        path fasta
        path spectra_library_file
        val align
        val outputFilePrefix
        val encyclopedia_params

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${outputFilePrefix}-combined-results.elib"), emit: elib
        path("${outputFilePrefix}-combined-results.elib.peptides.txt"), emit: peptide_quant, optional: true
        path("${outputFilePrefix}-combined-results.elib.proteins.txt"), emit: protein_quant, optional: true
        path("encyclopedia_version.txt"), emit: version

    // The first command renames the staged per-file results from <name>.mzML.* to
    // <name>.dia.*, which is what -libexport looks for. Both names are quoted because an MS
    // file name may contain spaces. The replacement is written without backslashes
    // ("${0/.mzML/.dia}"): inside double quotes bash keeps a backslash in the replacement,
    // and the files would be renamed to <name>\.dia.*.
    script:
    """
    find * -name '*\\.mzML\\.*' -exec bash -c 'mv "\$0" "\${0/.mzML/.dia}"' {} \\;

    ${exec_java_command(task.memory)} \\
        -numberOfThreadsUsed ${task.cpus} \\
        -libexport \\
        -o '${outputFilePrefix}-combined-results.elib' \\
        -i ./ \\
        -a ${align} \\
        -f ${fasta} \\
        -l ${spectra_library_file} \\
        -percolatorVersion /usr/local/bin/percolator \\
        ${encyclopedia_params} \\
        > >(tee "${outputFilePrefix}.stdout") 2> >(tee "${outputFilePrefix}.stderr" >&2)

    # get EncyclopeDIA version info
    ${exec_java_command(task.memory)} --version > version.txt || echo "encyclopedia_version_exit=\$?"
    echo "encyclopedia_version=\$(cat version.txt| awk '{print \$4}')" > encyclopedia_version.txt
    """

    stub:
    """
    touch stub.stderr stub.stdout
    touch "${outputFilePrefix}-combined-results.elib"
    touch "${outputFilePrefix}-combined-results.elib.peptides.txt"
    touch "${outputFilePrefix}-combined-results.elib.proteins.txt"

    echo "encyclopedia_version=stub" > encyclopedia_version.txt
    """
}

process ENCYCLOPEDIA_BLIB_TO_DLIB {
    publishDir params.output_directories.encyclopedia.convert_blib, failOnError: true, mode: 'copy'
    label 'process_medium'
    label 'process_high_memory'
    container params.images.encyclopedia

    input:
        path fasta
        path blib

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${blib.baseName}.dlib"), emit: dlib

    script:
    """
    ${exec_java_command(task.memory)} \\
        -numberOfThreadsUsed ${task.cpus} \\
        -convert \\
        -blibToLib \\
        -o "${blib.baseName}.dlib" \\
        -i ${blib} \\
        -f ${fasta} \\
        > >(tee "encyclopedia-convert-blib.stdout") 2> >(tee "encyclopedia-convert-blib.stderr" >&2)
    """

    stub:
    """
    touch stub.stderr stub.stdout
    touch "${blib.baseName}.dlib"
    """
}

// Carafe's library for EncyclopeDIA (`-lf_type encyclopedia`) is a tab-separated file with
// Spectronaut-style columns, not an EncyclopeDIA library: EncyclopeDIA 2.12.30 stops with
// "Can't read library file type" when given it as `-l`. This turns it into a .dlib with the
// converter EncyclopeDIA has for such tables. (Its OpenSWATH converter ran out of memory on
// the same file.) Measured on a library of 845,627 precursors, 1.8 GB: 45 seconds, a 432 MB
// .dlib with every precursor in it.
//
// Two things the converter does without failing, both seen in real runs:
//   - a library entry whose peptide is not in the FASTA is dropped (the log says how many);
//   - a modification name it does not know becomes a modification of mass zero, written
//     `[+0.0]`, and the precursor m/z is worked out without it.
// Carafe's names for carbamidomethylation and oxidation are known to the converter. Its
// names for phosphorylation (carafe.include_phosphorylation) are not: it writes
// "[Phosphorylation (ST)]" and "[Phosphorylation (Y)]", and the converter knows
// "[Phospho (STY)]". The script therefore writes a copy of the table with those two names
// replaced, converts the copy and removes it. Checked on a phospho library of 2,309,510
// precursors (5.7 GB): every entry converted, 1,677,600 of them with +79.966331, the
// fragments with a neutral loss kept, in under two minutes within a 10 GB heap.
// As a safeguard for any other name, the script fails the task when the .dlib holds a
// `[+0.0]`, because the library would be wrong. The .dlib is an SQLite file and the image
// has no sqlite3, so the check is a `grep` for the text: SQLite stores the modified sequence
// as plain text.
process ENCYCLOPEDIA_CARAFE_TSV_TO_DLIB {
    publishDir params.output_directories.encyclopedia.convert_carafe, failOnError: true, mode: 'copy'
    label 'process_medium'
    label 'process_high_memory'
    container params.images.encyclopedia

    input:
        path fasta
        path carafe_tsv

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${carafe_tsv.baseName}.dlib"), emit: dlib

    script:
    """
    sed -e 's/\\[Phosphorylation (ST)\\]/[Phospho (STY)]/g' \\
        -e 's/\\[Phosphorylation (Y)\\]/[Phospho (STY)]/g' \\
        ${carafe_tsv} > "${carafe_tsv.baseName}.for_encyclopedia.tsv"

    ${exec_java_command(task.memory)} \\
        -numberOfThreadsUsed ${task.cpus} \\
        -convert \\
        -prositcsvtolibrary \\
        -o "${carafe_tsv.baseName}.dlib" \\
        -i "${carafe_tsv.baseName}.for_encyclopedia.tsv" \\
        -f ${fasta} \\
        > >(tee "encyclopedia-convert-carafe.stdout") 2> >(tee "encyclopedia-convert-carafe.stderr" >&2)

    rm "${carafe_tsv.baseName}.for_encyclopedia.tsv"

    if [ ! -s "${carafe_tsv.baseName}.dlib" ]; then
        echo "EncyclopeDIA did not write a library from Carafe's file. Its log is above." >&2
        exit 1
    fi

    if grep -q -a -F '[+0.0]' "${carafe_tsv.baseName}.dlib"; then
        echo "The converted library has modifications of mass zero ([+0.0]): Carafe's library names a modification that EncyclopeDIA's converter does not know. The library would be wrong, so the run stops here." >&2
        exit 1
    fi
    """

    stub:
    """
    touch stub.stderr stub.stdout
    touch "${carafe_tsv.baseName}.dlib"
    """
}

process ENCYCLOPEDIA_DLIB_TO_TSV {
    publishDir params.output_directories.encyclopedia.convert_blib, failOnError: true, mode: 'copy'
    label 'process_medium'
    label 'process_high_memory'
    container params.images.encyclopedia3_mriffle

    input:
        path dlib

    output:
        path("*.stderr"), emit: stderr
        path("*.stdout"), emit: stdout
        path("${dlib.baseName}.tsv"), emit: tsv

    script:
    """
    ${exec_java_command(task.memory)} \\
        -numberOfThreadsUsed ${task.cpus} \\
        -convert \\
        -libraryToOpenswathTSV \\
        -o "${dlib.baseName}.tsv" \\
        -i ${dlib} \\
        > >(tee "encyclopedia-convert-dlib.stdout") 2> >(tee "encyclopedia-convert-dlib.stderr" >&2)
    """

    stub:
    """
    touch stub.stderr stub.stdout
    touch "${dlib.baseName}.tsv"
    """
}
