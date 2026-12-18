# Testing nf-skyline-dia-ms

How to test a change to this workflow: which tests to run, how to run them, where the test
data comes from, and how to judge the result. Written for someone (or an agent) on a machine
that has never run the workflow.

Every time, size and count below was measured on 2026-11-27 on one machine: 12 CPUs, 35 GB
RAM, an RTX 4090, Docker Desktop under WSL2, Nextflow 25.10.4. Treat them as a guide to
proportions, not as promises.

Contents: [kinds of test](#1-kinds-of-test) ·
[which tests a change needs](#2-which-tests-does-a-change-need) ·
[setup](#3-setup) · [stub tests](#4-stub-tests) · [quoting check](#5-the-quoting-check) ·
[real runs](#6-real-runs) · [comparing against main](#7-comparing-a-change-against-main) ·
[pitfalls](#8-pitfalls) · [known gaps](#9-known-gaps) · [housekeeping](#10-housekeeping)

## 1. Kinds of test

| Test | What executes | What it can prove | What it cannot prove |
|---|---|---|---|
| **Stub run** (`-stub-run`) | Nextflow and each process's `stub:` block, which only `touch`es files. No tool runs. | The parameters validate, the right branch is chosen, the channels join, the file names one step declares are the ones the next step expects, the startup checks fire, and the Panorama upload plan is what is expected. | Anything about a tool: whether it accepts its arguments, whether it writes the file the process declares, whether a name with a space survives. A wrong `script:` block passes every stub config. |
| **Quoting check** (`test-resources/check-script-quoting.py`) | A static read of `modules/*.nf`. | That process scripts follow the two rules that keep input file names with spaces working (SPECIFICATION.md, "Input File Names"). | Any other mistake in a script. |
| **Calibration-parser test** (`test-resources/check-calibration-parser.sh`) | The shell function that reads DIA-NN's log in `DIANN_CALIBRATE`, on saved logs of DIA-NN 1.8.1 and 2.3.0. | That the mass accuracies and scan window are read correctly, and that a file DIA-NN could not calibrate is recognized. | Logs of other DIA-NN versions or instruments (see [known gaps](#9-known-gaps)). |
| **Real run** | msconvert, DIA-NN, EncyclopeDIA, Cascadia, Carafe, Skyline and the rest, in their containers, on real data. | That each tool accepts what the script gives it and that the published documents and reports are right. | Scale, AWS Batch, SLURM, Panorama upload (see [known gaps](#9-known-gaps)). |

The stub suite is the wiring test and the real runs are the only test of the scripts. Neither
replaces the other.

## 2. Which tests does a change need?

Find the row for what you touched. If you touched several things, the row furthest down
the table applies.

| Tier | You changed | Run | Budget |
|---|---|---|---|
| 0 | Documentation only: `docs/`, `*.md`, comments outside `script:` blocks | `docs/` changed: build the docs ([below](#docs)). Otherwise nothing. | 1 min |
| 1 | Parameters, defaults, the schema, `main.nf` checks, channel wiring, `publishDir`, a `stub:` block, a stub config, the CI file | The quoting check, the stub configs for the branch you touched (with their [stub expectations](#stub-expectations)), then the [whole stub suite](#the-whole-suite-as-ci-runs-it). A schema or default change also needs the config GUI updated and its tests run ([below](#the-config-gui)). | 15 min |
| 2 | One process's `script:` block, its `output:` declarations or `stageAs` (what the tool really writes and reads is invisible to a stub), a helper function that builds shell text, or a container image version | Tier 1, plus **one real run of a scenario that executes that process**, [compared against `main`](#7-comparing-a-change-against-main). Use the [table of processes](#which-scenario-runs-which-process) to pick it. | 30 to 45 min |
| 3 | A search-engine branch, the hand-off between Skyline steps, naming logic that spans several steps, anything that reads DIA-NN output | Tier 1, plus the [core set](#the-core-set) compared against `main` (four runs), plus the scenario for each branch touched. DIA-NN changes need both DIA-NN images. | 1 to 2 h |
| 4 | Input resolution: `get_ms_files`, `get_input_files`, the Panorama or PDC steps, `.d.zip` handling | Tier 1, plus one real scenario per input source touched (PDC, local, Panorama Public, the authenticated Panorama steps, `.d.zip`). Each of those is under a minute except `pdc` (13 min), `gpf` (20 min) and `bruker-pdc` (17 min, and a 1.5 GB download the first time). | 30 min to 1 h |

Real-run evidence is expected for every change to a script (tiers 2 to 4): a stub run cannot
show that a tool accepts what the script gives it. It is not expected for tiers 0 and 1.

The budgets assume the [test cache](#the-test-cache) exists. Building it the first time
takes roughly 30 to 40 minutes on a fast connection (an estimate: 13.5 GB of images at the
rate measured here, plus the 13 minute first run) and is not part of any change's budget.

### Rules for scope and reporting

These exist because a small change once took five hours.

1. **Write the plan down before the first real run.** List the processes whose rendered
   script, inputs or outputs your change can alter, and the scenario that executes each. That
   list is the plan; nothing else gets run.
2. **Ask before going over budget.** If the plan needs more runs than the tier's row lists,
   or more time than its budget, send the plan and its cost to the maintainer and wait. The
   same applies when a test result makes you want to add scenarios.
3. **Report early.** Say what you found after the stub suite and again after the first real
   run. Do not hold results until everything has finished.
4. **Do not fix what you were not asked to fix.** A defect that turns up along the way and is
   not caused by your change goes into the addendum of `AUDIT-2026-04-14.md` (what happens,
   where, how to reproduce it) and into your report. Fixing it is a separate decision.
5. **Mind what a script edit costs users.** Any edit inside a `script:` block, even a comment,
   makes a resumed run repeat that step and everything after it. Say in the commit message
   which steps a resumed run will repeat (SPECIFICATION.md, "Changing a process script").
6. **The QC report code is due to be replaced.** Do not write tests for it. If a change
   elsewhere could break it, run the `qc-report` scenario once and stop there.

### Which scenario runs which process

Scenario names are files in `test-resources/real-runs/scenarios/`; `a + b` means both are
passed. They are described in [section 6](#6-real-runs).

| Process (module) | Smallest scenario that executes it |
|---|---|
| `GET_STUDY_METADATA`, `GET_FILE` (pdc) | `pdc`, with an empty download cache ([note](#steps-that-a-cache-hides)). That downloads `.raw` files; the part of `GET_FILE` that extracts a Bruker archive runs only in `bruker-pdc + diann-2.3.0` |
| `MSCONVERT_MULTI_BATCH` (shown in logs as `MSCONVERT`: every MS-file path includes it under that name) | `pdc`, `local` or `local-batches`, with an empty mzML cache ([note](#steps-that-a-cache-hides)) |
| `MSCONVERT` itself (used only for a `.raw` Carafe input), `METADATA_TO_SKY_ANNOTATIONS` (only with `pdc.metadata_tsv`) | none; see [known gaps](#9-known-gaps) |
| `UNZIP_DIRECTORY` (shown in logs as `UNZIP_BRUKER_D`). Only an archive in a local directory reaches it; one from the PDC or Panorama is extracted by its download task | `bruker-unzip` (extraction only) |
| Anything that reads a Bruker `.d` directory: the DIA-NN steps, `BLIB_BUILD_LIBRARY`, `SKYLINE_IMPORT_MS_FILE` (which treats a directory differently from a file) | `bruker-pdc + diann-2.3.0`; add `copy-staging` for a change to how the directory is staged or linked |
| `DIANN_BUILD_LIB`, `DIANN_FIRST_PASS`, `DIANN_ASSEMBLE_LIBRARY`, `DIANN_SECOND_PASS`, `DIANN_SUMMARY`, `BLIB_BUILD_LIBRARY` (diann). Shown in logs as `diann_build_library:DIANN_FIRST_PASS`, `diann_search_and_summarise:DIANN_SECOND_PASS` and so on | `local`, once as it is (DIA-NN 1.8.1) and once `+ diann-2.3.0`: the two versions name the library and the report differently, and only on 2.3.0 is the result byte-identical to DIA-NN's own one-job MBR. Add the version's `diann-tolerances-pdc-*` modifier to leave calibration out, which is what a comparison of anything else wants |
| `DIANN_CALIBRATE` (shown in logs as `diann_calibrate_quant:DIANN_CALIBRATE`, and `diann_calibrate_subset:…` for the narrow-window search) | `local` with no tolerance set (all three files are calibrated); `local + diann-calibration-2` for the choice of the largest files; `gpf` for both calibrations in one run. Its fallback rounds (`DIANN_CALIBRATE_ROUND_2`, `_3`) run only when DIA-NN cannot calibrate a file, which no scenario's data does: the stub config `test-diann-calibration-fallback.config` and the parser test stand in |
| `ENCYCLOPEDIA_BLIB_TO_DLIB`, `ENCYCLOPEDIA_DLIB_TO_TSV` | `local + library-blib` |
| `ENCYCLOPEDIA_CARAFE_TSV_TO_DLIB` (Carafe's library converted for EncyclopeDIA) | `local + carafe + carafe-encyclopedia`. Slow: the searches that follow take about 30 minutes each |
| `ENCYCLOPEDIA_SEARCH_FILE`, `ENCYCLOPEDIA_CREATE_ELIB` | `local + encyclopedia`; with narrow-window data `gpf + gpf-encyclopedia` |
| The narrow-window (subset library) part of the DIA-NN branch: the first half of the search on the narrow-window files, the second on the files to be quantified | `gpf`, once as it is and once `+ diann-2.3.0` |
| A change to `DIANN_ASSEMBLE_LIBRARY` or `DIANN_SUMMARY` that could make them need an MS file | the scenario above that runs them, `+ copy-staging` |
| Run times, memory, or anything that depends on library size or file count | `pdc + pdc6-full-fasta` (six files, full FASTA), one workflow at a time |
| `CASCADIA_*`, `BLIB_BUILD_LIBRARY` (cascadia) | `cascadia` (`+ cascadia-gpu`) |
| `OSPREY_*` (`OSPREY_PREDICT_LIBRARY`, `OSPREY_SCORE`, `OSPREY_FIRST_PASS_FDR`, `OSPREY_RESCORE`, `OSPREY_SECOND_PASS_FDR`) | `local + osprey`; add `vendor-raw` for Osprey reading the `.raw` files (the symlink workaround for Thermo's reader), `one-file` for a run list of one, `library-blib` for a library of the user's (no prediction, no `--decoys-in-library`), `carafe-raw` for the tuning of the prediction models on a training file (`OSPREY_PREDICT_TRAINING_LIBRARY`, `OSPREY_TUNE_MODEL`, and `OSPREY_PREDICT_LIBRARY` with a tuned model), and `carafe-raw + vendor-raw` for the tuning reading a `.raw` file; add `carafe-gpu` for the GPU image and its container options in those three steps. Run with `NFDIA_TEST_CPUS=16 NFDIA_TEST_MEMORY=16.GB`, or the machine caps cut the steps down |
| `CARAFE`, `CARAFE_DIANN_SEARCH` (shown in logs as `carafe:DIANN_SEARCH`) | `local + carafe` for the CPU image; `+ carafe-gpu` for the GPU image and the container's GPU options (minutes instead of 20 to 30, so use it when the machine has a GPU and the change is not about the CPU image); `+ carafe-gpu + skip-skyline + apptainer` for the Apptainer options. See [Carafe and GPUs](#carafe-and-gpus) |
| `SKYLINE_ADD_LIB`, `SKYLINE_IMPORT_MS_FILE`, `SKYLINE_MERGE_RESULTS`, `SKYLINE_RUN_REPORTS` | `local` |
| `SKYLINE_EXPORT_QUANT_REPORT`, `WRITE_QUANT_TABLES` (the quantity tables) | Every scenario that makes a document; `local no-search` is the quickest. `local-batches no-search` gives the second step two reports |
| The options `SKYLINE_MERGE_RESULTS` gives Skyline for associating peptides with proteins or genes (`skyline.group_by_gene`, `skyline.protein_parsimony`, `skyline.group_proteins`) | `local + no-search + group-by-gene` for the gene option on its own; add `qc-report` to see that the QC step reads the document it is given. For any other combination, set the three parameters in a config of your own on top of `local + no-search` and keep `skyline.fasta` from `group-by-gene.config`: only that FASTA has proteins that share a gene name. The stub configs `test-skyline-group-by-gene.config` and `test-skyline-protein-association.config` check which options reach the command, not what Skyline does with them |
| `SKYLINE_ANNOTATE_DOCUMENT`, `ANNOTATION_TSV_TO_CSV` | `local + metadata`, or `pdc` |
| Anything that could behave differently with a single MS file: a step that takes every file's result (`DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY`, `ENCYCLOPEDIA_CREATE_ELIB`, `CASCADIA_COMBINE_SSL_FILES`, `SKYLINE_MERGE_RESULTS`), or code that reads a `path` input which is a list with several files and a single path with one | `local + one-file`, once as it is and once `+ diann-2.3.0`; `+ encyclopedia` or `+ no-search` for those branches. For the narrow-window search, `gpf` with a glob for one file in each input; for Cascadia, `cascadia + cascadia-gpu` with a glob for one of the two files. See [the notes](#one-ms-file) |
| `VALIDATE_REPLICATE_METADATA` | `local + metadata`. `local + metadata-damaged` for its repairs (the annotations must equal those of `local + metadata`); `dotted-names` for replicate names with a dot in them; `local + metadata-duplicate-column` for a file it must refuse (that run is expected to fail there). `local-batches + diann-2.3.0 + metadata` for the batch form of the MS file list (349 s cold, 2026-12-04: both batch documents annotated). The program itself is tested in its own repository, `nf-skyline-dia-ms-metadata-validate`; these runs test that the workflow gives it what it needs and that the later steps accept what it writes |
| `PANORAMA_PUBLIC_GET_FILE`, and `PANORAMA_GET_FILE` fetching the replicate metadata (shown in logs as `PANORAMA_PUBLIC_GET_REPLICATE_METADATA` and `PANORAMA_GET_REPLICATE_METADATA`) | `local + metadata-panorama-public`, `local + metadata-panorama-auth`. Both are expected to fail at `VALIDATE_REPLICATE_METADATA`, after the download; see [known gaps](#9-known-gaps) |
| `SKYLINE_MINIMIZE_DOCUMENT` | `local + metadata + minimize` |
| Per-batch documents | `pdc + pdc-batches`, or `local-batches` |
| `PANORAMA_PUBLIC_GET_MS_FILE_LIST`, `PANORAMA_PUBLIC_GET_MS_FILE` | `panorama-public` (one file), or `gpf`. Both download `.raw` files; the part that extracts a Bruker archive has no real run (see [known gaps](#9-known-gaps)) |
| `PANORAMA_GET_MS_FILE_LIST`, `PANORAMA_GET_MS_FILE` | `panorama-auth`; the same holds |
| `PANORAMA_GET_FILE` (shown in logs under an alias, here `PANORAMA_GET_SPECTRAL_LIBRARY`) | `gpf + gpf-encyclopedia` (it downloads the library) |
| QC report: `MERGE_REPORTS`, `FILTER_IMPUTE_NORMALIZE`, `GENERATE_QC_QMD`, `RENDER_QC_REPORT` | `local + qc-report`. The other QC processes (batch report, table export, gene reports) are not run by any scenario. |
| A user-supplied Skyline template; `skyline.skip` | `local + template`; `local + skip-skyline` |
| `CALCULATE_MD5`, `WRITE_FILE_STATS`, run details | any scenario |
| The container options in `conf/base.config` (which engine and profile gets which option), or anything else that differs between Docker and Apptainer | `local` under Docker, which must match `main`, and `local + apptainer` with an empty mzML cache, which must match the same Docker run of `main`; add `metadata + minimize` if the annotate or minimize step is involved. See [Apptainer](#apptainer) |
| `UPLOAD_FILE`, `IMPORT_SKYLINE`, `PANORAMA_GET_SKYR_FILE`, the AWS steps | none; see [known gaps](#9-known-gaps) |

## 3. Setup

Needed for everything: `git`, Nextflow, a Java it runs on, Python 3 with PyYAML.
Needed for real runs as well: Docker, `curl`, `zip`, `unzip`, and the usual GNU tools
(`awk`, `sed`, `md5sum`, `sha256sum`).

Nothing in this guide sends personal details anywhere, and nothing should: do not put the
maintainer's or your own name, email address or project names into a request to an outside
service. UniProt asks automated clients to identify themselves with a contact address; the
download here is one small request and deliberately sends none.

```bash
# Java: Nextflow 24.10 (the oldest version CI tests) does not run on Java newer than 22.
# CI pins Java 21, which every version in the matrix supports. Use the same.
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64     # wherever a JDK 21 is installed

# Nextflow: any launcher will do; NXF_VER picks the version a command runs.
curl -s https://get.nextflow.io | bash                  # then put ./nextflow on PATH

# Real runs only: where the test cache lives (section 6), and a shorthand used below.
export NFDIA_TEST_HOME="$HOME/nf-skyline-dia-ms-test"
R=test-resources/real-runs
```

With Java 25, `NXF_VER=24.10.5 nextflow run ...` stops with `Project config file is
malformed`, and `.nextflow.log` shows `Unsupported class file major version 69`. Commands in this guide are run from the root of
the repository unless they say otherwise.

## 4. Stub tests

### One config

```bash
export NXF_SECRETS_FILE=/tmp/nf-stub-secrets.json
printf '[{"name": "PANORAMA_API_KEY", "value": "ci-stub-not-a-real-key"}]\n' > "$NXF_SECRETS_FILE"
chmod 600 "$NXF_SECRETS_FILE"

nextflow run . -stub-run -c test-resources/test-diann.config -c test-resources/ci.config
rm -rf work .nextflow .nextflow.log* results reports .nf-cache      # clean up afterwards
```

- **`-c test-resources/ci.config` always goes last.** It turns Docker off, lifts the CPU
  check that would reject `cpus 8` tasks on a small machine, and moves the two cache
  directories off `/data`.
- **The secrets file is isolated on purpose.** Nextflow will not start a task that declares
  `secret 'PANORAMA_API_KEY'` unless the secret exists, even in a stub run. Pointing
  `NXF_SECRETS_FILE` at a throw-away file supplies a placeholder without touching your real
  secrets.
- A stub run takes about 10 seconds. Nextflow 26.04 rejects booleans given on the command
  line (`--slack.enabled true` arrives as a string); set them in an extra `-c` file.

### The whole suite, as CI runs it

`.github/workflows/push-stub-run.yml` is the suite: 81 positive configs (each followed by the
upload-manifest check and the [stub-expectations](#stub-expectations) check), 41 negative
cases that must fail with a given message (two of them must also *not* print or log a given
text, and each has a 15 minute limit), 3 Slack cases that must succeed with a given
warning, and two checks that are scripts (the [resource-caps check](#the-resource-caps-check)
and the [join check](#the-join-check)), all on Nextflow 24.10.5,
25.10.4 and 26.04.6, plus the quoting check and the calibration-parser test. That is 383 jobs.

```bash
test-resources/run-stub-suite.py                      # everything: all three versions
test-resources/run-stub-suite.py --versions 25.10.4   # one version, while iterating
test-resources/run-stub-suite.py --only pdc --only batch --keep-failed
```

The script reads the job list from the CI file, so it cannot drift from CI, and gives each
job what CI gives it: the placeholder `PANORAMA_API_KEY` for the positive jobs only, the
Slack secret for the Slack jobs. Each job runs in its own copy of the working tree with its
own secrets file, so nothing lands in your working tree and your real secrets are not read.
`--jobs N` sets how many run at once (default: half the CPUs, at most 6). `--keep-failed`
keeps the copy of a failed job, with `nextflow.out` and `.nextflow.log` in it. The exit
status is 0 only when every job passed.

Two differences from CI, both deliberate: the copy includes uncommitted and untracked files,
because those are what you are testing (so a file you forgot to `git add` passes here and
fails in CI: check `git status` before pushing), and Java is whatever `JAVA_HOME` points to.

Measured: 184 jobs, 0 failed, 8.9 minutes at 6 jobs at a time on an otherwise idle
machine (the suite as it was on 2026-11-27; the 193 jobs of 2026-11-28 took 9.6 minutes
with a few other stub runs beside them); 16.4 minutes (the suite then had 181 jobs) while
two real workflows were running beside it; 21.7 minutes for the 275 jobs of 2026-12-04, with
one or two real workflows beside them for most of that time; 26.0 minutes for the 293 jobs of 2026-12-06 at 4 jobs at a time, beside one real workflow; 22.2 minutes for the 305 jobs of 2026-12-07 with nothing else running. One version alone takes about a third of that. A job that produces no result in
15 minutes is counted as failed.

**Before committing a tier 1 change or higher, run the whole suite, all three versions.**
The versions do differ (which handlers fire on a startup error, for one), so a pass on one
is not evidence for the others.

### When a stub job fails for outside reasons

Re-run the job before debugging it if you see one of these:

- `Error during download of plugin nf-amazon` (or `nf-schema`): a plugin download failed.
- `Can't stage file https://github.com/mriffle/nf-skyline-dia-ms/raw/main/resources/template.sky.zip`:
  the default Skyline template is fetched from GitHub at run time, in stub runs too. GitHub
  returned 504 for it for about 15 minutes on 2026-11-27 (audit item R19).

A negative job that prints a different error from the one it expects is not on this list, and
re-running it proves nothing. That was a defect in the workflow once (audit item R20, fixed
on 2026-11-28): a check inside a channel fired when a run was aborted at startup, and its
message could replace the real one. It passed on an idle 12-CPU machine and failed on the
4-CPU CI runners. To see such a race locally, give the job four CPUs and competition for
them: run eight copies at once under `taskset -c 0-3`, each in its own copy of the tree, and
look in `.nextflow.log` as well as at the console, because Nextflow 25 and later print only
the first error they log. SPECIFICATION.md, "Checks inside channels", has the rule that
prevents it.

### Adding or changing a stub config

- A new branch, option or regression case gets a config in `test-resources/` **and** an entry
  in the matrix in `push-stub-run.yml`; the suite script picks it up from there. Negative
  cases go under `negative-stub-run` with the message they must print.
- A config that uploads to Panorama needs an expected manifest. Generate it, then read it:

  ```bash
  nextflow run . -stub-run -c test-resources/<config> -c test-resources/ci.config
  test-resources/check-upload-manifest.sh <config> --update
  git status --short test-resources/expected/ && git diff test-resources/expected/
  ```
  (a new manifest is untracked, so `git diff` alone shows nothing: open the file)
- A stub block is part of the test. If a process gains an output, its stub must create it;
  if a step renames a file, the stub must do the same renaming, or the suite stops testing
  the names (see `BLIB_BUILD_LIBRARY` and the two Skyline stubs that fail on a collision).
- A config whose point is *how often* a step runs, or *what reaches* a step's command line,
  needs an expectations file; see the next section.

### Stub expectations

A positive job proves that the run exits 0 and that the upload plan is the expected one. It
does not show that a step ran the expected number of times, that a step did not run, or that
a value reached every command that needs it.
`test-resources/check-stub-expectations.py <config>` checks those things against
`test-resources/expected/<config-basename>.stub-checks.tsv`. A config without that file is
skipped. CI and `run-stub-suite.py` run it after every positive config.

```bash
nextflow run . -stub-run -c test-resources/test-diann-fixed-tolerances.config -c test-resources/ci.config
test-resources/check-stub-expectations.py test-diann-fixed-tolerances.config
```

One check per line, tab-separated (the script's header describes each kind):

| Check | Passes when |
|---|---|
| `tasks  <process>  <n>` | exactly `n` tasks of that process ran. The process is named as the trace shows it or by any trailing part after a `:` (`DIANN_CALIBRATE`, `diann_calibrate_quant:DIANN_CALIBRATE`) |
| `trace  <process>  <column>=<value>` | every task of that process has that value in that trace column (the config must list the column in `trace.fields`) |
| `script-contains` / `script-lacks  <process>  <text>` | the rendered stub script (`work/<hash>/.command.sh`) of every task, or of none, contains the text |
| `log-contains` / `log-lacks  <glob>  <text>` | every published file matching the glob, or none, contains the text |
| `file` / `no-file  <glob>` | a published file matches the glob, or none does |

What makes the text checks possible: **every DIA-NN stub writes the parameter string it was
given into its stub log** (`diann_params: --qvalue 0.01 --mass-acc 15 …`). A new DIA-NN
process must do the same. `script-contains` reads the same text from the task's rendered script instead; it is the one
to use if two steps ever publish a log of the same name to the same directory, because the
published copy is then whichever was written last (no DIA-NN step does that now: each has
its own directory or its own file names). The two names-only steps also write the
sorted list of MS file names they were given (`ms_file_names: a.mzML | b.mzML`).

The `WRITE_QUANT_TABLES` stub writes one `quant_report: <file name>` line per Skyline report
it was given, so a check can show that every document of a run with batches reached the one
step that writes the quantity tables (`test-document-name-spaces-batch.config`).

The `SKYLINE_MERGE_RESULTS` stub does the same for the options that tell Skyline how to
associate peptides with proteins or genes (`skyline_associate_proteins_args: …`; with the
default settings it holds the one option that leaves the association as it is). Script and stub take the string from one function,
`skyline_associate_proteins_args()` in `modules/skyline.nf`, so a `script-contains` check on
that step shows what a real run would put on the command line.

A third thing a stub tests here is the hand-off of file names between DIA-NN steps: the stub
of the per-file search writes `<MS file name>.quant`, as DIA-NN does; the stubs of
`DIANN_ASSEMBLE_LIBRARY` and `DIANN_SUMMARY` run the same check for those files as the real
scripts and fail if one is missing; and the `DIANN_SUMMARY` stub chooses its output names
from the type of the library file it is handed, as the real script does.

Things a stub can stand in for, and how:

- **A file DIA-NN cannot calibrate.** The `DIANN_CALIBRATE` stub records a file whose name
  contains `nocal` as unusable (`test-resources/calibration-fallback-window/`,
  `calibration-nocal-window/`). Every other file "calibrates" to 14.6 / 4.3 / 7, which the
  workflow rounds to 15 / 4.5 / 7.
- **A calibration task that fails.** The same stub exits 1 for a file whose name contains
  `calfail` (`test-resources/calibration-failure-window/`).
  `test-diann-calibration-failure-ignored.config` ignores that failure and checks that no
  search task follows.
- **A Panorama folder with files in it.** No server is asked in a stub run, so a Panorama
  listing is empty, and a stub config could not get past it. A Panorama Public folder whose
  URL contains `stub-listing` is the exception: the stub of `PANORAMA_PUBLIC_GET_MS_FILE_LIST`
  then names two files of each type (`stub_listed_1.raw`, `.mzML`, `.d.zip`, and `_2`), and
  the glob picks among them as it does in a real run. `test-diann-panorama-dzip.config` and
  `test-diann-dzip-local-and-panorama.config` use it to reach the download step and what
  `get_ms_files` does with a Bruker archive that the download has already extracted. The
  authenticated listing has no stub block at all, so only the public one can do this.
- **File sizes.** Calibration takes the largest files. msconvert's stub writes empty mzML
  files, so configs that start from `.raw` cannot test the ordering; the mzML fixtures in
  `test-resources/calibration-window/` and the two `.d` directories in `ddir-window/` differ
  in size on purpose.

### The calibration-parser test

```bash
test-resources/check-calibration-parser.sh
```

It runs the log parser of `DIANN_CALIBRATE` (`modules/diann_calibration_parser.sh`) on the
saved logs in `test-resources/diann-logs/` and takes a second. Run it after touching the
parser. When DIA-NN's log wording is checked for another version or instrument, add that log
there and a line to the script.

### The resource-caps check

```bash
test-resources/check-resource-caps.sh          # NXF_VER picks the Nextflow version
```

It makes ten stub runs **without** `ci.config`, each setting the resource caps another way
(nothing, `params.max_*` at the top level of a `-c` file, inside `profiles.standard`, on the
command line, `process.resourceLimits` in a `-c` file, and the `slurm` and `aws` profiles
with a local executor), and reads from the trace what `DIANN_BUILD_LIB`, which asks for 32
CPUs and 60 GB, was given. It also checks that the low-cap warning appears exactly when a
cap is below the default. `ci.config` cannot be used here, and no ordinary stub config can
test this, because both set `process.resourceLimits` themselves. Run it after touching
`conf/base.config`, the profiles, or the `max_*` parameters. About two minutes on an idle
machine. `KEEP=1` keeps the launch directories.

On Nextflow 26.04 the case that gives `--max_cpus` on the command line is skipped: 26.04
passes command-line values on as strings and the schema rejects a number given that way
(audit item R24), as it does the booleans mentioned above.

### The join check

```bash
test-resources/check-join-or-fail.sh           # NXF_VER picks the Nextflow version
```

It tests `join_or_fail()` (`modules/utils.nf`), the join the workflow uses where every key
must be on both sides, on a small pipeline of its own (`test-resources/join-or-fail/`): the
matched rows are the ones Nextflow's `join` emits; a key on one side only, and a duplicate
key, stop a healthy run; keys without a partner on both sides are all named in one error,
each with its side (audit item R77); and when the run is stopping for another reason (an error raised
in a channel, a task that fails under `terminate`, one that fails under `finish`) no
`Join mismatch` is printed or logged (audit item R23). `NEXTFLOW_JOIN=1` runs the last three
with Nextflow's own `join(failOnMismatch: true)` and expects the mismatch: that is how the
test is known to fail on the old behaviour. Run it after touching `join_or_fail()`,
`run_is_stopping()` or one of the five joins that use them, and when a Nextflow version is
added to the matrix. No Docker and no stub mode; about a minute.

### A run that fails must end

`test-diann-search-task-failure.config` is a negative case for it: a per-file search task
fails with Skyline on, and the run must end with that error and no `Join mismatch`. The
default error strategy is `terminate` because a run that fails under `finish` can stay alive
for ever (audit item R46, a Nextflow defect), and nothing in the suite can show that a
strategy never hangs: under `finish` this case hung in about one run in four once the
`Join mismatch` was gone, and never while it was there. So do not change the strategy in
`conf/base.config` on the strength of a green suite. A run that hangs in a negative job is
stopped by the job's time limit
(`run-stub-suite.py` counts a job with no result in 15 minutes as failed).

### Docs

```bash
python3 -m venv /tmp/docs-venv && /tmp/docs-venv/bin/pip install -q -r docs/requirements.txt
/tmp/docs-venv/bin/sphinx-build -q -b html docs/source /tmp/docs-html
```

It should print nothing. Measured: 15 seconds including the install.

### The config GUI

A change to a parameter, a default, or which processes run is a two-repository change. In
`nf-skyline-dia-ms-config-gui`: copy `nextflow_schema.json` across by hand (the
`update-schema` script fetches from GitHub `main`, so it does not see uncommitted work), then

```bash
npm run regen-schema && npm run typecheck && npm test
```

Its coverage test fails if a schema parameter is unaccounted for. The diagram logic in
`src/workflow/computeWorkflowGraph.ts` is mirrored by hand and nothing checks it. Measured:
`npm test`, 718 tests (2026-12-04), 20 seconds. That repository's `CLAUDE.md` is the authority.

## 5. The quoting check

```bash
python3 test-resources/check-script-quoting.py
```

It takes a second, needs nothing installed, and is the only automated check that looks inside
`script:` blocks. Run it after touching any process. It checks two rules: a `path` input is
never written inside quotes (`"${fasta}"` is wrong, `${fasta}` or `"${fasta.name}"` is
right), and a name derived from an input is never written bare (`"${x.baseName}.ssl"`). A
line that is correct for a reason the script cannot see is exempted with a trailing
`# quoting-ok`. It says nothing about whether the command is otherwise right.

## 6. Real runs

Everything for real runs is in `test-resources/real-runs/`:

| File | Purpose |
|---|---|
| `test-data.sh` | builds and verifies the test cache |
| `machine.config` | resource limits and cache directories, read from the environment |
| `scenarios/*.config` | one file per scenario or modifier |
| `run-case.sh` | runs one case in a "lane" and files its results |
| `summarize-run.sh` | reduces a run to small text files (called by `run-case.sh`) |
| `compare-runs.sh` | compares two summaries |

### The test cache

Test data is never committed. It lives in one directory, `$NFDIA_TEST_HOME`, which must be
outside every git repository and outside `/tmp` (the script refuses otherwise):

```
$NFDIA_TEST_HOME/
  MANIFEST.sha256      checksum of every file under data/
  IMAGES.*.tsv         the container images pulled, with digests
  data/                inputs: fasta/ skyr/ metadata/ raw/ raw-batches/ lib/ mzml/ mzml-short/ mzml-dotted/ bruker-synthetic/
                       and, only after `test-data.sh bruker`, bruker-real/
  bruker-pdc-metadata.tsv   written by `test-data.sh bruker-serve` for the bruker-pdc scenario
  nf-cache/panorama/   the workflow's download cache (panorama_cache_directory)
  nf-cache/mzml/       the workflow's mzML cache (mzml_cache_directory)
  runs/<lane>/         launch directories: work/, .nextflow/  (disposable)
  apptainer/           images converted for Apptainer, only after an `apptainer` scenario  (disposable)
  out/<case>/          what each run produced, and its summary  (disposable)
  code/                worktrees of other commits, for comparisons
```

**Check the space first:**

```bash
test-resources/real-runs/test-data.sh check
```

It prints free space on the cache's file system and in Docker's image store, the CPU and
memory, the Java and Docker versions, and whether Docker can use a GPU. What is needed:

| For | Test cache | Docker images |
|---|---|---|
| The core set | 3.3 GB | 13.5 GB |
| Every scenario in this guide | 12.3 GB, and 3.0 GB more for the real Bruker archives of `bruker-pdc` | 33.8 GB (6.8 GB of it the Carafe GPU image) |
| Each lane, while in use | about 1 GB per cold run, growing with each resumed case | |

If there is room, build the cache as below and leave it in place: the next reader verifies it
with one command instead of downloading again. If there is not, see
[no room for a cache](#no-room-for-a-cache).

**Build it** (in this order; the later steps cut their inputs from what the first run made):

```bash
R=test-resources/real-runs
$R/test-data.sh fetch                 # FASTA, report templates, metadata tables.   3 s
$R/test-data.sh images core           # or `all`. Pulls and records digests.        see below
$R/run-case.sh a pdc-181 . pdc        # first real run: downloads and converts the raw files. 13 min
$R/test-data.sh local-raw             # copy the raw files to data/raw for the local scenarios
$R/test-data.sh keep-lib pdc-181      # keep that run's .blib as the library for other scenarios,
                                      # and write the FASTA with shared gene names from it
$R/test-data.sh derived               # short mzML files, Carafe input, synthetic .d.zip.   11 s
$R/test-data.sh verify                # check everything against MANIFEST.sha256
```

Only for the `bruker-pdc` scenario, and only when a change needs it:

```bash
$R/test-data.sh bruker                # one real diaPASEF archive from PRIDE, and a second made from it.  20 min
```

`images all` took 12 minutes to pull the 10.3 GB that was missing here; the Cascadia image
alone is 9.3 GB and the Carafe GPU image 6.8 GB, so use `images core` unless you need Cascadia or Carafe.

**Where each piece comes from:**

| Data | Source | Size | Check |
|---|---|---|---|
| Three Thermo raw files, human pancreas DIA (`data/raw`, `nf-cache/panorama`) | PDC study [PDC000504](https://pdc.cancer.gov/pdc/study/PDC000504) (CPTAC PDAC BioTExt proteome). There is no fixed URL: the workflow asks the PDC for signed links (`pdc.study_id = 'PDC000504'`, `pdc.n_raw_files = 3`) and checks each file against the MD5 the PDC reports. | 943 MB | MD5 below |
| mzML of those files (`nf-cache/mzml`) | made by the workflow's msconvert step (no demultiplexing, `simAsSpectra`) | 1.05 GB | not fixed |
| Human Swiss-Prot FASTA (`data/fasta/human_sp_full.fasta`) | `https://rest.uniprot.org/uniprotkb/stream?query=(organism_id:9606)+AND+(reviewed:true)&format=fasta` | 13.7 MB, 20,429 entries | changes with every UniProt release; for release 2026_04 (4 November 2026) the SHA-256 was `13852e174364bf1c705206c38eacae57210f5bca9955f05be6b4ff48f727d37b` |
| Reduced FASTA (`human_sp_q4.fasta`) | every fourth entry of the above (`awk '/^>/{n++} n%4==1'`) | 3.4 MB, 5,108 entries | follows the above; `d36308f8f893928bc1becc6adaadae11b6381e9bbd4a4395a85da408446fb5e5` for 2026_04 |
| `precursor_quality.skyr`, `replicate_quality.skyr` (`data/skyr`) | `https://raw.githubusercontent.com/ajmaurais/DIA_QC_report/8604660754c01d0b081c7798d828564ea9a5b8b4/resources/` (pinned to a commit; the workflow's own QC defaults point at the same files on `master`) | 1.1 kB, 0.3 kB | SHA-256 `6729768739e30276e71356021b59f576b31b831adac74de831ec17bad43c7de0` and `de0eb34ac14bff1ecef8021b9e0cd334bef6d99e4cb3061a63cd7c62302c2b43` |
| Replicate metadata and PDC batch table (`data/metadata`) | written by `test-data.sh fetch` (`test-data.sh metadata` rewrites the metadata tables alone). Four metadata tables: the plain one; `replicate_metadata_damaged.csv`, the same content with everything the metadata validator repairs; `replicate_metadata_duplicate_column.tsv`, which it must refuse; `replicate_metadata_dotted.tsv` for `data/mzml-dotted` | under 1 kB | |
| Library for EncyclopeDIA, no-search and `library-blib` (`data/lib/final_diann_lib.blib`) | the `.blib` published by the `pdc` (or `local`) DIA-NN run | 4.9 MB | differs per run |
| FASTA in which proteins share a gene name (`data/fasta/human_sp_q4_shared_genes.fasta`), for `group-by-gene` | written by `test-data.sh keep-lib` (`test-data.sh gene-fasta` rewrites it alone) from the reduced FASTA and the kept library: the 14 entries with the most peptides in the library are taken, most first. Entries 1 to 8 become two overlapping fragments with one gene name (the entry keeps the first 70% of its sequence, a new `tr|` entry gets the last 60%); 9 and 10 gain a `tr|` entry that holds the second half of the sequence; 11 and 12 become contaminant-style entries with no accession and the gene name `Crap`; 13 becomes a contaminant-style entry that carries the gene name of 14 | 3.5 MB, 5,118 entries | follows the reduced FASTA and the kept library |
| Two mzML files cut to four minutes (`data/mzml-short`) | cut from the cached mzML with msconvert, `--filter "scanTime [2400,2640]"` | 24 MB each | not fixed |
| The same two files under names with a dot in them (`data/mzml-dotted`: `PDA_NAT_curls_0.5ug.mzML`, `PDA_NAT_bulk_1.5ug.mzML`) | hard links made by `test-data.sh derived` | no extra space | |
| Carafe input (`data/mzml/carafe_input.mzML`) | a copy of one cached mzML | 302 MB | |
| Synthetic Bruker archives (`data/bruker-synthetic`) | made by `test-data.sh derived`; no spectra in them | under 1 kB | |
| One real Bruker archive, timsTOF Pro 2, diaPASEF, human cells (`data/bruker-real/C1DIA_Slot1-1_1_3174.d.zip`) | PRIDE project [PXD034557](https://www.ebi.ac.uk/pride/archive/projects/PXD034557), `https://ftp.pride.ebi.ac.uk/pride/data/archive/2023/04/PXD034557/C1DIA_Slot1-1_1_3174.d.zip`; fetched by `test-data.sh bruker`. The server sent 1.3 MB/s and cut the first attempt short, so the script resumes | 1.52 GB (1,523,433,238 bytes); the `.d` directory in it is 1.72 GB | MD5 `9578d3b46fee8de9ba5d0d167b43643c` (computed after download on 2026-12-06; the script checks it) |
| The same run under a second name (`C1DIA_copy_Slot1-1_1_3175.d.zip`) | made by `test-data.sh bruker` from the archive above, because a DIA-NN search needs two files. The two "replicates" are therefore identical | 1.52 GB | not fixed |
| Narrow-window (GPF) and wide-window raw files, human CSF, Exploris 480 | Panorama Public, project "MacCoss - Stellar highly multiplex fluid assays" (ProteomeXchange PXD065471). Folders `…/%40files/RawFiles/Exploris_CSF_GPF_DIA/` (6 files) and `…/Exploris_CSF_DIA_MMCC/` (the 3 `_N01_` files). Full URLs are in `scenarios/gpf.config`; the workflow downloads them. | 2.30 GB + 1.52 GB | sizes below |
| Chromatogram library of that project (`Exp_CSF_GPF_A.elib`) | same project, `…/RawFiles/DBsearchFiles/`; downloaded by the workflow in `gpf-encyclopedia` | 33.8 MB | |
| Default Skyline template | `resources/template.sky.zip` in this repository, fetched by the workflow from GitHub `main` at run time | 9 kB | |

PDC files (`pdc.n_raw_files = 3` takes the first three of the study's 84; a study's file list
can change, in which case `test-data.sh local-raw` will say a file is missing):

| File | Bytes | MD5 (as reported by the PDC) |
|---|---|---|
| `CPTAC_PDA_BioTEXT_DIA_JHU_C3L-02956_NAT_curls.raw` | 336,027,089 | `611ec11db586f0b9a381eeab5af4aa7e` |
| `CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02754_NAT_bulk.raw` | 263,778,603 | `b6aac52f523485793264b9587f7de8c6` |
| `CPTAC_PDA_BioTEXT_DIA_JHU_C3N-02996_Stroma_Tumor_curls.raw` | 343,206,489 | `b78dac8874eb091fd4183ecec6248545` |

Panorama Public files (sizes as the server lists them; MD5 computed after download on
2026-11-27, since Panorama publishes none):

| File | Bytes | MD5 |
|---|---|---|
| `Dora_05022024_neo_150uID_15cm_npCSF_30mGPF_A_400-500_13.raw` | 315,594,802 | `e3ff3c0bbdd4347a9f0d902f24cdf4f2` |
| `…30mGPF_A_500-600_14.raw` | 386,843,607 | `0534ae0c51d6dc354a0137d6090a1b0b` |
| `…30mGPF_A_600-700_15.raw` | 436,404,931 | `04ea05c6d957288fbedb9e8b2845ca31` |
| `…30mGPF_A_700-800_16.raw` | 428,178,313 | `f4a51f70c10f32d668fef2975f9797d7` |
| `…30mGPF_A_800-900_17.raw` | 391,237,131 | `9780d70ced72fa8faf9541512c70a0b1` |
| `…30mGPF_A_900-1000_18.raw` | 341,812,268 | `dbe5550435214b24b1397a8e1ae1ba2b` |
| `Dora_05022024_neo_150uID_15cm_npCSF_MMCC_N01_63.raw` | 529,309,648 | `c9c1d3dcab79256bc66768c5f0b5f4cb` |
| `…MMCC_N01_78.raw` | 504,704,903 | `76b343abe17405d458b020f245e8341b` |
| `…MMCC_N01_93.raw` | 487,359,918 | `312f69a1c5bbcf289a27f78156ef0bbf` |

Panorama answers an anonymous `HEAD` request with 401 although `GET` works, so a tool that
probes with `HEAD` will wrongly report these files as private.

`MANIFEST.sha256` in the cache has the SHA-256 of every file under `data/`, including the
ones whose content is not fixed, as they were when the cache was built. `test-data.sh verify`
checks `data/` against it and the raw files in `nf-cache/panorama` against the MD5 values
above (8 seconds). Run it before trusting a cache you did not build, and run
`test-data.sh manifest` after deliberately changing something in `data/`. `verify` exits
non-zero when anything fails to match or a file under `data/` is not in the manifest.

**Container images** stay in Docker's own store once pulled; `IMAGES.core.tsv` and
`IMAGES.all.tsv` record the digest of each as pulled. To tell whether a tag has moved since,
compare with `docker image inspect --format '{{index .RepoDigests 0}}' <image>`. The DIA-NN
2.3.0 image's tag states that pulling it accepts the DIA-NN license. As pulled on 2026-11-27
(`core` is the first six and the last):

| Image | Size | Digest (`sha256:`) |
|---|---|---|
| `ubuntu:22.04` | 0.08 GB | `4f838adc7181d9039ac795a7d0aba05a9bd9ecd480d294483169c5def983b64d` |
| `quay.io/protio/pwiz-skyline-i-agree-to-the-vendor-licenses:3.0.26120-bb3c999-fixed` | 6.13 GB | `60faa36768c654c2019f1f4cb2809a47c30dc9bb7ef8c87fbca449d57b15ecee` |
| `quay.io/protio/diann:1.8.1` | 0.62 GB | `2fde53d98c7e961a05ef99a869a61e46cc8349bc90aeda1e0396a31edb41d706` |
| `quay.io/mauraisa/diann:I_agree_to_the_DiaNN_2.3.0_license` | 2.20 GB | `905cba1a3d29067756c381081d3ee90a8a3da657607ec8b445436cf036065cff` |
| `quay.io/mauraisa/pdc_client:2.3.3` | 0.17 GB | `9fd093308407656ee70cb4b8aca2086b6531cfa0cd61ee83065312c7cc5f71c8` |
| `quay.io/mauraisa/dia_qc_report:2.7.0` | 4.29 GB | `d5329a46b5cbefdc66b0fd2fd37803269deab90f9569b68bc4cff7aad6ac325a` |
| `quay.io/protio/encyclopedia:2.12.30-2` | 0.51 GB | `6376f6a4b86804e3372615876592da1e418c6db81c42caba8f46bdda8ac0541c` |
| `quay.io/protio/encyclopedia:3.0.0-MRIFFLE` | 0.51 GB | `bc081c7ba6707bf825fe1d522e1f3a7f833fb5e61b477840103ca99062804011` |
| `quay.io/protio/panorama-client:1.1.1` | 0.55 GB | `a6503c19577d038372da7159b014b5edd8737c20f1309693c0502405c5c41e0b` |
| `quay.io/protio/bibliospec-linux:3.0` | 0.09 GB | `a62bdb92701ff789bc32e08e4d9d5345c42b094b0740ae4ce51d7bb5a80f648e` |
| `quay.io/protio/carafe:2.2.0` | 2.38 GB | `5a1c5042d616f46c284b3c58158a8c342ff014aed75b7a7c3cfb8d042de3de9c` (2026-12-04) |
| `quay.io/protio/carafe:2.2.0-gpu` | 6.76 GB | `0bbc489d75728e62dc8b91150878c8c86352fb093257963b0183db7d34cded09` (2026-12-04) |
| `quay.io/protio/cascadia:0.0.8` | 9.27 GB | `5fd4010e0cdd57208cbc56a6dbe523c88585fedd7e2a86cdcd59065bacf911be` |
| `quay.io/protio/cascadia-utils:0.0.4` | 0.28 GB | `7b1dffe956d34cb15e295adfc3d064d16b9f152851fff3427b63c8fa881a8a5e` |
| `quay.io/protio/nf-skyline-dia-ms-metadata-validate:0.1.0` | 0.13 GB | `98e974df3d8769e3aa8998237dbddd6513d53477c32b9943206e4627ef316837` (pulled 2026-12-04, the day it was released) |

#### No room for a cache

With less than about 20 GB free, do not build a durable cache. Put `NFDIA_TEST_HOME` on
whatever file system has room for one session, run only the core set, and remove everything
afterwards:

```bash
export NFDIA_TEST_HOME=/some/disk/with/room/nf-skyline-dia-ms-test
# ... fetch, images core, run, compare ...
git worktree remove "$NFDIA_TEST_HOME/code/main"       # if you made one (section 7)
docker run --rm -v "${NFDIA_TEST_HOME:?}:/t" ubuntu:22.04 rm -rf /t/runs /t/out /t/nf-cache /t/data
docker image rm quay.io/protio/pwiz-skyline-i-agree-to-the-vendor-licenses:3.0.26120-bb3c999-fixed   # 6 GB, if it must go
```

Everything can be fetched again from the sources in the table. Skip Cascadia (a 9.3 GB image)
and the GPF scenarios (3.8 GB of raw files) unless your change is in those branches.

### How a real run is launched

```bash
test-resources/real-runs/run-case.sh <lane> <case> <code-dir> <scenario>... [-- nextflow args]

test-resources/real-runs/run-case.sh a local-181 . local
test-resources/real-runs/run-case.sh b local-230 . local diann-2.3.0 metadata minimize
```

- **Lane**: a launch directory, `$NFDIA_TEST_HOME/runs/<lane>`. Every case in a lane runs with
  `-resume`, so a case repeats only the steps that differ from the cases before it. A second
  case in a warm lane takes one to five minutes instead of thirteen. One case at a time per
  lane; the script refuses a lane that is in use. `NFDIA_NO_RESUME=1` runs without `-resume`.
- **Case**: a name. Results are moved to `$NFDIA_TEST_HOME/out/<case>/results`, and
  `out/<case>/` also gets `run-info.txt` (exit status, seconds, commit, configs, task counts),
  `tasks.txt` (one line per task: `COMPLETED`, `CACHED` or `FAILED`, its work directory, its
  name), `nextflow.out`, the execution trace, the script and logs of any failed task, and
  `summary/`. A case of the same name is replaced. Lane and case names may contain only
  letters, digits, `.`, `_` and `-`.
- **Code directory**: the workflow to run. `.` for your working tree, or a worktree of
  another commit.
- **Scenarios**: names of files in `scenarios/`. `machine.config` is always passed first.
  The last `-c` file wins, which is why machine settings go first and modifiers last.
- **Secrets**: the run uses `$NFDIA_TEST_HOME/secrets.json`, created on first use with
  Panorama's published public key as `PANORAMA_API_KEY`. Your real secrets are not read.
- **Nextflow version**: whatever `nextflow` resolves to; set `NXF_VER` to pin it. The
  measurements here are on 25.10.4. The `local` scenario was also run on 24.10.5 and 26.04.0
  and matched the 25.10.4 result exactly, so one version is enough for routine real runs.
  The console output differs between versions (26.04 prints `[PROCESS …]` lines), which is
  why the scripts read task status from the trace file and you should read `tasks.txt`.

`machine.config` caps each task at 4 CPUs and 10 GB and lets one workflow run 3 tasks at
once. Override with `NFDIA_TEST_CPUS`, `NFDIA_TEST_MEMORY` and `NFDIA_TEST_FORKS`. For how
many workflows to run at once, see [housekeeping](#10-housekeeping).

### The core set

Two runs, one per lane, started together. Between them they execute the PDC metadata step,
both DIA-NN images (which name their outputs differently), and every Skyline step:
add-library, import, merge, annotate, minimize and reports. On an empty cache they also
execute the PDC download and msconvert; once the cache is built those two are skipped, and
in a lane that has run the scenario before, the searches are cached too. Read `tasks.txt`
to see what a given run really executed, and see
[steps that a cache hides](#steps-that-a-cache-hides).

```bash
R=test-resources/real-runs
$R/run-case.sh a pdc-181 . pdc &
$R/run-case.sh b local-230-meta-min . local diann-2.3.0 metadata minimize &
wait
```

Against `main` that is four runs: these two from the baseline worktree first, then these two
from your tree in the same lanes (section 7).

| Case | Cold | What a good result looks like |
|---|---|---|
| `pdc` | 37 tasks; 6 min with the download and the mzML cached (31 tasks then). Not timed cold since the DIA-NN restructuring of 2026-12; it was 13 min before | `CPTAC_PDAC_BioTExt_Proteome_annotated.sky.zip`; 3 replicates; 1,342 proteins, 9,402 peptides, 10,288 precursors; 66 published files; precursor report 30,865 lines |
| `local + diann-2.3.0 + metadata + minimize` | 29 tasks; 8 min with the mzML cached | `final_annotated_minimized.sky.zip`; 3 replicates; 1,330 proteins, 10,306 peptides, 11,295 precursors; 69 published files |

Since 2026-12-08 every run that makes a document also writes the quantity tables: two more
tasks, plus one for each batch after the first, and six more published files (the two
tables and four logs in `quant_tables/`, and two more logs for each further batch). The
task and file counts in this table and the next were measured before that, all but the one
for `local no-search`, and are lower by that much.

Since 2026-12-09 the first-pass `.quant` files and the add-library document
(`skyline/add-lib/results.sky.zip`) are not published (audit item R68): one published file
fewer for every run that makes a document, and one fewer for each MS file of the first half
of a DIA-NN search (the files to be quantified, or the narrow-window files when there are
any). The file counts in the two tables are from before that as well. Measured that day:
`pdc` in a new lane with the download and the mzML cached, 35 tasks, 358 s, 68 published
files (66 + 6 - 4), and the same document counts as in the table.

The counts are from 2026-12-07, with no tolerance parameter set, so each run calibrates
first (three more DIA-NN tasks). Until that day a document made with the default settings
listed a peptide that occurs twice in a protein's sequence twice, so the peptide and
precursor counts were about 1% higher (9,493 and 10,379 for `pdc`; audit item R74). The
counts given below for `bruker-pdc`, `carafe-encyclopedia`, `gpf-encyclopedia` and `cascadia`
were measured before that and have not been measured since: expect the same proteins and
slightly fewer peptides and precursors. The times are for the two running side by side. The long
steps are library prediction (3 to 5 minutes for this FASTA with `--max-pr-charge 3`), the
three first-pass searches (about 2 minutes each, in parallel; the second pass takes
seconds) and the three Skyline imports (about 1 minute each). With less else running, every one of these took
about half as long. The counts depend on the UniProt release behind the
FASTA; compare them with a baseline run on your own cache, not with this table.

### Other scenarios

Run these only when the [table of processes](#which-scenario-runs-which-process) sends you
here. "Warm" is the time in a lane that has already run `local` or `pdc`.

| Scenarios passed to `run-case.sh` | What it executes beyond the core set | Measured | A good result |
|---|---|---|---|
| `local` | The plain baseline: local raw files, DIA-NN 1.8.1, no metadata. | 6 min cold with the mzML cached (with `diann-tolerances-pdc-181`; calibration adds three DIA-NN tasks) | `final.sky.zip`; 52 published files with the tolerance modifier |
| `local diann-2.3.0 vendor-raw` | `use_vendor_raw`: no msconvert; DIA-NN and Skyline read the `.raw` files. | 5 min in a lane that had predicted the 2.3.0 library | `final.sky.zip`; the precursor report differs from the mzML run in about 10% of lines, which is expected |
| `pdc pdc-batches` | Batch mode from `pdc.batch_file`. | 67 s warm | `…_BatchA_annotated.sky.zip` with two replicates and `…_BatchB_annotated.sky.zip` with one |
| `local-batches` (`+ diann-2.3.0`) | Batch mode from a `quant_spectra_dir` map; `MSCONVERT_MULTI_BATCH`. | 59 s warm | `final_Plate1.sky.zip`, `final_Plate2.sky.zip` |
| `local encyclopedia` | EncyclopeDIA, wide-window only: library conversion, three searches, the combined `.elib`. | 2.5 min warm | `final.sky.zip` holding `wide-combined-results.elib`; 8,756 peptides |
| `local library-blib` | DIA-NN given a `.blib`: `ENCYCLOPEDIA_BLIB_TO_DLIB` and `ENCYCLOPEDIA_DLIB_TO_TSV`, then a full search. | 2.5 min warm | `final.sky.zip` |
| `local no-search` | `search_engine = null`: Skyline with a supplied library. | 67 s warm | `final.sky.zip`, 26 published files (2026-12-08); `quant_tables/skyline_precursors_unnormalized.tsv` has 10,492 rows and three replicate columns, `skyline_proteins_unnormalized.tsv` 1,345 rows |
| `local one-file` (`+ diann-2.3.0`, `+ encyclopedia`, `+ no-search`) | The same with only the first raw file: every search and the document have one MS file. Until 2026-12 the DIA-NN branch refused this (audit item R41). | 6 min cold with the mzML cached, on either DIA-NN version, beside another workflow (2026-12-07); 140 s with `encyclopedia`, 74 s with `no-search` | `final.sky.zip` with the one replicate `CPTAC_PDA_BioTEXT_DIA_JHU_C3L-02956_NAT_curls`: 1,124 proteins, 7,310 peptides, 8,048 precursors on DIA-NN 1.8.1; 1,071, 7,673, 8,452 on 2.3.0; 1,087 proteins and 7,113 peptides with `encyclopedia`; 1,345 proteins with `no-search`. One task of every DIA-NN step in `tasks.txt` |
| `local msconvert-only` | The early exit. | 9 s with the mzML cached, 36 s without | three mzML files and `nextflow_run_details.txt`, nothing else |
| `local template` | `skyline.template_file` given as a local file (the repository's own default template), so nothing is fetched from GitHub. | 54 s warm | matches plain `local` exactly |
| `local skip-skyline` | `skyline.skip`: the run ends after the search. | 9 s warm | exit 0; `diann/` outputs and no `skyline/` directory. `compare-runs.sh` has nothing to compare here; look at `diann/` yourself. |
| `bruker-unzip` | `UNZIP_DIRECTORY` on two synthetic `.d.zip` archives. | 9 s | exit 0; `synthetic_1.d` and `synthetic_2.d` in `nf-cache/scratch-bruker` (delete it afterwards) |
| `bruker-pdc diann-2.3.0` | Real Bruker data, through the PDC path: `GET_FILE` downloads two diaPASEF archives, checks them, extracts them and stores the `.d` directories; DIA-NN 2.3.0 searches the directories and Skyline imports them. Needs `test-data.sh bruker` once, `test-data.sh bruker-serve` before the run and `test-data.sh bruker-serve stop` after it; see [below](#real-bruker-data). | 15 to 17 min cold beside another workflow or the stub suite (2026-12-06), 25 tasks; about 2 min for the Skyline steps alone in a lane that has run it | `bruker_test_annotated.sky.zip` with replicates `C1DIA_Slot1-1_1_3174` and `C1DIA_copy_Slot1-1_1_3175`; 2,245 proteins, 23,381 peptides, 24,728 precursors; 49 published files; `nf-cache/scratch-bruker-pdc` holds the two `.d` directories and no `.d.zip` (delete it afterwards: 3.4 GB) |
| `local no-search group-by-gene` (`+ qc-report`) | `skyline.group_by_gene` on its own, with a FASTA for Skyline in which proteins share a gene name: Skyline is given the gene-level option without the parsimony options. With `qc-report`, the QC step reads that document per gene; until 2026-12 this was the combination that stopped in `MERGE_REPORTS` (audit item R71). | 77 s warm with `qc-report`, beside another workflow (2026-12-07) | `final.sky.zip`; the precursor report has one protein per gene name: 1,330 distinct proteins (its first three columns), 10 of them two FASTA entries of one gene, such as `FLNA / FLNA` in `ProteinGene` and `Crap / Crap` for the two contaminants; 31,405 lines. With `qc-report`: exit 0, `MERGE_REPORTS` `COMPLETED`, 31 published files. Without `group-by-gene.config`'s `skyline.group_by_gene` (same FASTA, defaults) the report has 1,355 proteins, each on its own, and no `X / X` gene |
| `local qc-report` | The QC report steps. | 2 min warm | exit 0; `qc_report/final_qc_report.qmd` and `qc_report_data.db3`. No HTML is published; that is audit item R1, not your change. |
| `local metadata-damaged` | `VALIDATE_REPLICATE_METADATA` repairing a file: the metadata of `metadata` as a spreadsheet might export it (byte-order mark, Windows line endings, two empty trailing columns, spaces around names, a blank row). | 82 s in a lane that had run `local metadata` (2026-12-04) | `final_annotated.sky.zip` with the same annotation names and values as `local metadata` (read them from the `.sky` file; `compare-runs.sh` counts annotations only); `replicate_metadata/replicate_metadata_damaged.validation_report.txt` lists five repairs; the published `.csv` is the cleaned file |
| `local metadata-duplicate-column` | `VALIDATE_REPLICATE_METADATA` refusing a file. Run it in a lane of its own with `NFDIA_NO_RESUME=1`, or the cached search hides how early it stops. | 16 s | **exit 1**, at `VALIDATE_REPLICATE_METADATA`; `nextflow.out` has `ERROR [duplicate-column]` and `'prep': columns 3, 4`; `tasks.txt` shows `DIANN_BUILD_LIB` as `ABORTED`; nothing is published |
| `dotted-names` | MS files with a dot in their names (`PDA_NAT_curls_0.5ug.mzML`) and metadata that names them without the extension: the validator writes the names so that the conversion step does not cut them at the dot. No search (two four-minute mzML files and the kept library). | 79 s cold | `final_annotated.sky.zip` with replicates `PDA_NAT_bulk_1.5ug` and `PDA_NAT_curls_0.5ug`, each carrying `prep` and `sample_type`; the report lists one `replicate-extension` repair |
| `local metadata-panorama-public`, `local metadata-panorama-auth` | The replicate metadata fetched from Panorama, by `PANORAMA_PUBLIC_GET_FILE` and by `PANORAMA_GET_FILE`. No public metadata table matches the test data, so a small XML file is fetched instead. | 67 s and 22 s warm | **exit 1** in both; `tasks.txt` shows the download (`…GET_REPLICATE_METADATA`) as `COMPLETED` and `VALIDATE_REPLICATE_METADATA` as `FAILED`, and `nextflow.out` has `ERROR [unknown-extension]`: the file arrived and was handed over, which is all these can show |
| `local carafe` | Carafe on CPU, in the CPU image: a small DIA-NN search of one file, Carafe training and prediction, then the normal search with the Carafe library. | 20 min alone (Carafe 10 to 13 min). Beside a second workflow that kept the CPUs busy, on 2026-12-04: 26 min cold with the mzML cached, Carafe 19 to 27 min of it | `final.sky.zip`; `carafe/carafe_spectral_library.tsv` (10.1 million rows with `diann-tolerances-pdc-181`); `carafe.stdout` has `Device: cpu` |
| `local carafe carafe-gpu` | The same with `carafe.use_gpu`: the GPU image, `-device gpu`, and Docker's `--gpus all`. | 6 min with Carafe's two DIA-NN steps cached; Carafe itself 2.6 min on an RTX 4090 (2026-12-04) | `final.sky.zip`; `carafe.stdout` has `GPU is enabled!`; no warning about the CPU in `nextflow.out`. See [Carafe and GPUs](#carafe-and-gpus) for how it compares with the CPU run |
| `local apptainer` | The whole `local` scenario under Apptainer: msconvert (give it an empty mzML cache), DIA-NN, the Skyline steps. | 7 min cold with `diann-tolerances-pdc-181` and an empty mzML cache, 3 of them pulling and converting three images (1.6 GB) (2026-12-06) | `MATCH` against the Docker run of the same scenario; the new mzML files byte-identical to the ones in the Docker cache; no `.mzML` or `.skyd` in the host's `/tmp` and no `.wine-tmp.*` left in a work directory. See [Apptainer](#apptainer) |
| `local carafe carafe-gpu skip-skyline apptainer` | Carafe on the GPU under Apptainer; on WSL2 that is `--nv` plus the two options for the Windows driver libraries. No Skyline steps (to save time; they run under Apptainer). | 16 min the first time, 10 of them Nextflow pulling and converting three images (3.6 GB, kept in `$NFDIA_TEST_HOME/apptainer`); Carafe 2.9 min | exit 0; `carafe/` and `diann/` and no `skyline/`; `carafe.stdout` has `GPU is enabled!`; the library is byte-identical to the Docker GPU run's |
| `local carafe carafe-encyclopedia` | EncyclopeDIA searching the library Carafe makes, with no `spectral_library`: `ENCYCLOPEDIA_CARAFE_TSV_TO_DLIB`, then three searches of a library predicted for the whole FASTA. | 36 min in a lane where Carafe's three steps were cached (conversion 40 to 50 s and 4.9 GB; each search 27 to 33 min, three at once on 4 CPUs each); about 50 min without | `final.sky.zip` holding `wide-combined-results.elib`, 1,212 proteins and 8,455 peptides; `encyclopedia/convert-carafe/carafe_spectral_library.dlib` with 845,627 entries; no `diann/` directory |
| `local osprey` (`+ vendor-raw`, `+ one-file`, `+ library-blib`) | Osprey: library prediction from the FASTA, then the split search (per-file scoring, first-pass FDR, per-file re-scoring, second-pass FDR); Skyline imports `osprey.blib`. Needs `NFDIA_TEST_CPUS=16 NFDIA_TEST_MEMORY=16.GB`: the prediction and scoring steps ask for 16 CPUs and 16 GB. | 701 s cold with the mzML cached, 26 tasks (2026-12-13): prediction 4.4 min at 20 GB, scoring 2.5 to 4 min per file, the rest under 40 s a step | `final.sky.zip` holding `osprey.blib`; 1,063 proteins, 7,536 peptides, 8,183 precursors (`+ vendor-raw` 1,069 / 7,588 / 8,237; `+ one-file` 844 / 5,398 / 5,898; `+ library-blib` 1,163 / 7,096 / 7,659). `osprey/osprey.predicted.blib` is 1.65 GB. With Osprey 26.1.1.348 (2026-12-14) the same counts for `local osprey` and `+ vendor-raw`, `+ one-file` 827 / 5,390 / 5,896, `+ library-blib` unchanged. **Osprey is not exactly reproducible** (pwiz #5147): `local osprey` gave 8,183 and 8,229 precursors in runs of the same code, so compare with a tolerance of about 1% |
| `local osprey carafe-raw` (`+ vendor-raw`) | Osprey tuning its prediction models on one `.raw` file, which is also quantified: `OSPREY_PREDICT_TRAINING_LIBRARY`, `OSPREY_TUNE_MODEL`, then the prediction with the tuned model and the search as above. The Carafe step does not run. Same CPU and memory settings. | 19 min cold with the mzML cached, 28 tasks; the steps before the search 5.4, 4.7 and 3.1 min (2026-12-16) | `osprey/osprey.model.zip`; `osprey-tune-model.stderr` has `NCE 31` and `Orbitrap Exploris 480`; 1,148 proteins, 8,262 peptides, 8,979 precursors (before `OMP_NUM_THREADS` was set, 1,111 / 8,150 / 8,851 and `+ vendor-raw` 1,085 / 8,077 / 8,775), to be compared with a tolerance of about 2% |
| `local osprey carafe-raw carafe-gpu` (or without `carafe-raw`) | The same on a GPU: the two predictions and the tuning in `images.osprey_gpu` with Docker's `--gpus all`, the search steps in `images.osprey`. | 17 min cold with the mzML cached (12 without `carafe-raw`), 28 tasks (2026-12-16, RTX 4090) | `Predicting on the GPU` in the `.stderr` of the three steps, and no `carafe.use_gpu is true, but Osprey ...` warning; 1,144 proteins, 8,443 peptides, 9,186 precursors (without `carafe-raw` 1,071 / 7,580 / 8,231), to be compared with a tolerance of 2 to 3%. To see the warning, give the three processes a `containerOptions` without `--gpus all` (`osprey-dev/gpu-check/no-gpu.config` in the test cache) |
| `local carafe-raw carafe-gpu` | Carafe with a `.raw` file in a directory, converted by msconvert (from the mzML cache here). | 11 min (2026-12-16) | The same Carafe library, byte for byte, and the same document counts as `local carafe carafe-gpu`: 1,426 proteins, 11,544 precursors |
| `cascadia cascadia-gpu` | Cascadia de novo search of two four-minute files, scan-number fix, `.blib`, FASTA. | 8 min with a GPU (3.7 min per file) | `final.sky.zip` holding `lib.blib`; a few dozen peptides (26 here) |
| `panorama-public` | The two Panorama Public steps on one MS file (316 MB), then stop. | 24 s with its mzML already cached | one mzML published; the `.raw` in `nf-cache/scratch-panorama-public` (delete it afterwards) |
| `gpf` | Real narrow-window data from Panorama Public: both public Panorama steps, msconvert with demultiplexing, the DIA-NN narrow-window (subset library) search, then the wide files. | 20 min cold before the DIA-NN restructuring of 2026-12, of which 1 min download (3.8 GB) and about 10 min conversion; 8 to 12 min with the downloads and mzML cached (36 tasks then, 8 of them calibration) | `final.sky.zip` with three `…MMCC_N01_…` replicates; `diann/subset_library/subset_library.tsv.speclib` |
| `gpf gpf-encyclopedia` | EncyclopeDIA with a real chromatogram library: six narrow searches, the library `.elib`, three wide searches. Also `PANORAMA_GET_FILE` for the library. | 6.5 min after `gpf` | `final.sky.zip` holding `wide-combined-results.elib`; 12,751 peptides |
| `panorama-auth` | The authenticated Panorama listing and download of one MS file (316 MB), using the public key. | 28 s with its mzML already cached | one mzML published; the `.raw` in `nf-cache/scratch-panorama-auth` (delete it afterwards) |

Notes on these:

- <a id="carafe-and-gpus"></a>**Carafe and GPUs.** What the three Carafe scenarios showed on
  2026-12-04 (RTX 4090, WSL2, Docker Desktop, Apptainer 1.4.5), all with
  `diann-tolerances-pdc-181`:
  - Check first that `carafe.stdout` says `GPU is enabled!`. Carafe falls back to the CPU
    without failing; the workflow then prints
    `WARN: carafe.use_gpu is true, but Carafe found no GPU it could use and ran on the CPU`
    when Carafe has finished. To see that warning on purpose, add a config with
    `process { withName: 'CARAFE' { containerOptions = '--nv' } }` to the Apptainer scenario
    on WSL2: plain `--nv` gives the container no usable driver there (Carafe then took 39
    minutes on 4 CPUs beside another workflow).
  - The CPU image of Carafe 2.2.0 wrote a library byte-identical to that of Carafe 2.0.0
    (`quay.io/protio/carafe:2.0.0-3`, the image before), and the run matched `main` exactly.
  - Two GPU runs, one under Docker and one under Apptainer, wrote byte-identical libraries.
  - A GPU library is not the CPU library: 99.8% of 844,000 precursors in common, retention
    times correlated at 0.99997, median spectrum cosine 0.998 with 89.5% of precursors at
    0.99 or above and 99.7% at 0.90 or above. The documents differ accordingly (1,438
    proteins, 10,691 peptides and 11,642 precursors on the GPU against 1,437, 10,720 and
    11,662 on CPU), so **`compare-runs.sh` between a GPU run and a CPU run is a `MISMATCH`
    by nature**. Compare GPU with GPU and CPU with CPU.
  - `local carafe carafe-gpu carafe-encyclopedia`: EncyclopeDIA converted and searched the
    GPU library (47 min in a lane with Carafe's two DIA-NN steps cached; the three searches
    took 33 to 40 min beside another workflow). The `.dlib` had 844,202 entries, one per
    precursor of the library, and `final.sky.zip` 1,230 proteins and 8,722 peptides.
  - Under Apptainer, Nextflow pulls each image from its registry and converts it; nothing
    is taken from Docker's store. Remove `$NFDIA_TEST_HOME/apptainer` afterwards, and
    Apptainer's own cache with `apptainer cache clean` (7 GB after this scenario).
  - The Apptainer scenario was run without the Skyline steps. When it was first run they
    could not start under Apptainer on the `standard` profile (audit item R60, fixed on
    2026-12-06); now `skip-skyline` only saves time.
  - In a lane that had run the Docker scenario, the Apptainer run repeated Carafe's two
    DIA-NN steps. `CARAFE` was made to run by moving its work directory aside first;
    whether it would otherwise have been reported as cached was not checked.
- <a id="apptainer"></a>**Apptainer.** Add `apptainer` as the last scenario. What to know
  (Apptainer 1.4.5 without setuid, WSL2, 2026-12-06):
  - Read the container line of a task to see what it was given:
    `grep -o 'apptainer exec.*\.img' work/<hash>/.command.run`. An ordinary task has no
    options; a Wine task (msconvert, `BLIB_BUILD_LIBRARY`, the Skyline steps) has
    `--env TZ=UTC --bind "$(mktemp -d -p "$NXF_TASK_WORKDIR" .wine-tmp.XXXXXX)":/tmp`.
    Under Docker the same tasks have `--user $(id -u):$(id -g)` and
    `-e LOCAL_USER_ID=… -e LOCAL_GROUP_ID=…`.
  - An Apptainer run is compared with a **Docker** run of the same scenario and must
    `MATCH`. Without `TZ=UTC` it differed in `AcquiredTime` (`replicate_quality` report) and
    in 38 bytes of each mzML (`startTimeStamp`), by the host's offset from UTC.
  - Check afterwards that nothing was left behind: `ls /tmp/*.mzML /tmp/*.skyd` and
    `find $NFDIA_TEST_HOME/runs/<lane>/work -maxdepth 3 -name '.wine-tmp*'` must both be
    empty. Before the fix one three-file run left 1.05 GB in `/tmp`.
  - Nextflow pulls each image from its registry and converts it into
    `$NFDIA_TEST_HOME/apptainer`; nothing is taken from Docker's store. The ProteoWizard
    image took three minutes and is 1.4 GB converted, the Carafe GPU image ten minutes and
    3.5 GB. Remove that directory afterwards, and Apptainer's own cache with
    `apptainer cache clean --force` (3.8 GB after `local`, 7 GB after the Carafe scenario).
  - Run under Apptainer on 2026-12-06 and matching Docker: `local`, `local metadata
    minimize`, and `local no-search` with `singularity.enabled` in place of
    `apptainer.enabled` (on this machine `singularity` is Apptainer's own link, so that
    tests Nextflow's `singularity` scope, not SingularityCE).
  - One msconvert task once failed at its first attempt under Apptainer
    (`msconvert/Wine exit code was 9`, two seconds after starting) and passed on the retry.
    It was the only failure in 25 msconvert executions with these options, and no cause
    was found. If a run shows a retried msconvert task, say so in the report.
- <a id="real-bruker-data"></a>**Real Bruker data.** `bruker-pdc` is the only scenario in
  which DIA-NN and Skyline read real Bruker data. What to know (2026-12-06):
  - The PDC is not asked. `pdc.metadata_tsv` names the two archives on a web server that
    `test-data.sh bruker-serve` starts in a container (Python's `http.server`, in the PDC
    client image), and the workflow's containers reach it by its address on Docker's default
    network. That address is written into `$NFDIA_TEST_HOME/bruker-pdc-metadata.tsv` each
    time the server starts, so start the server before every session. It will not work under
    Apptainer as it is, or where task containers are on another network.
  - The second archive is a copy of the first under another name. The run tests that the
    steps work on `.d` directories, not anything about the identifications.
  - It was run with DIA-NN 2.3.0 and fixed tolerances (15 / 15 ppm, the values DIA-NN's
    author publishes for the timsTOF, and a scan window of 7). DIA-NN 1.8.1, and
    calibration on this data, were not tried.
  - Skyline names the replicate of `x.d.zip` `x` (audit item R59, confirmed by this run).
  - A change to how `SKYLINE_IMPORT_MS_FILE` hands Skyline its MS file must be run here as
    well as with mzML and `.raw` files. A symbolic link to a `.d` directory passed every
    other scenario and failed in this one: Skyline, under Wine, opens a linked file but not
    a linked directory (`Specified path is not a directory`).
  - To see what the cache holds afterwards: `du -sm $NFDIA_TEST_HOME/nf-cache/scratch-bruker-pdc/*`.
    Before 2026-12 it held each archive (1,453 MiB) beside its directory (1,640 MiB).
- <a id="one-ms-file"></a>**One MS file.** What the runs of 2026-12-07 showed, and how to
  repeat them:
  - `one-file` narrows `local` to its first raw file. It was run with DIA-NN 1.8.1 and 2.3.0
    (calibrated: 12 / 3.5 / 5 and 14 / 4 / 5 from that one file), with `encyclopedia`, with
    `no-search`, with `no-search qc-report` (every QC step completed), with `no-search
    metadata minimize` and with `diann-2.3.0 metadata minimize`. The metadata table lists
    three replicates; the validator warns of the two that match no file and the run goes on.
  - Other inputs have no modifier; give the glob in a config of your own. Run that day:
    `pdc` with `params.pdc.n_raw_files = 1` (annotated document, 989 proteins); `gpf` with
    `chromatogram_library_spectra_glob = '*GPF_A_500-600_14.raw'` and `quant_spectra_glob =
    '*_N01_63.raw'`, on 1.8.1 (316 proteins) and on 2.3.0 (256), about 5 and 3 minutes;
    `cascadia cascadia-gpu` with `quant_spectra_glob =
    'CPTAC_PDA_BioTEXT_DIA_JHU_C3L-02956_NAT_curls_4min.mzML'` (4.5 minutes, 20 peptides).
  - A one-file DIA-NN run has no baseline at or before `04f5bfb`: the check stopped it
    there. That work compared it with DIA-NN's own single pass on the same file instead
    (audit file, "Found on 2026-12-07 while making runs with a single MS file work"): the
    final report held no precursor that the single pass lacked.
  - A memory directive that counts files cannot be seen in these runs, because
    `machine.config` caps every task at 10 GB. Audit item R75 shows how it was seen: a stub
    run with a high cap and `trace.fields = 'name,status,memory'`.
- **Cascadia and GPUs.** Use the GPU whenever there is one: `nvidia-smi` must work, and so
  must `docker run --rm --gpus all ubuntu:22.04 nvidia-smi` (`test-data.sh check` runs both).
  Then add `cascadia-gpu`. A full-length file took about 44 minutes on an RTX 4090, which is
  why the scenario uses four-minute cuts. Without a GPU, leave `cascadia-gpu` off, but expect it to be
  impractical: one file cut to a single minute of gradient (807 spectra) took 37 minutes on
  4 CPUs, so the four-minute files would take hours. If a Cascadia change must be tested on a
  machine without a GPU, cut one-minute files (`--filter "scanTime [2400,2460]"`), say so in
  the report, and ask whether that is enough. Each search used 9.3 GB of memory, close to
  the 10 GB cap in `machine.config`; do not lower `NFDIA_TEST_MEMORY` for it.
- **GPF data volume.** `gpf` downloads all six narrow and three wide files (3.8 GB) and
  converts them to 5.5 GB of mzML. It has not been tried on a subset; a chromatogram library
  built from fewer than the six m/z ranges would not be a realistic one anyway.
- **DIA-NN versions.** `local-batches` and `vendor-raw` were run with DIA-NN 2.3.0 only.
  `gpf` and `local carafe` have run with both images since the DIA-NN restructuring of
  2026-12. `gpf diann-2.3.0` with no tolerance set (so with calibration against the parquet
  narrow-window library) took 10 minutes with the downloads and mzML cached, beside one other
  workflow: 36 tasks, `diann/subset_library/subset_library.parquet`, and a `final.sky.zip`
  with 418 proteins, 2,936 peptides and 3,333 precursors (2026-12-01).
- **DIA-NN tolerances.** With no tolerance parameter set, a DIA-NN scenario calibrates first:
  three more DIA-NN tasks for `local` and `pdc`, nine for `gpf` (six narrow, three wide).
  Add `diann-tolerances-pdc-181` or `diann-tolerances-pdc-230` (the second with
  `diann-2.3.0`) to `local` or `pdc` to run with fixed values and no calibration; there is no
  such modifier for `gpf`, whose two searches need a set each (take them from the two
  `calibration.tsv` files of a `gpf` run). `diann-calibration-2` sets
  `diann.calibration_n_files = 2`.
- **Copy staging.** `copy-staging` makes every task copy its inputs, as AWS Batch does. Osprey needs it tested too (`local osprey carafe-raw copy-staging`): it knows its library by name, size and modification time, and a copy's time is set by the search steps so that they agree (2026-12-17). With
  symlinks a task can reach files it was never given; with copies it has only what it
  declares. It is the real-run check that `DIANN_ASSEMBLE_LIBRARY` and `DIANN_SUMMARY` need
  no MS file. It makes a run slower and its work directory larger (every MS file is copied
  into each task that uses it). A process that sets `stageInMode` itself is not reached by
  the general setting and has to be named in `copy-staging.config`: the per-file DIA-NN
  steps are, and since 2026-12-06 `SKYLINE_IMPORT_MS_FILE` and `SKYLINE_MERGE_RESULTS` too
  (before that those two kept using symlinks under this modifier). Under copy staging the
  import tasks keep their `.skyd` outputs, so in a lane that has run the case before they
  are reported as cached; use a new lane to make them run.

#### Steps that a cache hides

`MSCONVERT`, `MSCONVERT_MULTI_BATCH`, `UNZIP_DIRECTORY`, `GET_FILE` (PDC) and the two
Panorama MS-file downloads have a `storeDir`: when their output is already in
`nf-cache/`, they do not run at all, whatever changed in their script. For a Bruker
archive that a download step fetched, the output it looks for is the `.d` directory, not
the archive. To test a change to
one of them, give that run empty cache directories and delete them afterwards. When
comparing two code trees, give each run its own empty directory: a second run pointed at the
first one's "fresh" directory finds the files there and skips the step again.

```bash
$R/run-case.sh a msconvert-change . local -- \
    --mzml_cache_directory "$NFDIA_TEST_HOME/nf-cache/mzml-fresh" \
    --panorama_cache_directory "$NFDIA_TEST_HOME/nf-cache/panorama-fresh"
```

Measured: `local msconvert-only` with an empty mzML cache converted the three files in 36
seconds. The files msconvert writes belong to root, so remove such a directory with
`docker run --rm -v "$NFDIA_TEST_HOME/nf-cache:/c" ubuntu:22.04 rm -rf /c/mzml-fresh`.
(The mzML cache key already includes the image and the msconvert options, so changing
`msconvert.*` parameters or the ProteoWizard image converts again without any of this.)

### Judging a run

A run is good when all of these hold:

1. `run-info.txt` says `exit=0`, and `tasks.txt` lists the step you changed as `COMPLETED`,
   not `CACHED` and not absent (a step skipped by a `storeDir` cache is absent).
2. `summary/documents.txt` shows the document you expect, by name, with the expected
   replicates and non-zero protein, peptide and precursor counts. An empty document is a
   failure even though the run exits 0.
3. The published file list (`summary/published_files.txt`) has what the change should add or
   remove, and nothing else moved.
4. For a change that should not alter results: it [matches `main`](#7-comparing-a-change-against-main).
   For one that should: the difference is the one you intended, and you can say why.

When a run fails, `out/<case>/failed-task/` has the task's `.command.sh` (the rendered
script: read it, it is the thing under test) and its logs. Some tools exit 0 after
failing, so "Missing output file(s)" usually means the tool's own log has the real error.
(EncyclopeDIA's converters and its combine step did; since 2026-12-11 their scripts check
what was written and say so, audit item R16.)

## 7. Comparing a change against main

Make a worktree of the baseline once, outside the repository:

```bash
git fetch origin
git worktree add --detach "$NFDIA_TEST_HOME/code/main" origin/main
# later: git -C "$NFDIA_TEST_HOME/code/main" checkout --detach origin/main   (to move it)
#        git worktree remove "$NFDIA_TEST_HOME/code/main"                    (to drop it)
```

The baseline must be the code *without* your change. Work here is committed straight to
`main`, so once a change is pushed `origin/main` is the change: name the commit before it
instead (`git worktree add --detach … <commit>`). `compare-runs.sh` prints both `commit=`
lines and says so when they are the same.

**Quick comparison (same lane).** Run the baseline, then the change, in one lane. The second
run resumes from the first, so only the steps your change invalidates, and the steps after
them, execute again.

```bash
R=test-resources/real-runs
$R/run-case.sh a base-local "$NFDIA_TEST_HOME/code/main" local
$R/run-case.sh a cand-local . local
$R/compare-runs.sh base-local cand-local
```

Measured in a lane that had run `pdc`: 53 seconds for each of the two runs.

Check `grep COMPLETED "$NFDIA_TEST_HOME/out/cand-local/tasks.txt"`: **if the step you
changed is not listed as `COMPLETED`, it was not tested.** The resume cache is keyed on the
text of the `script:` block and the inputs, so a change that is only in a `stub:` block, an
output declaration, `stageAs`, a helper function or `publishDir` is reported as `CACHED`.
Use the independent comparison for those.

**Independent comparison (two lanes).** Each code tree gets its own lane and runs everything.
The candidate's lane must be one that has never been used, or the run resumes from whatever
an earlier iteration left there: use a new lane name for every iteration (or
`NFDIA_NO_RESUME=1`), and delete old lanes.

```bash
$R/run-case.sh base-1 base-local "$NFDIA_TEST_HOME/code/main" local &
$R/run-case.sh cand-1 cand-local . local &
wait
$R/compare-runs.sh base-local cand-local
```

Measured: the independent `local` run took 7 minutes with the mzML files cached and matched
the baseline exactly, so DIA-NN 1.8.1 gives identical reports in two separate runs on the
same machine. If two runs of the *same* code ever fail to match, establish that first: run
the baseline twice before blaming the change.

`compare-runs.sh` prints `MATCH` (exit 0) when all of these are identical:

- the final documents: names, the files inside each `.sky.zip`, replicate names, the numbers
  of proteins, peptides and precursors, the *number* of annotations (not their values), the
  libraries, and the number of audit-log entries;
- the list of published files (names only);
- every Skyline report, with its rows sorted. This is the comparison that looks at values:
  the precursor report has one row per precursor per replicate, with its areas and times;
- the spectrum count of every published mzML file (`msconvert-only` runs).

Its other answers: `MISMATCH` (exit 1); `NOT COMPARABLE` (exit 2) when either run did not
exit 0 or was not summarized, so two runs that failed the same way never "match"; and
`NO CONTENT COMPARED` (exit 3) when the file lists agree but neither run produced a
document, a report or an mzML file. Only `MATCH` is evidence. Every scenario here that makes
a document also makes the two reports; if you write a scenario without `skyline.skyr_file`,
its comparison rests on counts alone.

It deliberately does not compare bytes of the `.sky.zip` or `file_checksums.tsv`. Two runs of
the same code differ there: replicate order in the document follows the order in which the
imports finish, and a minimized library gets a new random ID on every run. That is also why
the reports are sorted before they are compared.

A change that renames inputs or replicates will not match as it is; map the names back
before comparing, and say that you did.

## 8. Pitfalls

Resume and configuration:

- **The last `-c` file wins**, and a value set in two files is taken from the later one
  without a warning. A machine config passed last once silently replaced the DIA-NN image
  under test.
- **Map parameters merge across `-c` files** instead of being replaced. A `quant_spectra_dir`
  batch map in a later file adds batches to an earlier map. Write one complete config per
  batch layout (hence `local-batches` is stand-alone).
- **`DIANN_BUILD_LIB` uses `cache 'deep'`**: it hashes the FASTA's content, not its name. A
  renamed FASTA is reported as cached and the library keeps the old name (audit item R15).
- **To force a cached step to run**, move its work directory aside and run the case again.
  The directory is in the previous run's `tasks.txt`: a line
  `CACHED  1d/355f6f  dia_search:diann:BLIB_BUILD_LIBRARY` means
  `$NFDIA_TEST_HOME/runs/<lane>/work/1d/355f6f…`. The step and everything after it then run.
- **To make a task fail in a real run without touching the workflow**, give its process a
  `beforeScript` that exits 1 in a test config (`withName: 'X' { beforeScript = 'exit 1' }`,
  or a closure on the input to fail one task of several). It runs in the task's wrapper
  before the container starts, and the task fails with exit status 1 under the default
  error strategy. A cached task does not execute it: move the step's work directory aside
  first, as above, or the run simply succeeds.
- **The Skyline imports run again on every resume.** Under symlink staging the merge step
  deletes the import tasks' `.skyd` files. Expected; half a minute to a minute per file.
- **`skyline.use_hardlinks = true` fails under Docker here**, in `SKYLINE_IMPORT_MS_FILE`,
  with `ln: failed to create hard link … Operation not permitted`: the cached mzML files
  belong to root and the host has `fs.protected_hardlinks = 1`. To imitate AWS Batch
  staging, earlier work used `process.stageInMode = 'copy'` instead.
- **Do not edit the helper scripts while one of them is running.** Bash reads a script as
  it executes it, and a long-running `test-data.sh` or `run-case.sh` will trip over the edit.

Failures that are not your bug: the three listed under
[stub tests](#when-a-stub-job-fails-for-outside-reasons) apply to real runs too. A real run
that dies at `SKYLINE_ADD_LIB` with `Can't stage file …template.sky.zip` after a successful
search is the GitHub fetch (R19); resume it.

Known defects you will see and should not chase: the Cascadia steps publish empty log files
(R12) and a copy of every input mzML (R13); the rendered QC report HTML is never published
(R1); a Skyline template that already contains results fails in the merge step (R14). The
full list is the addendum of `AUDIT-2026-04-14.md`.

## 9. Known gaps

What cannot be tested with this guide, and what each would take:

| Gap | Why | What would close it |
|---|---|---|
| Panorama upload and Skyline import (`UPLOAD_FILE`, `IMPORT_SKYLINE`) | They need an account that can write to a Panorama folder. The stub suite checks only the upload plan. | An API key and a scratch folder from the maintainer; then `panorama.upload = true` with `panorama.upload_url`, the key in a private secrets file given as `NFDIA_SECRETS_FILE`. Ask first. |
| Downloads of private Panorama files | Only public files were fetched, through both the public and the authenticated steps. | The same account. |
| `PANORAMA_GET_SKYR_FILE`; a run that *passes* with replicate metadata read from Panorama | No public `.skyr` or matching metadata table was looked for. For the metadata, the two downloads and the hand-over to the validator are tested (`metadata-panorama-public`, `metadata-panorama-auth`), with a file the validator then refuses; a file it accepts, annotating a document, is not. | A `.skyr`, and `data/metadata/replicate_metadata.tsv`, in a public Panorama folder (the `.skyr` addressed with the lower-case `panorama%20public` trick); then point the two metadata scenarios at the table. |
| Real Bruker `.d` data beyond one scenario | `bruker-pdc + diann-2.3.0` runs two real diaPASEF archives through the PDC path, DIA-NN 2.3.0 and Skyline (since 2026-12-06). Not run on real Bruker data: DIA-NN 1.8.1; calibration (no tolerance set); a `.d.zip` in a local directory or a pre-extracted `.d` directory followed by a search (`bruker-unzip` extracts a synthetic archive and stops); replicate metadata checked by the validator; `skyline.use_hardlinks`; Carafe. | `test-data.sh bruker`, then a scenario with `quant_spectra_dir` pointed at `data/bruker-real`. |
| A Bruker `.d.zip` downloaded from Panorama | No public Panorama folder with such an archive was found. The extraction in `PANORAMA_GET_MS_FILE` and `PANORAMA_PUBLIC_GET_MS_FILE` is the same shell text as in `GET_FILE` and `UNZIP_DIRECTORY`, which real runs do execute, and it was run by hand in the Panorama client image (Python 2.7, on a ZIP64 archive of 4.6 GB); stub configs check the wiring. The download and the extraction have not run together in the workflow. | A `.d.zip` in a Panorama folder; then `quant_spectra_dir` pointed at it with `msconvert_only`. |
| DIA-NN calibration on anything but Orbitrap data with DIA-NN 1.8.1 and 2.3.0 | The three log lines calibration reads, and the two that mark a file as unusable, were checked on those logs only. Not checked: timsTOF and Sciex logs, any DIA-NN after 2.3 (the 2.8 README says mass accuracies are then taken from the instrument settings for unconverted raw files; whether the lines are still printed is not known), and the size of a `.d` directory in S3 (`get_ms_input_size`). A real file that DIA-NN cannot calibrate among good ones was not available either; a stub config and the parser test stand in. | One calibration log per instrument and version, added to `test-resources/diann-logs/`; a run on AWS Batch with `.d.zip` input. |
| AWS Batch (`-profile aws`), including the Secrets Manager steps and S3 staging | No AWS account was used. Copy staging can be imitated locally (`process.stageInMode = 'copy'`), nothing else. | A Batch queue and bucket to test in. Not planned: AWS Batch is not a current priority (2026-12-09). |
| SLURM; Apptainer installed with setuid, and SingularityCE; under Apptainer, Cascadia (its `--nv` path included), the QC report steps, and `--nv` on a Linux host that is not WSL2 | No cluster was used. Under Apptainer the `local` scenarios and Carafe were run, on WSL2, with an Apptainer that has no setuid starter. With setuid the Wine tasks may not start (audit item R61). | A cluster account. |
| Carafe, or Osprey's prediction and tuning, on a GPU under SLURM or AWS Batch; Osprey on a GPU under Apptainer | `carafe.use_gpu` chooses the image and the container options; it does not ask the executor for a GPU (no `accelerator`, no `clusterOptions`). Whether AWS Batch does anything with `--gpus all` in `containerOptions` is not known. Neither was run. | A GPU queue on each, and a `withName` selector for `CARAFE` or the three Osprey steps that requests the GPU. |
| `skyline.use_hardlinks = true` | Refused under Docker here (`fs.protected_hardlinks = 1`, outputs owned by root). | A host where task outputs belong to the user, such as Apptainer. |
| `MSCONVERT` (the process of that name) | It runs only for a `.raw` file given as `carafe.spectra_file`, or for an Osprey training file that is not also quantified. Every other path converts with `MSCONVERT_MULTI_BATCH`, `carafe.spectra_dir` included (run for real with `local carafe-raw` on 2026-12-16, the conversion itself taken from the cache). | One `local carafe` run with `carafe.spectra_file` set to a raw file in `data/raw`, and an empty mzML cache (about 25 minutes). |
| Real runs on Nextflow 24.10 and 26.04 beyond the `local` scenario | `local` matched on all three versions; nothing else was run on the other two. | `NXF_VER=… run-case.sh …` for the scenario in question. |
| Scale | Three files per run. Run time, scratch use and the memory directives (several are capped by `resourceLimits` here) are untested at hundreds of files. | A real project run by the maintainer. |
| Full-length Cascadia files | 44 minutes each with a GPU. | Time. |
| An EncyclopeDIA search of a Carafe phospho library (`carafe.include_phosphorylation` with `search_engine = 'encyclopedia'`) | Only the conversion was checked, by hand on a library Carafe made in phospho mode from the cached Carafe input (80 minutes): 2,309,510 precursors, the phospho masses right. A search of a library that size would take hours per file here, and the test data has no phosphopeptides to find. | A phospho-enriched dataset and a run of `local carafe carafe-encyclopedia` with the option set. |
| Ways of launching a run other than CI's: no `-c` file, a `nextflow.config` in the launch directory, a user-wide `$NXF_HOME/config` | Every stub job runs from the workflow directory with two `-c` files. Which config file is uploaded depends on this (SPECIFICATION.md, "The uploaded config file"); it was checked by hand on 2026-11-28. | A job kind, in the CI file and in `run-stub-suite.py`, that launches from another directory. |
| Slack delivery, completion email | The stub jobs prove only that a Slack failure never fails a run. | A webhook in a test channel; an SMTP account. |
| PDC options: `pdc.gene_level_data`, `carafe.pdc_files`, `carafe.pdc_n_files`, `pdc.s3_download`, `pdc.metadata_tsv` (and with it `METADATA_TO_SKY_ANNOTATIONS`), a `.d.zip` study | Not run for this guide (the first is QC report code). Stub configs exist for most. | One `pdc` run each with the option set. |
| File names with shell metacharacters other than spaces | Unchecked by design (SPECIFICATION.md). | |
| The QC report's HTML and PDF; the batch report, table export and gene report steps | Known broken (R1, R4) or never run here, and the code is to be replaced. | The replacement. |
| Scientific correctness | Nothing here knows the right answer. Comparisons are against `main`, so they catch changes, not long-standing errors. | A dataset with known content, such as a mixed-species benchmark. |
| Hosts other than Linux x86-64 | Everything was run under WSL2. The images are amd64 only. | |

## 10. Housekeeping

**Disk.** Measured during the 31 real runs behind this guide:

| What | Size |
|---|---|
| A lane after one cold core run | 0.9 GB |
| Each further case in the same lane | 0.3 to 1 GB (one lane held 8.5 GB after 11 cases, the other 7.3 GB after 7) |
| `out/<case>/results` | 0.3 to 0.4 GB for a DIA-NN case; 1 GB for `msconvert-only` (it publishes the mzML files); 1.6 GB for Carafe |
| `out/<case>/summary` | about 5 MB |
| The cache itself (`data/` + `nf-cache/`) | 3.3 GB for the core set, 12.3 GB with the GPF data |
| Everything after all 31 runs, before cleaning up | 42 GB |
| The same after the clean-up commands below | 13 GB |

Lanes and results are what grow. An earlier piece of work did 90 runs without cleaning and
took a disk from 76% to 96% full.

Clean up when a piece of work is finished:

```bash
# Results of cases you have judged (the summaries stay and are small):
rm -rf "${NFDIA_TEST_HOME:?}"/out/*/results

# A lane. Tasks write some outputs as root, so plain rm fails; let a container do it:
docker run --rm -v "${NFDIA_TEST_HOME:?}/runs:/runs" ubuntu:22.04 rm -rf /runs/<lane>
```

`data/` and `nf-cache/` are the cache: leave them. Never run `docker system prune -a` to make
room without checking what else on the machine uses Docker.

**How many workflows at once.** Each workflow started with `machine.config` runs up to 3
tasks of up to 4 threads. Memory was not the limit with this data: by the trace, DIA-NN
stayed under 2 GB, EncyclopeDIA and Carafe near 4 GB and Cascadia at 9.3 GB, and Docker
enforces the 10 GB cap per task. (The trace under-reports the Wine tasks, msconvert and
Skyline, at about 20 MB, so their real use is not known; none was killed.) CPUs are. One workflow per 6 CPUs and
per 16 GB of RAM, whichever gives fewer, is a safe rule: two on the machine above, one on a
4 to 8 CPU laptop (where `NFDIA_TEST_FORKS=1` keeps it responsive). Cascadia with a GPU runs
one search at a time regardless. Do not run the stub suite alongside real runs if you want
either to finish quickly: each stub job uses about two CPUs, the suite took nearly twice as
long beside two real workflows, and the two core runs took 13 minutes each beside it where a
comparable run with a quiet machine took 7.

**Stray files.** Stub runs started by hand in the repository leave `work/`, `.nextflow/`,
`results/`, `reports/` and `.nf-cache/` behind. They are git-ignored; remove them anyway.
`git status` must be clean of test artifacts before a commit, and no test data is ever
committed.

## Keeping this guide true

When a process, parameter or branch is added: add its stub config to the CI matrix (with an
expectations file if the point is how often a step runs or what reaches its command), add a
row to [the table of processes](#which-scenario-runs-which-process), and add a scenario file
if no existing one executes it. A new DIA-NN process writes its parameter string into its
stub log, and so does the stub of `VALIDATE_REPLICATE_METADATA`
(`metadata_validate_options: ...`); the stub of `WRITE_QUANT_TABLES` writes the names of the
reports it was given (`quant_report: ...`). When you measure something that contradicts a number here,
change the number and the date at the top.
