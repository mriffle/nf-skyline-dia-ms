# nf-skyline-dia-ms Specification

## Overview

`nf-skyline-dia-ms` is a Nextflow DSL2 workflow for DIA mass spectrometry analysis.
It is built around a common end state of:

- resolved MS inputs
- an optional DIA search step
- a Skyline document
- optional QC and report generation
- optional Panorama upload

The repository is not a single linear pipeline. It contains several execution modes:

- a full analysis path
- a `msconvert_only` early-exit path
- a PDC-specific input path
- multiple search-engine branches
- an optional Carafe library-generation branch

The code is best understood as a small top-level orchestrator (`main.nf`) over reusable
workflows, subworkflows, and process wrappers.

## Problem Scope

The workflow is designed for DIA proteomics runs that may start from:

- wide-window quantification data
- optional narrow-window / GPF data for chromatogram-library generation
- a FASTA
- a spectral library, or no spectral library for DIA-NN or Osprey prediction
- optional replicate metadata
- local files, Panorama WebDAV locations, or PDC study data

The implementation standardizes:

- file discovery and download
- RAW to mzML conversion
- Bruker `.d.zip` extraction
- search-engine-specific library preparation
- Skyline import and document creation
- QC report generation
- result packaging and Panorama upload

## Repository Structure

- `main.nf`
  Top-level orchestration, parameter checks, branch selection, and final packaging.

- `workflows/`
  High-level stages:
  - `workflows/dia_search.nf`
  - `workflows/skyline.nf`
  - `workflows/carafe.nf`

- `subworkflows/`
  Reusable orchestration blocks for input resolution, search pipelines, Skyline import,
  reporting, Panorama upload, and provenance.

- `modules/`
  Individual process wrappers for DIA-NN, EncyclopeDIA, Osprey, Skyline, msconvert, Panorama,
  PDC, Cascadia, Carafe, the quantity tables, QC tooling, and file statistics. Three files hold
  functions and no process: `modules/utils.nf`; `modules/modifications.nf`, the table of
  modifications and everything derived from it (see "Modifications"); and `modules/digestion.nf`, the same for the enzyme, the
  missed cleavages, the peptide length and the precursor charges (see "Peptides and charges").

- `conf/`
  Base resource labels and output-directory configuration.

- `lib/`
  Plain Groovy helper classes, loaded automatically by Nextflow. `EmailTemplate.groovy` builds
  the completion email and `SlackNotifier.groovy` sends the Slack start/end notifications.

- `docs/`
  Sphinx documentation sources and build helpers for Read the Docs. The user-facing project
  docs live here, primarily under `docs/source/`.

- `nextflow.config`
  Default parameters, profiles, plugins, reports, and manifest metadata.

- `nextflow_schema.json`
  Parameter schema used by `nf-schema`.

- `container_images.config`
  Container image mapping for all wrapped tools.

- `test-resources/` and `.github/workflows/push-stub-run.yml`
  Stub-run coverage for representative branches. `test-resources/real-runs/` holds the
  scenario configs and scripts for real (non-stub) test runs; see `TESTING.md`.

## Main Runtime Flow

### 1. Startup and parameter handling

`main.nf`:

- enables DSL2
- runs `validateParameters()` from `nf-schema`
- maps deprecated Skyline params to nested `params.skyline.*`
- normalizes `search_engine` for local checks
- rejects `panorama.import_skyline` unless Panorama upload is enabled and Skyline is not skipped
- rejects a run with no source of MS files: unless `pdc.study_id` is set, `quant_spectra_dir`
  must name a directory, and in a map every batch must (`require_spectra_dir` in
  `modules/utils.nf`). The schema cannot mark the parameter as required, because a PDC run
  does not need it. Without the check an unset value, or a batch mapped to null, stopped the
  run with `Cannot invoke method startsWith() on null object`, and an empty string, list or
  map with a message about file globs or a `.null` extension (audit item R22). It runs
  before the Panorama authentication check, which is the first code to read the directories
- rejects `use_vendor_raw` when `search_engine` is EncyclopeDIA or Cascadia. `use_vendor_raw`
  skips msconvert for every engine (`get_ms_files` and `get_pdc_files` do not look at the
  engine), but only DIA-NN, Osprey and Skyline read vendor raw files. Without this guard an
  EncyclopeDIA run failed in the search step and a Cascadia run handed raw files to a tool
  that reads mzML. It is allowed with DIA-NN, with Osprey (Thermo `.raw` only; Bruker input
  is refused for Osprey by the allow-list of section 3) and with `search_engine = null`, where
  Skyline alone reads the files, and it is not checked under `msconvert_only`, where no search runs.
  Checked before the two guards below: `msconvert.do_demultiplex` is true by default, and
  being told to turn it off would be the wrong advice for these engines. The config GUI has
  the same rule (`vendor-raw-engine` in its `crossFieldRules.ts`)
- checks the modification parameters and logs what each program will be given for them
  (`check_modifications` in `modules/modifications.nf`; not under `msconvert_only`). It stops
  the run for an entry that is not in the workflow's table of modifications, for a
  modification that the program which makes this run's spectral library cannot do, for a
  modification option written into an option string of a program the run has
  (`diann.fasta_digest_params`, `diann.search_params`, `carafe.cli_options`,
  `osprey.library_params`; Osprey's two other strings are checked by `check_osprey_params`
  below), for a `modifications.fixed` that is null, and for one of the three Carafe
  modification parameters that were removed in 2026-12. See "Modifications". It runs before
  the engine checks below, so a modification option in `osprey.library_params` gets the
  message that names the modification parameters
- checks `digestion.*` and `precursors.*` and logs what each program will be given for them (`check_digestion()`). Their options in
  an option string are refused by the same function as the modification options, `check_shared_options_in_strings()`; a Skyline
  template of the user's is compared with them where it is resolved (section 7). See "Peptides and charges". The config GUI mirrors these rules, but for the
  comparison with a template (its branch `osprey`, 2026-12-31)
- rejects, for DIA-NN searches (`search_engine` is `diann`, not `msconvert_only`), a
  `diann.search_params` that holds a DIA-NN flag the workflow manages
  (`check_diann_search_params` in `main.nf`). The three tolerance flags (`--mass-acc`,
  `--mass-acc-ms1`, `--window`) are a deliberate hard stop for configs that set them the old
  way: the message names the parameters to use instead (`diann.mass_acc` and the rest, and the
  `diann.chrom_lib_*` set when narrow-window data is configured). The other rejected flags
  belong to one DIA-NN step only, name inputs or outputs, or switch off an output a later step
  reads; the list is in the function and in `docs/source/diann_design.rst`. Tokens are compared
  whole. The same function warns when a `diann.chrom_lib_*` value is set without
  `chromatogram_library_spectra_dir`. The config GUI has the same rule
  (`diann-search-params-managed-flags` in its `crossFieldRules.ts`)
- rejects, for Osprey searches (`search_engine` is `osprey`, not `msconvert_only`), what an
  Osprey search cannot run with (`check_osprey_params` in `main.nf`; see "Osprey branch"): an
  option in `osprey.search_params` that has a parameter of its own, that the workflow passes
  itself or that belongs to library prediction or model tuning; an option in
  `osprey.library_params` that is not a prediction option or in `osprey.training_params` that is
  not a tuning option; `chromatogram_library_spectra_dir`; a `spectral_library` that is
  not a `.blib`, `.tsv` or `.parquet`; with training files (`carafe.spectra_file` or
  `carafe.spectra_dir`), a `spectral_library`, a Bruker training file or a `carafe.*` parameter
  that has no effect with Osprey; and `osprey.fragment_tolerance` without `osprey.fragment_unit` or the other way round. The
  config GUI has none of these rules yet (2026-12-13)
- rejects `msconvert.do_demultiplex` when `use_vendor_raw` is set. Demultiplexing overlapping
  (staggered) DIA windows is done by msconvert's `demultiplex` filter, but `use_vendor_raw`
  skips msconvert and hands the raw files to DIA-NN (or Osprey) and Skyline, none of which
  demultiplexes them (Osprey can, with `--demux`, which the workflow does not use; see
  "Osprey branch"). Without this guard the run completed normally and silently quantified
  non-demultiplexed spectra. Checked before the `msconvert_only` guard below, so a config
  setting all three flags reports the conflict that changes results.
- rejects `use_vendor_raw` when `msconvert_only` is set, since skipping msconvert leaves an
  `msconvert_only` run with nothing to convert
- checks `skyline.document_name` with `validate_document_name` (`modules/utils.nf`) whenever
  a document will be made (not `msconvert_only`, not `skyline.skip`). Spaces are allowed; the
  shapes that cannot produce a document are rejected and the name is never rewritten (see
  "Document and batch names in file names" under Skyline, QC, and Reporting). On PDC runs
  that take the study name from the config (`pdc.metadata_tsv`), that name gets the same
  check when it replaces the default document name. In multi-batch mode the batch names
  (`quant_spectra_dir` keys or `pdc.batch_file` values) are checked for the same forbidden
  characters.
- rejects `pdc.gene_level_data` when its file name contains whitespace and the gene report
  step will run (`reject_whitespace_in_file_name` in `modules/utils.nf`). It is the one input
  whose name cannot contain a space; see "Input File Names"
- rejects `pdc.gene_level_data` without `skyline.group_by_gene` when the gene report step
  will run (the same gate as the check above). That step reads the QC database and stops
  with `Precursors in database must be grouped by gene!` unless `MERGE_REPORTS` built it
  with `--groupBy=gene`, and it runs last, so the run would otherwise fail only after
  everything else had finished (audit item R72; `test-pdc-gene-data-without-group-by-gene.config`)
- registers the Slack notification handler as the first statement of the workflow block,
  before `validateParameters()`, and sends the Slack "started" message as its last statement
  (see "Slack notifications" under Configuration Model)

Checks inside channels:

Most checks run while the workflow block is being executed, before any channel carries a
value, and stop the run with one error. A few can only be made once inputs have been listed
or downloaded, so they sit inside a channel operator: the validation barrier in
`get_ms_files` (section 3), the PDC metadata check in `get_pdc_files`, the library check of
the no-search branch and the DIA-NN calibration summary
(`subworkflows/diann/calibrate.nf`, which stops the run when no file could be calibrated). Each of them asks `run_is_aborted()`
(`modules/utils.nf`) first and says nothing when it returns true. A new check of this kind
must do the same. The function reads Nextflow's session object, which is not a documented
interface; if a Nextflow version hides it, the function warns (`Could not read the run's
state`) and the checks behave as if no run were ever aborted.

Such a check goes in a `map` on the channel that feeds the next step, as the barrier and the
PDC metadata check do, and not in a `subscribe` block. A `map` holds back what follows until
the check has passed, and its error is printed as written. The PDC metadata check used to
call its function (`validate_pdc_partition`) from a `subscribe` block; the console then
showed only `Unexpected error [InvocationTargetException]`, with the message in
`.nextflow.log` (audit item R21), and the downloads started regardless.
`test-pdc-n-raw-files-too-large.config` is the negative test.

A `join` that needs every key on both sides is the same kind of check, made by Nextflow:
with `failOnMismatch: true` it printed `Join mismatch for the following entries: ...` under
the real message whenever a run stopped, because it was terminated with part of its input
(audit item R23). Such a join is made with
`join_or_fail(left, right, left_name, right_name)` (`modules/utils.nf`) instead, and a new
one must be too. It still stops a healthy run when a key is on one side only
(`test-diann-calibration-failure-ignored-skyline.config`), with one error that names every
such key and the side it was on (audit item R77), and says nothing when the run is
stopping. Do not use `failOnMismatch`.

When a run stops:

Nextflow stops a run in two ways, and a check inside a channel has to know both.

- It **aborts** the session after an error raised in the workflow script or in a channel
  operator, after a task that fails under the `terminate` error strategy, and on a signal.
  Running tasks are killed. `run_is_aborted()` is true. This is what a failed task does
  here: `terminate` is the default for a failure that a retry cannot cure
  (`conf/base.config`).
- It **cancels** the session after a task that fails for good under `finish`. Running tasks
  are left to end. `run_is_aborted()` is false; `run_is_stopping()` is true in both cases.
  `finish` was the default until 2026-12, and a configuration can still set it.

A failed task ends its process, and so the channels after it, a moment before either flag
is set, which is why `join_or_fail()` waits a few seconds before it believes a mismatch, and
why the calibration summary counts its inputs.

In both cases Nextflow terminates every operator, and an operator that collects or pairs its
input answers as if the input had ended. A cancelled run has a second problem, which is why
`finish` is not the default any more (audit item R46): Nextflow then waits for every
operator to end, and a `concat` whose current input was cut short subscribes to its next
input with a new operator that nothing terminates. When that input comes from a step that
will now never run, Nextflow never exits (seen on 25.10.4, 26.04.6 and 26.10.7).
An aborted run does not wait for its operators. So: keep `terminate`. Going back to `finish`
needs either a Nextflow in which this is fixed, or a guard that terminates the late
operators; one was written and tested and not taken (the R46 entry of the audit says where
it is). Every `concat` with an input that depends on a later step is a place where a
cancelled run can hang, and the workflow has about fifty.

The reason: when Nextflow aborts a run it terminates every operator, and a collecting
operator (`toList`, `groupTuple`, `ifEmpty`) answers by emitting what it has gathered so far.
After an error raised while the workflow was still being built that is nothing at all, so a
check for missing input fires on a run that never listed anything. Its error is logged in a
race with the real one, and Nextflow prints only the first error logged, so a bad
config could be reported with the wrong message, for example "No spectra files matched" for
directories that do hold files (audit item R20).

Relevant files:

- `main.nf`
- `modules/utils.nf`
- `nextflow.config`
- `nextflow_schema.json`

### 2. Panorama authentication setup on AWS

If the active profile is exactly `aws` and the run needs authenticated Panorama access,
`main.nf` creates or updates an AWS Secrets Manager secret containing `PANORAMA_API_KEY`.

The current auth-detection logic checks these inputs:

- `panorama.upload`
- `fasta`
- `skyline.fasta`
- `spectral_library`
- `replicate_metadata`
- `skyline.template_file`
- `quant_spectra_dir`
- `chromatogram_library_spectra_dir`
- `carafe.spectra_file`
- `carafe.spectra_dir`
- nested `skyline.skyr_file`

Relevant files:

- `main.nf`
- `modules/aws.nf`

### 3. Wide-window MS input resolution

The main wide-window branch is handled either by `subworkflows/get_pdc_files.nf` or
`subworkflows/get_ms_files.nf`.

For non-PDC runs, `get_ms_files`:

- accepts a local path, list of paths, or a batch map for `quant_spectra_dir`
- derives a regex from either `*_glob` or `*_regex`
- lists local files matching the regex
- lists matching files from authenticated Panorama or Panorama Public
- randomly samples files per batch when `files_per_quant_batch` is set
- enforces that every expected batch produced at least one matched file, raising a
  user-facing error before any downstream stage so misconfigured globs/regexes do not
  surface as opaque join-mismatch errors deeper in the workflow. A local directory without
  a match is rejected while the workflow is built ("No spectra files matched the glob/regex
  in local directories"); a Panorama folder without one is only known after its listing, and
  is rejected by the validation barrier, a channel operator ("No spectra files matched the
  glob/regex:"). The barrier is silent when the run is already being aborted (section 1,
  "Checks inside channels")
- enforces that all matched files have one MS-file type
- enforces a caller-supplied `allowed_extensions` allow-list, so engine/format
  incompatibilities (e.g., Bruker `.d.zip` with EncyclopeDIA, Cascadia or Osprey) fail fast
  with a clear error instead of an opaque tool-internal failure later. `main.nf`
  derives the allow-list from `params.search_engine`:
  - `'encyclopedia'`, `'cascadia'`, `'osprey'` → `['raw', 'mzML']`. Osprey can read a Bruker
    `.d` directory but ignores its ion mobility, so it is refused for Osprey too
  - `'diann'`, `null` (no-search), or `params.msconvert_only == true` → `['raw', 'mzML', 'd.zip']`
- resolves one of:
  - `.mzML`
  - `.raw`
  - `.d.zip`
- either:
  - leaves mzML unchanged
  - converts RAW to mzML with ProteoWizard
  - extracts `.d.zip` into a Bruker `.d` directory

Where a `.d.zip` is extracted depends on where it comes from:

- from Panorama (or the PDC, section 5): by the task that downloads it
  (`PANORAMA_GET_MS_FILE`, `PANORAMA_PUBLIC_GET_MS_FILE`, `GET_FILE`). The task declares the
  `.d` directory as its output and removes the archive, so the download cache
  (`panorama_cache_directory`, a `storeDir`) holds the directory and never the archive. The
  `storeDir` skips the task on a later run when the directory is there. Until 2026-12 the
  download stored the archive and a second task stored the directory beside it; nothing read
  the archive again, and it doubled what a Bruker data set took in the cache. An archive left
  in a cache by that code is not looked at any more and can be deleted
- from a local directory: by `UNZIP_DIRECTORY` (shown in logs as `UNZIP_BRUKER_D`). The
  archive is the user's own file and stays where it is; the directory goes to the download
  cache

Both use the same shell text (`extract_bruker_d_script` in `modules/utils.nf`): the archive
is extracted in a directory made inside the task directory and the `.d` directory is renamed
into place. Not in `/tmp`, which can be another file system (the container's own layer under
Docker, the host's `/tmp` under Apptainer): the files were then written twice, and under
Apptainer the temporary directory was left on the host. `unzip` is used where the image has
it; the PDC and Panorama client images have none, and Python's `zipfile` module is used there.

It emits:

- `ms_file_ch`
  The downstream MS inputs actually used by search and Skyline.

- `converted_mzml_ch`
  Only mzMLs produced by msconvert.

- `file_json`
  The names of the MS files, as a JSON list (or a JSON map of batch name to list), consumed
  by replicate-metadata validation.

Channel convention:

- `ms_file_ch` is typically `tuple(batch_name, path)`
- non-batch runs use `batch_name = null`

Important detail:

- batch mode is determined in `main.nf` from
  `params.quant_spectra_dir instanceof Map || params.pdc.batch_file != null`

Schema note:

- the helper workflow can handle more shapes than the schema explicitly documents
- the public interface for batching is either a `quant_spectra_dir` Map (non-PDC) or
  `pdc.batch_file` (PDC)

Relevant files:

- `subworkflows/get_ms_files.nf`
- `modules/msconvert.nf`
- `modules/panorama.nf`

### 4. Optional narrow-window / GPF input resolution

If `params.chromatogram_library_spectra_dir` is set, `main.nf` runs the same
`get_ms_files` helper for narrow-window data.

Those files are used only by search engines that support a chromatogram-library step.
`main.nf` also builds:

- `all_ms_file_ch`
  All resolved MS inputs for run-details generation.

- `all_mzml_ch`
  Only converted mzML outputs, used later for Panorama upload in the full workflow.

### 5. PDC input branch

If `params.pdc.study_id` is set, `main.nf` bypasses normal spectra discovery and uses
`subworkflows/get_pdc_files.nf`.

That path:

- fetches study metadata with `PDC_client` (without `--nFiles`, so the full study file
  list is visible Nextflow-side), unless `params.pdc.metadata_tsv` is supplied
- converts metadata to Skyline annotations
- accepts metadata in `.json` or `.tsv` form
- partitions the file list into a quant set (first `pdc.n_raw_files` entries, or all
  files when null) and an optional Carafe subset (named or randomly sampled — see
  Section 9), then downloads the union with `PDC_client file`
- supports `.raw` and `.d.zip` inputs
- a `.d.zip` is extracted by the `GET_FILE` task that downloads it, which emits the `.d`
  directory and stores only that (section 3). `GET_FILE` emits the PDC's file name beside
  the path, because the two then differ and roles and batches are keyed on the PDC's name
- converts RAW to mzML unless `use_vendor_raw` is enabled
- emits Skyline-ready annotations that override user-supplied replicate metadata
- emits separate `wide_ms_file_ch` (main quant) and `carafe_pdc_ms_file_ch` (Carafe-only
  files) channels by joining post-conversion file stems against the role lookup; only
  the quant subset participates in the main analysis manifest and Panorama upload

PDC batch mode:

- if `params.pdc.batch_file` is set, the workflow reads a TSV file with `file_name` and
  `batch` columns that assigns each downloaded PDC file to a named batch
- the batch file is validated: every downloaded file must appear in the batch file and
  every file in the batch file must be present in the downloaded files
- downloaded files are emitted as `[batch_name, file]` tuples instead of `[null, file]`
- `use_batch_mode` is set to `true`, activating the same downstream per-batch Skyline
  document creation used by the non-PDC `quant_spectra_dir` Map path
- batch names are extracted from the batch file in `main.nf` and passed to the Skyline
  workflow as `batch_name_list`
- if `pdc.batch_file` is not set, behavior is unchanged: `[null, file]` tuples,
  single Skyline document

Additional behavior:

- if `skyline.document_name` is still `'final'`, the final Skyline document name is replaced
  with the PDC study name
- a study name fetched from PDC is made file-name safe by `PDC_client studyName --normalize`,
  which turns every run of characters other than letters and `_` into a single `_` (so it
  never contains a space, but can begin or end with `_`). With `pdc.metadata_tsv` the name is
  `pdc.study_name`, or `pdc.study_id` when that is null, taken as it is from the config.

Constraints:

- when `pdc.study_id` is set and `msconvert_only` is `false`, `search_engine` must be `'diann'`.
  EncyclopeDIA, Cascadia, Osprey and no-search mode are rejected at startup with an informative error.
  `msconvert_only` runs are exempt because no search executes.

Relevant files:

- `subworkflows/get_pdc_files.nf`
- `modules/pdc.nf`

### 6. `msconvert_only` early-exit mode

If `params.msconvert_only` is true, `main.nf`:

- resolves MS inputs
- writes `nextflow_run_details.txt`
- optionally uploads the resolved MS outputs to Panorama
- returns before auxiliary-input resolution, search, Skyline, QC, and checksum packaging

Important accuracy note:

- the Panorama upload helper is named `panorama_upload_mzmls`
- in this branch, `main.nf` passes `all_ms_file_ch`, not `all_mzml_ch`
- that means the uploaded files are the resolved downstream MS inputs, which are usually
  mzMLs, but may be extracted Bruker `.d` directories if that mode was selected. They can no
  longer be vendor RAW files: `use_vendor_raw` with `msconvert_only` is rejected at startup
  (see § 1), because it would skip the only step this mode exists to run.

### 7. Auxiliary input resolution

`subworkflows/get_input_files.nf` resolves:

- `params.fasta`
- `params.skyline.fasta`
- `params.spectral_library`
- `params.skyline.template_file`
- `params.skyline.skyr_file`

Current behavior:

- local files are supported
- authenticated Panorama URLs are supported
- Panorama Public is not implemented for these auxiliary inputs
- if no Skyline template is provided, the default template is fetched from the GitHub raw URL
  in `params.default_skyline_template_file`
- a Skyline template of the user's is compared with `digestion.*` and `precursors.*` here (`check_template_digestion()`): while the workflow is
  being built when it is local or a URL, so before any task starts, and in a `map` on the download task when it is on Panorama and
  needs a login

Important implementation quirks:

- `params.skyline.skyr_file` supports multiple files
- private Panorama `.skyr` downloads work only when auth setup was triggered earlier
- `fasta` and `skyline.fasta` are resolved independently: each is downloaded when its own
  value is a private Panorama URL, by its own alias of `PANORAMA_GET_FILE`
  (`PANORAMA_GET_FASTA`, `PANORAMA_GET_SKYLINE_FASTA`). They need separate names because
  Nextflow refuses a second call of one process name in a workflow. Until 2026-11-28 the
  decision for `skyline.fasta` was made by looking at `fasta` (audit item C3), so any mix of
  a local and a Panorama FASTA, and two Panorama FASTAs, stopped at startup.
  `test-skyline-fasta-panorama.config` and `test-fasta-both-panorama.config` cover it

Relevant files:

- `subworkflows/get_input_files.nf`
- `modules/panorama.nf`

### 8. Replicate metadata resolution

For non-PDC runs, `subworkflows/get_replicate_metadata.nf` fetches the replicate metadata,
then checks and cleans it. It runs at the start of the run, beside the conversion of the MS
files, so that a file the later steps cannot use stops the run in its first minute and not
at the annotation step, after the search.

Where the file comes from:

- a local file: used where it is
- an authenticated Panorama URL: fetched by `PANORAMA_GET_FILE` (shown in logs as
  `PANORAMA_GET_REPLICATE_METADATA`)
- a Panorama Public URL: fetched by `PANORAMA_PUBLIC_GET_FILE` (shown as
  `PANORAMA_PUBLIC_GET_REPLICATE_METADATA`), with Panorama's public key. That process has
  no `storeDir`, unlike the MS file downloads: a cached copy would hide an edit to the file
- no metadata: an empty placeholder file named `EMPTY`, and no validation

The check is `VALIDATE_REPLICATE_METADATA` (`modules/metadata.nf`). It runs
`metadata-validate`, a program of this project with its own repository
(`mriffle/nf-skyline-dia-ms-metadata-validate`) and image (`images.metadata_validate`). The
program is given the metadata file, `file_json` from the MS-input resolver, and the report
parameters that name metadata columns or values (`qc_report.color_vars`, and
`batch_report.batch1`, `batch2`, `covariate_vars`, `control_key` and `control_values`). It:

- repairs what is safe to repair: a byte-order mark, blank lines and rows, spaces around
  column and replicate names, and columns with no name and no values (what an Excel export
  with empty trailing columns has)
- stops the run, exit status 1, for what is not: rows with too few or too many cells,
  repeated column names or replicates, an MS file with no row, a report parameter naming a
  column that does not exist, and the characters the later steps cannot carry (a double
  quote or a line break in a name or a value). Every problem is listed, with its line
- writes the cleaned file, under the name of the input, and a report of what it repaired
  (`<name>.validation_report.txt`). A file that needed no repair is copied byte for byte

**The cleaned file replaces the user's file from here on**: it is what
`ANNOTATION_TSV_TO_CSV`, the QC report and the Panorama upload are given. Both files are
published to `replicate_metadata/` in the results.

One repair exists only because of the step that follows. `dia_qc metadata_convert`
(`ANNOTATION_TSV_TO_CSV`) drops whatever follows the last dot of a replicate name, whether
or not it is a file extension, so the replicate `S_1.5ug` would reach Skyline as `S_1`. The
validator writes such a name with the extension of its MS file (`S_1.5ug.raw`), which
the conversion step then cuts back to the right name. The program's README has the rules and
the experiment that set them.

`metadata-validate` replaced `dia_qc validate params` on 2026-12-04. That tool accepted
files with empty unnamed columns, repeated column names, ragged rows and repeated
replicates, each of which failed or went wrong only later; the first of them stopped a run
at `SKYLINE_ANNOTATE_DOCUMENT` after its search (audit item R56).

What a stub run tests of this: the wiring and the names. The stub of
`VALIDATE_REPLICATE_METADATA` copies the file as the program does when nothing needs
repair, and writes the options it was given into its log
(`metadata_validate_options: ...`), so a stub expectation can check that a report parameter
reached the command line (`test-diann-metadata-panorama-public.config`). The program's own
behaviour is tested in its repository.

Relevant files:

- `subworkflows/get_replicate_metadata.nf`
- `modules/metadata.nf`
- `modules/panorama.nf`

### 9. Optional Carafe library generation

If any of `params.carafe.spectra_file`, `params.carafe.spectra_dir`,
`params.carafe.pdc_files`, or `params.carafe.pdc_n_files` is set, `workflows/carafe.nf`
generates a spectral library before the main search branch. The four input sources are
mutually exclusive; the PDC-driven options additionally require `params.pdc.study_id`.

This step does not run when the search engine is Osprey. `carafe.spectra_file` and
`carafe.spectra_dir` then name the files Osprey tunes its own prediction models on; see "Osprey
branch".

Current Carafe behavior:

- `carafe.spectra_file` remains the backward-compatible single-file input
- `carafe.spectra_file` may be local or an authenticated Panorama URL
- `carafe.spectra_dir` may be local or Panorama-backed and is filtered through:
  - `carafe.spectra_glob`
  - `carafe.spectra_regex`
- `carafe.spectra_dir` may resolve one or more spectra files for a single Carafe run
- supported spectra-file types are `.mzML`, `.raw`, and Bruker `.d.zip`
- `.raw` files are converted to mzML via msconvert; `.d.zip` files are extracted to `.d`
  directories and bypass msconvert: by `UNZIP_BRUKER_D` when the archive is in a local
  directory, by the download task when it comes from Panorama or the PDC (section 3). The
  extracted `.d` directories are cached in `panorama_cache_directory` (via `storeDir`), so
  extraction is skipped on re-runs
- all resolved spectra inputs (mzML files and/or `.d` directories) are staged into the Carafe
  work directory and Carafe is invoked with `-ms "."`
- PDC-driven Carafe input (`carafe.pdc_files` or `carafe.pdc_n_files`) bypasses
  `get_carafe_ms_files` and consumes pre-resolved post-conversion files supplied by
  `get_pdc_files`:
  - `carafe.pdc_files` is an explicit list of PDC file names; entries already in the
    main quant download set (within `pdc.n_raw_files`) are reused, and entries outside
    that set are downloaded additionally for Carafe but do not enter the main analysis
  - `carafe.pdc_n_files` is a random sample size drawn from the main quant set, seeded
    by `params.random_file_seed`; the sample is always a subset of the main quant set
    so no extra downloads occur
  - validation: `carafe.pdc_n_files <= pdc.n_raw_files` (when both set), all
    `carafe.pdc_files` names exist in the study, and `pdc.n_raw_files <= total study
    file count`
- local alternative inputs may be requested through:
  - `carafe.carafe_fasta`
  - `carafe.diann_fasta`
  - `carafe.peptide_results_file`
- if `carafe.peptide_results_file` is absent, a small DIA-NN build-lib + search step creates
  the peptide-results input
  - both steps publish to `<result_dir>/carafe/diann_search/`, not to `diann/`; Carafe itself
    publishes to `<result_dir>/carafe/`
- the output library format is chosen from `params.search_engine`
  - `diann` if the search engine is DIA-NN
  - `diann` by default when `search_engine == null`
  - Encyclopedia-style output for other search engines

Carafe's modifications:

- `CARAFE` is given `-fixMod`, `-varMod`, `-maxVar` and `-mode` by the workflow, from the
  modification parameters, before `carafe.cli_options`, and the training search is given the
  modifications too; see "Modifications". With the defaults that is `-fixMod 1 -varMod 0
  -maxVar 1 -mode general`. Until 2026-12 three parameters of Carafe's own did this
  (`carafe.include_phosphorylation`, `carafe.include_oxidized_methionine`,
  `carafe.max_mod_option`), the default was to say nothing, and Carafe then used its own
  default, oxidized methionine (audit item R82)
- `CARAFE_DIANN_SEARCH` stops when DIA-NN identified no precursor in the training files
  (audit item R83)
- the peptides and charges to predict come from `digestion.*` and `precursors.*`, before `carafe.cli_options`, and the library of the
  training search is predicted for the same ones; see "Peptides and charges"

Carafe's image and device (`modules/carafe.nf`):

- Carafe is published as two images that differ only in their PyTorch build
  (https://github.com/mriffle/carafe-docker): `images.carafe`, CPU only, and
  `images.carafe_gpu`, which adds the CUDA libraries and is more than 4 GB larger. The
  process runs in the GPU image only when `carafe.use_gpu` is true (default false), so a run
  without a GPU never pulls it
- the process sets `containerOptions` itself, and a directive in a process replaces the one
  `conf/base.config` sets for all processes. It therefore repeats that file's
  `--user $(id -u):$(id -g)` for Docker on the `standard` profile, so that Carafe runs as the
  invoking user as it did before, and leaves it out for other engines, which do not know the
  option (see "Container engines" under Containers and External Programs)
- with `carafe.use_gpu` the process passes `-device gpu` and adds the options from
  `gpu_container_options()` (`modules/utils.nf`): `--gpus all` for Docker, `--nv` for
  Apptainer and Singularity. Under WSL2, recognised by the directory `/usr/lib/wsl/lib` on
  the machine Nextflow runs on, Apptainer also gets
  `--bind /usr/lib/wsl:/usr/lib/wsl --env LD_LIBRARY_PATH=/usr/lib/wsl/lib`: the driver
  libraries are there, `--nv` does not bind them, and without them PyTorch finds no GPU.
  Cascadia has its own copy of the Docker and `--nv` options and not the WSL2 part
- without it the process passes `-device cpu`
- Carafe does not fail when it is told to use a GPU and cannot (none exposed, driver too old,
  an unsupported card): it prints `GPU is not available! Use CPU instead.` and runs on the
  CPU. The script therefore records the device Carafe reported (`GPU is enabled!` in its
  log) as the output value `device`, and `run_carafe` prints a warning when `carafe.use_gpu`
  is true and that value is not `gpu`. The warning comes when Carafe has finished, not when
  it starts, because the process's outputs are the only thing the workflow sees
- the script sets `CUDA_CACHE_DISABLE=1`. On a GPU the NVIDIA runtime otherwise creates
  `$HOME/.nv/ComputeCache`, and the script makes the task directory its `HOME`. When the
  container runs as root (Docker on any profile but `standard`) that directory belongs to
  root with mode 700, and Nextflow, which looks through the task directory for the outputs
  as the user, stops with `AccessDeniedException: …/.nv` although Carafe exited 0 (seen in
  a real run, 2026-12-04). The cache was empty after a whole run
- the process does not ask the executor for a GPU (no `accelerator`, no `clusterOptions`).
  On SLURM or AWS Batch the user sends the task to a GPU node with a `withName: 'CARAFE'`
  selector. Not tested: see TESTING.md, "Known gaps"
- the path of the JAR is built from `CARAFE_VERSION`, which the images set, so an image of
  another Carafe version given as `images.carafe` needs no change to the script

Main-workflow behavior:

- if both Carafe and `params.spectral_library` are set, Carafe overrides the user library

Carafe's library and the search engines:

- the search-engine branches learn that the library they are handed is Carafe's from
  `carafe_library_requested()` (`modules/utils.nf`), not from `params.spectral_library`,
  which may be unset or may name a library Carafe's has replaced
- DIA-NN reads Carafe's library (`-lf_type diann`) as it is
- EncyclopeDIA cannot: Carafe's library for it (`-lf_type encyclopedia`) is a tab-separated
  table, and EncyclopeDIA 2.12.30 stops with "Can't read library file type". The EncyclopeDIA
  branch converts it to a `.dlib` first (`ENCYCLOPEDIA_CARAFE_TSV_TO_DLIB`; see that branch).
  Until 2026-12-04 the branch required `params.spectral_library` and chose its conversion
  from that parameter's extension, so this combination could not run (audit item C5)

Relevant files:

- `workflows/carafe.nf`
- `subworkflows/run_carafe.nf`
- `subworkflows/get_input_file.nf`
- `modules/carafe.nf`
- `modules/diann.nf`
- `modules/msconvert.nf`

### 10. DIA search dispatch

`workflows/dia_search.nf` routes execution to one of five branches:

- no-search
- EncyclopeDIA
- DIA-NN
- Cascadia
- Osprey

The shared output contract is:

- search-engine version text
- all search files intended for downstream upload
- search-file statistics text
- final spectral library for Skyline
- FASTA to use downstream

## Search Engine Branches

### No-search branch

Triggered when `params.search_engine == null`.

Behavior:

- requires Skyline not to be skipped
- requires a non-empty spectral-library channel
- skips search execution
- passes the provided library directly to Skyline
- emits empty search-version, search-files, and search-file-stats channels

### EncyclopeDIA branch

Implemented in:

- `subworkflows/encyclopedia/main.nf`
- `subworkflows/encyclopedia/encyclopedia_search.nf`
- `modules/encyclopedia.nf`

Behavior:

- requires `params.fasta`
- requires a library: `params.spectral_library`, or Carafe's (`carafe_library_requested()`).
  With neither, the run stops at startup
- when the library is Carafe's, converts it to a `.dlib` with `ENCYCLOPEDIA_CARAFE_TSV_TO_DLIB`
  (EncyclopeDIA's `-convert -prositcsvtolibrary`), published in
  `encyclopedia/convert-carafe/`. `params.spectral_library` plays no part then, whatever
  its extension
- otherwise converts a `.blib` to `.dlib` when needed
- if narrow-window data exists, searches narrow mzMLs and builds a chromatogram `.elib`
- runs wide-window quantification using the chosen library
- gives each per-file search the user's option string and, when `digestion.enzyme` needs one, `-enzyme`; a null string is an empty one
  (until 2026-12-31 it stopped the run: `A process input channel evaluates to null`, which `resources/pipeline.config` ran into)
- emits:
  - the final combined `.elib`
  - peptide quant output
  - protein quant output

Constraint:

- batch mode is not supported

Converting Carafe's library, as seen in real runs (2026-12-04, EncyclopeDIA 2.12.30, Carafe
2.0.0):

- 845,627 precursors (a 1.8 GB table) became a 432 MB `.dlib` in 45 seconds, none lost
- the conversion is given the search FASTA, as the `.blib` conversion is. The converter
  ignores the protein column of the table and looks every peptide up in that FASTA; an entry
  whose peptide is not found is dropped, and the log says how many. So with a
  `carafe.carafe_fasta` that differs from `fasta`, the library is cut down to `fasta`
- a modification name the converter does not know becomes a modification of mass zero
  (`[+0.0]`) without any message, and the precursor m/z is worked out without it. Carafe's
  names for carbamidomethylation and oxidation are known. Its names for phosphorylation
  (`modifications.variable` with `Phospho@...`) are not: Carafe writes `[Phosphorylation (ST)]` and
  `[Phosphorylation (Y)]`, the converter knows `[Phospho (STY)]`. The process converts a
  copy of the table with those two names replaced. A phospho library of 2,309,510
  precursors (5.7 GB) converted in under two minutes within a 10 GB heap, 1,677,600 entries
  carrying +79.966331 and the neutral-loss fragments kept; no search was run with it
- for any other unknown name the process fails: it stops when the `.dlib` contains a
  `[+0.0]`
- EncyclopeDIA's other table converter (`-openswathTSVToLibrary`) ran out of memory on the
  same file
- searching a library predicted for a whole FASTA is slow: 24 to 30 minutes per file on
  4 CPUs with a 5,099-protein FASTA, against under a minute with a small `.blib` library

EncyclopeDIA returns 0 after most failures (audit item R16; 2.12.30 and 3.0.0, each step made
to fail by hand on 2026-12-11), so three steps check what was written before they end:

- `ENCYCLOPEDIA_BLIB_TO_DLIB`, `ENCYCLOPEDIA_DLIB_TO_TSV` (both also run on the DIA-NN branch,
  for a `.blib` or `.dlib` library) and `ENCYCLOPEDIA_CREATE_ELIB` stop the task when the
  output file is missing or empty, and when the library has no entries
- a library with no entries is what the `.blib` conversion writes, with exit status 0, when
  the FASTA holds none of the library's peptides (the wrong FASTA, or a file that is not a
  FASTA). The message names `fasta` and `spectral_library`. A FASTA that holds only some of
  them still cuts the library down without any message but a line in the log
- the entries of a `.dlib` or `.elib` are counted with `sqlite3`, which both EncyclopeDIA
  images have. With an image that lacks it (`images.encyclopedia` is a parameter) that one
  check is left out
- `ENCYCLOPEDIA_SEARCH_FILE` has no such check: a search that fails returns 1
- a script for a new EncyclopeDIA call needs the same checks: do not rely on its exit status

### DIA-NN branch

Implemented in:

- `subworkflows/diann/main.nf`
- `subworkflows/diann/calibrate.nf`
- `subworkflows/diann/build_library.nf` and `subworkflows/diann/search_and_summarise.nf`,
  the two halves of a search
- `modules/diann.nf` (and `modules/diann_calibration_parser.sh`)
- `modules/encyclopedia.nf` for library conversion

Behavior:

- requires `params.fasta`
- uses a supplied library when present
- converts `.blib` or `.dlib` libraries into DIA-NN TSV when required
- otherwise predicts a library from FASTA
- for each search, calibrates the mass accuracies and scan window when any of the search's
  three tolerance parameters is unset (`DIANN_CALIBRATE`)
- without narrow-window data: builds an empirical library from the files to be quantified
  (half A: `DIANN_FIRST_PASS` per file, then `DIANN_ASSEMBLE_LIBRARY`), then searches the
  same files against it (half B: `DIANN_SECOND_PASS` per file, then `DIANN_SUMMARY`), with
  one set of tolerances for both halves
- with narrow-window data: half A runs on the narrow-window files and half B on the files to
  be quantified, each with its own tolerances
- builds a Skyline `.blib` unless Skyline is skipped
- accepts a single MS file in either search: the same steps run on it. Until 2026-12 a
  check inside the channels stopped a run in which a DIA-NN search had fewer than two files
  (audit item R41); an input that matches no file is stopped where the files are listed
  (`test-diann-single-file.config`, `test-diann-narrow-window-single-file.config`)

```
no narrow-window data:  T = calibrate(wide, L0);  E = A(wide, L0, T);  B(wide, E, T)
narrow-window data:     Tn = calibrate(narrow, L0);  E = A(narrow, L0, Tn);
                        Tw = calibrate(wide, E);  B(wide, E, Tw)
```

`L0` is the starting library (predicted, user-supplied or from Carafe), `E` the empirical
library. Each half is called once per run. `DIANN_MBR` (one DIA-NN job with `--reanalyse`
over every file), the unreachable `DIANN_SEARCH` and `diann_search_serial`, and
`diann_search.nf` were removed in 2026-12. `CARAFE_DIANN_SEARCH`, a one-job `--reanalyse`
search that feeds Carafe, keeps its structure and its `script:` text.

The two halves, and what each step is given (`T` is the three tolerance flags, `S` is
`diann.search_params`):

| Step | Inputs | DIA-NN flags after the files |
|---|---|---|
| `DIANN_FIRST_PASS` | one MS file, starting library | `S T` |
| `DIANN_ASSEMBLE_LIBRARY` | MS file **names**, every first-pass `.quant`, starting library | `--use-quant --gen-spec-lib S T <profiling>`, plus `--direct-quant` on versions that write parquet |
| `DIANN_SECOND_PASS` | one MS file, empirical library | `S T` |
| `DIANN_SUMMARY` | MS file **names**, every second-pass `.quant`, empirical library | `--use-quant S T`, plus `--no-prot-inf` when the library is a parquet file |

`DIANN_FIRST_PASS` and `DIANN_SECOND_PASS` are one process, `DIANN_FILE_SEARCH`, included
under the two names (in `build_library.nf` and `search_and_summarise.nf`), so that the two
scripts cannot drift apart and each pass can be selected on its own with `withName`. A
selector on `DIANN_FILE_SEARCH` matches both (checked on Nextflow 25.10.4 and
26.04.0; `test-diann-narrow-window-tolerances.config`). The process was called `DIANN_QUANT` until
2026-12; a user config with `withName: DIANN_QUANT` no longer matches anything.

Task names: `dia_search:diann:diann_build_library:DIANN_FIRST_PASS`,
`...:diann_build_library:DIANN_ASSEMBLE_LIBRARY`,
`...:diann_search_and_summarise:DIANN_SECOND_PASS`, `...:diann_search_and_summarise:DIANN_SUMMARY`,
`...:diann_calibrate_{subset,quant}:DIANN_CALIBRATE`. `dia_search:diann:DIANN_BUILD_LIB`,
`dia_search:diann:BLIB_BUILD_LIBRARY` and `carafe:DIANN_SEARCH` are as they were.

Resources (`modules/diann.nf`; measured on six files with a 3.1-million-precursor library:
assemble 3.0 GB and at most 5 cores, second pass under 1.2 GB and no faster beyond 8 threads
on 2.3.0 or 4 on 1.8.1, summary under 0.8 GB and at most 5 cores):

| Process | cpus | memory | time |
|---|---|---|---|
| `DIANN_CALIBRATE`, `DIANN_FIRST_PASS` | 8 | `max(16 GB, 2 x (MS file + library))` | `4.h * task.attempt` |
| `DIANN_SECOND_PASS` | 8 | `max(8 GB, 2 x (MS file + library)) * task.attempt` | `4.h * task.attempt` |
| `DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY` | 8 | `max(16 GB, 2 x (library + total .quant size)) * task.attempt` | `4.h * task.attempt` |

The two passes share one definition, so the memory closure tells them apart by
`task.process`. Memory of the two multi-file steps with hundreds of files has not been
measured. The `process_high_constant` label stays in `conf/base.config`: Carafe and Cascadia
use it.

Design decisions and their reasons. Each is explained for users, with the statements of
DIA-NN's author it rests on and our own measurements, in `docs/source/diann_design.rst`; a
comment at the place each is made in the source says the same in a few lines.

- **Every DIA-NN step of a search gets the same fixed `--mass-acc`, `--mass-acc-ms1` and
  `--window`.** DIA-NN's README strongly recommends fixed values whenever `.quant` files are
  reused; otherwise DIA-NN optimises again on the first run that has no `.quant` file. With
  fixed values the per-file step plus the multi-file step give output byte-identical to one
  DIA-NN job (measured on 1.8.1 and 2.3.0). The flags are built by `diann_tolerance_flags()`
  in `modules/diann.nf` and appended to `diann.search_params` in the search subworkflow.
  All three are always passed together.
- **The narrow-window and the wide-window search have separate parameters**
  (`diann.chrom_lib_mass_acc`, `diann.chrom_lib_mass_acc_ms1`, `diann.chrom_lib_scan_window`
  against `diann.mass_acc`, `diann.mass_acc_ms1`, `diann.scan_window`). Neither search ever
  uses the other's values: the value DIA-NN arrives at depends on the library searched, not
  only on the instrument, and the two searches use different libraries.
- **Unset values are calibrated** (`subworkflows/diann/calibrate.nf`, called once per search
  as `diann_calibrate_subset` and `diann_calibrate_quant`). `DIANN_CALIBRATE` runs DIA-NN in
  automatic mode, with no tolerance flag, on each of the `diann.calibration_n_files` largest
  files of the search (all of them when there are fewer) against the library that search
  uses; the values DIA-NN chose are read from its log; an unset value becomes the median of
  the usable files, a set one is used unchanged. This is the README's manual procedure. Ours:
  the median, the largest files, and the rule for unusable files.
- **A file DIA-NN could not calibrate is skipped.** DIA-NN exits 0 in that case, so the
  calibration task succeeds and records the file as unusable (all three log lines must be
  present, and both `Cannot perform mass calibration` and `Too few confident identifications`
  absent; the second was added after a real run in which DIA-NN 1.8.1 printed values from 14
  identifications against a 120-precursor library. `Cannot perform MS1 mass calibration`
  alone does not make a file unusable). Nextflow has no loops, so the
  replacement by the next-largest file is done in a fixed three rounds
  (`DIANN_CALIBRATE`, `DIANN_CALIBRATE_ROUND_2`, `DIANN_CALIBRATE_ROUND_3`, aliases of one
  process; a round with nothing to do starts no task). If no file is usable after the last
  round the run stops with a message that names the files tried and the parameters to set.
- **One number format** (`format_diann_tolerance()`): calibrated MS2 rounded half-up to a
  whole ppm, MS1 to the nearest 0.5 ppm, the scan window to a whole number, no trailing zeros;
  a user's value is not rounded, only printed without trailing zeros. The flag string is an
  input of every search task, so it is part of the resume key: the values copied from
  `calibration.tsv` into the parameters must give exactly the same string, and they do.
- **A separate calibration step, not the author's averaged-settings route**
  (`--individual-mass-acc --individual-windows` in the first pass, then one log line from the
  library step). That route needs no extra searches, but the first pass still runs with a
  different tolerance per file, and only the fixed-everywhere setup was shown to match a
  single DIA-NN job. The cost of ours: the calibration files are searched twice, and no
  search task starts until every file of the search is converted and calibration is done.
- **The second pass is a per-file step, not one MBR job, on every DIA-NN version, with no
  opt-out parameter.** One job searched the files in series, needed every MS file on one
  machine and could not be resumed part-way. For large experiments the author recommends
  reproducing MBR in two steps, an empirical library and then a search with it (README 2.3
  and `master`, where the library is made from a selection of runs); he says the two passes
  can run on separate machines (issue 1669) and that MBR can be reproduced by hand
  (discussions 1414 and 616). One task per file is the layout of his quantms recipe.
  Building the library from every file in that layout is ours. Measured: on 2.3.0 the report and the library are byte-identical to
  built-in MBR; on 1.8.1 the library is identical and 0.3 to 0.9% of the rows of either
  report are missing from the other (0.3% with three files, 0.6% with six and the full
  FASTA, 0.8 to 0.9% with a Carafe library, one row with a user-supplied library), most of
  them just under the 1% q-value threshold, which the maintainer accepted. The table is in
  the docs page. The Carafe case on 1.8.1 has a cause of its own: the per-file second pass
  loads the empirical library DIA-NN saved, whose entries have fewer fragments than the
  Carafe library's, where one job scored from the library in memory (fewer fragments in 62%
  of report rows; about 0.3% fewer precursors; audit item R47, accepted). On 2.3.0 the two
  forms are byte-identical with a Carafe library as well.
- **`--rt-profiling` for the main library**, the mode the author recommends (the quantms
  recipe; README from 1.9.2 on), and what the MBR job was given before.
- **The narrow-window search stops after building its library** (half A only, no second
  pass). DIA-NN's README (1.8.1, 1.9.2): MBR "should not be used for non-quantitative
  experiments, that is when you only want to create a spectral library". The library is the
  same with or without the second pass (measured), which used to run and be discarded.
- **The files to be quantified are searched once against the narrow-window library, with
  MBR off** (half B only). DIA-NN's author says not to use MBR with a DIA-based empirical
  library (README 2.0 to 2.3 and `master`, discussions 493 and 444). Measured on stand-in
  data: MBR on top of an empirical library lost 2% (2.3.0) and 11% (1.8.1) of precursors.
- **The assemble and summary steps get MS file names, not files.** The author's cluster
  recipe says no access to the raw data is needed there. Confirmed on 1.8.1 and 2.3.0, also
  with `--id-profiling`. These processes take the names as a `val` list and have no
  `stageInMode` directive.
- **Two guards around DIA-NN in those steps**, because DIA-NN exits 0 when a `.quant` file
  is missing or unusable and simply leaves the run out: before DIA-NN, every
  `<MS file name>.quant` must be in the task directory (`diann_quant_precheck_script`, in
  script and stub); after it, the log must hold `Reading quantification information: N files`
  for the right N and none of `Loading run`, `cannot load the file`, `failed to load the
  following files`, `cannot read the` (`diann_quant_postcheck_script`). The log is written
  through a pipe to `tee`, as in `DIANN_CALIBRATE`, so that it is complete when it is read.
- **File names are sorted in the channel that feeds those steps**
  (`ms_file_ch.map { it.name }.toSortedList()`) and again in the script. DIA-NN's output
  depends on run order (its author, issue 914). And a `val` list is hashed in order: an
  unsorted one would make `-resume` repeat the step, and everything after it, on every run.
- **The summary's report is paired with the speclib of the library that was searched;
  `--gen-spec-lib` is not passed there.** BlibBuild fails with "could not find precursorId"
  when a single-pass report is paired with a library generated in that same step (measured).
- **`--direct-quant` in the assemble step and `--no-prot-inf` in the summary step, on
  versions that write parquet.** Ours entirely: with them the library and the report are
  byte-identical to built-in MBR on 2.3.0. The assemble step decides from the image tag
  (`diann_writes_parquet()`; DIA-NN 1.8.1 does not know `--direct-quant`). The summary step
  decides from the type of the library file it was given, at run time
  (`diann_summary_names_script()`, shared by script and stub), so a stub run tests the
  hand-off between the halves.
- **The narrow-window library is built with `--rt-profiling`**, as every other library is.
  It was `--id-profiling` until 2026-12. The maintainer chose the mode on 2026-12-01 from a
  comparison on real narrow-window data (more precursors in the search of the files to be
  quantified on both DIA-NN versions, and library retention times closer to the observed
  ones); DIA-NN's author has made no statement about narrow-window data for either mode that
  we found. It is set in one place, `narrow_library_profiling()` in
  `subworkflows/diann/main.nf`; the numbers are in the docs page.
- **No modification option in `diann.fasta_digest_params` or `diann.search_params` by default;
  the workflow writes them.** `--unimod4` left the default digest string in 2026-12. Library
  prediction gets `--unimod4`, `--var-mod` and `--var-mods` from the modification parameters,
  and with DIA-NN 2 and `diann.site_scoring` every search step gets the `--var-mod` options
  again, which is what makes DIA-NN 2 score sites. `--monitor-mod` is never written. See
  "Modifications" and `docs/source/diann_design.rst`, "Modifications: which DIA-NN step is
  told, and site scoring"
- **Charge 3 as the highest by default (`precursors.max_charge`), and no
  `--met-excision`.** Ours: the default Skyline template takes charges 2 and 3 only, so
  charge-4 precursors were predicted, searched and then dropped (2,315 of 53,843 on six
  files, exactly the difference between the `.blib` and the document). `--met-excision` is
  what DIA-NN's README recommends for protein databases, but Skyline's FASTA digest cannot
  produce those peptides, so they would be dropped the same way. The digest options are written by the workflow
  (`diann_library_options()` in `modules/digestion.nf`), and `diann.fasta_digest_params` is empty by default; with the default parameters
  `DIANN_BUILD_LIB` is given the string it was given before, character for character.
- **`CARAFE_DIANN_SEARCH` is never calibrated.** It is one job, so its files already share
  one value. It gets the wide-window flags only when the user set all three, appended to its
  parameter string in `workflows/carafe.nf`; its script is untouched.

Calibration mechanics worth knowing before changing them:

- the log parser is a shell function in `modules/diann_calibration_parser.sh`, pasted into
  the task script by `diann_calibration_parse_script()`. It is a file of its own so that
  `test-resources/check-calibration-parser.sh` can run it on saved DIA-NN logs
  (`test-resources/diann-logs/`) without Nextflow or DIA-NN. Because it arrives through a
  helper function, an edit to the parser does not change the task hash: a resumed run keeps
  the calibration records it already has (see "Changing a process script")
- `calibration_round_files()` says which files each round is given, and the rounds and the
  summary all use it. Each of them first checks that the rounds before it returned one record
  per file they were given, and does nothing otherwise. `run_is_aborted()` alone is not
  enough here: when a task fails, Nextflow closes the channels after it a moment before it
  marks the session as aborted (and under the `finish` error strategy, which a configuration
  can set, never marks it), and `toList` hands on what had arrived.
  Without the count, a failure in any other step was followed by a false "DIA-NN could not
  calibrate any file"
- when the count is short the summary hands on **no** flags (`tolerance_flags` is filtered
  and stays an empty value channel), never an empty flag string, so no search task of that
  search is created. The count is also short in a run that is not stopping: a calibration
  task that failed under `errorStrategy = 'ignore'` returns no record. An empty string there
  ran every DIA-NN step of the search with no tolerance flag, exit status 0 and no
  `calibration.tsv` (audit item R48, found by the pre-merge review).
  `test-diann-calibration-failure-ignored.config` is the test; its stub marker is `calfail`.
  With Skyline on, such a run ends with a `Join mismatch` error, because the
  library Skyline waits for never arrives: the run is not stopping, so `join_or_fail()`
  reports the key that has no partner (`test-diann-calibration-failure-ignored-skyline.config`)
- a calibrated value is never rounded below one step (1 ppm, 0.5 ppm, 1 scan): DIA-NN reads
  0 as "choose automatically"
- `DIANN_CALIBRATE` pipes DIA-NN's standard output to `tee` instead of using `> >(tee ...)`
  as the other DIA-NN steps do, because the script reads the log straight after DIA-NN exits
  and bash does not wait for a process substitution
- files are ranked by size (`get_ms_input_size()` in `modules/utils.nf`, which sums a Bruker
  `.d` directory), then by name. When a search has no more files than
  `diann.calibration_n_files`, no size is read
- the tolerance flags travel as a **value** channel. A queue channel holding one item would
  let the per-file search run on one file and stop without an error
- lists passed through `combine` are wrapped in a one-element list, because `combine`
  flattens its items
- `calibration.tsv` is written with `collectFile` to `diann/calibration/` (wide-window
  search) or `diann/subset_library/calibration/` (narrow-window search); the per-file logs
  are published there by `DIANN_CALIBRATE`, whose `publishDir` path is a closure over its
  `publish_subdir` input. Neither is uploaded to Panorama
- every DIA-NN stub writes the parameter string it was given into its stub log, which is
  what lets `test-resources/check-stub-expectations.py` assert that the flags reached a step

Output naming by DIA-NN version:

- DIA-NN 1.8.x (the default image) writes a TSV precursor report and a `.tsv.speclib`; later
  versions (confirmed with 1.9.2 and 2.3.0) write a parquet report and a
  `.parquet.skyline.speclib`. `DIANN_SUMMARY` emits `quant.tsv` + `quant.tsv.speclib` or
  `quant.parquet` + `quant.parquet.skyline.speclib`, and `CARAFE_DIANN_SEARCH` detects which
  report DIA-NN produced and renames it to `carafe_input.tsv` or `carafe_input.parquet`.
- every consumer of those outputs must accept both sets. `BLIB_BUILD_LIBRARY` does so in
  `blib_build_input_script()`: BlibBuild is given only the speclib and derives the report's file
  name from it, so the staged files are renamed to a pair BlibBuild matches explicitly
  (`<name>-lib.parquet.skyline.speclib` + `<name>.parquet`, or `<name>-lib.tsv.speclib` +
  `<name>-report.tsv`). The `.blib` has the same name either way.
- between the halves the empirical library is `<name>.tsv.speclib` (1.8.x) or
  `<name>.parquet` (later), and the assemble step's own report `<name>_report.tsv` or
  `<name>_report.parquet`; `<name>` is `first_pass_library`, or `subset_library` for the
  narrow-window search. The
  report has its own name because on 2.x the library and the report would otherwise both be
  `<name>.parquet`. `DIANN_SUMMARY` emits `quant.tsv` + `quant.tsv.speclib` (a `cp -L` of the
  library it searched) or `quant.parquet` + `quant.parquet.skyline.speclib` (the file DIA-NN
  writes whenever it loads a parquet library), the names `DIANN_MBR` used to emit, so
  `BLIB_BUILD_LIBRARY` and everything after it are unchanged. DIA-NN 1.9.2 writes both
  `report.tsv` and `report.parquet` in every step, so versions are told apart by the library
  file, never by which report exists.
- DIA-NN names a per-file result after the whole MS file name (`a.mzML.quant`,
  `a.raw.quant`, `a.d.quant`) and looks for exactly that beside `--f a.mzML`. The stub of the
  per-file search writes the same name, so stub runs test the pairing.
- under `-stub-run` the DIA-NN stubs pick the set from the version in the `images.diann` tag
  (`diann_stub_output_names()`, `diann_writes_parquet()`): a version below 1.9 gives the 1.8.x names, anything else the
  newer names. Stub configs that keep the default image therefore cover the 1.8.x names, and
  `test-diann-v2-naming.config` covers the newer names. The `BLIB_BUILD_LIBRARY` stub runs the
  same renaming as the real script, so a consumer that handles only one set fails in CI.

Published layout (`<result_dir>/diann/`, and `<result_dir>/carafe/diann_search/` for Carafe's own search):

| Location | Contents |
|---|---|
| `diann/` | `quant.*`, `quant.*.speclib`, the second-pass `.quant` file and log of each file to be quantified, `diann.stdout` / `diann.stderr` of the summary step, `diann_version.txt`, `output_file_stats.txt`, the `.blib`, the predicted speclib and its logs (the main search's: see `carafe/diann_search/`) |
| `diann/calibration/` | per-file calibration logs and `calibration.tsv` |
| `diann/first_pass/` | without narrow-window data: first-pass logs (not the `.quant` files, see below), the assemble logs, the empirical library (`first_pass_library.*`) and its report |
| `carafe/diann_search/` | not under `diann/`: Carafe's own DIA-NN search. `CARAFE_DIANN_SEARCH` outputs, and the predicted speclib and logs of the `DIANN_BUILD_LIB` call in `workflows/carafe.nf`. (The search outputs used to land in `diann/` and overwrite the main search's logs, and then in `diann/carafe_search/`; the speclib was in `diann/` until 2026-12-03) |
| `diann/subset_library/` | everything from the narrow-window search but its `.quant` files: first-pass logs, the assemble logs, the library, its report, and its own `calibration/` |

The first-pass `.quant` files are not published in either place (since 2026-12-09, audit item
R68): `DIANN_ASSEMBLE_LIBRARY` takes them from the work directory and nothing reads them
afterwards. The per-file search is one process under two names, and a `publishDir` `pattern`
cannot depend on the task, so its `saveAs` closure returns null for a `.quant` file when the
task name ends in `DIANN_FIRST_PASS`. If that alias is renamed, the closure must change with
it (`test-diann.config` and `test-diann-narrow-window.config` check what is published).

The per-file search, `DIANN_ASSEMBLE_LIBRARY` and `DIANN_CALIBRATE` publish to different
places depending on where they are called, so they take a `val publish_subdir` input and
their `publishDir` path is a closure over it (works on the Nextflow versions of the
matrix). `DIANN_BUILD_LIB` does too, but its closure reads the task name
(`task.process.startsWith('carafe:')`) and it has no such input: a new input would change its
task hash, and a resumed run would repeat library prediction and everything after it. If the
Carafe workflow is ever renamed or nested, that test must change with it
(`test-diann-carafe-fixed-tolerances.config` checks where the files land). The files
uploaded to Panorama keep their names; the uploaded `.quant` files are the second-pass ones
(they were the first-pass ones while `DIANN_MBR` existed).

File checksums: the steps that have no MS files cannot hash them, so `DIANN_SECOND_PASS`
writes one record per MS file (`val hash_ms_file`; name, md5, size, in the format of
`output_file_stats.txt`; a `.d` directory is skipped), and the subworkflow's
`search_file_stats` is the summary's `output_file_stats.txt` plus those records.
`file_checksums.tsv` has the same rows as before. The narrow-window files are not hashed,
as before.

Capabilities:

- supports batch mode
- supports vendor RAW input through DIA-NN stage-in settings

### Cascadia branch

Implemented in:

- `subworkflows/cascadia/main.nf`
- `modules/cascadia.nf`

Behavior:

- runs Cascadia on the resolved wide-window MS inputs
- fixes scan numbers in per-file SSL results
- combines SSL files
- builds a `.blib`
- creates a FASTA from identified sequences for downstream Skyline import

Constraints:

- batch mode is not supported
- user-supplied spectral libraries are ignored with a warning

Practical note:

- the workflow always feeds Cascadia mzML: `use_vendor_raw` is rejected at startup with
  Cascadia (and with EncyclopeDIA), see section 1

### Osprey branch

Implemented in:

- `subworkflows/osprey/main.nf`
- `modules/osprey.nf`
- `check_osprey_params()` and `osprey_option_tokens()` in `main.nf` (startup checks)

Osprey is the DIA search engine of ProteoWizard (`pwiz_tools/Osprey`), C# on .NET 10. It runs
natively in `images.osprey` (see "Containers and External Programs"). The user-facing account,
with the reasons, is `docs/source/osprey.rst`. What was learned about the image before the
workflow was written is in `$NFDIA_TEST_HOME/osprey-dev/FINDINGS.md` (2026-12-13).

Behavior:

- requires `params.fasta` (checked in the subworkflow)
- a library from the user (`spectral_library`: `.blib`, DIA-NN `.tsv` or DIA-NN 2 `.parquet`)
  is searched as it is: Osprey adds a reversed decoy for each target, and the search steps get
  no library flag. `osprey.library_params` plays no part then
- otherwise `OSPREY_PREDICT_LIBRARY` predicts `osprey.predicted.blib` from the FASTA
  (AlphaPeptDeep and Chronologer, on the CPU, in Osprey), with `osprey.library_params`. That
  library holds the decoys beside the targets, so every search step gets
  `--decoys-in-library`
- with training files (`carafe.spectra_file`, or `carafe.spectra_dir` with its glob or regex),
  Osprey's prediction models are tuned on them first, in two more steps, and the library is
  predicted with the tuned models; see "Training files" below. The Java Carafe step
  (`workflows/carafe.nf`) never runs on this branch
- searches every MS file of every batch in one search with one library; batch mode is
  supported, with a Skyline document per batch, as on the DIA-NN branch
- the library Skyline imports is `osprey.blib`, written by `OSPREY_SECOND_PASS_FDR`: one
  `RefSpectra` row per precursor that passed the experiment-level FDR, with each run's peak
  boundaries in `RetentionTimes`, which Skyline uses. Its spectra are the searched library's,
  not observed ones. There is no `BLIB_BUILD_LIBRARY` step
- the FASTA handed on for Skyline is `params.fasta`
- a single MS file runs the same steps (the FDR steps get a run list of one)
- no narrow-window (chromatogram library) search, no PDC branch, no Bruker input: all
  refused at startup

Startup checks (`check_osprey_params()`, called from `main.nf` when `search_engine` is
`osprey` and not `msconvert_only`):

- `osprey.search_params` may not hold an option that has a parameter of its own (the message
  names the parameter: `--resolution`, `--fragment-tolerance`, `--fragment-unit`,
  `--run-fdr`, `--experiment-fdr`, `--protein-fdr`, `--fdr-level`, `--shared-peptides`), an
  input, output or step option or one the workflow passes itself (`-i`, `-l`, `-o`,
  `--fasta`, `--task`, `--threads`, `--output-dir`, `--cache-dir`, `--parallel-files*`,
  `--spectra-cache`, `--demux` and the rest of the list in the
  function), an option that says which peptides to predict (the message names the `digestion.*` or `precursors.*` parameter), another
  library-prediction option (the message says to move it to
  `osprey.library_params`) or a tuning option (to `osprey.training_params`)
- an option that is in none of the lists, a word that belongs to no option and an option without
  its value stop the run too (`check_osprey_option_syntax()`): Osprey would stop at the first
  only after the library was predicted, and ignores the second. The lists are those of Osprey
  26.1.2.361; a newer version's options have to be added. That version added four to those of
  26.1.1.348: `--check-for-updates`, `--update` and `--update-notice`, which make Osprey look for
  a newer version of itself and exit and are refused with the inputs and outputs, and
  `--decoy-method`, which is in no list yet and so is refused as an option that cannot be set
  there (it applies where Osprey makes the decoys, at prediction or in the search of a library
  without them, and Osprey refuses it beside `--decoys-in-library`, which the workflow gives the
  search steps of a predicted library: where it may go is not decided). `--keep-scores-parquet` and
  `--training-export` are refused (re-scoring would need a file scoring does not hand on), as are
  `--training-search`, `--decoy-pairing-manifest` (a file no step is given) and `--culture` (the
  workflow reads Osprey's messages). `--model-diagnostics` and `--fdrbench` get a warning: their
  reports stay in the work directory
- `fasta` must end in `.fasta` or `.fa` when Osprey predicts: it refuses any other name
- `osprey.library_params` may not hold any of the first two kinds, a tuning option or
  `--decoys-in-library`. `--device` and `--torch-runtimes` are of the second kind: the steps pass
  them by `carafe.use_gpu`
- `osprey.training_params` may not hold any of the first two kinds, a prediction option or
  `--decoys-in-library`
- `--decoys-in-library` is allowed in `osprey.search_params`: it is how a library that holds
  decoys already (`osprey.predicted.blib` from an earlier run) is searched. With a predicted
  library the workflow adds it itself, once
- `chromatogram_library_spectra_dir` is refused
- `spectral_library` must end in `.blib`, `.tsv` or `.parquet`
- with training files (`check_osprey_training_params()`): no `spectral_library` (nothing would be
  predicted); `carafe.spectra_file` must be `.raw` or `.mzML` (`get_ms_files` refuses other types
  from `carafe.spectra_dir`); and the `carafe.*` parameters that would have no effect stop the run
  (`peptide_results_file`, `carafe_fasta`, `diann_fasta`, and `cli_options` when it is not at its
  default), each with what to use instead. (The three Carafe modification parameters that were
  on this list are gone; `check_modifications()` stops a config that still sets one, with any
  search engine.) The function holds a copy of the default of
  `carafe.cli_options`; one that no longer matched `nextflow.config` would stop every run with
  training files, which the positive stub configs show. `carafe.use_gpu` is not one of them: it
  works with Osprey, with and without training files (below)
- warnings: without a library or training files, when `osprey.library_params` lacks
  `--ms-instrument` or `--nce` (the prediction then assumes Eclipse or NCE 27); with training
  files, when it has either; with a `spectral_library` and no `--decoys-in-library` in
  `osprey.search_params`, that Osprey makes the decoys and lets through too many false matches (an
  entrapment FDP of 1.2 to 1.6% at a nominal 1%; nothing in the workflow corrects it, by the
  maintainer's decision of 2026-12-18: the cause is Osprey's)
- `osprey.fragment_tolerance` and `osprey.fragment_unit` are set together or not at all
- tokens are compared whole; `--name=value` is read as `--name`, and underscores in a long
  option as hyphens, as Osprey's own parser reads them
- negative stub configs: `test-osprey-search-params-*.config`,
  `test-osprey-fragment-tolerance-no-unit.config`, `test-osprey-chromatogram-library.config`,
  `test-osprey-library-dlib.config`, `test-osprey-dzip.config`,
  `test-osprey-library-params-stray-word.config`,
  `test-osprey-fasta-name.config`

The search is split at Osprey's own stage boundaries (`--task`), one process per stage. `S` is
the search flag string (`osprey_search_flags()`: the seven parameters, then
`osprey.search_params`), `L` the library flag (`--decoys-in-library` or nothing):

| Process | `--task` | Given | Writes | cpus | memory | time |
|---|---|---|---|---|---|---|
| `OSPREY_PREDICT_TRAINING_LIBRARY` (once, only with training files) | `PredictTrainingLibrary` | FASTA, `osprey.library_params`, training file **names**, `osprey.training_params` | `osprey.predicted/initial.blib` | 16 | `16 GB * task.attempt` | `8.h * task.attempt` |
| `OSPREY_TUNE_MODEL` (once, only with training files) | `PerFileScoring`, `FirstPassFDR`, `PerFileRescoring`, `SecondPassFDR`, each with `--training-search`, then `TrainModel` | the training files, that library, FASTA, `osprey.library_params`, `osprey.training_params`, `S` | `osprey.model.zip`, `osprey.predicted/model/` | 16 | `max(16 GB, 1.25 x (largest training file + library)) * task.attempt` | `8.h * task.attempt` |
| `OSPREY_PREDICT_LIBRARY` (once, only without a library) | `PredictLibrary` | FASTA, `osprey.library_params`; with training files also their names, `osprey.training_params` and both outputs of `OSPREY_TUNE_MODEL` | `osprey.predicted.blib` | 16 | `16 GB * task.attempt` | `8.h * task.attempt` |
| `OSPREY_SCORE` (per MS file) | `PerFileScoring` | one MS file, library, `L`, `S` | `<stem>.scores.parquet`, `<stem>.calibration.json`, `<stem>.1st-pass.model.json` | 16 | `max(16 GB, 1.25 x (MS file + library)) * task.attempt` | `8.h * task.attempt` |
| `OSPREY_FIRST_PASS_FDR` (once) | `FirstPassFDR` | MS file **names**, every run's three files, library, `L`, `S` | `osprey.1st-pass.consensus.json`, `osprey.1st-pass.fdr_experiment.bin`, `osprey.1st-pass.retained_base_ids.bin` | 8 | `max(16 GB, 1.25 x (library + scoring files)) * task.attempt` | `8.h * task.attempt` |
| `OSPREY_RESCORE` (per MS file) | `PerFileRescoring` | one MS file with its three files (`join_or_fail` on the file name), the three first-pass files (a value channel), library, `L`, `S` | `<stem>.scores-reconciled.parquet`, `<stem>.reconciliation.json`, `<stem>.ms_file_stats.txt` | 8 | as `OSPREY_SCORE` | `8.h * task.attempt` |
| `OSPREY_SECOND_PASS_FDR` (once) | `SecondPassFDR` | MS file names, every run's two files, the three first-pass files, library, `L`, `S` | `osprey.blib`, `osprey_version.txt`, `output_file_stats.txt` | 8 | `max(16 GB, 1.25 x (library + re-scoring files)) * task.attempt` | `8.h * task.attempt` |

`<stem>` is the MS file name without its extension (`ms_file.baseName`), which is how Osprey
names a run's files and how the FDR steps look for them. Every step is given
`-o osprey.blib --output-dir . --cache-dir . --threads ${task.cpus}`: Osprey names the
experiment's files after `-o`, which must be the same in every step, and without
`--output-dir` it writes beside its input. The three steps that predict or tune also get a
`--device` and keep their `TMPDIR` in the task directory.

The GPU (`carafe.use_gpu`; the functions are in `modules/osprey.nf`):

- Osprey is published as two images of one build (https://github.com/mriffle/osprey-docker):
  `images.osprey`, and `images.osprey_gpu`, the same files plus the CUDA 12.8 libtorch in
  `/opt/osprey-cuda`, 6.9 GB where the other is 0.8. The maintainer wanted two, so that nobody
  downloads the large one without need (2026-12-16)
- with `carafe.use_gpu`, `OSPREY_PREDICT_TRAINING_LIBRARY`, `OSPREY_TUNE_MODEL` and
  `OSPREY_PREDICT_LIBRARY` run in the GPU image with `gpu_container_options()` and
  `--device auto --torch-runtimes /opt/osprey-cuda`; without it in the CPU image with
  `--device cpu`. It applies without training files too, unlike the other `carafe.*` parameters,
  which are ignored then (the maintainer's decision, 2026-12-16). The search steps have no use for
  a GPU and stay in the CPU image. Osprey accepts files only from its own version, so the two
  images must be the same version
- `--torch-runtimes` is needed because Osprey looks for the CUDA runtime in the user's home
- **no usable GPU is a warning, not an error** (the maintainer's decision, as with Carafe).
  `--device auto` falls back to the CPU without giving a reason, so the script looks for `Predicting on
  the GPU` in the log and, if it is not there, runs Osprey once more with `--device gpu`, which
  stops at once and says why. The output `device` is `gpu`, or `cpu: <reason>`, and
  `warn_if_not_on_gpu()` in the subworkflow prints it when the step has finished. Both messages are
  Osprey's; the image's smoke test checks that they are still there
- the three processes set `containerOptions` themselves, as `CARAFE` does and for the same reasons,
  `CUDA_CACHE_DISABLE=1` included, and do not ask the executor for a GPU either
- stub configs: `test-osprey-training-gpu.config`, `test-osprey-gpu.config`,
  `test-osprey-library-params-device.config` (negative)

Training files (`subworkflows/osprey/get_training_files.nf`):

- resolved from the `carafe.*` file parameters as Carafe's are (local, authenticated Panorama or
  Panorama Public), `.raw` and `.mzML` only. A `.raw` file is read as it is with `use_vendor_raw`
  and converted otherwise, as the files to be quantified are (Carafe's are always converted)
- **a training file that is also to be quantified is converted once.** `get_ms_files` is told not to
  convert (`convert_raw`, its last input), and a `.raw` file whose name is in the quant listing is
  replaced by that file's converted mzML. Both conversion processes store their result in
  `mzml_cache_directory` under the name of the `.raw` file, so two conversions of one file would
  run side by side and the second would replace the mzML a step may be reading. The same name is
  taken to mean the same file, as that cache does
- the list reaches the steps as one value, sorted by name (a resumed run sees the same list; and
  with several training files Osprey takes the collision energy of the last), and the workflow
  stops if a file was lost on the way
- a training file that is not to be quantified takes no part in the search or the document. The
  training files are in `nextflow_run_details.txt` (`Osprey training file`), not in the checksum table
- `nextflow_run_details.txt` also has `osprey_version` and `osprey_source_commit` (the ProteoWizard
  commit, from `osprey --version`; two builds of one day share a version) and, for each step that
  predicted or tuned, where it ran its models: `Osprey predicted the library on: GPU`, `CPU`, or
  `CPU (carafe.use_gpu is true, but: <reason>)`. The osprey subworkflow emits these as `run_details`,
  which `dia_search` passes on as `search_run_details`

What the tuned prediction takes from the training files, and what it does not (checked with the
image on 2026-12-15, `$NFDIA_TEST_HOME/osprey-dev/handoff-check/README.md`):

- the collision energy, the instrument, the gradient length and the precursor m/z range (the
  isolation range; precursors outside it are not predicted). A `--ms-instrument` in
  `osprey.library_params` replaces the instrument; a `--nce` is ignored without a message. Both are
  used for the library the training files are searched with, hence the startup warnings
- both outputs of the tuning are handed on, with `--training-input-list`, because `--model
  osprey.model.zip` alone does not limit the m/z range (46% more precursors in that test). Osprey
  needs only the names of the training files there, not the files
- Osprey keeps the pretrained spectrum model if the tuned one is not better on held-out spectra on
  all four of its measures; its log says which it kept

Rules every script keeps (the header of `modules/osprey.nf` says the same):

- **the same library and the same flags in every step.** Osprey stamps a hash of the search
  options and of the library into each file it writes, and the two FDR steps refuse a file
  whose hash differs. `S` is built once in the subworkflow and handed to all four search
  steps; `L` likewise. Verified with the image: what must be identical is the library file
  (name, size, modification time), the `-o` name and every search, FDR, decoy and digest
  option; the absolute `--output-dir`/`--cache-dir` and the form of the `-i` path may differ
- **a sorted run list.** Osprey's result depends on the order of the runs, and both FDR
  steps must get the same order. The names are sorted in the channel
  (`ms_file_ch.map { it.name }.toSortedList()`; a `val` list is hashed in order, so an
  unsorted one would make `-resume` repeat the steps) and again in the script
  (`osprey_run_list_script()`, which writes `runs.txt` for `--input-list`, independent of the
  locale). The FDR steps do not need the MS files: Osprey accepts names of absent files there
  (verified)
- **every run's files are present before an FDR step starts** (`osprey_run_files_check_script()`,
  script and stub), so that the error names every missing file. Osprey 26.1.1.346 read a run's
  calibration file only if it existed, and a missing or damaged one changed the result without
  an error; 26.1.1.348 stops (exit 1) on a missing, empty or truncated one (pwiz #5149,
  verified)
- **inputs as Nextflow stages them.** Osprey 26.1.1.346 identified the
  library by the `FileInfo` of the path it was given, which for a symlink is the link's own
  (made when the task starts), so each task saw a different library and the FDR steps refused
  the results ("scored against a different spectral library"); it checked the size of the files
  one step hands the next the same way and called a symlinked one "missing or unreadable". The
  workflow resolved the library and replaced the intermediate files by hard links or copies.
  26.1.1.348 measures the file behind the link (pwiz #5142 and #5151), so the library and the
  intermediate files are given as staged (verified on 2026-12-14: mzML, `.raw` and Astral runs
  with every intermediate file a link). `osprey_library_path_script()` stops on a missing
  or empty library (and gives a copy a fixed time, see below), and `--cache-dir .` keeps what Osprey derives from the library (a `.tsv`
  library is converted to `<name>.tsv.blib` in every step) in the task directory, never beside
  the file the link resolves to. The MS files are given as staged too. Thermo's reader failed on a
  symlinked `.raw` file ("Thermo RAW file reports IsError") until 26.1.2.361, which has the fix
  (pwiz #5143) and names the run after the link; until 2026-12-28 a function of
  `modules/osprey.nf` (`osprey_ms_file_path_script()`) gave a `.raw` file as the path the link
  resolves to, or as a hard link or copy when that file had another name. It was taken out with
  the move to that version: an image older than 26.1.2.361 in `images.osprey` cannot read a
  `.raw` file here. Two pairs of real runs, with it and without (2026-12-28; `local + osprey +
  vendor-raw`, and the same with `carafe-raw`, whose training file is then a `.raw` file),
  `MATCH`ed, the task scripts and Osprey's logs showing the link's name in place of the resolved
  path. Osprey never writes to its inputs. `vendor_raw_copy` and
  `stageInMode` play no part
- **`DOTNET_PROCESSOR_COUNT=${task.cpus}`.** .NET sizes its thread pool and its server
  garbage collector by the processors it can see, and under Docker's CPU shares (Nextflow's
  default) that is the whole machine: under `--cpu-shares` Osprey logged `Threads: 64`
  (tested with the image; `--cpus` and `--cpuset-cpus` are respected)
- **`OMP_NUM_THREADS=${task.cpus}`** in the three steps that run libtorch (both predictions and the
  tuning). Its OpenMP threads follow neither `--threads` nor `DOTNET_PROCESSOR_COUNT` but the
  machine: a task given 16 CPUs kept about 23 cores busy. On 2026-12-16, with a small FASTA on a
  64-thread machine: alone 43 s instead of 44 with 44% less CPU time, two at once 52 to 57 s instead
  of 69 to 75. The library had the same precursors; 28 of 143,272 spectra differed in a rounding
- **exit status.** Any status but 0 fails the task. Osprey's 2 means it wrote an `Error:` line
  and carried on (an unreadable `osprey.1st-pass.fdr_experiment.bin` does that). Neither 1 nor 2
  is retried under the default error strategy (`conf/base.config`)
- **out of memory is retried.** Osprey catches .NET's out-of-memory error and exits with 1, so
  the growing memory requests (`* task.attempt`) had no effect. Every Osprey command is followed
  by `|| ${osprey_failed_script(log)}`, which exits with 137 when the log has
  `System.OutOfMemoryException` and with Osprey's status otherwise. In `OSPREY_TUNE_MODEL` the
  five commands of the group are joined with `&&`: a group before `||` does not stop at a
  command that fails. Seen in a real run with each step's first attempt starved: scoring,
  re-scoring, tuning and both FDR steps were retried and completed (2026-12-17)
- **a file with nothing to score stops the run with its name.** Osprey then exits with 0 and
  writes no scores, and `OSPREY_SCORE` says so in place of Nextflow's `Missing output file(s)`.
  One Osprey process would leave the file out and go on; the maintainer chose to stop
  (2026-12-17), and to keep `osprey.resolution = 'auto'` measuring each file by itself, although
  a file with few peaks can be taken for unit resolution and then stops the first-pass FDR
- **the library is staged in `library/`** (`stageAs: 'library/*'`, so its `name` in a script is
  `library/<file>`): Osprey refuses a library that is also its `-o`, which a library named
  `osprey.blib` was. And **a copied library gets a fixed modification time**: with
  `stageInMode = 'copy'` each task's copy had its own, Osprey took them for different libraries,
  and the first-pass FDR stopped. Only a copy is touched (no link, symbolic or hard). Both seen in
  real runs (2026-12-17)
- **the FDR steps' memory follows the library.** They load it whole, and their requests counted
  only the score files, which are small: with a 24 GB library of 15.9 million precursors both
  ran out of memory at 16 GB. With 1.25 times the library and their files (28 GB) all four search
  steps completed at a peak of about 20 GB. The number of runs hardly counts: with 100 runs and a
  small library they peaked at 2.3 and 2.1 GB (2026-12-17)
- the log goes through `> >(tee x.stdout) 2> >(tee x.stderr >&2)`. Osprey writes its log to
  standard error; the `.stdout` files are empty in a good run

Published layout (`params.output_directories.osprey`, `<result_dir>/osprey/`):

| Location | Contents |
|---|---|
| `osprey/` | `osprey.blib`; `osprey.predicted.blib` and `osprey-predict-library.{stdout,stderr}` when predicted; `osprey.model.zip` and `osprey-tune-model.{stdout,stderr}` with training files; `osprey-second-pass-fdr.{stdout,stderr}`, `osprey_version.txt`, `output_file_stats.txt` |
| `osprey/logs/` | `<stem>.score.{stdout,stderr}`, `<stem>.rescore.{stdout,stderr}`, `osprey-first-pass-fdr.{stdout,stderr}`; `osprey-predict-training-library.{stdout,stderr}` with training files |

The intermediate files (per-run parquet and JSON files, the three first-pass files, the
per-file `ms_file_stats.txt`, the library the training files are searched with) are not published.

Panorama upload: `search_files` is `osprey.blib`, the second-pass logs and, when predicted,
the predicted library and its logs and, with training files, the tuned model and the logs of the
tuning, all to `results/osprey/` (`test-osprey-panorama-upload.uploads.tsv`,
`test-osprey-training-vendor-raw.uploads.tsv`). The per-file and first-pass logs, the version
file and `output_file_stats.txt` are not uploaded.

File checksums: `OSPREY_RESCORE` records each MS file's name, md5 and size, as
`DIANN_SECOND_PASS` does, and `search_file_stats` is the second-pass step's
`output_file_stats.txt` (the row for `osprey.blib`) `mix`ed with those records (`mix`, not
`concat`: see `search_and_summarise.nf`). `get_search_file_dir()` in
`subworkflows/combine_file_hashes.nf` gives `osprey` its directory.

Run details: `osprey_version.txt` holds `osprey_version=<version>`, taken from
`osprey --version` (`Osprey v26.1.2.361 (289621bb99)`) by the second-pass step.

Task names: `dia_search:osprey:OSPREY_PREDICT_TRAINING_LIBRARY`,
`dia_search:osprey:OSPREY_TUNE_MODEL`, `dia_search:osprey:OSPREY_PREDICT_LIBRARY`, `dia_search:osprey:OSPREY_SCORE`,
`dia_search:osprey:OSPREY_FIRST_PASS_FDR`, `dia_search:osprey:OSPREY_RESCORE`,
`dia_search:osprey:OSPREY_SECOND_PASS_FDR`.

Design decisions and their reasons:

- **The split, not one Osprey process.** Osprey's author documents that the split gives the
  same library as one process (pwiz `pwiz_tools/Osprey/README.md`, "Notes that matter for a
  workflow engine"), and with the image it gave the same library content as one process with
  the predicted library and with a DIA-NN `.tsv` library, and for one file. Scoring is the
  long stage (about five minutes per Astral file on 32 threads, from the author's
  measurements) and as a per-file task it runs for many files at once, across machines under
  SLURM; a per-file task needs the memory of one file, not of the experiment; a resumed run
  repeats only what did not finish
- **Osprey tunes its own models in place of the Java Carafe step** (the maintainer's decision of
  2026-12-15). Osprey generates the decoys for a library that has none, as Carafe's does, and such
  libraries gave an entrapment FDP of 1.2 to 1.6% at a nominal 1%, against 0.7 to 0.9% for
  libraries Osprey predicts with their decoys (`$NFDIA_TEST_HOME/osprey-dev/carafe-vs/` and
  `osprey-decoys/`). It also needs no DIA-NN search, no second image and, with `use_vendor_raw`, no
  conversion. A library Carafe made in another run can still be given as `spectral_library`, with
  that caveat
- **The tuning is one process**, not one per stage and file. One training file is the usual number;
  several are searched one after another
- **Prediction as a process of its own, then `-l osprey.predicted.blib --decoys-in-library`**,
  rather than `--fasta` on every step (Osprey's documented cluster form, which then stages the
  predicted library in each step anyway). Both gave the same content with the image
- **No spectra cache** (`--spectra-cache` refused). Re-scoring reads the MS file again, which
  is what one Osprey process does too since 26.1.1.346, whose default is no cache. A cache
  would be written where no later step reads it, and is about 70% of the size of an Astral
  `.raw` file
- **No `--demux`** (refused). Demultiplexing is msconvert's (`msconvert.do_demultiplex`), as
  for every engine. Osprey's demultiplexer writes `<stem>.demux.spectra.bin` cache files that
  do not survive the hand-off between the steps
- **The modification options are the workflow's.** `--fix-mod`, `--var-mod` and `--max-var` are
  written after `osprey.library_params` from the modification parameters (`--fix-mod 1 --var-mod
  0 --max-var 1` with the defaults; see "Modifications"), for the three prediction steps, and
  are refused in all three option strings. Until 2026-12 the default of `osprey.library_params`
  held `--fix-mod 1 --var-mod 0` itself
- **What is predicted is what Skyline takes.** The digest and charge options are written from `digestion.*` and `precursors.*`, before
  `osprey.library_params`, which is empty by default and may not hold one: a precursor the document does not allow is searched and then
  dropped from it. Osprey's own defaults (two missed cleavages, 7 to 35, oxidized M) predicted
  4,121,980 precursors for `human_sp_q4.fasta`; the workflow's predict 1,163,900 (targets and
  decoys). The instrument is left at Osprey's default (Eclipse, NCE 27); a comment beside
  `osprey.library_params` in `nextflow.config` says to add `--ms-instrument` and `--nce`
- **The search parameters' defaults are Osprey's own.** `osprey.resolution = 'auto'`: each
  per-file step measures its own file, and the FDR steps read the resolution "from the search
  settings recorded in" a run's scores file (their logs, 2026-12-13)
- **Bruker refused.** Osprey reads a `.d` with Bruker's Linux library but reads no
  ion-mobility dimension at all, which leaves it no sensible way to search timsTOF data
- **No garbage-collector setting and no retry in the prediction step.** Osprey 26.1.1.346
  crashed in libtorch on large predictions (`Expected false to be true ... toFloat`, exit 1;
  three of three with Osprey's defaults on `human_sp_q4.fasta`): TorchSharp 0.106.0's finalizer
  could free a temporary `Scalar` during a native call. The workflow set
  `DOTNET_GCgen0size=0x40000000` (fewer collections; it raised a 4.1-million-precursor
  prediction's peak from about 6 to 29 GB) and the `error_retry` label. 26.1.1.348 keeps those
  values alive (pwiz #5145): the human Swiss-Prot prediction of 4,488,408 precursors completed
  without the setting at a peak of 9.6 GB (2026-12-14, one run), and the request went from 32
  to 16 GB. A task that runs out of memory is retried (see "out of memory is retried" above)
- **Resources**, from the Astral benchmark below: scoring is the long step and stops gaining
  much beyond 16 threads (one `.raw` file is read on one thread); re-scoring and the FDR steps
  keep 3 to 5 cores busy, so they ask for 8. .NET's collector works within a memory cap, so
  the memory requests are floors with some headroom, not peaks: an Astral scoring task held
  24.5 GB with no cap and 16.5 GB under 16 GB, at the same speed. All requests are cut down to
  `max_cpus` / `max_memory`, 8 and 12 GB on the `standard` and `slurm` profiles, and 12 GB is
  too little for Astral data against a whole-proteome library (scoring ran out of memory with
  26.1.1.346; with 26.1.1.348 scoring completed under 12 GB and re-scoring ran out), so
  `warn_about_osprey_memory_cap()` warns at startup when the cap is under 16 GB. The
  per-step comments in `modules/osprey.nf` hold the measurements

Known gaps:

- `osprey.predicted.blib` given back as `spectral_library` needs `--decoys-in-library` in
  `osprey.search_params` (it holds decoys, and Osprey refuses such a library without the flag;
  Osprey's source). Run for real in the Astral benchmark below
- on a GPU, writing the library sets the pace (Osprey does it on the CPU): a GPU took
  predictions of the human proteome from 20 to 10 min and from 10 to 7, although the models ran about
  5 times as fast
- the config GUI offers Osprey on its branch `osprey` since 2026-12-28 (`8e19188` there; not on its
  `main` and not released): the `carafe.*` file parameters are shown as training files there, the parameters of the
  Carafe step are not written for an Osprey run, and its rules restate the startup checks above.
  They are a hand copy, as are its lists of Osprey's options: a change to
  `check_osprey_params()`, `check_osprey_training_params()` or `check_osprey_option_syntax()` is a
  change there too (section 14 of that repository's `CLAUDE.md`)
- the tuned models are published, but no parameter takes them back in: a `--model` in
  `osprey.library_params` names a file that is not staged into the task
- training files given as a Panorama URL have neither a stub config nor a real run
- a search is not exactly reproducible, from `.raw` or mzML: with 26.1.1.346 two runs of
  `local + osprey + vendor-raw` gave documents of 8,237 and 8,229 precursors; with 26.1.1.348
  three mzML runs of `local + osprey` gave 8,183, 8,229 and 8,183, and runs on one thread
  differed too. Each time the first difference is in which candidate peaks are removed as
  "already claimed by a stronger candidate in the same isolation window" (pwiz #5147, open).
  With 26.1.2.361 the mzML run and the `.raw` run of 2026-12-28 gave the same precursors and
  areas, which two runs do not settle. Compare Osprey runs with a tolerance

With `quay.io/protio/osprey:26.1.1.348` (2026-12-14, Nextflow 26.04.6, 16 CPUs, 16 GB, four
runs at once on aduck, so the times are not comparable): `local + osprey` 1,063 proteins, 7,536
peptides, 8,183 precursors (`osprey.blib` 7,847 spectra), prediction peak 3.5 GB, no step over
4.2 GB; `+ vendor-raw` the same counts; `+ one-file` 827, 5,390, 5,896; `+ library-blib` 1,163,
7,096, 7,659 (as with 26.1.1.346); `+ carafe + carafe-gpu` 1,190, 8,844, 9,554 and, run again from
scratch with a byte-identical Carafe library, 1,199, 8,971, 9,687 (1.4% apart: see the known gap
on reproducibility).

With `quay.io/protio/osprey:26.1.2.361` (pwiz `289621b`, the default since 2026-12-28; built
locally, Nextflow 26.04.6, 16 CPUs, 16 GB, up to four runs at once; cases `o361-*`, notes and
scripts in `$NFDIA_TEST_HOME/osprey-dev/update-289621b/`), eight runs of this branch at
`08e0995` with the two images named in a config, no task failed: `local + osprey` 1,063, 7,535,
8,158 (`+ vendor-raw` the same, with identical quantity tables); `+ one-file` 844, 5,398,
5,898; `+ library-blib` 1,163, 7,096, 7,653; `+ carafe-raw + carafe-gpu` 1,144, 8,442, 9,144,
`Predicting on the GPU` in the three steps; `+ carafe-raw + copy-staging` 1,112, 8,200, 8,869
(Osprey kept the pretrained spectrum model there and the tuned one in the GPU run); `phospho + osprey +
carafe-gpu + modifications-oxphos-1` the same 4,541,219 predicted entries and 2,993 precursors,
2,793 phosphorylated (26.1.1.348: 2,987 and 2,785); the four Astral files with the predicted
library given back, without Skyline, 139,100 precursors (139,383 with 26.1.1.346), scoring at a
peak of 13.4 to 13.6 GB and re-scoring at 12.8 to 13.0. What changed against 26.1.1.348, whose
two runs of `local + osprey` on this branch were identical to each other: the 8,158 precursors
are all among its 8,183, and of the areas of the quantity table 78% are the same, 20% larger and
2% smaller (pwiz #5099 widens a peak that is narrower than the peptide's consensus width). The
help of the two versions differs by the four options named above and nothing else.

Training files, as seen in real runs (2026-12-15 and 16, Nextflow 26.04.6,
`quay.io/protio/osprey:26.1.1.348`, 16 CPUs, 16 GB; configs, queue log and notes in
`$NFDIA_TEST_HOME/osprey-dev/tuning-dev/`). Precursors are those of `osprey.blib`; FDP is the
entrapment estimate at a nominal 1%:

- `local + osprey + carafe-raw` (tuned on the second of the three files): 8,502 precursors, and a
  document of 1,111 proteins, 8,150 peptides, 8,851 precursors; Osprey's one-command tuning gave
  8,514. `+ vendor-raw` 8,427 and 1,085, 8,077, 8,775. Without training files 7,847 (a document
  identical to the one from before training files were added), and 8,335 with the instrument and
  NCE set by hand
- the first of these again with `OMP_NUM_THREADS` set and nothing else running (2026-12-16): 8,622
  precursors, a document of 1,148, 8,262, 8,979, in 19 min; the training library 5.4 min, the tuning
  4.7, the final library 3.1, at 12 to 14 cores busy in the predictions. The number of threads
  changes the training a little (rounding), and with it the tuned retention time model
- with the entrapment FASTA: tuned on one file 8,783 (FDP 0.81%) and 8,819 (0.71%); on all three
  8,382 (0.63%); pretrained 7,833 (0.90%), with the settings by hand 8,169 (0.82%). The difference between
  one and three training files is which spectrum model Osprey kept: the tuned one, or the pretrained one
  because the tuned one was not better on all four measures
- with `carafe.use_gpu` (2026-12-16 and 17, RTX 4090, `quay.io/protio/osprey:26.1.1.348-gpu` built
  locally; `$NFDIA_TEST_HOME/osprey-dev/gpu-check/`), one run each: `local + osprey + carafe-raw +
  carafe-gpu` 8,820 precursors, a document of 1,144, 8,443, 9,186, 17 min (training library 3.2 min
  against 5.4 on CPUs, tuning 5.3 against 4.7, final library 2.2 against 3.1); without training files
  7,895; with the entrapment FASTA 8,724 (FDP 0.70%); four Astral files, tuned, 141,355, 52 min (training
  library 10.4 min against 19.4, tuning 21 against 33, of which the training 4.4 against 18.7, final
  library 6.4 against 8.9; the CPU run was made before `OMP_NUM_THREADS` was set). With the GPU option
  taken away from the three containers the run finished on the CPU, 8,600 precursors, with a warning from
  each step: `no NVIDIA GPU was found; ...`. Not run: Apptainer, SLURM, a driver that is too old
- four Astral files (PXD056793), full human FASTA, tuned on one of them: 141,608 against 139,383
  untuned, 76 min against 37. With the entrapment FASTA (a quarter of the proteome) 39,666 (FDP
  0.61%) against 39,165 (0.70%)
- three Astral files of another laboratory (PXD082640, NCE 25), tuned on a fourth that is not
  quantified: 151,584 in 82 min, against 147,735 untuned in 37 and 151,624 with the instrument and
  NCE by hand. Most or all of the gain on Astral data is the correct settings

As seen in real runs (2026-12-13, Nextflow 26.04.6, `quay.io/protio/osprey:26.1.1.346`, the
three `.raw` files of the `local` scenario, `human_sp_q4.fasta`, 16 CPUs and 48 GB, before
the resource requests were set from the Astral benchmark):

- `local + osprey` (mzML): 26 tasks, 701 s; the document had 1,063 proteins, 7,536 peptides
  and 8,183 precursors, and `osprey.blib` 7,847 spectra. Prediction: 1,163,900 precursors
  in 4.4 min, 20 GB peak, 16 CPUs; `osprey.predicted.blib` 1.65 GB. Scoring about 2.5 to 4
  min per file at 5 to 6 GB; each FDR and re-scoring step under 40 s at about 2 GB
- `local + osprey + vendor-raw`: 1,069 proteins, 7,588 peptides, 8,237 precursors
- `local + osprey + one-file`: 844, 5,398, 5,898
- `local + osprey + library-blib` (the DIA-NN `.blib` of the test cache): 1,163, 7,096, 7,659
- DIA-NN 2.3.0 on the same three files: 1,326 proteins and 11,266 precursors. Osprey found
  about 73% of DIA-NN's precursors, with its default instrument model (Eclipse, NCE 27) for
  these Orbitrap files; not investigated
- `local + osprey + carafe + carafe-gpu`: 1,198 proteins, 8,960 peptides, 9,681 precursors
  (Osprey searching Carafe's DIA-NN-format `.tsv`; no prediction)
- `local-batches + osprey`: one search of the three files, two documents (`final_Plate1`, two
  replicates; `final_Plate2`, one), each 1,074 proteins, 7,620 peptides, 8,272 precursors
- not run for real: Panorama upload, a `.tsv` or `.parquet` library given by the user, MS
  file names with spaces, SLURM, Apptainer

The Astral benchmark (2026-12-13, aduck, 64 cores; four HeLa Orbitrap Astral `.raw` files of
PXD056793, 6.3 GB each, 2 m/z windows, 20 min gradient; `use_vendor_raw`; `human_sp_full.fasta`,
20,429 proteins; default `osprey.library_params`; each per-file step's four tasks in parallel):

- prediction: 4,488,454 precursors (6.4 GB library), 16.6 min with 16 CPUs, peak 21.4 GB;
  21 min and 10 GB under an 8 CPU / 12 GB cap. No crash in either
- scoring per file: 10.6 to 12.1 min with 8 threads, 8.6 to 9.0 with 16, 7.2 to 7.9 with 32
  (about 5, 9 and 13 cores busy); peak 23.5 to 25.5 GB with no cap, 16.5 GB under a 16 GB cap
  at the same speed; out of memory under 12 GB (exit 1)
- first-pass FDR 2.3 min, 8 GB; re-scoring about 3 min per file, 15 GB; second-pass FDR 1.5 to
  2.2 min, 8.4 GB
- whole run with Skyline: 50 min, of which Osprey about 33 and the Skyline import 7 to 8 min
  per file; document 10,537 proteins, 123,553 peptides, 148,849 precursors; `osprey.blib`
  139,383 spectra. Every run at 8, 16 and 32 threads, and with the predicted library given back
  as `spectral_library` with `--decoys-in-library`, wrote the same 139,383 spectra with 557,203
  peaks

## Peptides and charges

Implemented in `modules/digestion.nf` (functions, no process), called from `main.nf`, `subworkflows/diann/main.nf`, `workflows/carafe.nf`,
`subworkflows/osprey/main.nf`, `subworkflows/encyclopedia/encyclopedia_search.nf`, `subworkflows/skyline_import.nf` and
`subworkflows/get_input_files.nf`. It includes from `modules/modifications.nf`, never the other way round: two modules that include each
other end in a `StackOverflowError`. The user-facing description is `docs/source/digestion.rst`; the plan, with what each program really
does and why the values and limits are what they are, is `DIGESTION-PLAN.md`; the principle is `CENTRAL-SETTINGS.md`; the evidence is in
`$NFDIA_TEST_HOME/central-settings-dev/`.

Six parameters: `digestion.enzyme`, `digestion.missed_cleavages`, `digestion.min_length`, `digestion.max_length`, `precursors.min_charge`,
`precursors.max_charge`. The schema holds the names of the enzymes and the limits (0 to 5 missed cleavages, 7 to 50 residues, charge 1 to 4),
which are what every program and DIA-NN version can do.

**One table.** `enzyme_table()` has a row per enzyme: its rule and each program's spelling. Translate by the rule and never by the name:
Skyline's `GluC` cuts after D and E, and the enzyme that Carafe and Osprey call Glu-C is its `Staph protease`. To add an enzyme, add a row, its
rule in `test-resources/real-runs/digest-test/reference.py`, its name in the schema and the docs, and run the digest test.

**What each part is given**, by what makes the library (`modification_library_source()`):

| Part | Given |
|---|---|
| `DIANN_BUILD_LIB`, also for Carafe's training search | `diann_library_options()`: the digestion options, `diann.fasta_digest_params`, the modification options |
| `CARAFE` | `carafe_library_options()`: the digestion options, then `carafe.cli_options` (of an option given twice Carafe uses the first) |
| Osprey's three prediction steps | `osprey_library_options()`: the digestion options, `osprey.library_params`, the modification options |
| `ENCYCLOPEDIA_SEARCH_FILE` | `encyclopedia_search_options()`: the user's string, then `-enzyme` for an enzyme that is not trypsin and that EncyclopeDIA has under the same rule |
| `SKYLINE_ADD_LIB`, default template | `skyline_digestion_settings()`: enzyme, missed cleavages and charges. Not the lengths, which Skyline ignores when a library picks the peptides; they would only add an entry to the audit log |
| `SKYLINE_ADD_LIB`, a template of the user's | nothing: the template was compared |
| DIA-NN's and Osprey's search steps, `ENCYCLOPEDIA_CREATE_ELIB`, the conversions, Cascadia | nothing. **Never give Cascadia `-c`**: `fix_scan_numbers.py` divides by the three charges it tries, and its peptides would get the wrong spectra |

DIA-NN's `--cut` value is in single quotes, because `*` is the shell's wildcard; the quotes are left out of the run details, which are written
through single quotes.

**Startup.** `check_digestion()` runs after `check_modifications()`, not in `msconvert_only` mode. It stops the run for a null (nf-schema lets one
through), for a lowest value above its highest, and for `--semi` in `diann.fasta_digest_params` when DIA-NN predicts the library and a document will be made (DIA-NN 2.3.0
follows it, and Skyline would drop the semi-specific peptides; `CENTRAL-SETTINGS.md`, case 13), and in the same way for Carafe's `-I2L` and Osprey's `--i2l`, which turn
every I into L, all in one message; logs what each program is given (`digestion_report()`) and returns those
lines for the run details; and warns when a length that is not the default has no effect (a library of the user's, Cascadia) and when an option
string asks for first-methionine removal while a document will be made. The same options in an option string are refused by
`check_shared_options_in_strings()` in `modules/modifications.nf`, for `diann.fasta_digest_params`, `diann.search_params`, `carafe.cli_options`,
`osprey.library_params` and both EncyclopeDIA strings; `check_osprey_params()` refuses them in Osprey's two others. Old configurations are not
converted (maintainer, 2026-12-30): the message names the parameters and works out no values, because an option string replaced the whole
default, and what it left out came from the program's own defaults.

**A template of the user's.** `check_template_digestion()` reads the block `<settings_summary>` of the `.sky` file and compares the enzyme by its
rule, the missed cleavages, the charges, and the lengths when the template applies them (peptides picked by `filter` or `both`). A difference
stops the run with the lines that make the two agree. What no value of the parameters expresses (semi-specific, another enzyme, ragged ends
excluded, charges with a gap or above 4, ...) is used as it is with a warning when the library is the user's, and stops the run otherwise. A file that
cannot be read gives a warning. It is a function and not a process, because on the `standard` profile, which runs one task at a time, a process
would wait its turn behind the conversions. It is written without loops and without `finally`, which Nextflow 26.04 does not compile.

**Copies to keep the same**, all compared by `test-resources/check-defaults.py`: the defaults (`nextflow.config`, the schema,
`resources/pipeline.config`, `workflow_parameters.rst` and `digestion.rst` in the docs, the default Skyline template, and the two lengths in `default_peptide_lengths()`), the limits
(schema, `digestion_limits()`, the same two pages), the names of the enzymes, and DIA-NN's `--cut` value, which must say the rule of its row. A running workflow does not know which of its values are defaults, which is why the
lengths are there twice.

**Tests**: `test-resources/real-runs/digest-test/` (every program makes exactly the peptides of the reference digest; after any change to
`modules/digestion.nf` and for every new image), `test-resources/check-template-digestion.py`, the stub configs `test-digestion-*`,
`test-template-*`, `test-example-config` and the `test-modifications-*` configs that set the six parameters, and
`test-resources/real-runs/check-digestion.py` for finished real runs (TESTING.md).

## Modifications

Implemented in `modules/modifications.nf` (a file of functions, no process), called from
`main.nf`, `subworkflows/diann/*.nf`, `workflows/carafe.nf`, `subworkflows/osprey/main.nf` and
`subworkflows/skyline_import.nf`. The user-facing description is
`docs/source/modifications.rst`; the plan and the research behind it are `PTM-PLAN.md` and
`PTM-RESEARCH.md`, and the evidence is in `$NFDIA_TEST_HOME/ptm-dev/` (one folder and
`README.md` per program, and `impl/` for the runs made while this was built).

### The parameters

```groovy
modifications.fixed        = ['Carbamidomethyl@C']   // or [] for none
modifications.variable     = []                      // e.g. ['Oxidation@M', 'Phospho@STY']
modifications.max_variable = 1                       // per peptide, all kinds together; 1 to 5
diann.site_scoring         = true                    // variable modifications and DIA-NN 2 only
```

The user states the modifications once and the workflow writes each program's options. Before
2026-12 they were given per program, in option strings, and to Skyline not at all: a search for
phosphopeptides ran, and with the default template 4,105 of its 4,448 precursors were left out
of the document without a message (audit item R81).

An entry is `<name>@<sites>`: the UniMod title (case as UniMod writes it; `GlyGly` is accepted
for `GG`), and residue letters (`M`, `STY`), `Protein_N-term`, `N-term` or `N-term:<letter>`.
`Phospho@STY` and the three single-site entries are the same request. The schema checks the
shape of an entry (a `pattern`), `parse_modification_entries()` checks it against the table.

### One table

`modification_table()` is the only place that knows a modification: one row per modification
and site, with its UniMod id, its mass, DIA-NN's site code, whether DIA-NN's predictor knows it,
whether DIA-NN knows the name, its number in Carafe's and in Osprey's table, whether Cascadia's
model searches it, and Skyline's name for it. The parser, the startup check, the four
translators and the list printed in an error message are derived from it. The table in
`docs/source/modifications.rst` is a copy kept by hand.

| Entry | UniMod | DIA-NN predictor | Carafe | Osprey | Cascadia model | Skyline name |
|---|---|---|---|---|---|---|
| `Carbamidomethyl@C` | 4 | yes | 1 | 1 | always | `Carbamidomethyl (C)` |
| `Oxidation@M` | 35 | yes | 2 | 2 | always | `Oxidation (M)` |
| `Phospho@S`, `@T`, `@Y` | 21 | yes | 7, 8, 9 | 7, 8, 9 | no | `Phospho (ST)`, `Phospho (Y)` |
| `GG@K` | 121 | yes | 10 | 10 | no | `GG (K)` |
| `Deamidated@N`, `@Q` | 7 | yes | 3, 4 | 3, 4 | always | `Deamidated (NQ)` |
| `Acetyl@Protein_N-term` | 1 | yes | 5 (not with an EncyclopeDIA search) | 5 | no (R84) | `Acetyl (N-term)` |
| `Acetyl@K` | 1 | no | 6 | 6 | no | `Acetyl (K)` |
| `Gln->pyro-Glu@N-term:Q` | 28 | no | no | 28 | no | `Gln->pyro-Glu (N-term Q)` |
| `Glu->pyro-Glu@N-term:E` | 27 | no | no | 27 | no | `Glu->pyro-Glu (N-term E)` |
| `Methyl`, `Dimethyl`, `Trimethyl` `@K`, `@R` | 34, 36, 37 | no | no | no | no | `Methyl (K)`, `Methyl (R)`, ... |

To add a row: its UniMod id and mass, each program's spelling or "cannot" from a run of that
program, and a run that shows Skyline takes the name (`SkylineCmd --pep-add-mod`); then the
docs table.

Which column a request must be in is decided by what makes the library
(`modification_library_source()`):

| Run | Library made by | A request must be in |
|---|---|---|
| `search_engine = 'diann'`, no library given, no Carafe input | DIA-NN's predictor | DIA-NN |
| a Carafe input is set (DIA-NN or EncyclopeDIA search, or no search) | Carafe | Carafe |
| `search_engine = 'osprey'`, no library given | Osprey's predictor | Osprey |
| `spectral_library` given, with DIA-NN, EncyclopeDIA or Osprey and no Carafe input (a Carafe library takes its place, and Cascadia ignores it); a run without a search and without a Carafe input | the user | nothing: every row is accepted, except `Trimethyl` and `Glu->pyro-Glu@N-term:E` with a `.blib` that DIA-NN or EncyclopeDIA searches (below) |
| `search_engine = 'cascadia'` | Cascadia's model | Cascadia |

Every row has a Skyline name, so Skyline never refuses one.

### Startup (`check_modifications()`, called from `main.nf`)

Not run in `msconvert_only` mode. It stops the run, in this order, for:

- one of the three Carafe parameters that these replaced (`carafe.include_phosphorylation`,
  `carafe.include_oxidized_methionine`, `carafe.max_mod_option`), with the lines to write
  instead. They are no longer in `nextflow.config`, so one that is in `params.carafe` was set
  by the user; nf-schema alone would only warn
- a modification option in an option string of a program the run has
  (`check_shared_options_in_strings()`, which also refuses the options of "Peptides and charges"): `--unimod4`, `--fixed-mod`, `--var-mod`,
  `--unimod35`, `--var-mods`, `--monitor-mod`, `--unimod1-var`, `--unimod1-fixed`,
  `--lib-fixed-mod`, `--peptidoforms`, `--no-peptidoforms`, `--proteoforms`,
  `--mod-no-scoring`, `--mod` in
  `diann.fasta_digest_params` (a DIA-NN search, or the Carafe step); the same without `--mod`
  in `diann.search_params` (a DIA-NN search); `-fixMod`, `-varMod`, `-maxVar`, `-mode`,
  `-user_var_mods`, `-mod2mass` in `carafe.cli_options` (the Carafe step);
  `--fix-mod`, `--var-mod`, `--max-var` in `osprey.library_params` (an Osprey search; the same
  three are refused in `osprey.search_params` and `osprey.training_params` by
  `check_osprey_params()` in `main.nf`). Words are compared whole, in the spellings each
  program reads: for Osprey `--name=value` and an underscore for a hyphen, for Carafe
  `-name=value` and `--name` (its parser is Apache Commons CLI). The defaults of
  `diann.fasta_digest_params`, `carafe.cli_options` and `osprey.library_params` lost theirs.
  `diann.search_params` was added to the check after a review (2026-12-23): an option there
  reaches every search step, where `--var-mod` would switch site scoring on whatever
  `diann.site_scoring` says and `--monitor-mod` is the option that emptied a library (below).
  `--mod` is allowed in that one string, because it only declares a name and a mass: a
  library of the user's with a modification outside the table, in a run without the
  modification parameters and with a template of the user's, needs it with DIA-NN 2.
  Seven of these were added after a second review (2026-12-23), because each reaches a
  modification by another way than naming it: `--unimod1-var` and `--unimod1-fixed` (DIA-NN
  1.8.1's own options for acetylation of the protein N-terminus), `--lib-fixed-mod` (changes
  the modifications of a library), `--peptidoforms` and `--no-peptidoforms` (switch DIA-NN 2's
  peptidoform scoring on and off whatever `diann.site_scoring` says: with `--no-peptidoforms`
  in `diann.search_params` and site scoring asked for, DIA-NN logged "Peptidoform scoring
  will not be enabled automatically" in a run, `rv2-methyl-230-no-peptidoforms`),
  `-user_var_mods` (a modification the search engine and Skyline would not know) and
  `-mod2mass` (changes the mass of a modification of the table). Two more came with a third
  review (2026-12-24): `--mod-no-scoring` (takes one modification out of DIA-NN 2's site
  scoring: DIA-NN 2.3.0 no longer listed it among those it localises) and `--proteoforms`
  (another scoring mode in place of peptidoform scoring). So a modification outside the table
  can be declared with `--mod`, but its sites are not scored; the docs and the message say so.
  A string is checked when the run has its program, also when the step that would use it does
  not run (`diann.fasta_digest_params` in a DIA-NN search of a library of the user's); a string
  of a program the run does not have is left alone, whatever it holds
  (`test-modifications-encyclopedia-library.config`).
  N-terminal methionine excision
  (`--met-excision`, `-clip_n_m`, `--clip-n-m`) is not a modification and stays in the strings.
  The config GUI writes `diann.fasta_digest_params` into every DIA-NN configuration and
  `carafe.cli_options` into every configuration with Carafe, so every such file made before
  this change holds `--unimod4` or `-fixMod 1` and is stopped here; the message for each of
  the two says so. (Such a file is stopped for its digestion options as well, and the message then says to make the configuration again.) A `diann.fasta_digest_params` that was written
  without `--unimod4` is given it, without a message, unless `modifications.fixed = []`
- a `modifications.fixed` that is null (`requested_modifications()`): null is "not set" for
  most parameters of the workflow and would be "none" here, so it is refused and the message
  has both ways to write what is meant. A null `modifications.variable` is none
- an entry that is not written as `<name>@<sites>` or is not in the table
- a fixed modification other than `Carbamidomethyl@C`
- one entry as fixed and as variable
- two modifications of the same whole-number mass on one residue (`Acetyl@K` with
  `Trimethyl@K`): a `.blib` writes a mass with one decimal and Skyline's reports write a whole
  number, so Skyline would list each such peptide twice and `WRITE_QUANT_TABLES` would stop.
  The protein N-terminus counts as every residue (`Acetyl@Protein_N-term` with `Trimethyl@K`
  or `Trimethyl@R`): Skyline has no protein terminus, its `Acetyl (N-term)` is the first
  residue of any peptide, and a `.blib` writes a terminal modification on that residue. In a
  run with a hand-made library (2026-12-23, `ptm5-probe-nterm-trimethyl`) the peptides that
  start with a trimethylated K or R were in the document twice, once under each name, and
  `WRITE_QUANT_TABLES` stopped on one of them. Two entries of one name (`Acetyl@Protein_N-term`
  with `Acetyl@K`) are one mass and one document peptide, and are allowed
- `Trimethyl@K` or `Trimethyl@R` with a `.blib` library of the user's and a DIA-NN or an
  EncyclopeDIA search. `ENCYCLOPEDIA_BLIB_TO_DLIB` puts exact masses back for the one-decimal
  ones of a `.blib` from a fixed list, in which `[+42.0]` is acetyl (audit item R88), so the
  peptides would be searched 0.036 too light and be in the document as trimethylated. A
  `.dlib` keeps the mass, a DIA-NN `.tsv` is not converted, and Osprey and Skyline read a
  `.blib` themselves
- `Glu->pyro-Glu@N-term:E` with the same library and searches, in the same check and the same
  message (2026-12-24, after a final review). `E[-18.0]` is not in the converter's list and
  keeps the rounded number for -18.010565, so the peptide would be searched 0.011 too heavy:
  the workflow's two conversion commands gave a doubly charged precursor of m/z 740.88280 as
  740.88808, 7.1 ppm off (`runs/final-review/pyro-e/` in the test cache). It is the only other
  row of the table that the converter gets wrong: `Q[-17.0]`, pyro-Glu from glutamine, is in
  its list
- `modifications.max_variable` outside 1 to 5 (the schema catches this first)
- with Cascadia, a `modifications.fixed` without `Carbamidomethyl@C`
- a modification that the program which makes the library cannot do, with the program, why it
  is this run's, what it can do, and which other program can
- more than five `--var-mod` options for the library prediction of DIA-NN 1.x, which uses the
  first five. With the table as it is that is one request: `Carbamidomethyl@C` as a variable
  modification (with `modifications.fixed = []`) beside the five others DIA-NN's predictor
  knows (`test-modifications-diann-six-variable.config`). Counted on what the prediction of
  this run is given: for a Carafe library the modifications of the training search, which
  never include `GG@K`; nothing when Carafe is handed a search result
  (`carafe.peptide_results_file`)

`Carbamidomethyl@C` may be a variable modification (`modifications.fixed = []`,
`modifications.variable = ['Carbamidomethyl@C']`): DIA-NN is then given a `--var-mod` for it in
place of `--unimod4`, Carafe `-fixMod 0 -varMod 1`, Osprey `--fix-mod 0 --var-mod 1`, and
Skyline the modification as a variable one, after the default template was cleared of its
fixed one.

It then logs what was asked for and the options of each program (`modification_report()`),
and returns those lines, which `main.nf` hands to `save_run_details` as a plain list; they are
written into `nextflow_run_details.txt` after the command line. (A list, and not a channel
joined on with `concat`: every `concat` creates an operator while the run is going, which is
where the Nextflow defect of audit item R80 strikes.) With variable modifications, a DIA-NN search, `diann.site_scoring`
and DIA-NN 1.x it also logs that site scoring needs a DIA-NN 2 image. All of it is one log
message that ends with a line break: Nextflow 26.04 prints a second message, and whatever
line follows, on the end of the last line of the first (25.10 shows an empty line
after it instead).

Each of the programs fails silently or late when it is asked for a modification it does not
know, which is why all of this is checked before anything runs: DIA-NN 1.8.1 leaves the
peptides out of the predicted library with one warning line, 2.3.0 predicts them as if
unmodified without a word (both exit 0); Carafe stops after its training; Skyline reports a
wrong name only in `SKYLINE_ADD_LIB`, after the search.

### What each program is given

The translators return strings, and the processes take them as `val` inputs or as part of an
option string, so a changed request changes the task hash of exactly the steps it reaches.
The rows are always taken in the order of the table, whatever the order in the config.

**DIA-NN.** `diann_library_options()` (`modules/digestion.nf`) is what `DIANN_BUILD_LIB` gets: the digestion options,
`diann.fasta_digest_params`, then `--unimod4` (carbamidomethyl C), one
`--var-mod UniMod:<id>,<mass>,<sites>` per modification, `--var-mods N`, and with `GG@K`
`--no-cut-after-mod UniMod:121`. The sites of one modification are joined in one option
(`STY`; `*nK`), because DIA-NN ignores a second option of the same name without a message. A
value that holds `*` (the protein N-terminus, `*n`) is put in single quotes, because the
string is written into a shell script; the quotes are left out of the run details, which are
written through single quotes. Without a variable modification nothing but `--unimod4` is
written (`--var-mods 0` does not mean none to DIA-NN).

`diann_search_params_with_modifications()` is what every search step gets before the
tolerance flags (calibration, both passes, assembly, summary): `diann.search_params`, then

- with DIA-NN 2 or later (a tag with no recognizable version counts as one) and
  `diann.site_scoring`: the same `--var-mod` options, which is what makes DIA-NN 2 score
  peptidoforms and localize sites. A row without a DIA-NN site code (pyro-Glu, which only a
  library of the user's can hold) gets none
- with DIA-NN 2 and no site scoring: `--mod UniMod:<id>,<mass>` for a modification whose name
  DIA-NN does not know (methylation, from a library of the user's), so that DIA-NN does not
  report an unknown modification and switch part of its scoring off
- with DIA-NN 1.x: nothing. `--var-mod` in a search step of 1.8.1 changes nothing, and
  `--monitor-mod`, which would switch its modification scoring on, left the `.blib` of a
  test search with 1,108 of 8,921 spectra and no modified peptide (it changes
  `Global.Q.Value`, the one column BlibBuild filters on). **Never add `--monitor-mod`.**

`diann_library_name_script()` is what `ENCYCLOPEDIA_DLIB_TO_TSV` gets, for a `.dlib` or `.blib`
library of the user's: `sed` expressions that give each variable modification of the request its
UniMod name in the converted table (`K[+114]` to `K(UniMod:121)`). EncyclopeDIA writes whole
numbers there, and DIA-NN 2.3.0 does not know those of GlyGly, methyl, dimethyl and pyro-Glu: it
reported unknown modifications although the names were declared, and switched off the algorithms
that rely on peptide fragments for the whole search; and BlibBuild stops on `+114` when such a
peptide is identified, with DIA-NN 1.8.1 too. DIA-NN also reads `+42` as acetyl when it is
trimethyl (the masses of the table are right; only the name is wrong). Pyro-Glu is renamed at
the start of the sequence only. An acetyl of the protein N-terminus is left as it is: its
residue is not known, and DIA-NN knows its number. Fixed modifications are left alone too
(DIA-NN knows `+57`), so a run without a variable modification converts to the same table as
before.

Without a variable modification the string is `diann.search_params` as before, so the search
steps of a default run keep their task hash.

**Carafe.** `carafe_modification_options()` gives `CARAFE` `-fixMod`, `-varMod` (numbers of
Carafe's table, `0` for none), `-maxVar N` and `-mode phosphorylation` when phospho is asked
for, else `-mode general`, before `carafe.cli_options` (of an option given twice Carafe uses
the first). "None" has to be written `-varMod 0`: left unsaid, Carafe's own default applies,
which is oxidized methionine, and every default Carafe library before 2026-12 had it (audit
item R82). The DIA-NN search that makes the training data is given the request too
(`carafe_training_modifications()`): in its library prediction, and with DIA-NN 2 and site
scoring in the search as well, so that the report has the site confidence that Carafe's
phosphorylation mode filters on. Two entries are left out of it: `Acetyl@K`, which DIA-NN's
predictor does not know, and `GG@K`, on which Carafe stops when it reads the training report.
Before, the training search was given no modification, and on phospho-enriched files it found
nothing (audit item R83). `CARAFE_DIANN_SEARCH` now stops when DIA-NN identified nothing
(`carafe_training_search_check_script()`, which reads `Precursors.Identified` from DIA-NN's
`report.stats.tsv`), with a message that names the usual cause, in place of Carafe's
`Unrecognized Column: 'File.Name'`. With an EncyclopeDIA search the conversion of Carafe's
library keeps its name fix for phospho and its `[+0.0]` check, and `Acetyl@Protein_N-term` is
refused at startup (Carafe crashes writing it in that format).

**Osprey.** `osprey_modification_options()` gives `--fix-mod`, `--var-mod` (numbers, `0` for
none) and `--max-var N`, after `osprey.library_params`, to the three prediction steps
(`OSPREY_PREDICT_TRAINING_LIBRARY`, `OSPREY_TUNE_MODEL`, `OSPREY_PREDICT_LIBRARY`), which must
be given the same options to find each other's files. All three options are always written,
because Osprey's own defaults are carbamidomethyl C and oxidized M. The search steps get
none: Osprey refuses them there.

**EncyclopeDIA.** It has no modification option. With a Carafe library the modifications are
those Carafe was given; with a library of the user's the parameters tell Skyline only.

**Cascadia.** A check and nothing else: `modifications.fixed` must be `['Carbamidomethyl@C']`
and a variable request must be among `Oxidation@M`, `Deamidated@N`, `Deamidated@Q`, which the
model always searches. What is not requested is left out of the document by Skyline, as
before. `Acetyl@Protein_N-term` is refused although the model has it, because the workflow
deletes those rows before the library is built (audit item R84).

**Skyline** (`SKYLINE_ADD_LIB`, the only Skyline step that is told; the later ones open the
document it writes). `skyline_modification_settings()` gives it six values:

- the options: `--pep-add-mod="<Skyline name>"` with `--pep-add-mod-variable=True` or `False`
  for each name. Always the full name: `--pep-add-unimod-aa` uses only the first of its letters
  without a message (`STY` adds phospho on S and T and not on Y). The state is always written,
  because Skyline's default depends on the modification. `Carbamidomethyl (C)` is added as a
  fixed modification in every default run; with the default template that changes nothing
  ("Document unchanged")
- the maximum of variable modifications per peptide. The script reads the template's
  (`max_variable_mods`, 3 in the default template) and gives `--pep-max-variable-mods` only
  when the request is higher: raised, never lowered. A library peptide with more variable
  modifications than the document allows is dropped without a message
- whether to clear the template first: only for `modifications.fixed = []` with the default
  template, whose carbamidomethyl C would otherwise stay. It is a SkylineCmd call of its own
  (`--pep-clear-mods --save`), because clearing before adding in one call clears nothing and
  after it clears what was added. A template of the user's is never cleared: modifications are
  added to a template and not taken from one
- the same modifications as lines for the check of the template. A template of the user's
  that has one of them under another name ("My phospho (STY)"), or as fixed where it is asked
  for as variable, would put every such peptide into the document twice (four times with two
  sites), without a message. `check_skyline_template_modifications` stops the task instead. It
  is a shell function in `modules/skyline_template_modifications.sh`, pasted into the task
  script (the task is not handed the file), and tested on saved templates by
  `test-resources/check-template-modifications.sh`. "The same modification" is: the same
  terminus, a residue in common, and the same mass at one decimal, which is how a `.blib`
  writes a mass and Skyline matches it. Two modifications that are not the same but have one
  mass at one decimal (acetyl and trimethyl, `[+42.0]`) are refused in the same way, also
  across places: a modification of the peptide N-terminus is written on the first residue,
  so `Acetyl (N-term)` asked for meets a `Trimethyl (K)` of the template on a peptide that
  starts with K (the startup check refuses the same pair when both are in the parameters).
  The same exact mass in two places, `Acetyl (N-term)` beside `Acetyl (K)`, is one peptide of
  the document and is accepted
- whether the template is the user's (`skyline.template_file`)
- whether the workflow predicted the library (`modification_library_source()` is not `user`).
  With these two the check stops a template of the user's that has a fixed modification the
  parameters do not name, when every library peptide with the residue would be left out of the
  document without a message. With a predicted library that is any such modification, on any
  residue: the library holds the modifications of the parameters and no other
  (`rv4-small-d181-fixed-none-template-nem`: 1,794 precursors in the library, 1,792 in the
  document, the two with a cysteine lost). With a library of the user's it is only another
  fixed modification on the residue of a fixed one that is added (N-ethylmaleimide on C, and
  carbamidomethyl C asked for: the document would have both on every cysteine,
  `rv2-probe-template-nem`); otherwise the template may be right, and `modifications.fixed = []`
  is how a user leaves the fixed modification to it. The default template is never stopped
  for either; it is cleared instead

The check does not read three kinds of template modification, because Skyline never puts them
on a peptide by itself: one that was put on single peptides by hand (`explicit_decl="true"`), a
crosslinker (a `<crosslinker />` child), and a neutral loss alone (neither formula nor mass).
SkylineCmd 26.1.1.120 made the right document of a template with all of them
(`test-resources/skyline-templates/not-applied.sky`).

The stub of `SKYLINE_ADD_LIB` writes the values into its log (the lines for the check of
the template with ` | ` for a tab, one `skyline_template_check: ...` line per modification,
`skyline_own_template: ...` and `skyline_predicted_library: ...`),
and the stubs of the DIA-NN steps, `CARAFE` and the Osprey prediction steps write their
option strings, so a stub config shows what a real run would put on each command line
(`test-modifications-*.config`).

### What a resumed run repeats

The script of `SKYLINE_ADD_LIB`, `CARAFE` and `CARAFE_DIANN_SEARCH` changed, and the option
string of `DIANN_BUILD_LIB` and of Osprey's prediction steps (the options are the same, in
another order or written out). So a run started before 2026-12 and resumed after repeats
library prediction and everything after it, and the Skyline steps. The DIA-NN search steps of
a run with a library of the user's keep their task hash. (Seen on 2026-12-23: a default DIA-NN
run of the commit before, resumed with commit `0224195`, repeated `DIANN_BUILD_LIB` and
every step after it, 25 of 27 tasks, and gave the same document, with a byte-identical
predicted library, report and quantity tables.) `SKYLINE_ADD_LIB` was given two more inputs
after `0224195`, so a run made with that commit and resumed later repeats the Skyline steps.
`ENCYCLOPEDIA_DLIB_TO_TSV` was given an input on 2026-12-24, so a DIA-NN search of a `.dlib` or
`.blib` library made before that is repeated.

Two pieces of shell text are pasted into a task script by a function:
`skyline_template_modifications_script()` into `SKYLINE_ADD_LIB` and
`carafe_training_search_check_script()` into `CARAFE_DIANN_SEARCH`. Nextflow's task hash is
made from the script block as it is written in the process, not from the text a function
returns, so **a later change to either piece does not repeat a cached task**: a resumed run
keeps the result the old text gave. (Seen on 2026-12-22: after the header comments were taken
out of the pasted template functions, a `-resume` in the same launch directory took
`SKYLINE_ADD_LIB` from the cache.) That is harmless for a change of wording, and something to
remember for a change of what the text does: test it in a fresh launch directory.

### What this does not do

An arbitrary mass or a modification outside the table; a fixed modification other than
carbamidomethyl C; a maximum per modification; site localization with DIA-NN 1.8.1, Osprey or
EncyclopeDIA (positional isomers stay separate peptides of the document); protein N-terminal
acetylation on the residue after a removed methionine (Skyline cannot make those peptides from
a FASTA); a check of a user's library against the request, or of a template of the user's
against a library of the user's (a template without carbamidomethyl C in a default run is
given it, and a template's own fixed modification is left to decide when
`modifications.fixed = []`; audit item R92). Two of Skyline's names are wider than a request
can be: `Deamidated@N` alone is given to Skyline as `Deamidated (NQ)` and `Phospho@S` alone
as `Phospho (ST)` (Skyline has no narrower name), so with Cascadia or a library of the user's
the other residue's form stays in the document if the library has it. The lists cannot be given on the
command line (the schema wants an array, and a command-line value is a text). With more
than seven variable modifications, which only a library of the user's with the methylations
can reach, DIA-NN 2 scores the sites of the first seven only, and nothing says so at startup.

## Skyline, QC, and Reporting

Implemented in:

- `workflows/skyline.nf`
- `subworkflows/skyline_import.nf`
- `subworkflows/skyline_run_reports.nf`
- `subworkflows/generate_qc_report.nf`
- `modules/skyline.nf`
- `modules/quant_tables.nf`
- `modules/qc_report.nf`

If `params.skyline.skip` is false, the Skyline stage:

- adds the final spectral library to a Skyline template, and the modifications of
  `modifications.fixed` and `modifications.variable` to the template's own (`SKYLINE_ADD_LIB`;
  see "Modifications")
- imports MS data one file at a time
- groups imported files by batch
- merges them into one document per batch or one document overall
- annotates the document when replicate metadata or PDC annotations are available
- optionally runs a minimize step
- publishes the final document to `skyline/final_documents` from whichever of
  `SKYLINE_MERGE_RESULTS`, `SKYLINE_ANNOTATE_DOCUMENT`, or `SKYLINE_MINIMIZE_DOCUMENT` is the
  terminal step for that run. Only the terminal step shares the document as a `.sky.zip` and
  writes its MD5 hash; the non-terminal steps publish only their logs to
  `skyline/import-spectra`, so no intermediate `.sky.zip` exists
- writes the quantity tables (see "Quantity tables" below): always, from every final document
- optionally runs user-provided `.skyr` reports
- optionally generates QC outputs from Skyline report exports

Document hand-off between Skyline steps:

- a non-terminal step passes the document to the next one as a directory (`skyline-document/`
  from merge, `annotated-document/` from annotate) holding the `.sky`, its `.skyd`, its `.skyl`
  audit log, and the spectral library, rather than zipping it and unzipping it again
- Skyline looks for the per-file `.skyd` caches only in the directory of the document it opens,
  so `SKYLINE_MERGE_RESULTS` moves the staged caches next to the document before it runs
- an MS file is known to Skyline by its path, and the import and merge tasks run in different
  directories, so both name it `/tmp/<file name>`. `SKYLINE_IMPORT_MS_FILE` puts links
  there, not a copy (`cp -rs`): for a file a symbolic link to it, for a Bruker `.d`
  directory a real directory tree whose files are symbolic links. The `.d` directory itself
  cannot be a link: Skyline, under Wine, then stops with "Specified path is not a directory"
  (seen with real diaPASEF data on 2026-12-06). The merge step puts nothing in `/tmp`,
  because joining the per-file caches does not read the MS files. Until 2026-12 the import
  step copied the MS file to `/tmp` and the merge step copied every `.skyd` there: a second
  copy of each on the disk the task runs on, which nothing needed
- the merge step prunes the directory before handing it on: Skyline leaves the template
  document and a second full-size copy of the chromatogram cache there
- a step never writes into the directory it receives; annotate saves into a new directory and
  copies the library and any other sidecar files next to the new document
- `SKYLINE_ADD_LIB` always names its document `results.sky.zip`. `SKYLINE_MERGE_RESULTS` stages
  it under `add-lib-document/` rather than in the task directory, so the file names derived
  from `skyline.document_name` can never be the path of the staged document. Staged directly,
  a document named `results` made the merge step write `results.sky.zip` over its own input:
  Skyline replaces the file and, under symlink staging, deletes the `SKYLINE_ADD_LIB` output it
  links to. With that name the template and the merged document are still the same file
  (`results.sky`), which Skyline simply saves in place
- `SKYLINE_ADD_LIB` stages the template under `template-document/` for the same reason. A
  template file that is itself named `results.sky.zip` (until 2026-12-09 every run published
  one to `skyline/add-lib`, so reusing it as a template was natural; the step now publishes
  only its logs and `pwiz_versions.txt`, audit item R68) used to be replaced by this
  step's output, and under symlink staging Skyline deleted the file it linked to: the user's
  own template. The run still reported success
- the stub blocks of `SKYLINE_ADD_LIB` and `SKYLINE_MERGE_RESULTS` fail if the ZIP they are
  about to write is already present as a staged input. `touch` would pass through the staged
  link, so without that check a stub run could not see either collision
- stub runs do not execute Skyline, so a change to these steps needs a real run to verify

Proteins and genes:

- `SKYLINE_MERGE_RESULTS` is where peptides are associated with the entries of the FASTA.
  Three parameters each add their own SkylineCmd options, and none depends on another:
  `skyline.protein_parsimony` (the parsimony options), `skyline.group_by_gene`
  (`--associate-proteins-gene-level-parsimony`: one protein per gene name) and
  `skyline.group_proteins` (`--associate-proteins-group-proteins`, which adds nothing once
  the gene option is given). `skyline_associate_proteins_args()` in `modules/skyline.nf`
  builds the string for the script and for the stub, which writes it to its log
- `skyline.group_by_gene` is read in a second place: `MERGE_REPORTS` passes `--groupBy=gene`
  to `dia_qc parse`, which then names each protein by its gene. That is only right when the
  document is gene-level, so the two must be decided by the same parameter and nothing else.
  They were not until 2026-12 (audit item R71)
- with none of the three set, which is the default, the function returns
  `--associate-proteins-shared-peptides=DuplicatedBetweenProteins`. That value is Skyline's
  own default and changes nothing about which protein gets which peptide; it is there
  because any `--associate-proteins` option makes SkylineCmd run its association step.
  Without that step the proteins are the ones the FASTA import left: the same proteins with
  the same peptides, but with no accession, gene, species or preferred name, and with a
  peptide that occurs twice in a protein's sequence listed twice, which `dia_qc` then
  counted twice in the protein total. That was the default until 2026-12 (audit item R74).
  So Skyline's association step now runs in every case, and the string is never empty

Batch naming:

- the final document basename is `skyline.document_name`
- in batch mode, batch names are appended as `document_batch`
- the annotate and minimize steps append `_annotated` and `_minimized`; a trailing underscore
  on the incoming name is replaced by the suffix, not doubled (`mydoc_` becomes
  `mydoc_annotated`)
- `get_final_skyline_doc_name` in `subworkflows/skyline_import.nf` builds the name of a
  batch's final document from the document name, the batch name and the steps that run, using
  the same helpers that name the process outputs. `workflows/skyline.nf` joins the final
  documents to their batches on that predicted file name. Nothing is recovered by parsing an
  output file name: a suffix that is part of the user's name cannot be told from one a step
  added
- because the suffix replaces a trailing underscore, batches `A` and `A_` would share a final
  document name when annotate or minimize runs; `check_final_skyline_doc_names` rejects that
  at startup
- a new Skyline step that renames the document must be added to `get_final_skyline_doc_name`;
  if it is not, the join fails on every run, including every stub config

Document and batch names in file names:

- the document name is also the start of the DIA-NN library name
  (`<document_name>_diann_lib.blib`, `get_blib_name()` in `modules/diann.nf`) and, outside
  batch mode, the DIA-QC project name, which `dia_qc qc_qmd` puts in front of the QC report
  file name (`<document_name>_qc_report.qmd`). In batch mode the batch name is the project
  name and the prefix of every exported Skyline report.
- both names may contain spaces, and those spaces reach file names unchanged. Every script
  that uses one of these names, or a file named after one, therefore has to quote it:
  - a `val` holding a name is always written inside quotes (`--project "${batch}"`)
  - a `path` variable is written bare (`unzip ${skyline_zipfile}`): Nextflow
    backslash-escapes it for exactly that use. It must not be put inside quotes, where the
    backslash survives (`"my\ doc.blib"`) and the program is given a file name that does not
    exist. To get a quoted file name use `"${file.name}"`. The same rules make input file names
    with spaces work; they are set out in full under "Input File Names".
  - anything that parses a file name out of text must not split on whitespace (see
    `parse_md5sum_line` in `subworkflows/combine_file_hashes.nf`)
- `validate_document_name` rejects, at startup, only the names that cannot work: path
  separators, the characters Windows does not allow in file names (`: * ? " < > |`, which
  Skyline cannot save), the characters that end or expand a quoted shell string
  (`'`, backtick, `$`), control characters, and a leading space or `-`. Batch names have their
  own check, `validate_batch_names`, which is narrower (empty, `/`, `\`, control characters)
  and applies to every run. When a document will be made, `validate_batch_names_for_documents`
  also rejects the same forbidden characters in a batch name, since the batch name is part of
  the document name. It does not reject a leading `-`, which is not at the start of the
  document name and can work when no QC or Skyline report is made.
- stub runs execute neither Skyline nor `dia_qc`, so they show that the channel joins, the
  checksum table and the upload manifest cope with a space, not that the tools do

Quantity tables:

- every run that makes a Skyline document writes `quant_tables/skyline_precursors_unnormalized.tsv`
  and `quant_tables/skyline_proteins_unnormalized.tsv`: a row per protein and precursor, or per
  protein, and a column per replicate, holding Skyline's total fragment areas and their sums
  per protein. There is no parameter for it, and it does not depend on `qc_report.skip`,
  `batch_report.skip` or `qc_report.export_tables`. Until 2026-12 these values could only be
  had by turning the QC report on and setting `qc_report.export_tables`
- the file names start with `skyline_` because the quantities are Skyline's. Tables of the
  same kind from a search program would stand beside them under their own prefix; none is
  written now. For one day (2026-12-08, commit `4b8cdcf`, image 0.1.0) the two files had no
  prefix
- `SKYLINE_EXPORT_QUANT_REPORT` (`modules/quant_tables.nf`) exports one report from each
  final document: a line per precursor and replicate. The report definition is written by
  the step's own script, so it is the one of the revision that runs and the task needs
  nothing but its work directory. It is not a file of the workflow handed to the task: such
  a file is staged as a link into Nextflow's clone of the workflow, and the task would then
  run only where that clone can be seen (audit item R78; until 2026-12-10 it was
  `resources/quant_tables.skyr`). Do not hand a task a file from `projectDir`. The report is
  an intermediate file and is not published; it is as large as the tables are when written
  one line per value
- `WRITE_QUANT_TABLES` gets the reports of all documents at once, sorted by name so that a
  resumed run hands it the same list, and writes the two tables. In multi-batch mode that is
  one pair of tables for the whole run. A replicate name may therefore be used once in a
  run; MS file names are already checked for that at startup (`check_unique_file_names` in
  `subworkflows/get_ms_files.nf`), and the program stops with a message if two reports
  share a replicate
- the program is `quant-tables`, a program of this project with its own repository
  (`mriffle/nf-skyline-dia-ms-quant-tables`) and image (`images.quant_tables`). Its README
  describes the tables, what stops it and what it only warns about. The workflow and the
  program share a small contract: the command line (`--report` once per report,
  `--output-dir`), the exit status, the names of the two files, and the columns of the
  report, which is why the template lives here and its column names are listed there
- the values are those of the unnormalized tables that `dia_qc db_export` writes for
  `qc_report.export_tables` when no imputation and no replicate filter is on. The protein
  value is the sum of the areas of the protein's precursors, as there; it is not a Skyline
  protein abundance. The program's tests hold it to that, and its README lists the few
  cases in which it differs on purpose. The QC table export itself is unchanged
- a protein is whatever the document calls one, so `skyline.group_by_gene` and
  `skyline.group_proteins` need no option here: the row is the group Skyline made
- both tables are in the checksum table and in the Panorama upload
  (`results/quant_tables/`). The logs of both steps are published to `quant_tables/logs`,
  in batch mode with the batch name in front of the export log's name
- the stub of `WRITE_QUANT_TABLES` writes the names of the reports it was given into its log
  (`quant_report: ...`), so a stub expectation can check that every document reached it
- adding these steps changed no existing script, so a run started before them resumes
  without repeating anything; it runs only the two new steps and the checksum table

QC behavior:

- `generate_dia_qc_report` exports two Skyline reports:
  - replicate quality
  - precursor quality
- those reports are merged into a DIA-QC SQLite database
- the merged DB is then passed through filter / impute / normalize logic
- by default, `qc_report.normalization_method` is `'median'`, so normalization runs unless
  that param is explicitly set to `null`
- optional outputs include:
  - rendered QC reports
  - the generated QMD
  - the QC database
  - exported QC tables

Batch-report behavior:

- batch reports are generated when `batch_report.skip` is false
- the underlying processes publish HTML/PDF/Rmd/TSV outputs directly
- those batch-report outputs are not emitted from `workflows/skyline.nf`
- therefore they are not included in the downstream checksum manifest or Panorama upload

PDC gene-report behavior:

- if `params.pdc.gene_level_data` is set and QC generation ran, gene-level reports are exported
- `EXPORT_GENE_REPORTS` (`dia_qc export_gene_matrix`) takes only a QC database built per gene,
  which `MERGE_REPORTS` writes only when `skyline.group_by_gene` is true; `main.nf` stops the
  run at startup when the step would run without it (see "Startup and parameter handling")
- those gene reports are emitted and do participate in checksum packaging

## Provenance, Hashing, and Output Packaging

### Run details

`subworkflows/save_run_details.nf` writes `nextflow_run_details.txt` containing:

- workflow start time
- Nextflow version
- repository / revision / commit metadata
- session ID
- command line
- the modifications that were asked for and the modification options each program was given
  (the lines `check_modifications()` logs at startup; see "Modifications")
- the same for the enzyme, the missed cleavages, the peptide length and the charges (`check_digestion()`; see "Peptides and charges")
- input-file names gathered by `main.nf`
- parsed tool versions, from every version channel: search engine, Skyline / msconvert,
  DIA-QC, Carafe, and PDC_client
- configured container image names

`Channel.concat` drops every argument after a null one, so a version variable that is declared
but never assigned silently removes all the versions after it. Keep every entry in the
`version_files` concat a real channel (`Channel.empty()` when the step did not run).

### Combined file hashes

`subworkflows/combine_file_hashes.nf` builds a combined checksum-and-size table by mixing:

- precomputed search-file stats from the search subworkflow
- calculated md5 values for FASTA files, libraries, Skyline outputs, the quantity tables, QC
  outputs, gene reports, report files, and run-details files

Important accuracy note:

- this manifest is not a complete list of every published artifact in the repository
- coverage depends on what each search branch includes in its `search_file_stats`
- the final Skyline document is always covered, and its recorded path is
  `skyline/final_documents` for every branch
- PDC runs contribute the contents of `<result_dir>/pdc` (study metadata, derived Skyline
  annotations, and the PDC_client version) via `get_pdc_files.out.pdc_files`
- currently omitted or inconsistently covered artifacts include:
  - batch-report outputs
  - some search outputs such as final EncyclopeDIA combined outputs and Cascadia `.blib`

### Panorama upload

`subworkflows/panorama_upload.nf` uploads selected outputs under:

- `nextflow/<timestamp>/<workflow.sessionId>/...`

For full analysis runs, Panorama upload includes:

- at the run root: run details, the combined file-hash table, and one config file: the first
  one given with `-c` (`run_config_file()` in `main.nf`; see "The uploaded config file" below)
- `input-files/`: the set assembled by `main.nf` under `if(params.panorama.upload)` -- the
  user-supplied FASTAs (`params.fasta` and `params.skyline.fasta`, deduplicated), the user or
  Carafe spectral library, `.skyr` files, the Skyline template, the replicate metadata (as the
  validator cleaned it, with the validator's report of what it repaired), and any
  user-authored PDC inputs (`pdc.batch_file`, `pdc.gene_level_data`, `pdc.metadata_tsv`). On PDC
  runs where the metadata was fetched from the API rather than supplied, the study's flattened
  metadata JSON is included as well: a study's file set can change over time, and that file is
  the only record of which files this run actually downloaded
- `results/msconvert[/<batch>]/`: converted mzML files from `all_mzml_ch`
- `results/<search_engine>/`: search files
- `results/skyline/`: final Skyline documents
- `results/skyline_reports/`: Skyline report outputs
- `results/quant_tables/`: the two quantity tables, whenever a document was made
- `results/gene_reports/`: PDC gene-level tables, when `pdc.gene_level_data` is set

`subworkflows/panorama_upload.nf` also writes `panorama_uploads.tsv` (file name, destination URL)
to the local `panorama/` results directory, from the same channel that feeds `UPLOAD_FILE`. It is
the record of what was uploaded, and it is what the stub tests assert against: the upload command
itself never runs under `-stub-run`, so the manifest is the only observable form of the upload
plan. `test-resources/check-upload-manifest.sh` compares it against the expected manifests in
`test-resources/expected/`, with the per-run `nextflow/<timestamp>/<sessionId>` prefix normalized.
Note that no stub test can cover the Panorama client itself -- argument handling, auth, or
LabKey-side directory behavior.

The `input-files/` set is intended to be everything needed to reproduce the run. Two details
govern it:

- the replicate metadata channel carries an empty placeholder file when no metadata was
  supplied and the run is not a PDC study, so it is uploaded only when
  `params.replicate_metadata` or `params.pdc.study_id` is set. On PDC runs the uploaded file is
  the annotations CSV generated from the study metadata, not a user-supplied file. Otherwise
  it is the file as `VALIDATE_REPLICATE_METADATA` cleaned it, which is what the annotations
  were made from, and that step's report is uploaded beside it
- the search FASTA is deliberately not the source for `input-files/`. On Cascadia runs it is a
  search product and is already uploaded under `results/cascadia/`; the user-supplied FASTAs are
  taken from `get_input_files` instead

For `msconvert_only` runs, the upload path is smaller and only includes the resolved MS outputs,
run details, and the selected config file.

The uploaded config file:

- it is the first file given with `-c`, and only that one. The user docs tell people to keep
  credentials (an `smtp.password`, say) in a separate config file, so a second `-c` file, a
  `nextflow.config` in the launch directory and the user-wide `$NXF_HOME/config` must stay off
  Panorama. Uploading "every config the run read" would break that promise
- with no `-c` file, a `nextflow.config` in the launch directory is uploaded instead, since it
  is then the run's config. With neither, nothing is uploaded and a warning says so. The
  workflow's own `nextflow.config` is never uploaded
- `workflow.configFiles` lists every config file Nextflow read: the user-wide one, the
  workflow's, the launch directory's, then the `-c` files, each only if it exists. The file
  used to be taken as `workflow.configFiles[1]`, which is the `-c` file only when neither
  optional one is there (audit item m3): a run without `-c` stopped at startup with
  `Argument of file() function cannot be null`, whether or not it uploaded anything, and a run
  from a directory holding a `nextflow.config` uploaded that file in place of the `-c` file
- no CI job covers this, because every job is launched the same way (two `-c` files, from the
  workflow directory). The upload manifests show that the first `-c` file is uploaded and the
  second (`ci.config`) is not; the other cases were run by hand on the three Nextflow
  versions of the matrix when the fix was made

If `params.panorama.import_skyline` is true, Panorama import runs only after file uploads finish.

Important accuracy note:

- QC reports and batch reports are not part of Panorama upload in the current implementation,
  and neither are the QC table exports (`qc_report/tables`)
- `IMPORT_SKYLINE` writes `panorama-import-skyline.stdout` / `.stderr` under fixed names, so in
  batch mode the per-document logs overwrite each other in the local `panorama/` directory

## Configuration Model

Primary config files:

- `nextflow.config`
- `conf/base.config`
- `conf/output_directories.config`
- `container_images.config`

Profiles defined in `nextflow.config`:

- `standard`
- `aws`
- `slurm`

Resource caps:

- `params.max_cpus`, `params.max_memory` and `params.max_time` cap what any one task may
  request. `conf/base.config` turns them into `process.resourceLimits`, as a **closure**:
  `resourceLimits = { [cpus: params.max_cpus, ...] }`. The closure is evaluated when a task is
  created, after every config file has been read, so the three parameters work wherever they
  are set: at the top level of a `-c` file, inside a profile there, or on the command line.
- It was a plain map until 2026-11-30, and a plain map is evaluated while `nextflow.config`
  is being parsed, before any `-c` file is read. A user's `params.max_*` in a config file was
  then ignored without a word and the profile's 8 CPUs and 12 GB stayed in force, although
  the docs and the example config told users to set them there. Moving the `includeConfig`
  or the assignment does not help; only the closure does. The form with lazy values inside
  a map (`[cpus: { params.max_cpus }, ...]`) is rejected by Nextflow 25.10 and 26.04
  when a task starts. Audit item R11 (`result_dir` and `report_dir`) has the same cause and
  is not fixed.
- a config file that sets `process.resourceLimits` itself replaces the closure. The config
  GUI's output, `test-resources/ci.config` and `test-resources/real-runs/machine.config` all
  do that and leave `params.max_*` alone.
- the defaults are 12 GB, 8 CPUs and 240 h in the `params` block, the `standard` and `slurm`
  profiles, the schema, the docs and `resources/pipeline.config` (the `aws` profile has 250 GB
  and 32 CPUs). The `params` block and the example config said 8 GB and 4 CPUs until the caps
  worked; those values had never been in effect.
- `warn_about_low_resource_caps()` in `main.nf` warns at startup when the cap in effect is
  below the default for the profile in use, because the larger steps are then cut down (the
  DIA-NN search steps ask for at least 16 GB and 8 CPUs, `BLIB_BUILD_LIBRARY` for at least
  32 GB). It does not warn at the default. The cap in effect is the user's
  `process.resourceLimits` map when there is one, read from the session's config
  (`resource_caps_in_effect()`; not a documented interface, with `params.max_*` as the
  fallback), and `params.max_*` otherwise.
- `test-resources/check-resource-caps.sh` (CI job `resource-caps`) runs a stub config each of
  these ways, without `ci.config`, and reads from the trace what a task that asks for 32 CPUs
  and 60 GB was given.

Global reporting configured in `nextflow.config`:

- execution timeline
- execution report
- execution trace

Key parameter families:

- input data:
  - `quant_spectra_dir`
  - `chromatogram_library_spectra_dir`
  - `fasta`
  - `spectral_library`
- search:
  - `search_engine`
  - `diann.*`
  - `encyclopedia.*`
  - `cascadia.*`
- Skyline:
  - `skyline.*`
- QC and batch reporting:
  - `qc_report.*`
  - `batch_report.*`
- Panorama:
  - `panorama.*`
- notifications:
  - `email`
  - `slack.*`
- PDC:
  - `pdc.*`
- Carafe:
  - `carafe.*`

Other framework behavior:

- `search_engine` defaults to `encyclopedia`
- optional completion email is sent from `workflow.onComplete` when `params.email` is set and
  mail settings are configured

### Slack notifications

When `slack.enabled` is `true`, the workflow posts one message when a run starts and one when
it ends (success or failure) to a Slack incoming webhook. The implementation is
`lib/SlackNotifier.groovy`, called through `slack_notify()` in `main.nf`.

Rules that must be preserved:

- **A Slack problem never fails or stalls a run.** `slack_notify()` and `SlackNotifier` catch
  everything, the POST has 5 second connect and read timeouts inside a 15 second hard limit,
  there are no retries, and every problem becomes one `log.warn`.
- **The webhook URL is the Nextflow secret `SLACK_WEBHOOK_URL`, never a parameter.** The
  config file passed with `-c` is uploaded to Panorama as-is, so a credential in `params`
  would leak. Warnings never include the URL or an exception message (exception messages can
  contain the URL); they carry only an exception class name or an HTTP status.
- **The handler is registered before anything that can fail.** An error raised before a
  handler is registered notifies no one, so registration precedes `validateParameters()`.
- **The end message comes from `onComplete` alone.** It fires once at the end of every run,
  a run that stopped at a startup check or at parameter validation included, and
  `workflow.success` and the error text are set by then (checked on Nextflow 25.10.4 and
  26.04.6). `onError` fires as well for a failed run, so a handler on both would send two
  messages. The completion email has an `onComplete` handler of its own, registered later;
  the two do not replace each other.
- **"Started" is sent from the last statement of the workflow block**, after every
  construction-time check in `main.nf` and the subworkflows, so a bad config yields a single
  "failed" message. The `msconvert_only` branch returns early and makes the same call just
  before its `return`. Any new early exit from the workflow block must do the same.

Not covered: if the Nextflow process itself is killed outright (`kill -9`, node loss, a
scheduler hard-kill), no handler runs and no message is sent.

## Input Source Support Matrix

Current implementation support is uneven by input type:

- `quant_spectra_dir`:
  local, authenticated Panorama, Panorama Public

- `chromatogram_library_spectra_dir`:
  local, authenticated Panorama, Panorama Public

- `replicate_metadata`:
  local, authenticated Panorama, Panorama Public

- `fasta`, `spectral_library`, `skyline.template_file`:
  local and authenticated Panorama only

- `skyline.skyr_file`:
  local and authenticated Panorama only

- `carafe.spectra_file`:
  local and authenticated Panorama only
  accepts `.mzML`, `.raw`, and Bruker `.d.zip`

- `carafe.spectra_dir`:
  local, authenticated Panorama, Panorama Public
  selected with `carafe.spectra_glob` or `carafe.spectra_regex`
  accepts `.mzML`, `.raw`, and Bruker `.d.zip` (single extension per run)

- `pdc.*`:
  separate PDC client branch

- `pdc.batch_file`:
  local only; TSV with `file_name` and `batch` columns that assigns PDC files to batches

- `carafe.pdc_files`, `carafe.pdc_n_files`:
  PDC-only; subset of the PDC quant download is reused as Carafe input
  (no separate file resolution; mutually exclusive with the four other Carafe input modes)

## Input File Names

Every user-supplied input file may have spaces in its name, and so may the directories it is
in: the MS files (`.raw`, `.mzML`, `.d.zip`, from local directories, Panorama or the PDC), the
FASTA files, the spectral library, the Skyline template, `.skyr` files, the replicate metadata,
`pdc.metadata_tsv`, `pdc.batch_file` and the Carafe inputs. Names are never rewritten: an MS
file `Sample 01.raw` becomes `Sample 01.mzML` and the replicate `Sample 01`.

The one exception is `pdc.gene_level_data`. It is read only by `EXPORT_GENE_REPORTS`, part of
the QC reporting code, whose script was left as it is; `main.nf` rejects a name with
whitespace at startup when that step will run.

What makes this work, and what a change to a process script has to keep:

- Nextflow backslash-escapes a `path` variable written directly in a `script:` or `stub:`
  block (`${fasta}` renders as `my\ file.fasta`), so that it can be used bare. Nothing else is
  escaped: `${fasta.name}`, `${fasta.baseName}`, `fasta.toString()`, the elements of
  `files.join(' ')`, and any string built in a helper function all render with the space as
  it is. This is the same on Nextflow 25.10 and 26.04.
- So a `path` input is written bare (`-f ${fasta}`) or by name inside quotes
  (`--import-fasta="${fasta.name}"`), never as `"${fasta}"`: inside quotes the backslash
  survives and the tool is asked for a file that does not exist. The same goes for a line that
  is echoed into a Skyline batch file.
- A name derived from an input is always quoted (`--out "${ms_file.baseName}"`,
  `touch "${metadata.baseName}.annotations.csv"`), in stub blocks too. The one exception is
  `--out-lib ${fasta_file.baseName}.speclib` in `DIANN_BUILD_LIB`, which works unquoted
  because DIA-NN joins its arguments back together and is left alone for the reason given
  under "Changing a process script" below.
- Helper functions that build shell text from file names quote each name themselves
  (`join_ms_files` in `modules/diann.nf`, `shell_quote` in `modules/msconvert.nf`).
- Shell code that takes a file name apart must quote the result. `ENCYCLOPEDIA_CREATE_ELIB`
  renames `<name>.mzML.*` to `<name>.dia.*` with `"${0/.mzML/.dia}"`; note that inside double
  quotes a backslash in the replacement is kept, so it is written without one.

`test-resources/check-script-quoting.py` checks the second and third rules for every process
in `modules/` and runs in CI. It is needed because stub blocks only `touch` files: a script
that passes a tool a file name that does not exist still passes every stub config.

Tools that needed nothing: msconvert, DIA-NN (1.8.1 and 2.3.0), EncyclopeDIA's per-file
search and library conversion, BlibBuild, Carafe, Cascadia, `metadata-validate`,
`dia_qc metadata_convert`, `PDC_client` and SkylineCmd all accept names with spaces when
they are given them correctly. After the DIA-NN restructuring of 2026-12 this was checked again for
the steps it added, with real runs on DIA-NN 1.8.1 and 2.3.0 in which one MS file had
spaces in its name: `DIANN_CALIBRATE`, both per-file passes and the two steps that are given
file names instead of files (`DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY`, which must find
`<MS file name>.quant` by that name) all completed, and the documents had the same counts
as with the plain name.
Osprey has not been run on a name with spaces (2026-12-13). Its scripts follow the rules above:
the names in the run list of the FDR steps are written as they are, one per line, and a name
derived from an input is quoted.

Changing a process script:

- Nextflow's resume cache is keyed on the text of the `script:` block, not on what it renders
  to. Any edit inside that block, a comment included, makes `-resume` repeat the step and
  everything after it for a run started before the edit. Edits to output declarations, to
  `stub:` blocks and to helper functions do not.
- This is why two scripts that would otherwise have been tidied were left exactly as they
  were. `DIANN_BUILD_LIB` feeds the whole DIA-NN search, and `PANORAMA_GET_FILE` /
  `PANORAMA_GET_SKYR_FILE` download the FASTA, library and template: re-running either moves
  its output to a new work directory, and `DIANN_FIRST_PASS` and `ENCYCLOPEDIA_SEARCH_FILE` would
  then run again for every file. Comments explaining them are placed above `script:`.
- A fix that does have to change a script is still worth making; just say in the commit
  message which steps a resumed run will repeat.

Panorama downloads:

- the Panorama client names a downloaded file after the decoded last segment of the URL, so
  `.../my%20library.blib` is saved as `my library.blib`. The download processes declare that
  name (`panorama_file_name` in `modules/panorama.nf`) as their output. Taking the name
  straight from the URL (`my%20library.blib`) ends in "Missing output file(s)". For the
  single-file downloads only the output declaration and the stub know the decoded name; the
  script, and so the name of its log file (`panorama-get-my%20library.blib.stdout`), is
  unchanged
- a single file is given by the user as a URL, in which a space has to be written as `%20`.
  A literal space is not supported: the client then re-encodes the whole URL, including the
  escapes already in it (`Panorama%20Public` becomes `Panorama%2520Public`), and gets a 404
- MS files are found by listing a directory, and the listing is not URL-encoded, so the
  download URL of `my file.raw` does contain a space. `panorama_request_url` writes it as
  `%20` before the URL is handed to the client by `PANORAMA_GET_MS_FILE` and
  `PANORAMA_PUBLIC_GET_MS_FILE`. Those two have a `storeDir`, so changing their script does
  not make a resumed run download anything again
- those two steps, and `GET_FILE` for the PDC, emit a Bruker archive as the directory in it:
  `my file.d.zip` is declared, stored and handed on as `my file.d` (`bruker_d_name` in
  `modules/utils.nf`). The list of MS file names given to the metadata validator is made
  from the listing, so it still has the archive's name
- replicate metadata on Panorama is fetched by the same client as every other input
  (`PANORAMA_GET_FILE`, or `PANORAMA_PUBLIC_GET_FILE` for Panorama Public), so it is known by
  its decoded name too: `my%20metadata.tsv` in the URL is `my metadata.tsv` in the results
  and in the upload. Until 2026-12-04 it was fetched by `dia_qc validate` and kept the URL's
  spelling; a run that used such a URL publishes its metadata files under the new name
  (`test-diann-metadata-panorama.config`)

Not covered: characters other than spaces. A file name with a quote, `$`, a backtick or
another shell metacharacter is not checked and may not work.

## Containers and External Programs

The workflow is containerized and wraps these major tools:

- ProteoWizard / SkylineCmd
- DIA-NN
- EncyclopeDIA
- Osprey (`images.osprey`, built by the `osprey-docker` repository from the ProteoWizard
  source; .NET 10 run natively, no Wine; reads mzML and Thermo `.raw`; library prediction on
  the CPU only). The tag is the Osprey version, and every step of a search must use the same
  image: Osprey accepts only intermediate files written by its own version
- Cascadia
- Carafe
- Panorama Client
- PDC Client
- DIA QC report tooling
- `metadata-validate` and `quant-tables`, the two programs of this project that have their
  own repositories and images
- standard shell utilities such as `md5sum` and `stat`

### Container engines

Docker is the default (`docker.enabled = true` in `nextflow.config`). A user switches to
Apptainer or Singularity in their own config (`docker.enabled = false`,
`apptainer.enabled = true`; `docs/source/how_to_install.rst`). There is no profile for it:
the cache directories are set only inside the `standard`, `slurm` and `aws` profiles, so an
engine profile would have to be combined with one of them, and `workflow.profile` would
then no longer equal `standard` (audit item R62).

Container options are set in `conf/base.config`, by engine:

- every process, Docker on the `standard` profile: `--user $(id -u):$(id -g)`, so that
  output files belong to the invoking user. Not given to other engines, which run a task as
  the invoking user anyway and reject the option (audit item R60, fixed 2026-12-06)
- the `proteowizard` label (the Wine tasks: msconvert, `BLIB_BUILD_LIBRARY`, the SkylineCmd
  steps):
  - Docker on the `standard` profile: `-e LOCAL_USER_ID=… -e LOCAL_GROUP_ID=…`. Nothing in
    the present image reads them (it has no entrypoint). A label selector replaces the
    generic option, so their effect is that these tasks run as root, which Wine needs there
    because `/wineprefix64` in the image belongs to root. It is also why the mzML cache
    belongs to root after a Docker run
  - Apptainer and Singularity, every profile: `--env TZ=UTC` and a directory made in the
    task directory bound over `/tmp`, removed by `afterScript`. A Docker container is in
    UTC and has a `/tmp` of its own; an Apptainer container has the host's time zone, which
    moved the acquisition times msconvert and Skyline write, and the host's `/tmp`, where
    `SKYLINE_IMPORT_MS_FILE` would leave its links to the MS file (a copy of every MS file,
    until 2026-12), under a name another task on the same host may use too. With
    both options an Apptainer run gives the results of a Docker run (TESTING.md,
    "Apptainer"). With `process.scratch` the task directory, and so this `/tmp`, is on the
    node's local disk
- the `run_as_root` label (two QC report steps): no options
- `CARAFE`, `CASCADIA_SEARCH` and the three Osprey steps that can use a GPU set
  `containerOptions` in the process, which replaces the generic one; all but `CASCADIA_SEARCH`
  repeat the `--user` option
- Podman gets none of these options

Why the Wine tasks start under Apptainer at all: an Apptainer without a setuid starter mounts
the image as the invoking user, so the root-owned Wine prefix appears to belong to that user.
A setuid installation has not been tried (audit item R61).

Container mappings live in `container_images.config`. The defaults of `images.*` in
`nextflow_schema.json` repeat them and nothing compares the two, so change an image in both
(audit item R57).

## Testing and Validation

The repository includes:

- representative sample configs in `test-resources/`
- Sphinx / Read the Docs documentation sources in `docs/`
- a GitHub Actions workflow at `.github/workflows/push-stub-run.yml`

That workflow runs `nextflow run . -stub-run -c test-resources/<config>` for multiple
configurations, including:

- DIA-NN, with both the 1.8.x and the 2.x output file names
- DIA-NN multi-batch with replicate metadata
- Cascadia
- EncyclopeDIA with and without narrow-window data
- PDC input
- PDC input with batch file
- Bruker archives (`.d.zip`) from each place they can come from: a local directory, a
  Panorama folder, both at once, a PDC study with a batch file, and Carafe's single file
  given as a Panorama URL. These check that an archive the workflow downloads is extracted
  by the download task and that only a local one goes through the separate unzip step
- Carafe multi-file
- Carafe with `carafe.use_gpu` (the GPU image and `-device gpu`; the container options that
  expose the GPU can only be seen in a real run), and the same for Osprey, with and without
  training files
- no-search mode
- `msconvert_only`
- Osprey: a predicted library, a library of the user's, training files (`.raw` converted with and
  without a quant file of the same name, `.raw` with `use_vendor_raw`, mzML), a single file,
  `use_vendor_raw`, every search parameter away from its default, and multi-batch mode with
  replicate metadata and a Panorama upload (`test-osprey*.config`, each with a stub
  expectations file that checks which steps ran and that every search step got the same
  options)

A companion `negative-stub-run` job covers configs that must fail fast, asserting both a
non-zero exit and an expected message fragment. It includes `use_vendor_raw` combined with
`msconvert.do_demultiplex`, with `msconvert_only`, and with EncyclopeDIA or Cascadia
(`test-modifications-no-search.config` is the positive counterpart: no search, where
`use_vendor_raw` stays allowed), the Osprey startup checks (see "Osprey branch"), and document
names that cannot be used as file names (`test-document-name-invalid.config` and its
siblings). `test-panorama-no-spectra-match.config` is one of two cases whose error comes from a
check inside a channel: a batch whose Panorama folder lists no matching file (the stub of
`PANORAMA_PUBLIC_GET_MS_FILE_LIST` returns an empty listing). It is there so that the rule in
"Checks inside channels" cannot silence that check on a healthy run.
`test-pdc-n-raw-files-too-large.config` is the second such case: more PDC files asked for
than the study has, which must be reported with the message as written.
`test-quant-spectra-dir-missing.config` and `test-batch-without-directory.config` cover a
run with no source of MS files and a batch with no directory.
A negative case may also name a `reject` text, which must appear neither on the console nor
in `.nextflow.log`, and every negative run has a time limit. Two cases use both to hold what
happens when a run stops ("When a run stops"): `test-diann-calibration-none-usable.config`
(an error raised in a channel) and `test-diann-search-task-failure.config` (a failed task
under the default error strategy) must end, with the real message and no `Join mismatch`.
`test-diann-calibration-failure-ignored-skyline.config` is the other direction: a run that
is not stopping, in which a key without a partner must still be reported. A script job,
`join-or-fail`, tests `join_or_fail()` on a small pipeline of its own, in every kind of
stop, `finish` included (TESTING.md).

FASTA files on Panorama are covered by `test-skyline-fasta-panorama.config` (a local `fasta`
with a `skyline.fasta` on Panorama) and `test-fasta-both-panorama.config` (both on Panorama).

Names with spaces are covered by `test-document-name-spaces.config` (document name, which also
ends in an underscore, through annotate and minimize, with upload and import) and `test-document-name-spaces-batch.config`
(document name and batch name in multi-batch mode).

Input files with spaces in their names are covered by the `test-input-file-spaces*.config`
family, which uses the files under `test-resources/spaced inputs/`: the DIA-NN path with every
auxiliary input (`test-input-file-spaces.config`, with an upload manifest), EncyclopeDIA with
narrow-window data, a `.blib` library on the DIA-NN path, PDC inputs and Carafe; Cascadia is in
`test-cascadia.config`.
`test-pdc-gene-data-spaces.config` is the negative test for the one input that is rejected.
A `script-quoting` job runs `test-resources/check-script-quoting.py`, described under
"Input File Names". As with document names, the stub configs show what Nextflow and the stub
blocks do with the names, not what the tools do; that was established with real runs.

The DIA-NN tolerance and calibration logic is covered by the `test-diann-*tolerances*`,
`test-diann-calibration-*` and `test-diann-search-params-*` configs. A run that exits 0 says
nothing about how often a step ran or what reached its command line, so those configs have
an expectations file, `test-resources/expected/<config>.stub-checks.tsv`, which
`test-resources/check-stub-expectations.py` checks after the run: task counts per process
from the execution trace, text in the published stub logs, and text in the rendered stub
script of a task. The calibration stubs make the interesting cases reachable: a file whose
name contains `nocal` is recorded as one DIA-NN could not calibrate, and the fixture files in
`test-resources/calibration-*-window/` differ in size, so the choice of the largest files and
the fallback rounds are exercised. A file whose name contains `calfail` makes the calibration
stub fail; `test-diann-calibration-failure-ignored.config` uses it, with the failure
ignored, to show that no search starts without tolerance values. A `calibration-parser` job runs
`test-resources/check-calibration-parser.sh`, the only test that shows the parser a real
DIA-NN log.

The modification parameters are covered by the `test-modifications-*` configs: one positive
config per search engine and library source (DIA-NN's predictor on 1.8.1 and on 2 with and
without site scoring, a library of the user's with DIA-NN, with Osprey, with EncyclopeDIA and
without a search, Carafe for DIA-NN 1.8.1, for DIA-NN 2 and for EncyclopeDIA, Osprey's
predictor with a training file, Cascadia), each with an expectations file that checks the
option string of every step it reaches; and negative cases for an entry that is not in the
table, a modification each program cannot do, a fixed modification other than carbamidomethyl
C, one entry as fixed and variable, the acetyl and trimethyl pair, six variable modifications
for DIA-NN 1.8.1, trimethylation and pyro-Glu from glutamic acid with a `.blib` library (a
DIA-NN and an EncyclopeDIA search each), every refused option in each of the four option strings (with Carafe's and
Osprey's other spellings, and the digest string once more with an EncyclopeDIA search and a
Carafe input), a `modifications.fixed` that is null, and the three removed Carafe parameters
(`test-carafe-removed-*.config`). A check that names every problem in one message has one
negative case for all of them, which pins the further lines of the message (`also:` in the
matrix). Positive configs also cover `Carbamidomethyl@C` as a variable
modification, a `modifications.variable` that is null, no fixed modification with a template of the user's (with a predicted library
and with a library of the user's), `skyline.skip`, `msconvert_only`, option strings of
programs the run does not have (in `test-modifications-encyclopedia-library.config` and
`test-modifications-osprey.config`), and what the more-than-five check must let
through: five on DIA-NN 1.8.1, six on DIA-NN 2, six with a library of the user's. A `template-modifications` job runs
`test-resources/check-template-modifications.sh`, the only automated test of the shell
functions with which `SKYLINE_ADD_LIB` reads a template; what SkylineCmd, DIA-NN, Carafe and
Osprey do with the options was established with real runs (TESTING.md, "Modifications").

A `check-defaults` job runs `test-resources/check-defaults.py`. Each default that stands in several files must be the one of
`nextflow.config`: those of `digestion.*`, `precursors.*` and `modifications.*` in the schema (which the config GUI reads), in
`resources/pipeline.config`, where they are live lines, and in `docs/source/workflow_parameters.rst`; and that of
`carafe.cli_options` in the schema, `main.nf` and `resources/pipeline.config`. The default Skyline template must have the
default enzyme, missed cleavages and charges, and let the library pick the peptides. The schema's list of enzymes and its limits must
be those of `modules/digestion.nf`. And no default option string may hold an option that the workflow refuses there.

A `template-digestion` job runs `test-resources/check-template-digestion.py` on each Nextflow version: the functions that read a
Skyline template of the user's and compare it with `digestion.*` and `precursors.*`, on templates with every enzyme of Skyline and
every setting that is compared.

A `resource-caps` job runs `test-resources/check-resource-caps.sh` on each Nextflow version:
stub runs without `ci.config` that set the caps in every supported way and on every profile,
and check what a large task was given and whether the low-cap warning appeared (see
"Resource caps" under Configuration Model).

A `slack-stub-run` job covers the opposite guarantee: with `slack.enabled = true` and the
`SLACK_WEBHOOK_URL` secret missing, malformed, or pointing at an unreachable address, the run
must still succeed, log the expected warning, and never print the secret's value. It proves
the failure paths only; no request leaves the runner, so a real delivery to Slack has to be
checked by hand.

The versions: the workflow needs Nextflow 25.10 or newer (`nextflowVersion = '!>=25.10.0'` in
`nextflow.config`, so an older one stops at startup with a message), and every job above that
runs Nextflow runs it on 25.10.4 and on 26.04.6. GitHub starts at most 256 jobs from
one matrix and none from a larger one, so the number of positive configs times the number of
versions has to stay under that (`TESTING.md`, "The stub suite"; audit item R93).

This validates branching and workflow wiring, not scientific correctness.

`TESTING.md` is the guide to testing a change: which tests a given change needs, how to run
this suite locally on every Nextflow version in the matrix (`test-resources/run-stub-suite.py`),
and how to do real (non-stub) runs and compare them against `main`
(`test-resources/real-runs/`).

## Project Maintenance Expectations

When making changes to the project, expected maintenance work includes:

- update `nextflow_schema.json` whenever parameters, accepted shapes, or validation rules change
- update relevant documentation in `docs/` whenever user-visible behavior, configuration, or
  workflow structure changes
- update defaults in `nextflow.config` whenever the intended default behavior changes
- add or revise stub configs in `test-resources/` when new branches, options, or regression
  cases need coverage
- run any newly added stub tests after making changes and fix any failures
- update GitHub Actions workflows when the stub-test matrix or CI expectations change
- before considering work complete, run the full stub-test suite and fix any regressions

In practice, the canonical full stub-test suite is the set of configs covered by
`.github/workflows/push-stub-run.yml`.

## High-Value Files When Editing

When modifying behavior, the most useful inspection order is:

1. `main.nf`
2. the relevant file in `workflows/`
3. the relevant file in `subworkflows/`
4. the concrete process wrapper in `modules/`
5. related defaults in `nextflow.config` and `conf/*.config`

For a search-engine change, start with `workflows/dia_search.nf`, then the branch's
subworkflow and module (`subworkflows/diann/` and `modules/diann.nf`,
`subworkflows/osprey/main.nf` and `modules/osprey.nf`, and so on), the engine's startup
checks in `main.nf` (`check_diann_search_params()`, `check_osprey_params()`,
`allowed_ms_extensions_for_engine()`), the engine's column of the table and its translator in
`modules/modifications.nf` and `get_search_file_dir()` in
`subworkflows/combine_file_hashes.nf`.

For input-resolution changes, start with:

- `subworkflows/get_ms_files.nf`
- `subworkflows/get_input_files.nf`
- `subworkflows/get_replicate_metadata.nf`
- `subworkflows/get_pdc_files.nf`
