# DIA-NN issues: implementation and test plan

Written 2026-11-30 and revised the same day after an independent review (section 9). Not
committed until the maintainer says so. It is written for an agent that has not seen the
investigation: everything needed to implement and test is here or in the files it points to.

**Status, 2026-12-06.** The work was merged to `main` on 2026-12-03 (`850a4e2`). The evidence
this plan cites was deleted on 2026-12-06; see "Evidence" in section 1 for what that covers
and what is left. The plan is kept as the record of what was done and why.

## 0. Ground rules for the implementing agent

- Read first: `nf-skyline-dia-ms/SPECIFICATION.md`, `nf-skyline-dia-ms/TESTING.md`, and
  `nf-skyline-dia-ms-config-gui/CLAUDE.md`. They are authoritative for conventions.
- **Work on a branch named `diann-issues`, created from `main`, in each repo** (the workflow and
  the GUI). The maintainer asked for a branch for this work; the usual rule of committing
  directly on `main` does not apply here. Commit this document as the first commit on the
  workflow branch.
- Implement items 1 to 5 **in that order**, one workflow commit per item on the branch, each
  with its GUI commit where section 4 lists GUI work. An item is done only when its gate in
  section 6 passes.
- **Nothing is pushed or merged without the maintainer's go-ahead, and the release is grouped.**
  `main` of the workflow is what users run, so merging to it is the release. Keep item 2 (the
  resource caps) as a self-contained commit that touches nothing the other items need, so it can
  be merged to `main` on its own once tested; it does not disturb resumed runs. Items 1, 3, 4
  and 5 reach `main` **together**, with one GUI release, because each of them makes a resumed
  run repeat the whole DIA-NN search and two of them retire a process name users may have in
  their configs.
- Each item must arrive complete: code, `nextflow_schema.json`, `docs/source/`,
  `SPECIFICATION.md`, `TESTING.md`, stub configs and the CI matrix
  (`SPECIFICATION.md` "Project Maintenance Expectations").
- `TESTING.md` rule 2 says to ask before exceeding a tier's budget. This document, once approved,
  is the approved test plan and budget (section 6.6). Anything beyond it needs a new go-ahead.
- If a gate fails, stop and report; do not adjust the design to make it pass. A gate that says
  "report" asks for numbers and is not a stop condition unless it also gives a limit.
- A defect found along the way that is not in this plan goes into the addendum of
  `AUDIT-2026-04-14.md` (`TESTING.md` rule 4), not into the change.
- Every commit message says which steps a resumed run will repeat (`SPECIFICATION.md`
  1008-1020). Section 4 lists them per item.
- Every design choice is explained in the user docs and in a source comment where it is made,
  with a link to what DIA-NN's author said where he said something (section 4, "Recording the
  reasons").

## 1. Context

The maintainer suspected DIA-NN was being run sub-optimally and that the match-between-runs
(MBR) step was far slower than it should be. An investigation on 2026-11-30 (code audit, DIA-NN
documentation review, four real workflow runs, and about 60 controlled DIA-NN jobs) found:

1. **The second pass is serial.** `DIANN_QUANT` runs the first pass per file, then one
   `DIANN_MBR` job builds the empirical library and re-searches every file one after another.
   Per file it is cheap (3 to 19 s against 65 to 120 s for the first pass on 350 MB files), so
   it only hurts at large file counts, where it becomes the critical path. It also stages every
   MS file onto one node and cannot be resumed part-way.
2. **Mass accuracy and scan window are never fixed.** No `--mass-acc`, `--mass-acc-ms1` or
   `--window` is passed. Each first-pass task optimises for its own file (7 to 12 ppm on 2.3.0,
   9 to 22 ppm on 1.8.1 for the same six files); `DIANN_MBR` then re-optimises on the
   alphabetically first file and applies that to all (17 and 15 ppm). DIA-NN 2.3.0 prints
   "strongly not recommended" for this; 4 to 5% of report rows differ from a single DIA-NN job.
3. **MBR runs where DIA-NN's author says to turn it off**: against the empirical library from
   the narrow-window search. The narrow-window search also runs a second pass whose result is
   discarded.
4. **`params.max_cpus` / `max_memory` / `max_time` set in a `-c` file are ignored.**
5. Smaller items: charge-4 precursors are searched and then dropped by the default Skyline
   template; `DIANN_MBR` checksums every MS file; resource requests do not match measured need;
   published DIA-NN logs overwrite each other; several documented values do not match the code.

**Intended outcome:** every DIA-NN step of a search runs with the same fixed tolerances; the
second pass runs per file in parallel; the narrow-window branch does no wasted or harmful work;
resource caps work as documented; results on DIA-NN 2.3.0 are unchanged by the restructuring
itself.

### Evidence

**The evidence no longer exists.** It was deleted on 2026-12-06 at the maintainer's request,
after the work had been merged, to free about 90 GB on the test machine. Deleted:

- the two directories below (`EV` and `RV`), with their logs, commands, comparison tables,
  scripts and probe inputs;
- `$NFDIA_TEST_HOME/out/diann-issues/`: the gate records of section 6.4, the configs of
  section 6.1, the scale check, the closing results note, and the review report and run
  archives of section 11;
- the published results (`out/<case>/results`) of every gate run, and the `runs/dd-*` lanes
  with their work directories.

So every `EV/...` and `RV/...` path in this document, and every path under
`out/diann-issues/`, names a file that is gone. The paths are left as written, as the record
of what each statement rested on. The results themselves are written out here (the facts
below, sections 10 and 11), in `AUDIT-2026-04-14.md` and in the user docs
(`docs/source/diann_design.rst`). The scripts and probe inputs are not: to repeat a probe,
write it again from its description.

What is left on the test machine is the small per-run record of each gate run, under
`$NFDIA_TEST_HOME/out/<case>/` (cases `dd-*`, `i1-*`, `i3-*`, `i4-*`, `i5-*`, `scale-*`,
`rv-*`): `run-info.txt`, the trace, the Nextflow log, and `summary/` with the document
counts, the Skyline reports, the checksums and the list of published files. It holds no
DIA-NN log, report or library.

Two directories held the logs, commands, comparison tables and scripts:

- `EV` = `~/nf-skyline-dia-ms-test/out/diann-deep-dive/` (the investigation)
- `RV` = `~/nf-skyline-dia-ms-test/out/diann-issues-review/` (probes run by the independent
  review; `probes/`, `scripts/`, `src/`)

| Path | Contents |
|---|---|
| `EV/run1..4-*` | Real workflow runs of the current code, 1.8.1 and 2.3.0, three and six PDC files |
| `EV/extra1-*`, `extra2-*` | One monolithic DIA-NN job on the same inputs, for comparison |
| `EV/phase2/E1-*` | Fixed tolerances with the current structure |
| `EV/phase2/E2-*` | One monolithic job with the same fixed tolerances (byte-identical to E1) |
| `EV/phase2/E3-*` | The split recipe, step by step, with and without raw files present |
| `EV/phase2/E4-*` | BlibBuild on built-in MBR output and on split output |
| `EV/phase2/E5-*` | Empirical library with and without the second pass; `--id-profiling` vs `--rt-profiling` |
| `EV/phase2/E6-*` | Single-pass search against a (renamed) empirical library, and which speclib BlibBuild accepts |
| `EV/phase2/E7-*` | Thread scaling of the second pass and summary |
| `EV/phase2/E8-*` | Stub runs showing the resource-cap bug (`common.config` is the starting point for the item 2 check) |
| `EV/scripts/`, `EV/phase2/scripts/` | `run-diann-direct.sh`, `compare-reports.py`, `diann-log-phases.py`, `blib.sh` and others, reusable for the gates below |
| `RV/probes/p1-*` | Names-only library assembly with `--id-profiling` |
| `RV/probes/p2-*`, `p5-192`, `p6-*` | What DIA-NN does with a missing, unusable or truncated `.quant` |
| `RV/probes/p3-*` | Library assembly from a single file |
| `RV/probes/p4-*` | DIA-NN's own "Averaged recommended settings" line |
| `RV/probes/p5b-192` | The full split chain on DIA-NN 1.9.2 (two files, reduced FASTA) |
| `RV/probes/p7-230-chain` | The full split chain on 2.3.0 with both extra flags and a renamed library |
| `RV/probes/p8-*` | Calibration against an empirical library |
| `RV/probes/p10-small-lib` | A file DIA-NN cannot calibrate: which log lines are missing |

The key measured facts this plan relies on:

- With fixed tolerances, the current two-step structure gives a report and library that are
  byte-identical to one DIA-NN job, on both versions (E1 vs E2).
- The split recipe on 2.3.0, with `--direct-quant` in the assemble step and `--no-prot-inf` in
  the summary step, gives a report and a library parquet that are byte-identical to built-in
  MBR, in one chain and with the library renamed (E3, `RV/probes/p7-230-chain`). A small 1.9.2
  probe gave the same (`RV/probes/p5b-192`).
- The `.skyline.speclib` that DIA-NN 2.x writes embeds the name of the library file it was made
  from, so it differs by a few header bytes when the library is renamed. Its md5 is not a valid
  comparison; the rest of the file is identical.
- The split recipe on 1.8.1 differs from built-in MBR in about 0.6% of run x precursor rows.
  The differing rows sit at the 1% q-value threshold (median Q.Value 0.008); library format,
  FASTA, protein inference and thread count were ruled out as causes (E3).
- The assemble and summary steps need only the `.quant` files, not the MS files, with
  `--rt-profiling` (E3) and with `--id-profiling` (`RV/probes/p1-*`, library md5-identical to
  E5's).
- **DIA-NN exits 0 when a `.quant` is missing or unusable in those steps.** With one missing it
  builds the library from the others; 1.8.1 also writes a new empty `.quant`; 1.9.2 wrote new
  `.quant` files through the staged links into the upstream directory. A truncated `.quant` does
  fail (`RV/probes/p2-*`, `p5-192`, `p6-*`).
- The empirical library is the same with or without `--reanalyse` (E5).
- MBR on top of an empirical library loses precursors: 52,829 vs 53,985 on 2.3.0 and 43,295 vs
  48,581 on 1.8.1, on stand-in data (E6).
- A single-pass report must be paired, for BlibBuild, with the speclib of the library that was
  searched. Pairing it with a library made by `--gen-spec-lib` in that step fails with
  `could not find precursorId` (E6).
- **When DIA-NN cannot calibrate a file it still exits 0** but prints
  `Cannot perform mass calibration, too few confidently identified precursors` and neither the
  `Optimised mass accuracy` nor the `Recommended MS1 mass accuracy setting` line. It still prints
  a `Scan window radius set to` line, with a value that is not to be trusted
  (`RV/probes/p10-small-lib`, both versions).
- **The calibrated MS2 value depends on the library searched, not only on the instrument.** Same
  six files, median: 10 ppm against the predicted library and 18.5 against an empirical one on
  2.3.0; 19.7 and 12.1 on 1.8.1. MS1 (about 4 to 5 ppm) and scan window (5) were stable.
  Second-pass identifications moved by about 2% either way (`RV/probes/p8-*`).
- Every experiment passed either all three tolerance flags or none. DIA-NN with only one or two
  of them set was never run; the design below avoids needing it.
- With the default Skyline template, the only library precursors lost at the Skyline document
  today are charge 4: unique document precursors (51,528) equal blib precursors (53,843) minus
  charge 4 (2,315) exactly, on the saved six-file run.

## 2. Decisions made by the maintainer (2026-11-30)

| Question | Decision |
|---|---|
| Which items | 1 to 5, in that order |
| Where the split second pass is used | All DIA-NN versions, one code path, **no opt-out parameter**. The 0.6% difference on 1.8.1 is accepted |
| Names of the per-file search steps | `DIANN_FIRST_PASS` and `DIANN_SECOND_PASS`. The name `DIANN_QUANT` goes away; keeping existing `withName: DIANN_QUANT` overrides working is not a goal |
| How tolerances are derived when unset | A separate calibration step, chosen knowing its cost (the calibration files are searched twice, and no first-pass search starts until every file is converted and calibration is done). The author's cheaper route was considered and not taken (see "Recording the reasons") |
| How calibration files are chosen | The **N largest** files. If the search has fewer than N files, use all of them |
| A calibration file that gives no values | Skip it and try the next-largest file in its place. Stop only if no file is usable |
| Tolerances with narrow-window data | **Separate parameters** for the narrow-window search, so each search can be pinned to its own values |
| Tolerance flags found in `diann.search_params` | A startup error telling the user which parameters to set |
| Default digest parameters | Add `--max-pr-charge 3`. **Do not add `--met-excision`**: Skyline cannot use those peptides (item 5a). It goes on the TODO list instead |
| Narrow-window library profiling mode | Stays `--id-profiling` for now. Decided from the item 3 A/B on real narrow-window data, before the grouped push |
| Skyline template | Not changed now. Record that the digest defaults can collide with template settings, and add "expose more Skyline template settings as workflow parameters" to the running TODO list |
| DIA-NN versions to test | 1.8.1 (the default image) and 2.3.0 (`quay.io/mauraisa/diann:I_agree_to_the_DiaNN_2.3.0_license`). 1.9.2 is not tested |
| Release | Item 2 may be pushed on its own; items 1, 3, 4 and 5 are pushed together with one GUI release |
| Reasons | Recorded in the user docs and in source comments, citing DIA-NN's author where he said something |

Two choices made in this plan that the maintainer approved with it but did not discuss; change
them here before implementation if they are wrong:

- The config template's 8 GB / 4 CPU caps are raised to 12 GB / 8 when the caps start working
  (item 2).
- The TODO entries go in a new section of `AUDIT-2026-04-14.md`, because neither repo has a
  TODO file (item 5g).

## 3. Current and target design

Current (`subworkflows/diann/main.nf`, `subworkflows/diann/diann_search.nf`, `modules/diann.nf`):

```
library L0 (predicted | user | Carafe)
  [narrow files]  DIANN_QUANT xN(L0) -> DIANN_MBR(--use-quant --gen-spec-lib --reanalyse --id-profiling) -> subset library E
  wide files      DIANN_QUANT xN(L0 or E) -> DIANN_MBR(--use-quant --gen-spec-lib --reanalyse --rt-profiling) -> report + speclib -> BLIB_BUILD_LIBRARY
```

Target. Two reusable halves; the narrow-window branch is the same pipeline with the first half
run on the narrow files and the second half on the wide files:

```
calibrate  (files F, library L)             only when a tolerance for that search is unset
    DIANN_CALIBRATE on the N largest of F   -> tolerances T

half A  "build empirical library"  (files F, library L, tolerances T)
    DIANN_FIRST_PASS xN (F, L, T)                       per file, writes <file name>.quant
    DIANN_ASSEMBLE_LIBRARY (names of F, .quant, L, T)   no MS files; --use-quant --gen-spec-lib, no --reanalyse
        -> empirical library E

half B  "search and summarise"  (files F, empirical library E, tolerances T)
    DIANN_SECOND_PASS xN (F, E, T)                      per file, MBR off
    DIANN_SUMMARY (names of F, .quant, E, T)            no MS files; --use-quant, no --gen-spec-lib, no --reanalyse
        -> quant.{tsv|parquet} + quant.*.speclib  -> BLIB_BUILD_LIBRARY (unchanged)

no narrow-window data:  T = calibrate(wide, L0);  E = A(wide, L0, T);  B(wide, E, T)
narrow-window data:     Tn = calibrate(narrow, L0);  E = A(narrow, L0, Tn);  Tw = calibrate(wide, E);  B(wide, E, Tw)
```

`DIANN_MBR`, the unreachable `DIANN_SEARCH` and `diann_search_serial` (audit R8) are removed.
`CARAFE_DIANN_SEARCH` (a monolithic `--reanalyse` job that feeds Carafe) keeps its structure
and its `script:` text byte-for-byte. That alone does not keep Carafe users' tasks cached: the
digest change in item 5a changes the library Carafe's search uses, and setting the three
tolerance parameters changes its input string, so in both cases Carafe's search and training
run again. Say so wherever those changes are announced.

### Subworkflow layout and task names

The per-file search is one command used in two places, under two names: `DIANN_FIRST_PASS` in
half A (the search against `L0`) and `DIANN_SECOND_PASS` in half B (the search against the
empirical library). With narrow-window data the narrow files run only `DIANN_FIRST_PASS` and the
wide files only `DIANN_SECOND_PASS`; without it every file runs both. `DIANN_QUANT` is renamed
when the halves are introduced, in item 3.

Define the process body once in `modules/diann.nf` and include it under the two names
(`include { <definition> as DIANN_FIRST_PASS }` in half A's file, `... as DIANN_SECOND_PASS` in
half B's), so the two scripts cannot drift apart. Before building on this, confirm in a stub run
on 24.10.5, 25.10.4 and 26.04.0 that `withName: DIANN_FIRST_PASS` and
`withName: DIANN_SECOND_PASS` in a config each select only their own tasks, and note in the docs
whether the definition's own name also matches; if aliases cannot be selected separately, write
two process definitions that share helper functions for the script and stub text. Separate names
let users give the two passes different resources.

Each half is called once per run. Put each subworkflow in its own file under
`subworkflows/diann/`:

| File | Workflow | Included in `subworkflows/diann/main.nf` as |
|---|---|---|
| `calibrate.nf` | `diann_calibrate` | `diann_calibrate_subset` and `diann_calibrate_quant` (it is called twice with narrow-window data; Nextflow refuses a second call of the same name) |
| `build_library.nf` | `diann_build_library` | `diann_build_library` |
| `search_and_summarise.nf` | `diann_search_and_summarise` | `diann_search_and_summarise` |

Task names become `dia_search:diann:diann_build_library:DIANN_FIRST_PASS`,
`...:diann_build_library:DIANN_ASSEMBLE_LIBRARY`,
`...:diann_search_and_summarise:DIANN_SECOND_PASS`, `...:diann_search_and_summarise:DIANN_SUMMARY`
and `...:diann_calibrate_{subset,quant}:DIANN_CALIBRATE`. `dia_search:diann:DIANN_BUILD_LIB`,
`dia_search:diann:BLIB_BUILD_LIBRARY` and `carafe:DIANN_SEARCH` are unchanged. `TESTING.md`
80-85 and 653 and the AWS docs use these names and must be updated.

### DIA-NN command lines in the target design

`T` = `--mass-acc <ms2> --mass-acc-ms1 <ms1> --window <w>`; `S` = `params.diann.search_params`.

| Step | Command (after `diann`) |
|---|---|
| `DIANN_CALIBRATE` | `--f <file> --fasta <fasta> --lib <L> --threads <n> S`. No tolerance flag, ever: this is today's `DIANN_QUANT` command, the only form that was tested |
| `DIANN_FIRST_PASS` | `--f <file> --fasta <fasta> --lib <L> --threads <n> S T` |
| `DIANN_SECOND_PASS` | `--f <file> --fasta <fasta> --lib <E> --threads <n> S T` (the same command with the empirical library) |
| `DIANN_ASSEMBLE_LIBRARY` | `--f <name> ... --threads <n> --fasta <fasta> --lib <L> --use-quant --gen-spec-lib S T <profiling>`, plus `--direct-quant` on versions that write parquet. `<profiling>` is `--rt-profiling`, or `--id-profiling` for the narrow-window library (unchanged from today; see item 3) |
| `DIANN_SUMMARY` | `--f <name> ... --threads <n> --fasta <fasta> --lib <E> --use-quant S T`, plus `--no-prot-inf` when `<E>` is a parquet library |

Expected, harmless log lines that must not be "fixed": 2.3.0 prints
`WARNING: it is strongly recommended to enable MBR when analysing with a large library` in the
assemble step, and `WARNING: FASTA is provided while protein inference is disabled` in the
summary step.

### Names-only steps (`DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY`)

- Inputs: the MS file **names** as a `val` list and the `.quant` files as `path`. No MS file is
  staged, and these processes have **no `stageInMode` directive** (the closure in `DIANN_MBR`,
  `modules/diann.nf:301-306`, calls `.name` on its inputs and would fail on strings).
- **Sort the names in the channel, before the process**, for example
  `ms_file_ch.map { it.name }.toSortedList()`, and keep a sort in the script as well. `collect()`
  emits a bag that Nextflow hashes without regard to order, but any Groovy transform of it gives
  a plain list hashed in arrival order; an unsorted name list would make `-resume` repeat the
  assemble step and everything after it on every run. DIA-NN's output also depends on file
  order, which is why `DIANN_MBR` sorts today (`modules/diann.nf:330`).
- DIA-NN names a first-pass result `<ms file name>.quant` (for example `a.mzML.quant`) and looks
  for that name beside `--f a.mzML`. **Two guards are required, because DIA-NN does not fail on
  its own** (section 1):
  - Before DIA-NN runs: loop over the names and fail with a clear message if `"<name>.quant"`
    is not in the task directory. In the script and in the stub.
  - After DIA-NN runs: fail if the log line `Reading quantification information: N files` is
    absent or N is not the number of names, or if the log contains `Loading run`,
    `cannot load the file`, `failed to load the following files` or `cannot read the` (match
    case-insensitively and check the exact wording in `RV/probes/p2-*` and `p5-192` for both
    versions first). Any of these means DIA-NN tried to open an MS file that is not there.
- The `DIANN_QUANT` stub writes `${ms_file.baseName}.quant` today (`modules/diann.nf:290`), which
  is not the name DIA-NN writes. In item 3, change the stub to `"${ms_file.name}.quant"` so stub
  runs test the pairing. This changes the `.quant` rows of the expected upload manifests of
  every DIA-NN upload config; regenerate those and confirm the diff is only those rows.
- `cache 'lenient'`, as the other DIA-NN processes.

### Library and report file names between steps

| | DIA-NN 1.8.x | DIA-NN 1.9+ / 2.x |
|---|---|---|
| Assemble writes | `lib.tsv`, `lib.tsv.speclib`, `report.tsv` | `report-lib.parquet`, `report.parquet`; no `.skyline.speclib` |
| Assemble emits: library `E` | `<name>.tsv.speclib` | `<name>.parquet` |
| Assemble emits: its report | `<name>_report.tsv` | `<name>_report.parquet` |
| Summary writes | `report.tsv` only | `report.parquet` and `<E file name>.skyline.speclib` (DIA-NN writes this whenever it loads a parquet library) |
| Summary emits | `quant.tsv` + `quant.tsv.speclib` (`cp -L` of `E`; the staged file is a symlink) | `quant.parquet` + `quant.parquet.skyline.speclib` (the file DIA-NN wrote) |

`<name>` is `first_pass_library`, or `subset_library` for the narrow-window search. The report
needs its own name because on 2.x the library and the report would otherwise both be
`<name>.parquet`. Searching a renamed library works on both versions (E6;
`RV/probes/p7-230-chain`). The summary emits the same names `DIANN_MBR` emits today, so
`BLIB_BUILD_LIBRARY`, `blib_build_input_script()` and everything downstream are unchanged.

DIA-NN 1.9.2 writes both `report.tsv` and `report.parquet` in every step, so never tell versions
apart by which report exists; go by the library file.

On 2.x every per-file task that searches a parquet library also writes its own
`<E>.skyline.speclib` and a one-file report into its work directory. That is harmless and not
published, but it uses work-directory disk at scale; note it in the docs where local and SLURM
work directories are discussed.

### Published layout (`results/.../diann/`)

Top-level names stay as they are today, so docs and the upload set change little.

| Location | Contents |
|---|---|
| `diann/` | `quant.*`, `quant.*.speclib`, second-pass `<file>.quant` and per-file logs, `diann.stdout`/`diann.stderr` (summary), `diann_version.txt`, `output_file_stats.txt`, the `.blib`, the predicted speclib and its logs |
| `diann/calibration/` | Per-file calibration logs and `calibration.tsv` (per-file values, which files were skipped and why, and the chosen values) |
| `diann/first_pass/` | First-pass `.quant` and logs, assemble logs, the empirical library, the first-pass report |
| `diann/subset_library/` | Everything from the narrow-window search, including its own `calibration/` |
| `diann/carafe_search/` | `CARAFE_DIANN_SEARCH` outputs (today they land in `diann/` and overwrite the main search's logs). A `publishDir` change does not alter the task hash |

The same process publishes to different places depending on where it is called, so the per-file
search process, `DIANN_ASSEMBLE_LIBRARY` (`first_pass/` or `subset_library/`) and
`DIANN_CALIBRATE` take a `val publish_subdir` input. No `publishDir` in the repo uses an input
value yet. The form expected to work on all three Nextflow versions is

```groovy
publishDir path: { publish_subdir ? "${params.output_directories.diann}/${publish_subdir}" : params.output_directories.diann },
           failOnError: true, mode: 'copy'
```

(directive closures already read inputs at `modules/diann.nf:257,260-264`). Confirm it in a stub
run on 24.10.5, 25.10.4 and 26.04.0 before building on it; the fallback is the repo's existing
precedent of distinct file names (`val output_report_name`, and the `narrow`/`wide` log prefixes
in `modules/encyclopedia.nf:44,112`).

Panorama upload (`search_file_ch`, `subworkflows/diann/main.nf:151-163`) keeps the same file
names: final speclib and report, `<file>.quant`, the `.blib`, summary stdout/stderr, predicted
speclib. The uploaded `.quant` files are now the second-pass results, where today they are the
first-pass ones; say so in the docs. Upload destinations are flat
(`subworkflows/panorama_upload.nf:51`). Stub names for the summary stay `stub.stdout` /
`stub.stderr`. So the only expected change in `test-resources/expected/*.uploads.tsv` is the
`.quant` rows named above; **any other diff is a defect**.

### DIA-NN version handling

- One helper that parses major and minor from the `images.diann` tag, or returns null when the
  tag has no version, replacing `diann_stub_output_names()`'s own parser
  (`modules/diann.nf:54-69`). Use it in stubs and in new processes (for `--direct-quant` in the
  assemble step; an unknown option is only a warning on 1.8.1). Do **not** replace the inline
  parser inside `CARAFE_DIANN_SEARCH`'s `script:` block (`:215-218`); that would change its hash.
- Where a run-time signal exists, use it instead of the tag: `DIANN_SUMMARY` decides on
  `--no-prot-inf` and on the output pairing from the type of the library file it was given, with
  a shell `case` shared by script and stub (model: `blib_build_input_script()`,
  `modules/diann.nf:395-421`). A stub that went by the image tag would not test the hand-off.

## 4. Work items

### Item 1. Fixed tolerances, with calibration when unset

**New parameters** (`nextflow.config` `diann` block, `nextflow_schema.json` `diann.properties`):

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `diann.mass_acc` | number, `minimum: 0.1` | null | MS2 mass accuracy in ppm (`--mass-acc`), wide-window (quant) search |
| `diann.mass_acc_ms1` | number, `minimum: 0.1` | null | MS1 mass accuracy in ppm (`--mass-acc-ms1`), wide-window search |
| `diann.scan_window` | integer, `minimum: 1` | null | Scan window radius (`--window`), wide-window search |
| `diann.chrom_lib_mass_acc` | number, `minimum: 0.1` | null | As `diann.mass_acc`, for the narrow-window search |
| `diann.chrom_lib_mass_acc_ms1` | number, `minimum: 0.1` | null | As `diann.mass_acc_ms1`, for the narrow-window search |
| `diann.chrom_lib_scan_window` | integer, `minimum: 1` | null | As `diann.scan_window`, for the narrow-window search |
| `diann.calibration_n_files` | integer, `minimum: 1` | 5 | Files used for each calibration |

Use `minimum`, not `exclusiveMinimum`: the GUI's schema code generator and validation only read
`minimum`/`maximum` (`scripts/gen-param-metadata.ts`, `src/validation/fieldSchemas.ts:29-44`).
The `chrom_lib_*` names follow the existing `files_per_chrom_lib`. They are ignored, with a
startup warning, when no `chromatogram_library_spectra_dir` is set. The two sets are
independent: the narrow-window search never uses the wide-window values and the wide search
never uses the narrow-window ones.

**Behaviour**

- For each search: if all three of its values are set, no calibration; the values go to every
  DIA-NN step of that search.
- If any is unset: `DIANN_CALIBRATE` runs, fully automatic, on the `calibration_n_files` largest
  files of that search (all of them when there are fewer). For each tolerance, a value the user
  set is used; an unset one becomes the **median** of the per-file values (mean of the two
  middle values for an even count). The calibration jobs never receive a tolerance flag, so no
  untested DIA-NN flag combination is needed.
- Per-file values are read from the DIA-NN log: `Optimised mass accuracy: <x> ppm` (MS2),
  `Recommended MS1 mass accuracy setting: <x> ppm` (MS1), `Scan window radius set to <n>`. The
  wording was checked on both versions (`EV/run3-*/tasks/DIANN_QUANT_1`, `EV/run4-*`); 1.8.1
  prints decimals (20.6393, 4.28304), 2.3.0 integers for MS2. Take the last occurrence of each
  line.
- **A file is usable only if all three lines are present and the log does not contain
  `Cannot perform mass calibration`.** An unusable file contributes nothing, not even its scan
  window (section 1). The calibration task for such a file still succeeds; it records the file
  as unusable, with the reason, in its `.calibration.tsv`.
- **Unusable files are replaced by the next-largest files.** Nextflow has no loops, so do this
  in a fixed number of rounds: round 1 is the N largest files; if fewer than N are usable and
  files remain, round 2 calibrates as many of the next-largest files as were unusable; round 3
  the same once more. Then take the medians over every usable file found. If no file is usable
  after the last round, stop with a message that says no file could be calibrated, names the
  files tried, tells the user to set the three parameters for that search, and mentions that a
  very small library or `--verbose 0` in `diann.search_params` also causes this. Wire the rounds
  as aliases of the calibration process and make rounds 2 and 3 run only when needed. (The
  maintainer's decision was "until N usable files are found or the files run out"; three rounds
  is how that is bounded here. Raise it with him if that is not acceptable.)
- **One canonical number format** for calibrated values, in the flags and in `calibration.tsv`:
  MS2 mass accuracy rounded half-up to a whole ppm, MS1 to the nearest 0.5 ppm, scan window to
  the nearest integer, no trailing zeros (`10`, `4.5`, `5`). Finer rounding would be false
  precision for a value that varies by several ppm between files, and would make resumed runs
  miss the cache more often. A value the user sets is not rounded, only printed without trailing
  zeros. A user who copies the values from a `calibration.tsv` into that search's parameters
  must get exactly the same flag string, so that pinning the values leaves a resumed run cached.
- Calibration is per search, each against the library that search uses. Batches are not
  calibrated separately (the DIA-NN branch already pools batches, `workflows/dia_search.nf:26`);
  document that a run mixing instruments or methods gets one compromise value unless the user
  sets the values.
- `CARAFE_DIANN_SEARCH` gets the wide-window values when all three are set by the user, appended
  to the `diann_params` string at `workflows/carafe.nf:115` (no script change), and is otherwise
  left on DIA-NN's automatic mode (it is one job, so its files already share one value).
  Document two consequences: setting the values makes Carafe's search and training run again,
  and Carafe's training files may be different data from the files being quantified.
- Startup check in `main.nf`, after line 133 and before `carafe_enabled()` at line 156, guarded
  by `search_engine == 'diann' && !params.msconvert_only` (pattern at `main.nf:126-133`; add it
  to the list in `SPECIFICATION.md` 95-139). `diann.search_params` must not contain a flag the
  workflow manages or one that breaks its steps. Exact-token match after `tokenize()` on:
  `--mass-acc`, `--mass-acc-ms1`, `--window`, `--individual-mass-acc`, `--individual-windows`,
  `--quick-mass-acc`, `--mbr-fix-settings`, `--reanalyse`, `--use-quant`, `--gen-spec-lib`,
  `--rt-profiling`, `--id-profiling`, `--smart-profiling`, `--full-profiling`, `--temp`, `--out`,
  `--out-lib`, `--f`, `--dir`, `--lib`, `--fasta`, `--threads`, `--cfg`, `--predictor`,
  `--fasta-search`, `--convert`, `--no-quant-files`, `--no-main-report`, `--no-skyline`,
  `--individual-reports`. The message names the flag and, for the three tolerance flags, the
  parameters to use instead (both sets when narrow-window data is configured). This is a
  deliberate hard stop for users who set tolerances the old way; the maintainer chose it over
  adopting the values with a warning. No test config, scenario, template or GUI golden sets
  anything but `--qvalue 0.01` today.
- A null `diann.search_params` is treated as an empty string (today it becomes the literal
  string `null`, `diann_search.nf:55,58`).

**Workflow changes**

- `modules/diann.nf`: new process `DIANN_CALIBRATE` (directives, vendor-raw staging and command
  as `DIANN_QUANT`; the script also parses the log into `<base>.calibration.tsv`; the stub writes
  fixed values, or an "unusable" record when the file name contains the marker `nocal`, so the
  fallback logic can be tested in stub runs). It does not emit its `.quant`. Keep the log parser
  in one helper so it can be tested against saved logs (section 6.2).
- `subworkflows/diann/calibrate.nf`:
  - Rank the files: `ms_file_ch.toList()`, sort by size descending then by name. `Path.size()`
    works for local and S3 files (already used at `modules/diann.nf:257`). A Bruker `.d` is a
    directory and returns the directory entry's size, so add a helper beside
    `get_total_file_sizes` (`modules/utils.nf:65-89`, which has sums and counts only) that sums a
    directory with `Files.walk`; it must also work on S3, where unzipped `.d` directories live on
    the aws profile.
  - Compute the medians in a channel operator and emit a **value** channel holding the flag
    string. Return early when `run_is_aborted()` is true or the list is empty, or an aborted run
    raises a second, misleading error (`SPECIFICATION.md` 139-165).
  - When all three are set, emit `Channel.value(flags)` (or pass the plain string). Not
    `Channel.of(flags)`: a queue channel with one item would run the per-file search on one file
    and stop without an error.
  - If calibration outputs are tuples, gather them with `toList()`; `collect()` flattens tuples.
  - Publish `calibration.tsv` (for example with `collectFile`).
- Selecting by size means calibration starts only after every file of that search is downloaded
  and converted, and the calibration files are then searched a second time with the fixed
  values. On the default `standard` profile, which runs one task at a time
  (`nextflow.config:264`), a three-file run roughly doubles its first pass. The maintainer
  accepted this; setting the three parameters avoids both costs. Say all of this in the docs.
- A resumed run after adding a file repeats the whole first pass if the new file enters the
  N-largest set and moves a median, which is always possible when the run has no more files than
  `calibration_n_files`. Document it, with the remedy: copy the values from each
  `calibration.tsv` into that search's parameters.
- The docs must not call the calibrated number "the instrument's mass accuracy": it also depends
  on the library searched (section 1).

**Behaviour changes users will see** (commit message and docs)

- An existing config with `--mass-acc`, `--mass-acc-ms1` or `--window` in `diann.search_params`
  now stops at startup with instructions.
- Runs without set values gain calibration tasks and get different (consistent) tolerances, so
  identifications change slightly.
- `-resume` of a run started before this commit repeats every DIA-NN search step except
  `DIANN_BUILD_LIB`.

**GUI** (`nf-skyline-dia-ms-config-gui`)

- Copy `nextflow_schema.json` across by hand and run `npm run regen-schema` (the workflow change
  is not on GitHub yet, so `update-schema` would not see it).
- `src/params/paramMetadata.ts`: seven entries in the `search` section, `group: 'DIA-NN'`,
  adjacent to the existing DIA-NN entries (groups form only from adjacent entries),
  `visibleWhen: searchEngineIs('diann', 'DiaNN')`; the three `chrom_lib_*` entries are visible
  only when `chromatogram_library_spectra_dir` is also set. Tier: the six tolerances `common`,
  `calibration_n_files` `advanced`. Help text says "Leave unset to have the workflow calibrate
  this from the largest files". If typical values are given, cite where each comes from: the
  timsTOF (15/15) and Astral (MS2 10, MS1 4) values are in the README from 2.3 on; the Orbitrap
  table by scan resolution (240k/120k/60k/30k = 4/7/10/15 ppm) is only in the newest README
  (`master`, DIA-NN 2.8, checked 2026-11-30), and the TripleTOF values differ between README
  versions, so leave TripleTOF out. No preset widget exists in the GUI; do not build one in this
  work. Nothing is pre-seeded, so no store version bump.
- Check whether Carafe's own DIA-NN search can run when the search engine is not DIA-NN. If it
  can, the three wide-window fields must also be visible in that case.
- `src/validation/crossFieldRules.ts`: one rule mirroring the startup check on
  `diann.search_params`, with a firing and a silent test.
- `src/workflow/computeWorkflowGraph.ts`: add a calibration process node before the DIA-NN
  search when any wide-window value is unset, and before the narrow-window search when any
  `chrom_lib_*` value is unset; add scenario tests; update CLAUDE.md section 7.
- Wizard `SearchEngineScreen.tsx`: add the fields beside the other `diann.*` fields; the
  advanced one goes inside `WizardAdvancedSection` with `bypassTier` (as line 131 does).
- Update the GUI's CLAUDE.md (rule count, test count, parameter lists).

**Docs**: `docs/source/workflow_parameters.rst` 214-245 (new parameters, the do-not-set list,
how calibration works, its cost, the unusable-file rule and the resume note), `results.rst`
113-127 (`calibration/`), `resources/pipeline.config` (commented examples of the parameters).

### Item 2. Make the resource caps work

**Problem.** `conf/base.config:3` builds `process.resourceLimits` from `params.max_*` when
`nextflow.config:336` includes it. `nextflow.config` is parsed whole, with profile blocks applied
in place, before any user `-c` file is read; only command-line params are known then. So setting
`params.max_cpus` in a `-c` file (as `docs/source/workflow_parameters.rst` 644-691 and
`resources/pipeline.config:212-216` instruct) leaves the limits at 8 CPUs / 12 GB on the standard
and slurm profiles. `--max_cpus` on the command line and `process.resourceLimits` in a `-c` file
both work (E8). Moving the `includeConfig` or the assignment would not help. Same mechanism as
audit R11, which is not fixed here.

**Change.** Try in this order, verifying each with the check in section 6.2 on Nextflow 24.10.5,
25.10.4 and 26.04.0:

1. Make the whole directive lazy:
   `resourceLimits = { [cpus: params.max_cpus, memory: params.max_memory, time: params.max_time] }`.
   `conf/base.config:9,13` already use config closures that resolve at task time, and `params`
   inside one should resolve to the final merged params. Not run; whether 25.10 and 26.04 accept
   a closure here is the open question.
2. If not accepted, keep the map and make its values lazy:
   `resourceLimits = [cpus: { params.max_cpus }, memory: { params.max_memory }, time: { params.max_time }]`.
3. If neither works: have each profile set `process.resourceLimits` directly, document
   `process.resourceLimits` as the way to change the caps, keep `params.max_*` working on the
   command line, and add a startup error for the case that is silently ignored today. The error
   must **not** fire merely because `params.max_*` differ from the limits in effect: the GUI's
   output (`src/emit/emitConfig.ts:480`), `test-resources/ci.config:14` and
   `test-resources/real-runs/machine.config:16` all set `process.resourceLimits` and leave
   `params.max_*` alone. Record the `params.max_*` values as `conf/base.config` saw them; error
   only when the final `params.max_*` differ from that record **and** the effective
   `process.resourceLimits` still equals it. The effective limits are reachable only through
   `nextflow.Global.session.config.process.resourceLimits`, which is undocumented (same caveat as
   `run_is_aborted()`, `modules/utils.nf:115`).
4. Make the defaults agree. Today the `params` block says 8 GB / 4 CPUs
   (`nextflow.config:212-214`), the standard profile and the schema say 12 GB / 8, and the docs
   say 8 GB / 4. Use 12 GB / 8 / 240 h everywhere.
5. Add a startup warning when the cap in effect is **lower than the shipped default** for the
   profile (12 GB or 8 CPUs on standard and slurm), saying which requests it will cut down (the
   DIA-NN search steps ask for at least 16 GB and 8 CPUs, `BLIB_BUILD_LIBRARY` for at least
   32 GB). Do not warn at the default itself, or every default run would warn.

**Behaviour change to announce.** `resources/pipeline.config` ships with
`params.max_memory = '8.GB'` and `params.max_cpus = 4` inside `profiles.standard`. Users who
copied it have been running with 12 GB / 8 CPUs without knowing. Once the fix lands their own
8 GB / 4 CPU values take effect and they see the warning above. Raise the template's values to
12 GB / 8 and say this plainly in the commit message and docs.

**Resume**: no task hash changes. **Release**: this item may be pushed on its own.

**GUI**: no code change (it emits `process.resourceLimits`). Re-read the help text of the three
`max_*` fields (`paramMetadata.ts:1067-1093`) and correct it only if it becomes wrong.

**Docs**: `workflow_parameters.rst` 644-691, `resources/pipeline.config` 206-220.

### Item 3. Narrow-window branch: no second pass on the narrow files, single pass on the wide files

This item introduces `DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY`, the two half subworkflows and
the names `DIANN_FIRST_PASS` / `DIANN_SECOND_PASS`, which item 4 reuses.

- Narrow-window search becomes: calibrate, half A with `--id-profiling` (unchanged profiling
  mode). No `--reanalyse`. Names-only assembly with `--id-profiling` was verified
  (`RV/probes/p1-*`).
- Wide search against the subset library becomes: calibrate against the subset library, half B.
  No `--reanalyse`, no `--gen-spec-lib`.
- `DIANN_QUANT` is renamed in this item (section 3, "Subworkflow layout and task names"), and
  its stub's `.quant` name changes (section 3, "Names-only steps"). Until item 4 the wide search
  without narrow-window data runs `DIANN_FIRST_PASS` followed by `DIANN_MBR`.
- The check for at least two files per search (`subworkflows/diann/main.nf:27-72`) stays, and a
  negative stub config is added for it (none exists). Its message gives MBR as the reason, which
  will no longer be true: a one-file library assembly works on both versions
  (`RV/probes/p3-*`). Reword it to state the rule without that reason; relaxing the rule is out
  of scope (section 7).
- `diann_version` and `search_file_stats` now come from `DIANN_SUMMARY`. A step with no MS files
  cannot checksum them, so item 5b (per-file checksums in `DIANN_SECOND_PASS`) is implemented
  here for the narrow-window path and extended in item 4.

**The profiling mode is decided in this item, before the grouped push.** E5 found
`--id-profiling` gave 4 to 6% fewer second-pass identifications than `--rt-profiling`, on
wide-window stand-in data, and kept predicted retention times a median of 2 minutes from the
observed ones. README 1.9.2 and later recommend the RT-profiling mode for almost all workflows;
README 1.8.1 recommended smart profiling; no statement by the author supports `--id-profiling`
for building a library from narrow-window data. Gate 3.2 runs the real narrow-window scenario
both ways (a temporary local edit, not committed) and the numbers go to the maintainer, who
chooses. Implement his choice in this item's commit; changing it after the push would force
another full re-search on users.

**Behaviour changes**: results of narrow-window runs change (the wide search is now a single
pass); the published `subset_library` files change name and place (on 2.x a parquet library, no
`.skyline.speclib`); a user config with `withName: DIANN_QUANT` no longer matches anything, so
say in the docs and the commit message that `DIANN_FIRST_PASS` and `DIANN_SECOND_PASS` replace
it. **Resume**: the per-file search gains inputs and a new name, so every DIA-NN search step
repeats.

**GUI**: the graph has one node for the narrow-window search and one for the DIA-NN search; the
gating does not change. Update the header comment and CLAUDE.md section 7 only if their wording
describes MBR.

**Docs**: `workflow_parameters.rst` 217-224, `custom_diann.rst` 97-115, `results.rst`,
`SPECIFICATION.md` 528-570.

### Item 4. Split the second pass for every DIA-NN search

- Without narrow-window data: calibrate, half A on the wide files against `L0` with
  `--rt-profiling`, then half B on the same files against the empirical library, with the same
  tolerances (the experiments used the same tolerances in both passes).
- Remove `DIANN_MBR`, `DIANN_SEARCH`, `diann_search_serial` and `diann_search_parallel`. Keep the
  `process_high_constant` label; `modules/carafe.nf:8` and `modules/cascadia.nf:3` use it.
- `subworkflows/diann/main.nf` emits stay `final_speclib`, `diann_version`, `search_file_stats`,
  `search_files`; `workflows/dia_search.nf:68-78` and `main.nf` need no change.
- The user-supplied and Carafe library paths go through the same two halves. A user-supplied
  DIA-derived empirical library is out of scope (section 7).

**Resources** (measured at six files with a 3.1M-precursor library: assemble 3.0 GB and at most
5 cores; second pass under 1.2 GB, scaling to 8 threads on 2.3.0 and 4 on 1.8.1; summary under
0.8 GB and at most 5 cores):

| Process | cpus | memory | time |
|---|---|---|---|
| `DIANN_CALIBRATE`, `DIANN_FIRST_PASS` | 8 | `max(16 GB, 2 x (MS file + library))`, as `DIANN_QUANT` today | `4.h * task.attempt` |
| `DIANN_SECOND_PASS` | 8 | `max(8 GB, 2 x (MS file + library)) * task.attempt` | `4.h * task.attempt` |
| `DIANN_ASSEMBLE_LIBRARY`, `DIANN_SUMMARY` | 8 | `max(16 GB, 2 x (library + total .quant size)) * task.attempt` | `4.h * task.attempt` |

The second pass has a lower floor because it searches a small library. Since the two passes
share one definition, give the floor through whatever distinguishes them (an input value, or
`task.process`). Memory of the two multi-file steps at hundreds of files is not measured; the
scale check in section 6.5 is where that shows up.

**Behaviour changes**: a user config with `withName:DIANN_MBR` (the docs taught this at
`workflow_parameters.rst` 772-794) no longer matches anything; say which selectors replace it.
On 1.8.1 about 0.6% of DIA-NN report rows change. **Resume**: every DIA-NN search step repeats.

**GUI**: no parameter change. Check graph wording as in item 3.

**Docs**: `workflow_parameters.rst` 221-224, 236-239, the resource table at 693-712, and the AWS
section at 770-794 (it says `DIANN_MBR` downloads all MS files to one instance; no longer true);
`results.rst` 113-127; `custom_diann.rst`; `overview.rst`; `SPECIFICATION.md` 528-570 and the
process names at 544-564, 990, 1015-1017; `TESTING.md` 80-85 and 649-653. In the AWS section,
point readers to the author's remark on licensing DIA-NN 2.x for cloud use (I#1669, the sentence
after the one quoted in "Recording the reasons"); link it, do not paraphrase licence terms. The
GUI test fixtures that use `withName:DIANN_MBR`
(`src/parse/__tests__/wellFormedness.test.ts:469,549`) are parser fixtures and can stay.

### Item 5. Smaller items

a. **Digest default.** `diann.fasta_digest_params` becomes
   `--cut 'K*,R*,!*P' --unimod4 --missed-cleavages 1 --min-pep-len 8 --min-pr-charge 2 --max-pr-charge 3 --max-pep-len 30`
   in `nextflow.config:103`, the schema and `workflow_parameters.rst` 240-245. **`--met-excision`
   is deliberately not added.** Skyline builds its peptide list by digesting the FASTA itself
   (`--import-fasta`, template `pick="library"`) and its digest has no N-terminal methionine
   handling (`RV/src/Enzyme.cs`, from the ProteoWizard commit in the workflow image), so those
   peptides would be searched and put in the library and then dropped from the document, the
   pattern the charge limit removes. This was established by reading the code, not by a run.
   Add a comment beside the default and a note in the docs: the defaults assume the default
   Skyline template (`resources/template.sky.zip`: precursor charges 2 and 3, peptide length 8
   to 40, one missed cleavage); a custom template with other settings will silently drop or
   lack precursors; `--met-excision` can be added by a user who wants those peptides in DIA-NN's
   own report, and they will not reach Skyline. Do not edit the `DIANN_BUILD_LIB` script text.
   **Resume**: `DIANN_BUILD_LIB` and everything after it repeat, **including Carafe's library,
   search and training** (`workflows/carafe.nf:114` passes the same digest string). **The new
   default does not reach existing GUI users**: the GUI always emits
   `diann.fasta_digest_params`, so every GUI-made DIA-NN config pins the old string, and
   re-uploading it to the new GUI keeps it; say so in the docs and the GUI release notes. GUI:
   `regen-schema`, then regenerate the four goldens that contain the default digest
   (`general-diann-minimal`, `pdc-diann-simple`, `url-encoding`, `preserved-outer-blocks`;
   `escape-edges` holds a custom value and does not change).
b. **Checksums out of the multi-file steps.** The per-file search gains a `val hash_ms_file` input;
   when true it writes the MS file's name, md5 and size, in the format of
   `output_file_stats.txt`, to a per-file stats file (skipping `.d`, as `join_ms_files` does).
   Set it only for `DIANN_SECOND_PASS`, so each file is hashed once, in a task that already has it. Always
   write the file (empty when not hashing) or declare it `optional: true`, name it per file (as
   `modules/cascadia.nf:32` does), and keep it out of `publishDir`. The subworkflow's
   `search_file_stats` is the summary's stats plus these per-file files;
   `subworkflows/combine_file_hashes.nf:48-58` already accepts many emissions. Keep the signature
   of `generate_diann_output_file_stats_script()` and pass an empty list from the names-only
   steps, so the call text inside `CARAFE_DIANN_SEARCH` (`modules/diann.nf:241,250`) is
   untouched. `file_checksums.tsv` must contain the same set of rows as before (row order may
   change). The narrow-window files are not hashed today and stay that way. This lands with
   items 3 and 4 and is tested in their gates.
c. **Resource requests** as in the item 4 table; `BLIB_BUILD_LIBRARY` unchanged.
d. **Logs that overwrite each other.** The layout in section 3; `CARAFE_DIANN_SEARCH` publishes
   to `diann/carafe_search/`.
e. **Docs that do not match the code** (`workflow_parameters.rst`): `DIANN_QUANT` walltime
   (says 2 h; code is 4 h x attempt), `BLIB_BUILD_LIBRARY` memory (says max(8 GB, 1.5x); code is
   max(32 GB, 5x)), the `max_*` defaults, typos at 238-243 (`--id-profliing`, "are are",
   "generateing"). `custom_diann.rst:13` says only 2.x is supported; leave the 1.9.2 question to
   audit R9.
f. **Audit file.** In `AUDIT-2026-04-14.md`: add entries in the R format (R11 is a complete
   template) for the findings fixed here, marked fixed with the commit, and for the out-of-scope
   findings in section 7, marked open; mark R8 fixed; update the status table. Also update the
   audit line in the umbrella `CLAUDE.md`.
g. **TODO list.** No TODO file exists in either repo; the audit file is the live backlog. Add a
   section "Planned enhancements (not defects)" at its end with:
   - *Expose more Skyline template settings as workflow parameters (precursor charges, peptide
     length range, missed cleavages, product ion types), so the DIA-NN digest parameters and the
     Skyline document cannot disagree. Until then the `diann.fasta_digest_params` defaults assume
     the default template.*
   - *Make N-terminal methionine excision usable end to end: DIA-NN's `--met-excision` is
     recommended for protein databases, but Skyline's FASTA digest has no equivalent, so those
     peptides are dropped from the document. Revisit `--met-excision` as a default once the
     document can hold them.*
   - *Carafe's defaults (`-max_pep_charge 4`, `-clip_n_m`) still produce library precursors that
     the default Skyline template drops.*

### Recording the reasons (applies to every item)

The maintainer wants the reasons for these design choices written down where a reader will meet
them: in the user documentation and in comments in the source. Each item's commit includes both.

**Where**

- **User docs:** a new page `docs/source/diann_design.rst`, "How the workflow runs DIA-NN, and
  why", added to the toctree and linked from the DIA-NN section of `workflow_parameters.rst` and
  from `overview.rst`. One short section per decision in the table below: what the workflow
  does, why, the source, and what it means for the user. Build the docs (`TESTING.md` "docs").
- **`SPECIFICATION.md`:** the DIA-NN branch section (528-570) states each decision and its
  reason in a sentence or two and points to the docs page.
- **Source comments:** at the place each decision is made, a comment of a few lines giving the
  decision, the reason, one link, and "see docs/source/diann_design.rst". Comments about a
  process's command go **above** its `script:` block, never inside it (the script text is the
  resume key, `SPECIFICATION.md` 1008-1020). Put them where the table says.
- **`nextflow.config`:** a comment beside the digest defaults (item 5a).

**Rules for citing**

- The quotations below were checked at their sources on 2026-11-30 by the independent review
  (section 9), and corrected where it found differences. Still open each URL when writing the
  docs: copy the wording from the page, not from this table, and give the date you checked.
  Never put text you have not seen at the source inside quotation marks.
- Link the README at a version tag, not `master`, wherever the tagged version says the same
  thing; `master` changes. There is no 2.3 tag; commit `6a082525fd` is the 2.3-era README. The
  "Versions" notes in the table say where each statement appears; do not present a statement as
  applying to a version whose README does not contain it.
- Keep the author's guidance and our own findings apart. Where a choice is ours, say so and point
  to the evidence. The choices that are ours, not the author's: the median (he says "approximate
  averages"), using the largest files for calibration (his "largest files" advice is about
  choosing runs for an empirical library), `--direct-quant` in the assemble step,
  `--no-prot-inf` in the summary step, keeping `--id-profiling` for the narrow-window library,
  and limiting charge to 3 because of the Skyline template.

**Sources.** `README 1.8.1` = `https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md`;
`README 1.9.2` = `.../blob/1.9.2/README.md`; `README 2.3` =
`https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md`; `README master` =
`.../blob/master/README.md` (commit 2e412e7, DIA-NN 2.8.0, on 2026-11-30); `D#n` =
`https://github.com/vdemichev/DiaNN/discussions/n`; `I#n` =
`https://github.com/vdemichev/DiaNN/issues/n`; `Q164` =
`https://github.com/bigbio/quantms/issues/164` (the author's step-by-step recipe for running
DIA-NN on a cluster, 2022-04-28, DIA-NN 1.8.1). Statements in discussions and issues are by
Vadim Demichev, DIA-NN's author.

| Decision | Reason, with the author's words | Comment goes |
|---|---|---|
| Mass accuracies and scan window are fixed for every step of a search (item 1) | README 1.8.1, 1.9.2 and 2.3: "it is strongly recommended to only reuse .quant files when both mass accuracies and the scan window are fixed to some values (non-zero), otherwise DIA-NN will perform optimisation of these yet again using the first run for which a .quant file has not been found." D#708 (2023): "leaving mass acc & scan window settings on auto does not make sense for any 'final' analysis of an experiment and slows the processing of the second file in this case". DIA-NN 2.3.0's own log (1.8.1 does not print it): "combining reuse of .quant files with automatic optimisation of mass accuracies or scan window ... is strongly not recommended". Ours: with fixed values the workflow's output is byte-identical to one DIA-NN job (`EV/phase2/E1-*`, `E2-*`) | Where the tolerance flags are built in the subworkflow; `nextflow.config` beside the parameters |
| Values are calibrated from several runs when unset (item 1) | README 1.8.1 and 1.9.2: "run DIA-NN on several acquisitions from the experiment, with any spectral library ..., see what mass accuracies DIA-NN sets automatically (it prints its recommendations), and set the values to approximate averages of these." README 2.0 to 2.3 names the log lines to read: "Optimised mass accuracy" and "Recommended MS1 mass accuracy". D#274 (2021): "automatic mass accuracy inference is noisy". Ours: median instead of mean; the N largest files, to avoid blanks and failed runs; skipping files DIA-NN could not calibrate | `subworkflows/diann/calibrate.nf`; above `DIANN_CALIBRATE` |
| A separate calibration step, not the author's averaged-settings route (item 1) | The author's cluster recipe (Q164, used by quantms) runs the first pass in automatic mode with `--individual-mass-acc --individual-windows` and reads one line from the library-assembly log, "Averaged recommended settings for this experiment"; README 2.5 and later point users at that line. It needs no extra searches. Ours, and why it was not taken: the first pass would still use a different tolerance per file; DIA-NN 2.3.0 prints its "strongly not recommended" warning in that job too (`RV/probes/p4-*`); quantms reports the line is unreliable from DIA-NN 2.5; and only the fixed-everywhere setup was shown to match a single DIA-NN job. State the cost of our choice (item 1) | `subworkflows/diann/calibrate.nf` |
| The second pass is a per-file step, not one MBR job (item 4) | README 2.3 and master (not in earlier READMEs): "during MBR search DIA-NN only stores .quant files on disk during the first pass, whereas during the second pass they are stored in-memory, increasing RAM usage for large experiments. MBR is just a convenience feature, for large experiments we recommend to reproduce it with a two-step procedure". I#1669: "first and second MBR passes can definitely be run separately on different instances". D#1414 (2025): "just use the created empirical lib to analyse .d files anew (with MBR off), i.e. this way manually 'reproducing' DIA-NN's MBR strategy." D#616 (2023): "You can always reproduce the MBR manually with two pipeline steps though (results will not be identical but will be similar in performance)." Q164 gives the steps. Ours: identical to built-in MBR on 2.3.0; 0.6% of rows, at the q-value threshold, differ on 1.8.1 (`EV/phase2/E3-*`, `RV/probes/p7-230-chain`) | Top of `subworkflows/diann/main.nf`; above `DIANN_SECOND_PASS`'s include |
| Assemble and summary steps get file names, not files (items 3, 4) | Q164, on the library step: "No access to the raw data is required, if DIA-NN is supplied with the --rt-profiling command, which I strongly recommend", and the listed files "don't need to be accessible, these file names are only used to infer .quant files file names". D#1414, on the summary: "referencing all raw files (don't need to be present on the PC) with --f". Ours: confirmed on both versions, also with `--id-profiling` (`EV/phase2/E3-*`, `RV/probes/p1-*`); and DIA-NN does not fail when a `.quant` is missing, hence the two guards (`RV/probes/p2-*`) | Above `DIANN_ASSEMBLE_LIBRARY` and `DIANN_SUMMARY` |
| The narrow-window search stops after building its library (item 3) | README 1.8.1 and 1.9.2: "MBR should not be used for non-quantitative experiments, that is when you only want to create a spectral library". Ours: the library is the same with or without the second pass (`EV/phase2/E5-*`) | Where half A is called for the narrow files |
| The wide files are searched once against the narrow-window library, with MBR off (item 3) | README 2.0 to 2.3: "Always use MBR for quantitative analyses..., unless you are analysing with a DIA-based empirical library (in that case do not use MBR)." README master: "MBR should be turned off when analysing using an empirical library generated by DIA-NN." D#493 (2022): "in general don't want to use MBR with highly-specific libs, like most DIA-derived libs are." D#444 (2022): "here it must be off, as the newly created DIA-based lib is super project-specific". Ours: MBR on an empirical library lost 2% (2.3.0) and 11% (1.8.1) of precursors on stand-in data (`EV/phase2/E6-*`) | Where half B is called for the wide files |
| `--rt-profiling` for the main library (item 4) | Q164: `--rt-profiling` is the mode "which I strongly recommend". README 1.9.2 and later: "IDs, RT & IM profiling is strongly recommended for almost all workflows" (README 1.8.1 recommended smart profiling instead) | Where the profiling flag is chosen |
| Profiling mode of the narrow-window library (item 3) | Write this after the maintainer's decision from gate 3.2. `--id-profiling` is the workflow's earlier behaviour; no author statement was found that supports it for building a library from narrow-window data. Give the gate 3.2 numbers as the reason for whichever mode is chosen | Where the profiling flag is chosen |
| The summary's report is paired with the searched library's speclib, and `--gen-spec-lib` is not passed there | Ours: BlibBuild fails with "could not find precursorId" when a single-pass report is paired with a library generated in that step (`EV/phase2/E6-*`) | Above `DIANN_SUMMARY` |
| `--direct-quant` in the assemble step and `--no-prot-inf` in the summary step, on versions that write parquet | Ours entirely: these make the library and the report byte-identical to built-in MBR on 2.3.0 (`EV/phase2/E3-*`, `RV/probes/p7-230-chain`). `--direct-quant` skips QuantUMS training, which nothing downstream uses (Skyline does the quantification), and it changes the library's `Exclude.From.Quant` column to match what built-in MBR writes. In Q164 the author says protein inference happens at the final step on 1.8.1, and it stays on there | Above `DIANN_ASSEMBLE_LIBRARY` and `DIANN_SUMMARY` |
| File names are sorted before every multi-file step | I#914: the author lists what sample order affects, including library creation from DIA data (a minor effect, and through it the second pass of MBR) and quantification (a major effect), and says this is by design. Paraphrase it; the original is a bulleted list. Also needed for a stable resume (section 3) | Where the name list is built |
| `--max-pr-charge 3` in the default digest, and no `--met-excision` (item 5a) | D#446 on charge 2 to 3 (a 1.8.1 phospho search with a DDA library): "No or 1-2% loss of IDs in most cases". Ours: the default Skyline template accepts charges 2 and 3 only, so charge-4 precursors were searched and then dropped. On `--met-excision`, README 2.0 and later say "always use this when the database contains actual proteins"; it is left out because Skyline's FASTA digest cannot produce those peptides (item 5a) | `nextflow.config` beside `fasta_digest_params` |
| CPU and memory requests of the second pass, assemble and summary steps (item 4) | I#1669: "Library-based, second-pass, etc - it will often be that the actual search takes just several seconds, and the time-limiting steps are raw data load from disk, NN training, etc - in this case instances with may cores make little sense." ("may cores" is the original's typo.) Ours: thread scaling and peak memory in `EV/phase2/E7-*` | Beside the directives |

## 5. Files to change

Workflow (`nf-skyline-dia-ms/`): `modules/diann.nf`, `modules/utils.nf`,
`subworkflows/diann/main.nf`, `subworkflows/diann/diann_search.nf` (removed) and the three new
subworkflow files, `workflows/carafe.nf`, `main.nf` (startup checks and warnings),
`conf/base.config`, `nextflow.config`, `nextflow_schema.json`, `resources/pipeline.config`,
`docs/source/{workflow_parameters,results,custom_diann,overview}.rst`, the new
`docs/source/diann_design.rst` and the toctree that lists it, `SPECIFICATION.md`,
`TESTING.md`, `AUDIT-2026-04-14.md`, `.github/workflows/push-stub-run.yml`,
`test-resources/run-stub-suite.py` (it knows three job kinds, `:58-63`; new CI job kinds are
invisible to it until added), `test-resources/*.config` (new), a new stub-expectations checker
and its `test-resources/expected/*` files, a parser test with small log fixtures (section 6.2),
`test-resources/expected/*.uploads.tsv` (`.quant` rows only),
`test-resources/real-runs/scenarios/` (new modifiers, section 6.3).

GUI (`nf-skyline-dia-ms-config-gui/`): `nextflow_schema.json`,
`src/params/schemaDerived.generated.ts` (generated), `src/params/paramMetadata.ts`,
`src/validation/crossFieldRules.ts` and its test, `src/workflow/computeWorkflowGraph.ts` and its
test, `src/components/wizard/screens/SearchEngineScreen.tsx`, four emit goldens, `CLAUDE.md`.

Reuse, do not rewrite: `blib_build_input_script()` and `BLIB_BUILD_LIBRARY`
(`modules/diann.nf:395-452`); `generate_diann_output_file_stats_script()`;
`get_total_file_sizes` / `get_n_files` (`modules/utils.nf:65-89`); `run_is_aborted()`; the
`key=value` version-file convention (`save_run_details.nf:39-47`); the script-quoting rules
(`SPECIFICATION.md` 979-997).

## 6. Testing plan

`TESTING.md` tier 3 applies to items 1, 3, 4 and 5 (a search-engine branch; anything that reads
DIA-NN output; both DIA-NN images), tier 1 to item 2. Setup, lanes, `run-case.sh`,
`summarize-run.sh`, `compare-runs.sh` and the baseline worktree are described there; use them.
Machine limits: two real workflows at once; check free disk first (each run leaves 0.5 to 6 GB).

### 6.1 Baselines and how results are compared

Results will not match `main` after items 1 and 5, because tolerances and the predicted library
change. So equality against `main` is not the test. Each gate isolates one change:

- The baseline for an item is the commit before it, in the `$NFDIA_TEST_HOME/code/main`
  worktree.
- To hold tolerances constant across a comparison, set them explicitly on both sides. On commits
  before item 1 that is only possible through
  `diann.search_params = '--qvalue 0.01 --mass-acc A --mass-acc-ms1 B --window W'`; from item 1
  on, through the parameters. Keep the baseline-only `search_params` modifier files outside
  the repo (`$NFDIA_TEST_HOME/out/diann-issues/configs/`) and pass them to `run-case.sh` by path.
- Values: 10 / 4.5 / 5 on 2.3.0 and 18 / 4 / 5 on 1.8.1 for the PDC000504 files (from E1). For
  `gpf`, take the narrow-window and the wide values from run 1.5's two `calibration.tsv` files
  for each version. On a pre-item-1 baseline `search_params` can carry only one set, used by
  both searches; when comparing against such a baseline, give the candidate that same single set
  in both parameter groups.
- **Run baseline and candidate in separate lanes** wherever a gate compares DIA-NN outputs. In
  one lane the candidate can find the baseline's tasks in the cache, and the comparison is then
  of a file with itself (`TESTING.md` 591-595: a step not listed as `COMPLETED` was not tested).
- `compare-runs.sh` reports a mismatch on any difference in the published file list
  (`compare-runs.sh:62-66`), and items 3 to 5 change that list on purpose. Where a gate below
  says **"equivalent"** it means: every Skyline document and every report identical, and the
  published-list diff equal to the layout change in section 3, listed in the results note.
- `compare-runs.sh` does not compare DIA-NN outputs. Where a gate says "DIA-NN outputs", compare
  the published report and the library parquet (or `.tsv.speclib`) directly, md5 first, then
  `EV/scripts/compare-reports.py`, and the `.blib` with sqlite (`EV/phase2/E4-*/compare-a-vs-b.txt`
  shows the queries). **Never compare a `.skyline.speclib` by md5**: it embeds the name of the
  library file it was made from (section 1).
- "No file written by two tasks" is checked this way: for every DIA-NN task in the trace, list
  the files in its work directory that match its declared outputs and map each to the path it is
  published to; any published path that comes from more than one task is a failure.

### 6.2 Stub tests (every item; all three Nextflow versions)

Run the quoting check, the new configs, then the whole suite with
`test-resources/run-stub-suite.py` before each commit.

**A new checker is needed.** A positive stub job proves only exit 0 and the upload manifest, and
stub scripts do not render DIA-NN flags, so "no calibration task ran" or "the flags reached every
step" cannot be asserted today. Add, beside `check-upload-manifest.sh`, a per-config checker that
reads an expected file and asserts (a) the number of tasks per process, from the trace, and (b)
strings that must appear in the published stub logs. Make every DIA-NN stub write its
`${diann_params}` into its stub stdout. Wire it into the CI workflow and `run-stub-suite.py`.

**A parser test is needed.** Stub runs never see a real DIA-NN log. Add a small test that runs
the calibration log parser on trimmed copies of real logs kept in `test-resources/`: a normal
1.8.1 log and a normal 2.3.0 log (`EV/run4-*`, `EV/run3-*`), and one of each where DIA-NN could
not calibrate (`RV/probes/p10-small-lib/{181,230}`). Expected: the right three values from the
first pair, "unusable" from the second.

New configs, each added to the matrix in `.github/workflows/push-stub-run.yml`:

| Config | Asserts | Item |
|---|---|---|
| `test-diann-fixed-tolerances.config` | No `DIANN_CALIBRATE` task; the three flags in every DIA-NN stub log; one per-file search task per file per pass | 1 |
| `test-diann-partial-tolerances.config` | Only `diann.scan_window` set: calibration runs; the flag string carries the user's window | 1 |
| `test-diann-calibration-n-files.config` | `calibration_n_files = 1` with several files: exactly one calibration task | 1 |
| existing `test-diann.config` | Default N = 5 with fewer files: one calibration task per file | 1 |
| existing `test-diann-ddir.config`, with `calibration_n_files = 1` | The size-sorting code runs on `.d` directories (the fewer-than-N shortcut would skip it) | 1 |
| `test-diann-calibration-fallback.config` | `calibration_n_files = 1`, one file named with the `nocal` marker and others without: a second-round calibration task runs and the run completes | 1 |
| `test-diann-calibration-none-usable.config` (negative) | Every file carries the marker: the "no file could be calibrated" message | 1 |
| `test-diann-search-params-mass-acc.config` (negative) | The startup message for `--mass-acc` in `search_params` | 1 |
| `test-diann-search-params-reanalyse.config` (negative; in `test-diann-search-params-mass-acc.config` since 2026-12-29) | The startup message for `--reanalyse` | 1 |
| `test-diann-search-params-null.config` | `diann.search_params = null` runs; no literal `null` in the stub logs | 1 |
| `test-diann-carafe-fixed-tolerances.config` | Carafe's search receives the user's tolerance flags | 1 |
| `test-diann-narrow-window-tolerances.config` | Both parameter sets given, with different values: the narrow-window steps carry the `chrom_lib_*` values and the wide steps the others; no calibration task | 1 |
| Resource-cap check (its own script and CI job) | See below | 2 |
| `test-diann-narrow-window.config` | Narrow-window DIA-NN with plain file names (today only `test-input-file-spaces.config` covers this branch); one `DIANN_FIRST_PASS` task per narrow file and one `DIANN_SECOND_PASS` task per wide file, none the other way round | 3 |
| `test-diann-narrow-window-v2-naming.config` | The same with a 2.x image tag: parquet library hand-off and summary pairing | 3 |
| `test-diann-pass-selectors.config` (in `test-diann-narrow-window-tolerances.config` since 2026-12-29) | `withName: DIANN_FIRST_PASS` and `withName: DIANN_SECOND_PASS` with different `cpus`: the trace shows each pass got its own value | 3 |
| `test-diann-single-file.config` (negative) | The reworded at-least-two-files message | 3 |
| `test-diann-vendor-raw.config` | Positive DIA-NN run with `use_vendor_raw` (none exists): names-only steps with `.raw` names | 4 |

Task-count expectations change as the items land: in item 1 the per-file process is still
`DIANN_QUANT`; from item 3 the narrow-window path has `DIANN_FIRST_PASS` (narrow) and
`DIANN_SECOND_PASS` (wide) while the path without narrow-window data still has
`DIANN_FIRST_PASS` plus `DIANN_MBR`; from item 4 every file without narrow-window data has one
of each. Update the expected files in the item that changes them.

**Resource-cap check (item 2).** Stub runs with `-with-trace`, **without** `ci.config` (it sets
`process.resourceLimits` itself and would mask the test); start from
`EV/phase2/E8-resource-limits-stub/common.config`. Assert on `DIANN_BUILD_LIB` (it asks for 32
CPUs / 60 GB; the per-file search asks for 8 CPUs, which equals the default cap) for these
cases: nothing set; `params.max_*` in a `-c` file at top level; the same inside
`profiles { standard { } }`; `--max_cpus` / `--max_memory` on the command line;
`process.resourceLimits` in a `-c` file with `params.max_*` untouched (must not error); and a
cap below the default (the warning appears). For the slurm and aws profiles, a stub run with
`-profile slurm` / `-profile aws` plus a `-c` file that sets `process.executor = 'local'` and
local cache directories; `nextflow config` is not enough, because it prints a closure, not
values.

Rules that apply: every new process needs a stub that creates each declared output with the
version-dependent names (`TESTING.md` 206-219); regenerate expected upload manifests with
`check-upload-manifest.sh <config> --update` and confirm only `.quant` rows changed; the
existing v2-naming, input-file-spaces, batch, PDC, Carafe, `.d` and upload configs must pass.
Stub files are 0 bytes, so size ordering is only testable in real runs (1.3, 1.8). GUI, for
every item with GUI work: `npm run regen-schema && npm run typecheck && npm test && npm run build`.

### 6.3 Real-run permutations

Dimensions and the values that must be covered:

| Dimension | Values |
|---|---|
| DIA-NN version | 1.8.1, 2.3.0 |
| Library source | predicted from FASTA; user `.blib` (converted); Carafe |
| Narrow-window data | none; `gpf` |
| Tolerances | all unset (calibration); all set; one set; both sets pinned with narrow-window data |
| Calibration N vs file count | N > files (use all); N < files (largest chosen) |
| Calibration failure | no file usable |
| MS input | mzML via msconvert; vendor raw; PDC download; batches |
| Staging | symlink (default); copy (AWS-like) |
| Skyline options | default; metadata + minimize (the core set) |
| Resume | repeat with `-resume`; repeat after adding one file, with tolerances set and unset |

Not coverable here with real data: a low-identification file among otherwise good large files
(the stub fallback config and the parser test stand in for it), and Bruker `.d` or timsTOF and
Sciex log wording (section 6.5).

New scenario modifiers under `test-resources/real-runs/scenarios/`:
`diann-tolerances-pdc-181` and `diann-tolerances-pdc-230` (the three values; one file cannot hold
both versions' values), `diann-calibration-2` (`calibration_n_files = 2`), `copy-staging`
(`process.stageInMode = 'copy'` plus a
`withName: 'DIANN_FIRST_PASS|DIANN_SECOND_PASS|DIANN_CALIBRATE'` selector with
the same setting, because a directive inside a process outranks generic `process` config), and
`pdc6-full-fasta` (six PDC files, full Swiss-Prot; start from
`EV/configs/pdc6-full-fasta.config`).

The full cross product is not run. These are the runs; "both" means once per DIA-NN version;
"tol" means the version's tolerance modifier. Scenario names are as `run-case.sh` takes them
(`vendor-raw`, `library-blib`, `carafe`, `metadata`, `minimize` are modifiers on `local`).

**Item 1**

| # | Scenario | Versions | Compared with | Must show |
|---|---|---|---|---|
| 1.1 | `local` + tol | both | Baseline with the same values in `search_params`, separate lane | Equivalent; DIA-NN report md5 identical; no `DIANN_CALIBRATE` task |
| 1.2 | `local`, tolerances unset | both | Baseline, automatic | All three files calibrated (N = 5 > 3); `calibration.tsv` values equal the per-file log values; chosen value is the median in the canonical format; the flags are in every later `.command.sh`; no `Optimised mass accuracy` line and no line containing `optimise the mass accuracy` outside calibration logs (2.3.0 says "will automatically optimise", 1.8.1 "will optimise ... automatically"); no `.quant` warning on 2.3.0; document precursor and protein counts reported against baseline |
| 1.3 | `local` + `diann-calibration-2` | 1.8.1 | n/a | Exactly the two largest mzML files calibrated |
| 1.4 | `local` + only `scan_window` set | 2.3.0 | n/a | Calibration ran with no tolerance flag; the later steps use the user's window and the calibrated mass accuracies |
| 1.5 | `gpf`, tolerances unset | both | Baseline, automatic | Two separate calibrations (narrow, wide) with their own `calibration.tsv`; run completes; counts reported |
| 1.6 | `local carafe`, unset | 1.8.1 | Baseline | Carafe's search has no tolerance flags and no calibration; the main search calibrates; `carafe:DIANN_SEARCH` and `CARAFE` are cached on a same-lane rerun of the baseline (at this item its script and inputs are unchanged) |
| 1.7 | `local carafe diann-2.3.0` + tol | 2.3.0 | Baseline with the values in `search_params`. This is the first Carafe run on 2.3.0 (`TESTING.md` 519-520), so the baseline is needed to tell a pre-existing problem from a new one | Flags present in `carafe:DIANN_SEARCH`; run completes |
| 1.8 | `local diann-2.3.0 vendor-raw`, unset | 2.3.0 | Baseline | Calibration works on `.raw` input; size ordering correct |
| 1.9 | 1.2 again with `-resume`; then with the values from `calibration.tsv` set as parameters | 1.8.1 | n/a | Every task cached both times (the second shows pinned values give the same flag string) |
| 1.10 | 1.5 again with `-resume`, with both `calibration.tsv` files copied into the two parameter sets | 2.3.0 | n/a | Every task cached: each search is pinned to its own values |
| 1.11 | `local` with a user library too small to calibrate against (the 120-precursor library in `RV/probes/p10-small-lib`) | both | n/a | Calibration tasks succeed and mark every file unusable; the run stops with the "no file could be calibrated" message; no later DIA-NN task ran |

**Item 2**: no real run; the resource-cap check of 6.2 on all three Nextflow versions.

**Item 3** (baseline: the item 2 commit; tolerances set explicitly on both sides; separate lanes)

| # | Scenario | Versions | Must show |
|---|---|---|---|
| 3.1 | `gpf` | both | Narrow-window library equals the baseline's: byte-identical on 1.8.1; same precursors, retention times and fragment intensities on 2.3.0 (the baseline's `report-lib.parquet` is in its `DIANN_MBR` work directory). No `--reanalyse` in any command. The renamed library is accepted by the wide search. The post-run `.quant` guard passes. BlibBuild accepts the wide-search pair. `file_checksums.tsv` has the same set of rows as the baseline, and each MS-file md5 equals `md5sum` of the cached file. No file written by two tasks. Report: precursors and protein groups at 1% global q-value in DIA-NN's report, `.blib` precursor count, Skyline document counts, and task times, new against baseline |
| 3.2 | `gpf`, narrow library with `--rt-profiling` (temporary edit) | both | The same numbers as 3.1, for the maintainer's decision on the profiling mode. Wait for that decision before committing item 3 |
| 3.3 | `gpf` + `copy-staging` | 2.3.0 | Assemble and summary run with no MS file in their task directory |

Expected direction for 3.1: the wide search should report at least as many precursors as the
baseline (E6). The `gpf` Skyline document is small (about 2,000 precursors), so a few dozen
precursors is already 2%. Stop and report if DIA-NN's count at 1% global q-value falls by more
than 2%, or the document loses more than 5% of its precursors, on either version. These limits
are provisional; report the numbers either way.

**Item 4** (baseline: the item 3 commit; tolerances set explicitly on both sides; separate lanes)

| # | Scenario | Versions | Must show |
|---|---|---|---|
| 4.1 | `local` | both | 2.3.0: final DIA-NN report and empirical library parquet md5-identical to baseline, `.blib` content identical, equivalent. 1.8.1: report the share of run x precursor rows that differ, the `.blib` precursor-set difference and the document counts; expected about 0.6%, at the q-value threshold; stop if more than 2% of rows differ. Both: `file_checksums.tsv` rows as in 3.1; the post-run `.quant` guard passes |
| 4.2 | `pdc6-full-fasta` | both | The same criteria at a realistic library size. Timing table: per-process realtime, %cpu, peak_rss, and longest single task, against `EV/run3-*` and `EV/run4-*` |
| 4.3 | `pdc` | 1.8.1 | Core-set member; criteria as 4.1 |
| 4.4 | `local diann-2.3.0 metadata minimize` | 2.3.0 | Core-set member; equivalent |
| 4.5 | `local-batches diann-2.3.0` | 2.3.0 | Batches still pooled into one search; equivalent |
| 4.6 | `local library-blib` | 1.8.1 | User library path through both halves; criteria as 4.1 |
| 4.7 | `local diann-2.3.0 vendor-raw` | 2.3.0 | Names-only steps with `.raw`; `.quant` naming correct; equivalent |
| 4.8 | `local carafe` | 1.8.1 | Carafe library through both halves; criteria as 4.1 |
| 4.9 | `local diann-2.3.0` + `copy-staging` | 2.3.0 | No MS file staged in assemble or summary (check `.command.run` and `rchar`) |
| 4.10 | 4.1 with `-resume`; then after adding one file, once with tolerances set and once unset | 2.3.0 | First: all cached, including the names-only steps (this is the test of the sorted name list). After adding a file with tolerances set, expect: the new file's tasks, assemble, every second-pass task, summary, BlibBuild and Skyline. With tolerances unset, expect also calibration and, if a median moved, the whole first pass. Record exactly what repeated and put it in the docs |
| 4.11 | Direct check of the post-run guard: run the assemble and the summary commands as the workflow renders them, with one `.quant` removed after the pre-check (edit a copy of a task's `.command.sh` outside the repo) | both | The task fails with the guard's message; without the guard DIA-NN exits 0 |

In every item 4 run also check: no file written by two tasks; `diann_version.txt` is correct.

**Item 5** (baseline: the item 4 commit)

| # | Scenario | Versions | Must show |
|---|---|---|---|
| 5.1 | `local` + tol | both | Predicted library is about 28% smaller (compare `precursors generated` in the log); no charge-4 precursor in the `.blib`; the number of unique precursors in the Skyline document equals the number in the `.blib` |
| 5.2 | `gpf` | 1.8.1 | Published tree matches section 3's layout; no file written by two tasks |
| 5.3 | `local carafe diann-2.3.0` | 2.3.0 | `diann/carafe_search/` holds Carafe's search outputs; `diann/diann.stdout` is the summary's. Carafe's library, search and training are expected to run again here (the digest default changed); record how long that took for the release notes |
| 5.4 | Core set, final code against the commit before item 1 | as defined in `TESTING.md` 458-471 | Not expected to match. Report the differences in document counts as the overall effect of this work |

### 6.4 What to record for every real run

The `summary/` from `summarize-run.sh`; the trace; each DIA-NN task's `.command.sh` and log;
warnings found by grepping the DIA-NN logs for `WARNING`, `ERROR`, `unrecognised`, `cannot`,
`failed` (the only expected ones are the two in section 3 and
`QuantUMS requires 6 or more runs` on three-file runs); and the comparison output. Keep them
under `$NFDIA_TEST_HOME/out/diann-issues/<item>/<run>/`. (Deleted on 2026-12-06; section 1,
"Evidence".)

### 6.5 Scale check (after item 5; needs the maintainer's go-ahead before starting)

Six files cannot show the benefit of the split or the memory behaviour of the multi-file steps.

- Local: `pdc.n_raw_files = 24`, full Swiss-Prot, DIA-NN 2.3.0, final code against the commit
  before item 1. About 1 h per run and 20 GB of disk. Report the critical path, total task time,
  peak memory of assemble and summary, and identifications.
- Not possible here: SLURM, AWS Batch, hundreds of files, files of several GB, mixed
  instruments, Bruker `.d` input in the names-only steps, and whether timsTOF and Sciex logs
  carry the three lines calibration reads (`TESTING.md` "Known gaps"). Ask the maintainer to run
  a real project, and to name a dataset with a known answer (mixed-species or dilution series)
  if quantitative accuracy is to be judged; nothing above measures which result is more correct.

### 6.6 Budget

About 65 real runs once baselines are counted: roughly 24 for item 1, 7 for item 3, 25 for
item 4 and 9 for item 5. Three-file runs take 5 to 13 minutes cold, `gpf` about 20 (about 13
`gpf` runs in all), `pdc6-full-fasta` 20 to 25, and each Carafe run that repeats training about
15 more. With two lanes kept warm that is roughly 9 to 13 hours of machine time, plus about 10
minutes per full stub suite (run at least five times). The scale check adds about 2 hours.
Expect 60 to 100 GB of work directories if nothing is cleaned between items; clean each item's
lanes after its gate passes and its summaries are saved.

## 7. Found but out of scope (record in the audit addendum, item 5f)

- BlibBuild keeps precursors at 1% `Global.Q.Value` regardless of `--qvalue`; a looser
  `--qvalue` never reaches Skyline, and no protein-level FDR is applied on the way to Skyline.
- msconvert writes 64-bit, zlib-compressed mzML with `--simAsSpectra`, and demultiplexes by
  default; DIA-NN's README asks for 32-bit and peak picking first, and its author says
  demultiplexing is unnecessary. Effect unmeasured.
- A user-supplied DIA-derived empirical library still goes through both passes; DIA-NN's author
  advises a single pass there (audit M7 is related).
- DIA-NN treats an unknown option as a warning, so a flag in `search_params` that the installed
  version does not know is silently ignored.
- Each per-file search task reads about 6.5 times the mzML's size, which could be slow on network
  or object storage. Cause not established.
- `resources/diann-docker/Dockerfile` may produce a 2.x image that cannot read Thermo `.raw`.
- DIA-NN 1.9.2 with the new structure was checked only by a two-file probe
  (`RV/probes/p5b-192`), not by a workflow run. It segfaulted loading the 4-minute mzML cuts in
  the test cache; full files worked.
- Newer DIA-NN versions, none of which was run: from 2.5 the default precursor FDR is 5% (the
  workflow passes `--qvalue 0.01`, so this matters only when a user replaces `search_params`);
  2.5.1 and 2.6 changed the q-value filtering guidance; 2.8 sets tolerances from the instrument
  for unconverted raw files and then does not print the lines calibration reads, so on 2.8 with
  `use_vendor_raw` every calibration file would be unusable and the run would stop asking for the
  parameters; equivalence of the split with built-in MBR is unknown after 2.3.
- The at-least-two-files rule no longer has a technical reason once MBR is gone; a one-file
  library assembly works on both versions.
- The default 12 GB cap on the standard and slurm profiles already cuts down DIA-NN's 16 GB and
  `BLIB_BUILD_LIBRARY`'s 32 GB requests.
- `executor.queueSize = 1` in the standard profile runs one task at a time on any machine.
- A user library whose file name equals one of DIA-NN's default output names
  (`report-lib.parquet`, `lib.tsv`) might be overwritten through its staged link. Not tested.
- Audit R11 (`result_dir` / `report_dir` in a `-c` file) has the same cause as item 2.

## 8. Definition of done

- Items 1 to 5 committed in order on the `diann-issues` branch of both repos, each gate in
  section 6 passed or its exception reported and accepted by the maintainer.
- The maintainer has chosen the narrow-window profiling mode from gate 3.2 and item 3 implements
  it.
- Whole stub suite green on Nextflow 24.10.5, 25.10.4 and 26.04.0 at the final commit; quoting
  check green; GUI typecheck, tests and build green.
- Docs, `SPECIFICATION.md`, `TESTING.md` (process to scenario table, new scenarios, the new
  checker and parser test, "Keeping this guide true"), the audit file and the GUI's `CLAUDE.md`
  describe the new structure and no longer mention `DIANN_MBR` or `DIANN_QUANT` as current
  processes.
- Every decision in the table under "Recording the reasons" is explained in
  `docs/source/diann_design.rst`, in `SPECIFICATION.md` and in a source comment at the place the
  table names, each quotation copied from its source and our own findings labelled as ours.
- A short results note for the maintainer: per item, what was run, the comparison numbers, the
  two A/B results (profiling mode in item 3; overall effect in 5.4), what a resumed run repeats,
  what users must change in their configs, and anything left open.
- Release as in section 0, each step on the maintainer's word: item 2 merged to `main` on its
  own if he wants it early; items 1, 3, 4 and 5 merged together, followed by one GUI release.
  After the workflow's `main` is pushed, run `npm run update-schema` in the GUI to confirm the
  vendored schema matches it.

## 9. Review record

An independent review on 2026-11-30 checked this plan against the code, the saved evidence and
DIA-NN's primary sources, and ran about 15 minutes of DIA-NN probes (`RV/probes/`). It found no
path to wrong results on 1.8.1, 1.9.2 or 2.3.0 in the core design. What changed in this
document because of it:

- Calibration gained a failure path (unusable files, fallback rounds, a clear stop).
- `--met-excision` was dropped from the new digest default.
- The narrow-window search got its own tolerance parameters.
- The names-only steps got a guard after DIA-NN runs, not only before.
- Gates that could not pass were rewritten: no md5 of `.skyline.speclib`; no "cached"
  expectation for Carafe after the digest change; the checksum check moved to the items that
  change it; thresholds resting on one data point became "report" with a wider stop limit.
- The plan now says that Carafe users repeat search and training after items 1 (when they set
  tolerances) and 5a.
- Quotations were corrected and given version notes; two that were used out of context were
  removed.
- The cost of the calibration step, and the author's cheaper alternative, are stated.
- The release is grouped so users pay for one re-search.

What the review could not check: timsTOF, Sciex and `.d` log wording; any DIA-NN after 2.3;
anything that needs Nextflow to run (the `publishDir` closure, alias selectors, lazy
`resourceLimits`); Skyline's behaviour with `--met-excision` in an actual run; memory at
hundreds of files; AWS Batch and SLURM; the GUI test suite.

## 10. Decisions made after this plan was approved

The sections above are the plan as approved on 2026-11-30 and are left as written. Two things
in them were settled differently during the work, both by the maintainer on 2026-12-01. The
code, `SPECIFICATION.md` and `docs/source/diann_design.rst` follow this section.

- **Profiling mode of the narrow-window library (section 2, item 3, gate 3.2):
  `--rt-profiling`,** not `--id-profiling`. Gate 3.2 ran the `gpf` scenario both ways on both
  DIA-NN versions; with `--rt-profiling` the search of the wide-window files found 3,686
  against 3,243 precursors at 1% global q-value on 1.8.1 and 3,589 against 3,567 on 2.3.0.
  The numbers are in the docs page.
- **Which calibration files are unusable (item 1, gate 1.11).** The rule in item 1 (all three
  log lines present, no `Cannot perform mass calibration`) failed gate 1.11 on DIA-NN 1.8.1:
  against the 120-precursor library DIA-NN printed values for two of the three files, from 14
  and 10 identifications, without that line. A file is now also unusable when its log has
  `Too few confident identifications` (in all six logs of that test, in none of 27 ordinary
  calibration logs). `Cannot perform MS1 mass calibration` alone does not make a file
  unusable; it was considered and not adopted. Gate 1.11 passes on both versions with this
  rule.

Found while the commits were tested one by one, and not fixed (audit item R46, which is also
on `main`): after a failed DIA-NN task the run sometimes never exits when `skyline.skip` is
set. The `concat` to `mix` change in the second half removes one cause, not all of them. A
stub config written as its regression test could not pass reliably and was taken out.

One departure in how the gates were run: in gates 4.3, 4.4 and 4.5 the DIA-NN tasks of both
sides were found in the cache left by gate 4.1 (the same three files and settings, in the same
lanes), so those three gates show the PDC, metadata, minimize and batch paths with the new
structure but are not a second execution of DIA-NN.

## 11. Pre-merge review (2026-12-01)

An independent review of the branch (workflow `0d7fb2f`, GUI `219b1cc`) was made before the
merge to `main`. Its findings were checked one by one and dealt with in the commit that
added this section. The sections above are left as written; where they disagree with this
list, this list and the documents it names are right.

- **One code defect, fixed** (audit item R48): with `errorStrategy = 'ignore'` on
  `DIANN_CALIBRATE`, a failed calibration task let the whole search run with no tolerance
  flags. An incomplete calibration now starts no search.
  `test-diann-calibration-failure-ignored.config` is its test.
- **Statements corrected in the docs, `SPECIFICATION.md` and source comments:** a run
  resumed across this work does repeat library prediction when the digest default is in use
  (two places said it does not); the README's two-step advice for large experiments is
  about a library made from a selection of runs, so the per-file layout is the quantms
  recipe's and the combination is ours (it was called "exactly this"); the issue 1669
  remark on cores is about searches that load raw data, not about the library and summary
  steps; the README versions that name the calibration log lines and that carry the
  `--met-excision` sentence word for word are 2.0 and 2.3, not every 2.x; quantms issue 164
  names no DIA-NN version; the sentence in section 7 that DIA-NN's author calls
  demultiplexing unnecessary has no saved source (audit item R34 no longer says it).
- **Numbers relabelled or added:** the "protein groups" row of the profiling table counted
  the groups of precursors under 1% precursor q-value, and the counts at 1% protein-group
  q-value are now beside it; the narrow-window section now says that on 1.8.1 most of the
  rise in precursors is the old second pass no longer re-scoring them, and that on 2.3.0
  fewer precursors are found in all three files.
- **About the evidence, not the code.** The gates of items 3 to 5 were run on working copies
  made before the commits. Compared with the committed tree, and leaving comments aside,
  the item 5 copy differs in two places only: the profiling mode of the narrow-window
  library (`--id-profiling` there; gates 3.1 and 3.3 ran that mode too) and the "Too few
  confident identifications" rule of the calibration parser. The item 3 and item 4 copies
  also had `concat` where the commits have `mix`. In the scale check and the timing table
  of gate 4.2 only `DIANN_BUILD_LIB` and the old `DIANN_MBR` had 12 CPUs and 28 GB; every
  other DIA-NN step ran with its own request (8 CPUs). The row counts of gate 4.x count rows
  missing from one report, not rows whose quantity differs. The review's report was kept
  with the rest of the evidence (`REVIEW-2026-12-01.md` beside `CLOSING-NOTE.md`) and was
  deleted with it on 2026-12-06 (section 1, "Evidence"); its findings are the list in this
  section.
- **Real runs made after the review**, with the maintainer's go-ahead, on the review commit
  (`1697373`), Nextflow 25.10.4, all exit 0 with only the expected DIA-NN warnings:
  - `gpf diann-2.3.0` with no tolerance set, the one combination no earlier run had covered
    (calibration against a parquet narrow-window library). 36 tasks; all five narrow-window
    and all three wide-window calibration files usable; values 14 / 17 / 7 and 20 / 10 / 5;
    document 418 proteins, 2,936 peptides, 3,333 precursors.
  - `local` with one raw file renamed to contain spaces, on 1.8.1 and on 2.3.0, tolerances
    calibrated: every DIA-NN step completed, and the documents have the counts of the same
    runs without the space (10,379 and 11,393 precursors).
  - `local` on `main` (`3ff33ab`), then resumed in the same lane on the branch (1.8.1): only
    the metadata placeholder and one checksum task were cached. Library prediction (807,182
    to 581,528 precursors), calibration, both passes, BlibBuild and Skyline all ran; the
    mzML files came from the conversion cache. Document precursors 10,585 to 10,379.
  The archives were under `review-2026-12-01/` beside the review report, and were deleted
  with it on 2026-12-06. The `summary/` of each of these runs is left
  (`$NFDIA_TEST_HOME/out/rv-*`).
