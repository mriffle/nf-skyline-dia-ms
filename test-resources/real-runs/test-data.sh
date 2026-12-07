#!/usr/bin/env bash
#
# Build and verify the test cache used by real (non-stub) runs. See TESTING.md.
#
#   Usage: test-resources/real-runs/test-data.sh <command>
#
#   check        show free space, tools and what the cache already holds
#   fetch        download the FASTA and the Skyline report templates; build the reduced FASTA
#                and the replicate metadata tables
#   gene-fasta   (re)write the FASTA in which several proteins share a gene name
#                (group-by-gene.config). It is made from the reduced FASTA and the kept
#                library, so `fetch` writes it only once `keep-lib` has been run, and
#                `keep-lib` writes it again
#   metadata     (re)write the replicate metadata tables only: the plain one, and the ones
#                that test the metadata validator (a damaged copy it must repair, one with a
#                repeated column it must refuse, one for MS files with a dot in their names)
#   local-raw    copy the PDC raw files the workflow downloaded into data/raw
#   derived      make the inputs that are cut from the cached mzML files: the short mzML
#                files for Cascadia (and the same files under names with a dot in them), the
#                Carafe input, and the synthetic Bruker .d.zip
#   bruker       download one real diaPASEF archive (1.5 GB, PRIDE) into data/bruker-real and
#                make a second one from it under another name (DIA-NN needs two files)
#   bruker-serve start a local web server for those two archives and write the PDC-style
#                metadata table that bruker-pdc.config reads; `bruker-serve stop` ends it
#   keep-lib <case>   keep the .blib a DIA-NN case published as the library for the
#                EncyclopeDIA and no-search scenarios
#   images <core|all>  pull the container images and record their digests
#   manifest     (re)write MANIFEST.sha256 for everything under data/
#   verify       check everything under data/ against MANIFEST.sha256, and the raw files
#                the workflow downloaded against their known MD5
#
# The cache is $NFDIA_TEST_HOME. It must be outside every git repository and outside /tmp.
set -euo pipefail

: "${NFDIA_TEST_HOME:?Set NFDIA_TEST_HOME to the test cache directory (see TESTING.md)}"
HOME_DIR="$NFDIA_TEST_HOME"
DATA="$HOME_DIR/data"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

FASTA_URL='https://rest.uniprot.org/uniprotkb/stream?query=(organism_id:9606)+AND+(reviewed:true)&format=fasta'
# Pinned to a commit so the files cannot change under a comparison. The workflow's own
# defaults (qc_report.*_report_template) point at the same files on `master`.
SKYR_BASE='https://raw.githubusercontent.com/ajmaurais/DIA_QC_report/8604660754c01d0b081c7798d828564ea9a5b8b4/resources'
PWIZ_IMAGE="$(sed -n "s/.*proteowizard: *'\([^']*\)'.*/\1/p" "$REPO/container_images.config")"

# The three files `pdc.n_raw_files = 3` selects from PDC000504, with the MD5 the PDC reports.
PDC_FILES=(
    'CPTAC_PDA_BioTEXT_DIA_JHU_C3L-02956_NAT_curls.raw'
    'CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02754_NAT_bulk.raw'
    'CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02996_Stroma_Tumor_curls.raw'
)

# One real Bruker archive: timsTOF Pro 2, diaPASEF, human cells, from PRIDE project PXD034557
# ("Comparative Proteomic Profiling of Variants SARS-CoV-2 Virus-Like-Particles (VLPs)
# Incubated Cells"). Size and MD5 as downloaded on 2026-12-06.
BRUKER_URL='https://ftp.pride.ebi.ac.uk/pride/data/archive/2023/04/PXD034557/C1DIA_Slot1-1_1_3174.d.zip'
BRUKER_NAME='C1DIA_Slot1-1_1_3174'
BRUKER_BYTES=1523433238
BRUKER_MD5='9578d3b46fee8de9ba5d0d167b43643c'
# The same run again under another name, because a DIA-NN search needs two files.
BRUKER_COPY_NAME='C1DIA_copy_Slot1-1_1_3175'
BRUKER_SERVER='nfdia-bruker-http'

# The short mzML files again, under names with a dot before the extension (dotted-names.config).
DOTTED_NAMES=('PDA_NAT_curls_0.5ug' 'PDA_NAT_bulk_1.5ug')

case "$HOME_DIR" in
    /tmp/*|/var/tmp/*) echo "NFDIA_TEST_HOME is in a temporary directory: $HOME_DIR" >&2; exit 1 ;;
    /*) ;;
    *) echo "NFDIA_TEST_HOME must be an absolute path: $HOME_DIR" >&2; exit 1 ;;
esac
if git -C "$(dirname "$HOME_DIR")" rev-parse --show-toplevel >/dev/null 2>&1; then
    echo "NFDIA_TEST_HOME is inside a git repository: $HOME_DIR" >&2; exit 1
fi

find_mzml() {  # print the cached mzML for a raw file name
    find "$HOME_DIR/nf-cache/mzml" -name "${1%.raw}.mzML" -print -quit 2>/dev/null
}

cmd_check() {
    mkdir -p "$HOME_DIR"
    echo "Test cache: $HOME_DIR"
    df -h --output=avail,pcent,target "$HOME_DIR" | sed 's/^/  /'
    if [ -d "$DATA" ]; then du -sh "$HOME_DIR"/* 2>/dev/null | sed 's/^/  /'; fi
    echo "CPUs: $(nproc)   Memory: $(free -g | awk '/^Mem:/{print $2}') GB"
    echo "Java: $("${JAVA_HOME:+$JAVA_HOME/bin/}java" -version 2>&1 | head -1)   (JAVA_HOME=${JAVA_HOME:-unset; Nextflow will use the java on PATH})"
    echo "Nextflow: $(command -v nextflow || echo 'not found')"
    if docker info >/dev/null 2>&1; then
        echo "Docker: $(docker info --format '{{.ServerVersion}}')"
        docker run --rm ubuntu:22.04 df -h --output=avail / 2>/dev/null | tail -1 | sed 's/^/  free for images: /'
    else
        echo "Docker: not available"
    fi
    if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1; then
        echo "GPU: $(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader | head -1)"
        if docker run --rm --gpus all ubuntu:22.04 nvidia-smi >/dev/null 2>&1; then
            echo "  Docker can use it (--gpus all works)"
        else
            echo "  Docker cannot use it (--gpus all failed)"
        fi
    else
        echo "GPU: none found"
    fi
}

cmd_fetch() {
    mkdir -p "$DATA/fasta" "$DATA/skyr"
    if [ ! -s "$DATA/fasta/human_sp_full.fasta" ]; then
        echo "Downloading human Swiss-Prot from UniProt..."
        # Download under another name first: an interrupted download must not be mistaken
        # for the file on the next run. No contact details are sent with the request.
        curl -fsS --compressed -D "$DATA/fasta/human_sp_full.headers" \
            -o "$DATA/fasta/human_sp_full.fasta.part" "$FASTA_URL"
        grep -q '^>' "$DATA/fasta/human_sp_full.fasta.part"
        mv "$DATA/fasta/human_sp_full.fasta.part" "$DATA/fasta/human_sp_full.fasta"
        grep -i '^x-uniprot-release' "$DATA/fasta/human_sp_full.headers" | tr -d '\r' \
            > "$DATA/fasta/human_sp_full.release.txt"
        rm -f "$DATA/fasta/human_sp_full.headers"
    fi
    # Every fourth entry: library prediction plus search then takes minutes, not an hour.
    awk '/^>/{n++} n%4==1' "$DATA/fasta/human_sp_full.fasta" > "$DATA/fasta/human_sp_q4.fasta"
    echo "  full FASTA: $(grep -c '^>' "$DATA/fasta/human_sp_full.fasta") entries;" \
         "reduced: $(grep -c '^>' "$DATA/fasta/human_sp_q4.fasta") entries;" \
         "$(cat "$DATA/fasta/human_sp_full.release.txt" | tr '\n' ' ')"
    write_shared_gene_fasta
    for name in precursor_quality.skyr replicate_quality.skyr; do
        if [ ! -s "$DATA/skyr/$name" ]; then
            curl -fsS -o "$DATA/skyr/$name.part" "$SKYR_BASE/$name"
            mv "$DATA/skyr/$name.part" "$DATA/skyr/$name"
        fi
    done
    write_metadata
    # Batch assignment for the PDC files (pdc.batch_file).
    {
        printf 'file_name\tbatch\n'
        printf '%s\tBatchA\n' "${PDC_FILES[0]}" "${PDC_FILES[1]}"
        printf '%s\tBatchB\n' "${PDC_FILES[2]}"
    } > "$DATA/metadata/pdc_batches.tsv"
    cmd_manifest
}

# A copy of the reduced FASTA in which several proteins share a gene name, as happens in
# FASTA files that hold isoforms, TrEMBL entries or a contaminant list. Skyline's gene-level
# association and the QC database treat such proteins as one gene, and this is the only test
# data in which that can be seen. The entries are chosen by how many of their tryptic
# peptides are in the kept library (data/lib/final_diann_lib.blib), not by accession, so
# that they are proteins the test data detects, whatever the UniProt release. Of the entries
# that have a gene name (GN=), most library peptides first:
#    1 to 8    become two overlapping fragments with the same gene name: the entry keeps the
#              first 70% of its sequence and a new `tr|` entry gets the last 60%
#    9, 10     gain a `tr|` entry with the same gene name that holds the second half of the
#              sequence (a strict subset of the entry's peptides)
#   11, 12     become contaminant-style entries with no accession and the gene name `Crap`
#   13         becomes a contaminant-style entry that carries the gene name of entry 14
write_shared_gene_fasta() {
    if [ ! -s "$DATA/lib/final_diann_lib.blib" ]; then
        echo "  shared-gene FASTA: not written, it needs data/lib/final_diann_lib.blib (test-data.sh keep-lib)"
        return 0
    fi
    python3 -I - "$DATA/fasta/human_sp_q4.fasta" "$DATA/lib/final_diann_lib.blib" \
                 "$DATA/fasta/human_sp_q4_shared_genes.fasta" <<'PY'
import re, sqlite3, sys
src, blib, dst = sys.argv[1], sys.argv[2], sys.argv[3]
entries, header, seq = [], None, []
for line in open(src):
    line = line.rstrip('\n')
    if line.startswith('>'):
        if header is not None:
            entries.append([header, ''.join(seq)])
        header, seq = line, []
    else:
        seq.append(line)
entries.append([header, ''.join(seq)])

library = {row[0] for row in sqlite3.connect('file:%s?mode=ro' % blib, uri=True)
           .execute('SELECT DISTINCT peptideSeq FROM RefSpectra')}

def library_peptides(s):
    """How many tryptic peptides of this sequence (no missed cleavage) are in the library."""
    return sum(1 for p in set(re.findall(r'.*?(?:[KR](?!P)|$)', s)) if p in library)

def gene(h):
    m = re.search(r' GN=(\S+)', h)
    return m.group(1) if m else None

def accession(h):
    return h.split('|')[1]

def entry_name(h):
    return h.split('|')[2].split(' ')[0]

ranked = sorted((i for i, (h, s) in enumerate(entries) if gene(h)),
                key=lambda i: (-library_peptides(entries[i][1]), entries[i][0]))[:14]
role = {i: n + 1 for n, i in enumerate(ranked)}
out = []
for i, (h, s) in enumerate(entries):
    n = role.get(i)
    if n is None or n == 14:
        out.append((h, s))
    elif n <= 8:
        out.append((h, s[:int(len(s) * 0.7)]))
        out.append(('>tr|%sF2|%sF2_HUMAN Fragment of %s OS=Homo sapiens OX=9606 GN=%s PE=1 SV=1'
                    % (accession(h), accession(h), entry_name(h), gene(h)), s[int(len(s) * 0.4):]))
    elif n <= 10:
        out.append((h, s))
        out.append(('>tr|%sF2|%sF2_HUMAN Fragment of %s OS=Homo sapiens OX=9606 GN=%s PE=1 SV=1'
                    % (accession(h), accession(h), entry_name(h), gene(h)), s[len(s) // 2:]))
    elif n <= 12:
        name = entry_name(h).split('_')[0] + '_FAKE'
        out.append(('>crapola_crap|%s|%s Contaminant made from %s OS=Bos taurus OX=9913 GN=Crap PE=1 SV=1'
                    % (name, name, entry_name(h)), s))
    else:
        other = gene(entries[ranked[13]][0])
        name = other + '_YEAST'
        out.append(('>crapola_crap|%s|%s Contaminant made from %s OS=Saccharomyces cerevisiae OX=559292 GN=%s PE=1 SV=1'
                    % (name, name, entry_name(h), other), s))
with open(dst, 'w') as f:
    for h, s in out:
        f.write(h + '\n')
        for k in range(0, len(s), 60):
            f.write(s[k:k + 60] + '\n')
PY
    echo "  shared-gene FASTA: $(grep -c '^>' "$DATA/fasta/human_sp_q4_shared_genes.fasta") entries"
}

cmd_gene_fasta() {
    [ -s "$DATA/lib/final_diann_lib.blib" ] || { echo "No data/lib/final_diann_lib.blib: run a DIA-NN case and 'test-data.sh keep-lib <case>' first" >&2; exit 1; }
    write_shared_gene_fasta
    cmd_manifest
}

write_metadata() {
    mkdir -p "$DATA/metadata"
    # Replicate metadata for the three raw files (replicate = file name without .raw).
    {
        printf 'Replicate\tsample_type\tprep\n'
        printf '%s\tNAT\tcurls\n' "${PDC_FILES[0]%.raw}"
        printf '%s\tNAT\tbulk\n' "${PDC_FILES[1]%.raw}"
        printf '%s\tTumor\tcurls\n' "${PDC_FILES[2]%.raw}"
    } > "$DATA/metadata/replicate_metadata.tsv"
    # The same table as a spreadsheet might export it, with everything the metadata validator
    # repairs: a byte-order mark, Windows line endings, two empty trailing columns, spaces
    # around a column name and around two replicate names, and a blank row. Cleaned, it holds
    # exactly what the table above holds, so the annotations of a run must be the same.
    {
        printf '\xef\xbb\xbf'
        printf 'Replicate,sample_type, prep ,,\r\n'
        printf '%s ,NAT,curls,,\r\n' "${PDC_FILES[0]%.raw}"
        printf ',,,,\r\n'
        printf ' %s,NAT,bulk,,\r\n' "${PDC_FILES[1]%.raw}"
        printf '%s,Tumor,curls,,\r\n' "${PDC_FILES[2]%.raw}"
    } > "$DATA/metadata/replicate_metadata_damaged.csv"
    # A table the validator must refuse: the same column name twice.
    {
        printf 'Replicate\tsample_type\tprep\tprep\n'
        printf '%s\tNAT\tcurls\tx\n' "${PDC_FILES[0]%.raw}"
        printf '%s\tNAT\tbulk\ty\n' "${PDC_FILES[1]%.raw}"
        printf '%s\tTumor\tcurls\tz\n' "${PDC_FILES[2]%.raw}"
    } > "$DATA/metadata/replicate_metadata_duplicate_column.tsv"
    # For the MS files whose names have a dot in them: the replicate names without the
    # extension, as the documentation says to write them.
    {
        printf 'Replicate\tsample_type\tprep\n'
        printf '%s\tNAT\tcurls\n' "${DOTTED_NAMES[0]}"
        printf '%s\tNAT\tbulk\n' "${DOTTED_NAMES[1]}"
    } > "$DATA/metadata/replicate_metadata_dotted.tsv"
}

cmd_metadata() {
    write_metadata
    ls -l "$DATA/metadata" | sed 's/^/  /'
    cmd_manifest
}

cmd_local_raw() {
    mkdir -p "$DATA/raw"
    for name in "${PDC_FILES[@]}"; do
        src="$HOME_DIR/nf-cache/panorama/$name"
        if [ ! -s "$src" ]; then
            echo "Not downloaded yet: $src" >&2
            echo "Run the pdc.config scenario once first; it downloads the files." >&2
            exit 1
        fi
        [ -s "$DATA/raw/$name" ] || cp "$src" "$DATA/raw/$name"
    done
    # The same files again as two batch directories. Hard links: no extra space.
    mkdir -p "$DATA/raw-batches/Plate1" "$DATA/raw-batches/Plate2"
    ln -f "$DATA/raw/${PDC_FILES[0]}" "$DATA/raw/${PDC_FILES[1]}" "$DATA/raw-batches/Plate1/"
    ln -f "$DATA/raw/${PDC_FILES[2]}" "$DATA/raw-batches/Plate2/"
    ls -l "$DATA/raw" | sed 's/^/  /'
    cmd_manifest
}

cmd_derived() {
    mkdir -p "$DATA/mzml-short" "$DATA/mzml" "$DATA/bruker-synthetic"
    first="$(find_mzml "${PDC_FILES[0]}")"; second="$(find_mzml "${PDC_FILES[1]}")"
    if [ -z "$first" ] || [ -z "$second" ]; then
        echo "No cached mzML files under $HOME_DIR/nf-cache/mzml." >&2
        echo "Run the pdc.config or local.config scenario once first." >&2
        exit 1
    fi
    # Carafe trains on one whole file.
    [ -s "$DATA/mzml/carafe_input.mzML" ] || cp "$second" "$DATA/mzml/carafe_input.mzML"
    # Cascadia: four minutes of gradient per file (scan time 2400 s to 2640 s).
    for src in "$first" "$second"; do
        out="$(basename "${src%.mzML}")_4min.mzML"
        [ -s "$DATA/mzml-short/$out" ] && continue
        echo "Cutting $out ..."
        docker run --rm -e WINEDEBUG=-all -e LOCAL_USER_ID="$(id -u)" -e LOCAL_GROUP_ID="$(id -g)" \
            -v "$(dirname "$src"):/in:ro" -v "$DATA/mzml-short:/out" "$PWIZ_IMAGE" \
            wine msconvert "/in/$(basename "$src")" --zlib --mzML --64 \
                --filter "scanTime [2400,2640]" --outdir /out --outfile "$out" >/dev/null
        # Wine can exit 0 without msconvert having written anything.
        if ! tail -c 200 "$DATA/mzml-short/$out" 2>/dev/null | grep -q '</indexedmzML>\|</mzML>'; then
            echo "msconvert did not write a complete $out" >&2; exit 1
        fi
    done
    # msconvert writes as root in this image; hand the files back.
    docker run --rm -v "$DATA/mzml-short:/out" ubuntu:22.04 chown -R "$(id -u):$(id -g)" /out
    # The two short files again under names with a dot in them. Hard links: no extra space.
    mkdir -p "$DATA/mzml-dotted"
    ln -f "$DATA/mzml-short/$(basename "${first%.mzML}")_4min.mzML" "$DATA/mzml-dotted/${DOTTED_NAMES[0]}.mzML"
    ln -f "$DATA/mzml-short/$(basename "${second%.mzML}")_4min.mzML" "$DATA/mzml-dotted/${DOTTED_NAMES[1]}.mzML"
    # A Bruker .d.zip with no spectra in it: enough for the extraction step, nothing more.
    for name in synthetic_1 synthetic_2; do
        [ -s "$DATA/bruker-synthetic/$name.d.zip" ] && continue
        scratch="$(mktemp -d)"; mkdir "$scratch/$name.d"
        echo "synthetic Bruker directory, no spectra" > "$scratch/$name.d/analysis.tdf"
        (cd "$scratch" && zip -qr "$DATA/bruker-synthetic/$name.d.zip" "$name.d")
        rm -rf "$scratch"
    done
    du -sh "$DATA/mzml-short" "$DATA/mzml" "$DATA/bruker-synthetic" | sed 's/^/  /'
    cmd_manifest
}

cmd_bruker() {
    dir="$DATA/bruker-real"; mkdir -p "$dir"
    archive="$dir/$BRUKER_NAME.d.zip"
    if [ "$(stat -c %s "$archive" 2>/dev/null || echo 0)" != "$BRUKER_BYTES" ]; then
        echo "Downloading $BRUKER_NAME.d.zip (1.5 GB; about 20 minutes at the 1.3 MB/s measured) ..."
        # -C - resumes: the server cut the first attempt short on 2026-12-06.
        curl -fsSL -C - --retry 5 --retry-delay 5 -o "$archive" "$BRUKER_URL"
    fi
    if ! echo "$BRUKER_MD5  $archive" | md5sum --quiet -c -; then
        echo "$archive does not have the expected MD5; delete it and run this again" >&2; exit 1
    fi
    copy="$dir/$BRUKER_COPY_NAME.d.zip"
    if [ ! -s "$copy" ]; then
        echo "Making $BRUKER_COPY_NAME.d.zip from it ..."
        scratch="$(mktemp -d -p "$dir" .copy.XXXXXX)"
        unzip -q "$archive" -d "$scratch"
        mv "$scratch/$BRUKER_NAME.d" "$scratch/$BRUKER_COPY_NAME.d"
        (cd "$scratch" && zip -qr "$copy" "$BRUKER_COPY_NAME.d")
        rm -rf "$scratch"
    fi
    du -sh "$dir" | sed 's/^/  /'
    cmd_manifest
}

# The PDC path downloads from URLs, so the two archives are served to it by a web server in
# a container (Python's http.server, from the PDC client image the workflow already uses).
# The workflow's own containers reach it by its address on Docker's default network. That
# address can change every time the server starts, so the metadata table is written here,
# outside data/, and not kept in the manifest.
cmd_bruker_serve() {
    if [ "${1:-}" = stop ]; then
        docker rm -f "$BRUKER_SERVER" >/dev/null 2>&1 && echo "  stopped $BRUKER_SERVER" || echo "  $BRUKER_SERVER was not running"
        return 0
    fi
    dir="$DATA/bruker-real"
    for name in "$BRUKER_NAME" "$BRUKER_COPY_NAME"; do
        [ -s "$dir/$name.d.zip" ] || { echo "No $dir/$name.d.zip; run \`test-data.sh bruker\` first" >&2; exit 1; }
    done
    pdc_image="$(sed -n "s/.*pdc_client: *'\([^']*\)'.*/\1/p" "$REPO/container_images.config")"
    docker rm -f "$BRUKER_SERVER" >/dev/null 2>&1 || true
    docker run -d --rm --name "$BRUKER_SERVER" -v "$dir:/srv:ro" --entrypoint python3 "$pdc_image" \
        -m http.server 8000 --directory /srv >/dev/null
    sleep 2
    address="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$BRUKER_SERVER")"
    [ -n "$address" ] || { echo "The server container has no address" >&2; exit 1; }
    table="$HOME_DIR/bruker-pdc-metadata.tsv"
    printf 'url\tfile_name\tmd5sum\tfile_size\tfile_location\tsample_type\n' > "$table"
    for name in "$BRUKER_NAME" "$BRUKER_COPY_NAME"; do
        printf 'http://%s:8000/%s.d.zip\t%s.d.zip\t%s\t%s\t%s.d.zip\t%s\n' "$address" "$name" "$name" \
            "$(md5sum "$dir/$name.d.zip" | cut -d' ' -f1)" "$(stat -c %s "$dir/$name.d.zip")" "$name" \
            "$([ "$name" = "$BRUKER_NAME" ] && echo original || echo copy)" >> "$table"
    done
    echo "  serving $dir at http://$address:8000/ (container $BRUKER_SERVER)"
    echo "  wrote $table"
    echo "  stop it afterwards: test-data.sh bruker-serve stop"
}

cmd_keep_lib() {
    case_name="${1:?usage: test-data.sh keep-lib <case>}"
    lib="$HOME_DIR/out/$case_name/results/nf-skyline-dia-ms/diann/final_diann_lib.blib"
    [ -s "$lib" ] || lib="$(find "$HOME_DIR/out/$case_name" -name '*_diann_lib.blib' -print -quit)"
    if [ -z "$lib" ] || [ ! -s "$lib" ]; then
        echo "No *_diann_lib.blib under $HOME_DIR/out/$case_name" >&2; exit 1
    fi
    mkdir -p "$DATA/lib"
    cp "$lib" "$DATA/lib/final_diann_lib.blib"
    ls -l "$DATA/lib" | sed 's/^/  /'
    write_shared_gene_fasta     # chosen from this library's peptides
    cmd_manifest
}

cmd_images() {
    set_name="${1:?usage: test-data.sh images <core|all>}"
    image_of() { sed -n "s/^ *$1: *'\([^']*\)'.*/\1/p" "$REPO/container_images.config"; }
    # core: what the two core scenarios use. all: every image the workflow can run.
    images=(ubuntu proteowizard diann pdc_client qc_pipeline metadata_validate)
    extra=('quay.io/mauraisa/diann:I_agree_to_the_DiaNN_2.3.0_license')
    if [ "$set_name" = all ]; then
        images+=(encyclopedia encyclopedia3_mriffle panorama_client bibliospec carafe carafe_gpu cascadia cascadia_utils)
    fi
    mkdir -p "$HOME_DIR"
    for key in "${images[@]}"; do extra+=("$(image_of "$key")"); done
    for image in "${extra[@]}"; do
        docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image"
    done
    {
        echo "# image<TAB>digest<TAB>size, as pulled on $(date -u +%Y-%m-%d)"
        for image in "${extra[@]}"; do
            printf '%s\t%s\t%s\n' "$image" \
                "$(docker image inspect --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{else}}local-only{{end}}' "$image" | sed 's/.*@//')" \
                "$(docker image inspect --format '{{.Size}}' "$image" | awk '{printf "%.2f GB", $1/1e9}')"
        done
    } > "$HOME_DIR/IMAGES.$set_name.tsv"
    sed 's/^/  /' "$HOME_DIR/IMAGES.$set_name.tsv"
}

cmd_manifest() {
    (cd "$DATA" && find . -type f | LC_ALL=C sort | xargs -d '\n' sha256sum) > "$HOME_DIR/MANIFEST.sha256"
    echo "  wrote $HOME_DIR/MANIFEST.sha256 ($(wc -l < "$HOME_DIR/MANIFEST.sha256") files)"
}

# MD5 of the raw files the workflow downloads into nf-cache/panorama. The PDC values are
# the ones the PDC reports; the Panorama Public ones were computed after download on
# 2026-11-27 (the sizes matched the server's listing).
KNOWN_MD5='611ec11db586f0b9a381eeab5af4aa7e  CPTAC_PDA_BioTEXT_DIA_JHU_C3L-02956_NAT_curls.raw
b6aac52f523485793264b9587f7de8c6  CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02754_NAT_bulk.raw
b78dac8874eb091fd4183ecec6248545  CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02996_Stroma_Tumor_curls.raw
e3ff3c0bbdd4347a9f0d902f24cdf4f2  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_400-500_13.raw
0534ae0c51d6dc354a0137d6090a1b0b  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_500-600_14.raw
04ea05c6d957288fbedb9e8b2845ca31  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_600-700_15.raw
f4a51f70c10f32d668fef2975f9797d7  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_700-800_16.raw
9780d70ced72fa8faf9541512c70a0b1  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_800-900_17.raw
dbe5550435214b24b1397a8e1ae1ba2b  Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_900-1000_18.raw
c9c1d3dcab79256bc66768c5f0b5f4cb  Dora_05022024_neo_150uID_15cm_npCSF_MMCC_N01_63.raw
76b343abe17405d458b020f245e8341b  Dora_05022024_neo_150uID_15cm_npCSF_MMCC_N01_78.raw
312f69a1c5bbcf289a27f78156ef0bbf  Dora_05022024_neo_150uID_15cm_npCSF_MMCC_N01_93.raw'

cmd_verify() {
    failed=0
    # The workflow's own download cache: check whichever of the known files are there.
    present=""
    while read -r sum name; do
        if [ -e "$HOME_DIR/nf-cache/panorama/$name" ]; then present+="$sum  $name"$'\n'; fi
    done <<< "$KNOWN_MD5"
    if [ -n "$present" ]; then
        if (cd "$HOME_DIR/nf-cache/panorama" && printf '%s' "$present" | md5sum --quiet -c -); then
            echo "All $(printf '%s' "$present" | wc -l) downloaded raw files in nf-cache/panorama match their known MD5"
        else
            echo "FAILED: a downloaded raw file does not match its known MD5" >&2; failed=1
        fi
    else
        echo "No downloaded raw files in nf-cache/panorama yet"
    fi
    if [ ! -s "$HOME_DIR/MANIFEST.sha256" ]; then
        echo "FAILED: no MANIFEST.sha256 in $HOME_DIR" >&2; exit 1
    fi
    if (cd "$DATA" && sha256sum --quiet -c "$HOME_DIR/MANIFEST.sha256"); then
        echo "All $(wc -l < "$HOME_DIR/MANIFEST.sha256") files match MANIFEST.sha256"
    else
        echo "FAILED: a file under data/ does not match MANIFEST.sha256" >&2; failed=1
    fi
    unlisted="$(cd "$DATA" && find . -type f | LC_ALL=C sort | grep -vxFf <(sed 's/^[0-9a-f]*  //' "$HOME_DIR/MANIFEST.sha256") || true)"
    if [ -n "$unlisted" ]; then
        echo "FAILED: under data/ but not in the manifest:" >&2; echo "$unlisted" | sed 's/^/  /' >&2; failed=1
    fi
    return "$failed"
}

command="${1:-}"; shift || true
case "$command" in
    check) cmd_check ;;
    fetch) cmd_fetch ;;
    local-raw) cmd_local_raw ;;
    derived) cmd_derived ;;
    bruker) cmd_bruker ;;
    bruker-serve) cmd_bruker_serve "$@" ;;
    keep-lib) cmd_keep_lib "$@" ;;
    images) cmd_images "$@" ;;
    metadata) cmd_metadata ;;
    gene-fasta) cmd_gene_fasta ;;
    manifest) cmd_manifest ;;
    verify) cmd_verify ;;
    *) sed -n '3,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
