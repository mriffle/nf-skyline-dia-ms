#!/usr/bin/env bash
#
# The digest test: does every program make the same peptides and charges of the same settings?
#
#   test-resources/real-runs/digest-test/digest-test.sh [program...]     # default: diann carafe osprey skyline
#
# options.nf asks the workflow's own translators (modules/digestion.nf) for the options of every
# case, the programs are given exactly those, through a shell as in a task, and compare.py holds
# what each one lists against a digest written from the cleavage rules alone (reference.py). The
# 128 proteins of digest.fasta are real ones and eight made up for the awkward cases: KP, KK, a
# site at either end, and U, X, B and Z.
#
# Run it after any change to modules/digestion.nf, and for every new image of one of the
# programs. The images are those of container_images.config; DIGEST_DIANN_IMAGES names other
# DIA-NN images to test beside its own (default: 2.2.0 and 2.3.0). With program names only those
# run again; the comparison is always of everything there is. Needs Docker, Nextflow, Python 3
# and NFDIA_TEST_HOME; the results are in $NFDIA_TEST_HOME/digest-test. DIGEST_JOBS: how many
# runs at once (default 6, of 8 CPUs each).
#
set -euo pipefail

: "${NFDIA_TEST_HOME:?Set NFDIA_TEST_HOME to the test cache directory (see TESTING.md)}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
export OUT="$NFDIA_TEST_HOME/digest-test"
jobs="${DIGEST_JOBS:-6}"
programs=("$@")
[ $# -gt 0 ] || programs=(diann carafe osprey skyline)

image() { sed -n "s/^ *$1: *'\([^']*\)'.*/\1/p" "$REPO/container_images.config"; }
CARAFE_IMAGE="$(image carafe)"; OSPREY_IMAGE="$(image osprey)"; SKYLINE_IMAGE="$(image proteowizard)"
export CARAFE_IMAGE OSPREY_IMAGE SKYLINE_IMAGE
diann_images=("$(image diann)")
read -ra others <<< "${DIGEST_DIANN_IMAGES-quay.io/mauraisa/diann:I_agree_to_the_DiaNN_2.2.0_license quay.io/mauraisa/diann:I_agree_to_the_DiaNN_2.3.0_license}"
diann_images+=("${others[@]}")

mkdir -p "$OUT/in/nextflow" "$OUT/in/model"
cp "$HERE/digest.fasta" "$HERE/collect.py" "$OUT/in/"
cp "$HERE/carafe-model/meta.json" "$OUT/in/model/"
python3 -c "import sys, zipfile; open(sys.argv[2], 'wb').write(zipfile.ZipFile(sys.argv[1]).read('template.sky'))" \
    "$REPO/resources/template.sky.zip" "$OUT/in/template.sky"
(cd "$OUT/in/nextflow" && NXF_ANSI_LOG=false nextflow run "$HERE/options.nf") > "$OUT/in/options.out"
grep -o $'CASE\t.*' "$OUT/in/options.out" > "$OUT/options.tsv"
echo "$(cut -f2 "$OUT/options.tsv" | sort -u | wc -l) cases"

# in_container <image> <case directory>: runs the case's command.sh as Nextflow runs a task's script
in_container() {
    docker run --rm --user "$(id -u):$(id -g)" --cpus 8 -v "$OUT":"$OUT" -w "$2" --entrypoint bash "$1" -c \
        'export HOME="$PWD" TMPDIR="$PWD"; bash command.sh' > "$2/log" 2>&1 || echo "FAILED: $2 (see its log)"
}
diann_case() {      # <folder> <image> <case> <options>
    local d="$OUT/$1/$3"
    local list=list.parquet
    if [[ "$1" == diann-1.* ]]; then list=list.tsv; fi
    mkdir -p "$d"
    cat > "$d/command.sh" <<EOF
set -e
diann --fasta $OUT/in/digest.fasta --threads 8 $4 --unimod4 --predictor --gen-spec-lib --fasta-search --out-lib lib.speclib
diann --lib lib.predicted.speclib --threads 8 --gen-spec-lib --out-lib $list
EOF
    in_container "$2" "$d"
}
carafe_case() {     # <case> <options>: up to the list of precursors Carafe would predict; nothing is predicted (-python)
    local d="$OUT/carafe/$1"
    mkdir -p "$d"
    cat > "$d/command.sh" <<EOF
java -Djava.awt.headless=true -Xmx8G -jar /opt/carafe/carafe-\${CARAFE_VERSION}/carafe-\${CARAFE_VERSION}.jar -db $OUT/in/digest.fasta \
  -model_dir $OUT/in/model -lf_type diann -device cpu -python /bin/false $2 -fixMod 1 -varMod 0 -maxVar 1 -mode general -tf all -fast || true
ls peptide_forms_*.parquet
EOF
    in_container "$CARAFE_IMAGE" "$d"
}
osprey_case() {     # <case> <options>: as it is, and once more without the minimum of fragments (see compare.py)
    local folder extra d
    for folder in osprey osprey-no-minimum; do
        extra=''
        if [ "$folder" = osprey-no-minimum ]; then extra='--lf-min-n-frag 0'; fi
        d="$OUT/$folder/$1"
        mkdir -p "$d"
        cat > "$d/command.sh" <<EOF
export DOTNET_PROCESSOR_COUNT=8 OMP_NUM_THREADS=8
osprey --task PredictLibrary --fasta $OUT/in/digest.fasta -o osprey.blib --output-dir . --cache-dir . --device cpu --threads 8 $2 --fix-mod 1 --var-mod 0 --max-var 1 $extra
EOF
        in_container "$OSPREY_IMAGE" "$d"
    done
}
skyline_case() {    # <case> <options>
    # Without a library, so that Skyline lists its whole digest. The workflow does not give Skyline the
    # lengths (a library picks the peptides there); here they have to be given. Wine needs a directory
    # of the container's own, so the files go in and out through tar.
    local d="$OUT/skyline/$1" lengths
    lengths="$(sed -E 's/.*\.len([0-9]+)-([0-9]+)\..*/--pep-min-length=\1 --pep-max-length=\2/' <<< "$1")"
    mkdir -p "$d"
    echo "wine SkylineCmd --in=template.sky $2 $lengths --import-fasta=digest.fasta --out=document.sky --save" > "$d/command.sh"
    tar cf - -C "$OUT/in" template.sky digest.fasta -C "$d" command.sh |
        docker run --rm -i --cpus 8 --entrypoint bash "$SKYLINE_IMAGE" -c \
            'mkdir /tmp/w && cd /tmp/w && tar xf - && bash command.sh > log 2>&1 < /dev/null; touch document.sky; tar cf - log document.sky' |
        tar xf - -C "$d" --no-same-owner
    [ -s "$d/document.sky" ] || echo "FAILED: $d (see its log)"
}
export -f in_container diann_case carafe_case osprey_case skyline_case

# each_case <program> <function> [arguments before <case> <options>]
each_case() {
    local program="$1" function="$2"; shift 2
    awk -F'\t' -v p="$program" -v OFS='\t' '$3 == p { print $2, $4 }' "$OUT/options.tsv" |
        xargs -d '\n' -P "$jobs" -I{} bash -c 'line="$1"; shift; "$@" "${line%%$'"'\t'"'*}" "${line#*$'"'\t'"'}"' _ {} "$function" "$@"
}
# A new folder every time: a result of an earlier run must not stand in for one that failed
fresh() { if [ -e "${OUT:?}/${1:?}" ]; then rm -r "${OUT:?}/${1:?}"; fi; }

for program in "${programs[@]}"; do
    case $program in
    diann)
        for diann_image in "${diann_images[@]}"; do
            folder="diann-$(grep -oE '[0-9]+(\.[0-9]+)+' <<< "${diann_image##*:}" | head -1)"
            fresh "$folder"
            each_case diann diann_case "$folder" "$diann_image"
        done ;;
    carafe)  fresh carafe; each_case carafe carafe_case ;;
    osprey)  fresh osprey; fresh osprey-no-minimum; each_case osprey osprey_case ;;
    skyline) fresh skyline; each_case skyline skyline_case ;;
    *) echo "Not a program of this test: $program" >&2; exit 2 ;;
    esac
    echo "$program done"
done

docker run --rm --user "$(id -u):$(id -g)" -v "$OUT":"$OUT" --entrypoint /opt/carafe-home/.carafe/.venv/bin/python3 \
    "$CARAFE_IMAGE" "$OUT/in/collect.py" "$OUT"
# The libraries and documents are large and not needed once they are listed
find "${OUT:?}" -mindepth 3 -maxdepth 3 -type f \( -name '*.speclib' -o -name 'list.*' -o -name '*.parquet' -o -name '*.blib' -o -name 'document.sky' \) -delete
python3 "$HERE/compare.py" "$OUT"
