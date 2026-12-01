#!/usr/bin/env bash
#
# Check that the resource caps take effect however they are set.
#
# `params.max_cpus`, `params.max_memory` and `params.max_time` are the documented way to cap
# what a task may request. For a long time they only worked on the command line: set in a
# `-c` file they were ignored, and the run kept the profile's 8 CPUs and 12 GB without a
# word. This script runs one stub config several ways and reads from the execution trace
# what a task that asks for more than any cap (DIANN_BUILD_LIB: 32 CPUs, 60 GB) was given.
#
#   Usage: test-resources/check-resource-caps.sh [nextflow args]
#
# Run it from the root of the repository. It needs Nextflow (NXF_VER picks the version) and
# takes about two minutes. Each case runs in its own directory under a temporary directory,
# which is removed afterwards; set KEEP=1 to keep it.
#
# test-resources/ci.config is deliberately not used: it sets process.resourceLimits itself,
# which is one of the cases here and would hide all the others.
#
# Exit status: 0 if every case gave the expected CPUs and memory, 1 otherwise.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/nf-resource-caps-XXXXXX")"
[ -n "${KEEP:-}" ] || trap 'rm -rf "$work"' EXIT
warning='lower than the default'
failed=0
nextflow_major="$(nextflow -version 2>/dev/null | sed -n 's/.*version \([0-9]*\)\..*/\1/p' | head -n 1)"
nextflow_major="${nextflow_major:-0}"

# No Docker, no upload, and an executor that accepts a 32-CPU task on any machine: the local
# executor refuses a task that asks for more CPUs than it has before the cap is applied.
cat > "$work/common.config" <<EOF
params {
    search_engine = 'diann'
    quant_spectra_dir = '$repo/test-resources/wide-window'
    quant_spectra_glob = '*.raw'
    fasta = '$repo/test-resources/test.fasta'
    skyline.skip = true
    panorama_cache_directory = "\${launchDir}/.nf-cache/panorama"
    mzml_cache_directory     = "\${launchDir}/.nf-cache/mzml"
}
executor { cpus = 64; memory = '256.GB' }
docker { enabled = false }
trace { overwrite = true; fields = 'name,status,cpus,memory,time' }
EOF

cat > "$work/params-top-level.config" <<'EOF'
params {
    max_cpus = 3
    max_memory = '6.GB'
}
EOF

cat > "$work/params-in-profile.config" <<'EOF'
profiles {
    standard {
        params.max_cpus = 3
        params.max_memory = '6.GB'
    }
}
EOF

cat > "$work/resource-limits.config" <<'EOF'
process.resourceLimits = [cpus: 16, memory: '20.GB', time: '240.h']
EOF

cat > "$work/resource-limits-low.config" <<'EOF'
process.resourceLimits = [cpus: 5, memory: '7.GB', time: '240.h']
EOF

# The profiles other than `standard` name an executor that is not here. Keep their caps and
# run the tasks locally.
cat > "$work/local-executor.config" <<'EOF'
process.executor = 'local'
process.queue = null
EOF

# check <case name> <expected cpus> <expected memory> <warning: yes|no> <nextflow args...>
check() {
    local name="$1" want_cpus="$2" want_memory="$3" want_warning="$4"; shift 4
    local dir="$work/$name"
    mkdir -p "$dir"
    printf '[]\n' > "$dir/secrets.json"; chmod 600 "$dir/secrets.json"
    (cd "$dir" && NXF_SECRETS_FILE="$dir/secrets.json" NXF_ANSI_LOG=false \
        nextflow run "$repo" -stub-run -c "$work/common.config" "$@" -with-trace trace.txt \
        > nextflow.out 2>&1)
    local status=$? got problems=''
    got="$(awk -F'\t' '$1 ~ /DIANN_BUILD_LIB/ { print $3 " CPUs, " $4 }' "$dir/trace.txt" 2>/dev/null)"
    [ "$status" -eq 0 ] || problems+=" exit status $status;"
    [ "$got" = "$want_cpus CPUs, $want_memory" ] || problems+=" DIANN_BUILD_LIB got '$got', expected '$want_cpus CPUs, $want_memory';"
    if grep -q "$warning" "$dir/nextflow.out"; then
        [ "$want_warning" = yes ] || problems+=" a warning about a low cap was printed;"
    else
        [ "$want_warning" = no ] || problems+=" no warning about a low cap was printed;"
    fi
    if [ -z "$problems" ]; then
        echo "ok    $name: $got"
    else
        echo "FAIL  $name:$problems"
        grep -i 'error\|warn' "$dir/nextflow.out" | head -n 5 | sed 's/^/        /'
        failed=1
    fi
}

#     case                       cpus memory  warning  how the cap is set
check defaults                   8    '12 GB' no       "$@"
check params-top-level           3    '6 GB'  yes      -c "$work/params-top-level.config" "$@"
check params-in-profile          3    '6 GB'  yes      -c "$work/params-in-profile.config" "$@"
check memory-on-command-line     8    '6 GB'  yes      --max_memory 6.GB "$@"
# Nextflow 26.04 hands a command-line value to the workflow as a string, and the parameter
# schema then rejects `--max_cpus 3` ("Value is [string] but should be [integer]") before
# anything runs (audit item R24; nothing to do with the caps). There a number has to be
# set in a config file, so this case is skipped from 26 on.
if [ "$nextflow_major" -lt 26 ]; then
    check cpus-on-command-line   3    '6 GB'  yes      --max_cpus 3 --max_memory 6.GB "$@"
else
    echo "skip  cpus-on-command-line: Nextflow $nextflow_major rejects a number given on the command line"
fi
# What the config GUI writes and what ci.config and the real-run machine.config do: the
# directive itself, with params.max_* left alone. It must win, and it must not be an error.
check resource-limits            16   '20 GB' no       -c "$work/resource-limits.config" "$@"
check resource-limits-low        5    '7 GB'  yes      -c "$work/resource-limits-low.config" "$@"
# The other profiles, with their own defaults and with params.max_* from a -c file.
check slurm-defaults             8    '12 GB' no       -profile slurm -c "$work/local-executor.config" "$@"
check slurm-params-top-level     3    '6 GB'  yes      -profile slurm -c "$work/local-executor.config" -c "$work/params-top-level.config" "$@"
check aws-defaults               32   '60 GB' no       -profile aws -c "$work/local-executor.config" "$@"
check aws-params-top-level       3    '6 GB'  yes      -profile aws -c "$work/local-executor.config" -c "$work/params-top-level.config" "$@"

if [ "$failed" -ne 0 ]; then
    echo "The resource caps did not take effect as expected."
    [ -n "${KEEP:-}" ] && echo "Kept: $work"
    exit 1
fi
echo "The resource caps took effect in every case."
