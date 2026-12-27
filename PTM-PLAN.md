# Global PTM parameters: implementation plan

Written as a plan on 2026-12-22 (branch `ptm-params`); steps 1 to 5 of section 6 have been
carried out since, and section 8 says how. That branch was merged into `osprey` on 2026-12-27
and then deleted: where this document names `ptm-params`, the commits are on `osprey` now. An independent review followed the same day;
section 9 has its findings, the maintainer's decision on each, and what was done. A second
review followed on 2026-12-23, of the commit that came out of the first (`0224195`);
section 10 has the same for it, section 11 for a third (2026-12-24), and section 12 for the
final one (2026-12-24). Step 6, the config GUI, was carried out from 2026-12-24 to 27;
section 13 says how. It follows the research in
`PTM-RESEARCH.md` and the maintainer's decisions of 2026-12-22:

1. Support the six modifications every predicting program has, and more where the program in use
   supports them.
2. Syntax `['Oxidation@M', 'Phospho@STY']`.
3. A request the chosen program cannot honour stops the run at startup.
4. The Carafe modification parameters are removed in favour of the new ones.
5. DIA-NN site scoring is a parameter, on by default when variable modifications are searched.
6. The default is no variable modification (decided the same day, after weighing oxidized M as a
   default: about 3% more precursors on the test files, a third more library, changed protein
   values in every default run, and site scoring switched on in every DIA-NN 2.x run).
7. The parameters are `modifications.fixed`, `modifications.variable`, `modifications.max_variable`
   (default 1) and `diann.site_scoring` (default true), as in section 1.
8. The workflow alone writes the modification options. One written into
   `diann.fasta_digest_params`, `carafe.cli_options` or `osprey.library_params` stops the run, and
   the defaults of those three strings lose theirs (section 1).
9. A fixed modification is carbamidomethyl C or none in this version (section 2).
10. Cascadia gets a startup check and nothing else (section 3).
11. The work stays on top of the `osprey` branch and reaches `main` after it or with it (section 6).

Items 7 to 11 were proposed with this plan and confirmed by the maintainer the same day.

## 1. The parameters

```groovy
modifications.fixed        = ['Carbamidomethyl@C']   // default
modifications.variable     = []                      // default: none
modifications.max_variable = 1                       // per peptide, all variable modifications together
diann.site_scoring         = true                    // used only with variable modifications and DIA-NN 2.x
```

Grammar of one entry: `<name>@<sites>`.

- `<name>` is the UniMod title (`Oxidation`, `Phospho`, `Acetyl`, `Deamidated`, `GG`,
  `Gln->pyro-Glu`). `GlyGly` is accepted for `GG`. Case must match.
- `<sites>` is one of: residue letters (`M`, `STY`); `Protein_N-term`; `N-term` (any peptide
  N-terminus); `N-term:<letter>` (that residue at a peptide N-terminus, `Gln->pyro-Glu@N-term:Q`).
- `Phospho@STY` and `['Phospho@S', 'Phospho@T', 'Phospho@Y']` mean the same; `Phospho@ST` is
  allowed.

Removed: `carafe.include_phosphorylation`, `carafe.include_oxidized_methionine`,
`carafe.max_mod_option`. A config that still sets one stops the run with the line to write
instead (nf-schema alone would only warn about an unknown name).

Taken out of the option strings, because the workflow now writes them: `--unimod4` from the
default of `diann.fasta_digest_params`, `-fixMod 1` from the default of `carafe.cli_options`,
`--fix-mod 1 --var-mod 0` from the default of `osprey.library_params`. A config that gives a
modification option in one of those strings (`--var-mod`, `--fixed-mod`, `--var-mods`,
`--unimod4`, `--monitor-mod`, `--mod` for DIA-NN; `-fixMod`, `-varMod`, `-maxVar`, `-mode` for
Carafe; `--fix-mod`, `--var-mod`, `--max-var` for Osprey) stops the run with the same kind of
message as the managed-option checks that exist today. N-terminal methionine excision
(`--met-excision`, `-clip_n_m`, `--clip-n-m`) stays where it is; it is not a modification and
Skyline cannot follow it.

## 2. One table, and which column applies

A new file of functions, `modules/modifications.nf`, holds one table: a row per modification and
site with its UniMod id, mass, and each program's spelling or "cannot". Everything else is
derived from it: the parser, the startup check, the four translators, the table in the user
docs and the list printed in an error message.

| Entry | UniMod | DIA-NN predictor | Carafe | Osprey | Cascadia model | Skyline name |
|---|---|---|---|---|---|---|
| `Carbamidomethyl@C` | 4 | yes | 1 | 1 | always | `Carbamidomethyl (C)` |
| `Oxidation@M` | 35 | yes | 2 | 2 | always | `Oxidation (M)` |
| `Phospho@S`, `@T`, `@Y` | 21 | yes | 7, 8, 9 | 7, 8, 9 | no | `Phospho (ST)`, `Phospho (Y)` |
| `GG@K` | 121 | yes | 10 | 10 | no | `GG (K)` |
| `Deamidated@N`, `@Q` | 7 | yes | 3, 4 | 3, 4 | always | `Deamidated (NQ)` |
| `Acetyl@Protein_N-term` | 1 | yes | 5 (not with an EncyclopeDIA search) | 5 | no (see below) | `Acetyl (N-term)` |
| `Acetyl@K` | 1 | no | 6 | 6 | no | `Acetyl (K)` |
| `Gln->pyro-Glu@N-term:Q` | 28 | no | no | 28 | no | `Gln->pyro-Glu (N-term Q)` |
| `Glu->pyro-Glu@N-term:E` | 27 | no | no | 27 | no | `Glu->pyro-Glu (N-term E)` |
| `Methyl`, `Dimethyl`, `Trimethyl` `@K`, `@R` | 34, 36, 37 | no | no | no | no | `Methyl (K)`, `Methyl (R)`, ... |

The first six rows are "the six". The rest answer decision 1: they are accepted where the
column of the program in use says yes. Adding a row later needs its UniMod id and mass and one
run that shows Skyline takes the name.

Which column applies is decided by what makes the library:

| Run | Library made by | A request must be in |
|---|---|---|
| `search_engine = 'diann'`, no library given, no Carafe | DIA-NN's predictor | DIA-NN and Skyline |
| Carafe inputs set (DIA-NN or EncyclopeDIA search, or no search) | Carafe | Carafe and Skyline |
| `search_engine = 'osprey'`, no library given | Osprey's predictor | Osprey and Skyline |
| `spectral_library` given and no Carafe input, with DIA-NN, EncyclopeDIA, Osprey or no search | the user | Skyline only |
| `search_engine = 'cascadia'` | Cascadia's model | Cascadia and Skyline |

So with a library of the user's, any row is accepted, methylation included, because nothing is
predicted. With `skyline.skip` the Skyline column is not asked.

Fixed modifications: `['Carbamidomethyl@C']` or `[]` in this version. Another fixed
modification stops the run as not supported yet (label reagents are the real use, and none of
the predictors has them).

Also refused at startup, whatever the program: a name or site not in the table; a syntax
error; the same entry as fixed and variable; two requested modifications of the same nominal
mass on one residue (`Acetyl@K` with `Trimethyl@K`: a `.blib` and Skyline's reports cannot tell
them apart); `max_variable` outside 1 to 5.

## 3. What each part of the workflow does with them

**Startup (`main.nf`).** Parse, check against the table and the run's column, stop with one
message that names the program and lists what it can do. Log one line per program with the
options it will be given, and put the same lines in `nextflow_run_details.txt`.

**DIA-NN.**
- `DIANN_BUILD_LIB` gets `diann.fasta_digest_params` plus the generated options: `--unimod4`,
  one `--var-mod UniMod:<id>,<mass>,<sites>` per modification (sites of one modification merged
  into one option, because a second option of the same name is ignored), `--var-mods N`, and
  `--no-cut-after-mod UniMod:121` with `GG@K`.
- With `diann.site_scoring` true, variable modifications and DIA-NN 2.x: the same `--var-mod`
  options are added to the search options of every search step (calibration, both passes,
  assembly, summary). With DIA-NN 1.8.1 nothing is added (`--var-mod` there does nothing and
  `--monitor-mod` emptied the library in the research); the startup log says that site scoring
  needs DIA-NN 2.
- With site scoring off, DIA-NN 2.x and a library of the user's that holds a modification
  DIA-NN has no built-in name for: `--mod <name>,<mass>` in the search steps, so that DIA-NN
  does not switch part of its scoring off. Not yet run; a test item.
- 1.8.1 takes at most five variable modifications: more stops the run at startup.

**Carafe.**
- `CARAFE` gets `-fixMod`, `-varMod` (numbers from the table, `0` for none), `-maxVar N`, and
  `-mode phosphorylation` when phospho is requested, else `-mode general`. Writing `-varMod 0`
  for "none" closes R82 and changes the library of every default Carafe run (oxidized M goes).
- The DIA-NN search that makes the training data gets the requested modifications too
  (closes R83), except those that DIA-NN cannot predict (`Acetyl@K`) and `GG@K`, on which
  Carafe's reader stops. With DIA-NN 2.x and site scoring on, the training search gets the
  search-step options as well, so that Carafe's site-probability filter has a column to read.
- A training search that finds nothing stops there with a message that says so, in place of
  Carafe's `Unrecognized Column: 'File.Name'`.
- With an EncyclopeDIA search the library conversion keeps its name fix for phospho and its
  `[+0.0]` check; `Acetyl@Protein_N-term` is refused there (Carafe crashes writing that format).

**Osprey.** The three prediction steps get `--fix-mod`, `--var-mod` (numbers, `0` for none) and
`--max-var N` after `osprey.library_params`. The search steps get nothing; Osprey refuses the
options there.

**EncyclopeDIA.** No option exists. With a Carafe library the modifications are Carafe's. With a
library of the user's the parameters tell Skyline only; the docs say so.

**Cascadia.** Check only. `modifications.fixed` must be `['Carbamidomethyl@C']`; a variable
request must be among `Oxidation@M`, `Deamidated@N`, `Deamidated@Q`. `Acetyl@Protein_N-term`
is refused for now: the model has an N-terminal acetyl, but the workflow deletes those rows
before the library is built (R84). Whatever is not requested is dropped by Skyline, as today.
R84 to R87 are separate work and decide how much any of this is worth with Cascadia.

**Skyline (`SKYLINE_ADD_LIB`).** One `--pep-add-mod="<Skyline name>"` per name from the table,
with `--pep-add-mod-variable=True` or `False`. Closes R81 for runs that state their
modifications.
- Always full names; never `--pep-add-unimod-aa`, which uses only its first letter.
- The document's maximum of variable modifications is raised to `max_variable` when the
  template's is lower; never lowered.
- Modifications are added to a template, never taken from one, with one exception:
  `modifications.fixed = []` with the default template first clears it of carbamidomethyl
  (a separate SkylineCmd call; clearing and adding cannot share one).
- A template of the user's that already has the same modification under another name would
  double every site. The step checks the template for that and stops with a message.
- The later Skyline steps need nothing.

## 4. Everything that lands with it

Workflow repository:
- `nextflow.config`, `nextflow_schema.json` (two arrays of strings with a pattern, an integer,
  a boolean; three parameters gone; three defaults shortened), `resources/pipeline.config`.
- `modules/modifications.nf` (new), `main.nf`, `modules/diann.nf` and `subworkflows/diann/*`,
  `modules/carafe.nf`, `workflows/carafe.nf`, `subworkflows/run_carafe.nf`,
  `subworkflows/osprey/main.nf`, `modules/skyline.nf`, `subworkflows/skyline_import.nf`,
  `subworkflows/save_run_details.nf`.
- Docs: a new page `docs/source/modifications.rst` (the syntax, the table per program, what a
  modification search costs, positional isomers and site scoring, the limits of protein
  N-terminal acetyl); `workflow_parameters.rst`, `osprey.rst`, `diann_design.rst`.
- `SPECIFICATION.md`, `TESTING.md` (the phospho data and the new scenarios),
  `AUDIT-2026-04-14.md` (R81, R82, R83 closed; R84 to R89 stay open).
- Stub configs with expectations, added to the CI matrix: one positive per engine and library
  source; negatives for a syntax error, an unknown name, a modification the engine cannot do
  (one per engine), each removed parameter, a modification option in each of the three strings,
  the same-mass pair, and five-plus variable modifications on 1.8.1. The existing
  `test-osprey-training-carafe-options.config` and the Osprey check in `main.nf` that names the
  removed parameters are rewritten.

Config GUI (a second repository, released after the workflow is on `main`): vendored schema; a
"Modifications" section with a picker fed by a copy of the table and a rule that mirrors the
startup check per engine; `diann.site_scoring`; the three Carafe fields removed; reading an old
config that has them; help text; its own tests. This is done (section 13). The GUI does not
offer Osprey: the maintainer decided on 2026-12-24 that this GUI release hides it (below), so
Osprey's column of the table is not mirrored there, and Osprey support in the GUI is still owed.

To see to when the GUI is updated (noted 2026-12-23, from the second review):

- The builder writes two option strings into every file it makes, whether the user touched
  them or not (`alwaysEmit` in its `src/params/paramMetadata.ts`):
  `diann.fasta_digest_params` for a DIA-NN search, with `--unimod4`, and `carafe.cli_options`
  for any configuration with Carafe, with `-fixMod 1` (its own copy of the default,
  `defaultOverride`). The workflow stops on both. Both defaults must lose the option.
- Loading a file made before this change must deal with those two options, and with the
  three removed Carafe parameters: take them out and say so, or the file it writes back is
  stopped again.
- It must never write `modifications.fixed = null`: the workflow refuses it (null could be
  the default or none). An unset field is left out of the file; "none" is `[]`.
- The refused options are more than section 1 lists: sections 10 and 11, and the table in
  `docs/source/modifications.rst`.
- The rules for a Skyline template of the user's are not startup checks and cannot be
  mirrored: they are made in `SKYLINE_ADD_LIB`, from the template's contents.

Added after the third review (2026-12-24), each checked in the builder's source or by running
its tests with this branch's schema:

- **`modifications.fixed = []` must reach the file.** The builder leaves an empty list out
  (`isEmptyEmitValue()` in its `emitConfig.ts`), so "none" would silently become the default,
  carbamidomethyl C. It needs a round-trip test.
- Drafts that the browser saved hold the removed Carafe parameters and the two option strings
  as well, not only uploaded files: the store needs a new version and a migration.
- An old file that asked for something should keep asking for it:
  `carafe.include_phosphorylation = true` is `modifications.variable = ['Phospho@STY']`, and
  `carafe.max_mod_option` is `modifications.max_variable`. An old `diann.fasta_digest_params`
  without `--unimod4` probably means `modifications.fixed = []`: ask.
- The default of `carafe.cli_options` is in the schema since 2026-12-24, so the builder's own
  copy (`defaultOverride`) can go. `main.nf` compares the parameter with the default in an Osprey
  search with training files, to the letter.
- Rules to mirror at startup: the table of modifications by what makes the library
  (`docs/source/modifications.rst`; a Carafe input decides also without a search), two
  modifications of one whole-number mass on one residue, one entry in both lists, Cascadia's
  fixed modification, more than five with DIA-NN 1.x, `Trimethyl` or `Glu->pyro-Glu@N-term:E`
  with a `.blib` library and a DIA-NN or EncyclopeDIA search, and every refused option of each
  string. A DIA-NN image tag
  without a version counts as DIA-NN 2 (`docs/source/custom_diann.rst`).
- The schema's pattern accepts entries the workflow refuses (`X@N-term`, an unknown name), and
  the builder does not read the pattern: the field needs a picker or its own check.
- `npm run update-schema` reads `main`: until this work is merged the schema is copied by hand.
- The schema brings Osprey into the list of search engines, which the builder would draw as
  DIA-NN. The maintainer decided (2026-12-24) that the first release hides Osprey, and that
  Osprey gets a release of its own.
- No step was added for the modifications, so the workflow diagram does not change for them.

## 5. Tests

Stub runs execute no tool, so most of this is real runs (`TESTING.md`). The research left hand-made
runs to compare against: `out/ptm-d181-oxphos2`, `ptm-d230-oxphos2`, `ptm-d230-oxphos2-searchmods`,
`ptm-osp-oxphos1`, `ptm-carafe-phos-trainmods`.

1. **Stub suite**, all Nextflow versions of CI, with the new configs.
2. **Nothing changes without modifications.** Default DIA-NN 1.8.1, DIA-NN 2.3.0 and Osprey
   runs on the local CPTAC data against the commit before: same libraries, documents and
   quantity tables. The options are the same, only written by the workflow.
3. **The default Carafe run changes, and only as R82 says**: the library loses its oxidized
   entries; compare the rest.
4. **The parameters give what the hand-written options gave.** The five phospho runs above,
   repeated with `modifications.*` and the default template: the same precursors in the
   library and in the document.
5. **Each of the six, each program**: a small run per predicting program with `GG@K`,
   `Deamidated@NQ` and `Acetyl@Protein_N-term` on the CPTAC data, to see the options are taken
   and the peptides reach the document. For Osprey with `Acetyl@Protein_N-term`, check the
   decoys: the research found those targets get no paired decoy and did not measure the effect.
6. **Beyond the six**: `Acetyl@K` with Carafe and with Osprey; `Gln->pyro-Glu@N-term:Q` with
   Osprey; a methylated library of the user's with DIA-NN 2.3.0, site scoring on and off.
7. **Site scoring**: on, off, and on with 1.8.1 (no effect, logged).
8. **Carafe library, EncyclopeDIA search, phospho**, which TESTING.md lists as never run.
9. **Skyline edge cases**: a template of the user's that already has the modifications (same
   names: unchanged; another name: stopped), `modifications.fixed = []`, `max_variable` above
   the template's 3.
10. **Refusals** that only a real run can show are none: all are at startup and are stub tests.

## 6. Order of work

Each step ends with the stub suite green and its real runs done; commits stay on the branch
until the whole is ready.

1. Table, parser, startup checks, run details, schema, stub negatives.
2. Skyline, then DIA-NN with site scoring. Tests 2, 4 (DIA-NN rows), 7, 9.
3. Carafe, with the removal of its three parameters. Tests 3, 4 (Carafe row), 8.
4. Osprey, Cascadia's check. Tests 4 (Osprey row), 5, 6.
5. Docs, SPECIFICATION, TESTING, audit.
6. Config GUI, after the workflow side is final. (Done: section 13.)

The branch stands on `osprey`, which is not on `main` (decision 11). This work reaches `main`
after the Osprey branch does, or together with it.

## 7. What this version will not do

- An arbitrary mass, or any modification outside the table.
- A fixed modification other than carbamidomethyl C.
- A maximum per modification.
- Site localization with DIA-NN 1.8.1, Osprey or EncyclopeDIA: positional isomers stay as
  separate peptides in the document.
- Protein N-terminal acetylation on the residue after a removed methionine: Skyline cannot make
  those peptides from a FASTA, so only N-termini that keep their methionine are covered.
- A check of a user's library against the request.
- Anything about R84 to R89.

## 8. Status (2026-12-22)

Steps 1 to 5 of section 6 are done on branch `ptm-params` (commit `0224195`, 2026-12-23,
pushed; not on `main`). Step 6, the config GUI, was not started then; it is done since
2026-12-27 (section 13), and on that day pull request 49 took this branch into `osprey`
(merged as a fast-forward at `0f2d37e`). `ptm-params` was deleted afterwards; `osprey` is not
on `main`. What was built is described in
SPECIFICATION.md, "Modifications"; what was run, with the numbers, in TESTING.md,
"Modifications", and in the audit entries R81 to R83; the configs, scripts and logs of the runs
are in `$NFDIA_TEST_HOME/ptm-dev/impl/`.

Where the result differs from this plan:

- The check for more than five variable modifications with DIA-NN 1.8.1 (section 4) first had
  no stub test, on the reasoning that the table gives DIA-NN's predictor only five. That was
  wrong: `Carbamidomethyl@C` as a variable modification is a sixth. The test exists since
  the review (`test-modifications-diann-six-variable.config`).
- A badly written entry is stopped by the schema's pattern, with nf-schema's message, before
  the workflow's own parser is reached.
- `--unimod35` is refused in `diann.fasta_digest_params` as well (section 1 does not list it).
- `diann.search_params` is a fourth string in which modification options are refused
  (decision 8 names three): `--var-mod`, `--var-mods`, `--fixed-mod`, `--unimod4`,
  `--unimod35`, `--monitor-mod`. `--mod` is allowed there. Decided after the review (section 9).
- The grammar of section 1 has `N-term` (any peptide N-terminus) as a site. The parser reads
  it, but no row of the table has that site, so it is always refused; the user docs do not
  offer it.
- The table in the user docs is a copy kept by hand, not derived from the table in the code
  (section 2 says "derived").
- The checks are not run in `msconvert_only` mode, where nothing is searched (the plan does
  not say).
- Two same-mass pairs are refused beyond the one of section 2: `Acetyl@Protein_N-term` with
  `Trimethyl@K` or with `Trimethyl@R`. Skyline's N-terminal acetyl is on the first residue of
  any peptide, and a peptide that starts with a trimethylated K or R entered the document
  twice in a run (section 9, point A).
- Section 4 names R84 to R89 as staying open. R90 (an error inside Nextflow 25.10.4 that failed
  one stub job) and R91 (a Carafe library holds peptides cut before proline) were found while
  this was built and are open too, and R92 (with a template of the user's the parameters and
  the document can still disagree) was added by the review.
- The Carafe row of test 4 could not be met as written. The hand-configured run of the research
  gave the training search at most 2 modifications and Carafe at most 1, which one
  `modifications.max_variable` cannot say. A run of the commit before with both at 1, written
  by hand, was added as the control, and the parameters reproduce it exactly.
- The step that stops a template with a modification under another name (section 3) also stops
  one that has it under the same name in the other state (fixed against variable), which
  Skyline would keep twice as well.
- With a library of the user's and site scoring, DIA-NN is given no option for pyro-Glu: it has
  no site code for "this residue at the N-terminus".
- Added beyond section 4: a test of the template check with its own fixtures
  (`test-resources/check-template-modifications.sh`), real-run scenario files, and
  `test-resources/real-runs/modified-precursors.py`.

Consequences of the decisions that showed in the work, for the maintainer to know:

- Decision 4 stops every configuration that began as a copy of the example file
  `resources/pipeline.config` as it was on `main` until this work: that file set
  `carafe.include_phosphorylation = false` and `carafe.include_oxidized_methionine = false`,
  uncommented, and the check stops on the name whatever the value and whatever the search
  engine. The message says to delete the lines and that nothing has to be written instead.
  (Found by the review; the maintainer's decision of 2026-12-23 is to keep the stop.)
- A default run gives Skyline `Carbamidomethyl (C)` as a fixed modification, also with a
  template of the user's. A template without it gains it (right for a search of alkylated
  samples, wrong for a library of the user's from samples that are not alkylated, which needs
  `modifications.fixed = []`); a template that has it under another name or as a variable
  modification is stopped in `SKYLINE_ADD_LIB`, which is after the search. Documented, by the
  maintainer's decision of 2026-12-23; no code change.

- Decision 8 stops every DIA-NN configuration that the config GUI has written so far: the GUI
  writes `diann.fasta_digest_params` into each of them, with `--unimod4` in it. The message
  says to delete the option. Until the GUI is released with this change it keeps writing such
  files. (The change is on the GUI's `main` since 2026-12-26, not released; with it the GUI
  also takes the option out of such a file when the file is loaded. Section 13.)
- With a Carafe library most N-terminally acetylated peptides do not reach the document (26 of
  31 in one run): Carafe's default digest removes the first methionine, and Skyline cannot make
  those peptides (section 7 says so in general).

## 9. The review of 2026-12-22, and what followed (2026-12-23)

An independent review of the work, which was not committed then, checked the table and the translators against
the research, the process scripts, the stub tests (by breaking the code on purpose in 35
ways and seeing which test noticed; its records, `runs/review-stub-probes/` in the test
cache, hold the outcome of 36 breaks, of which 10 passed every job), the numbers in TESTING.md against the run outputs, and
the documents against the code. The translators, the table and the run evidence held. What it
found, what the maintainer decided for each (2026-12-23), and what was done:

| # | Finding | Decision | Done |
|---|---|---|---|
| 1 | The example `pipeline.config` on `main` sets two of the removed Carafe parameters to `false`, so every configuration copied from it is stopped | Keep the stop; document it | `modifications.rst`, "What changed"; section 8 above |
| 2a | A default run adds fixed carbamidomethyl C to a template of the user's; the docs said "nothing changes" | Docs only | `modifications.rst` |
| 2b | The check of the template runs in `SKYLINE_ADD_LIB`, after the search | Leave it there; say that `-resume` keeps the search | `modifications.rst` |
| 3 | `diann.search_params` was not checked: `--monitor-mod` or `--var-mod` written there reached the search steps | Refuse the six options there; allow `--mod` | `check_modification_options_in_strings()`, a negative stub config, docs |
| 4 | `Carbamidomethyl@C` as a variable modification was accepted but never run, and makes the more-than-five check reachable | Keep it and prove it | two stub configs; the count corrected for a Carafe run; real runs with DIA-NN 1.8.1 and 2.3.0, Carafe and Osprey, all of which took it (TESTING.md) |
| 5a | The Skyline step as it is now had not been run for `fixed = []`, a template of the user's, the stop and the raised limit (the last-snapshot case had taken the step from the cache) | Run the Skyline-only cases again from the final tree, in fresh lanes | done, TESTING.md; SPECIFICATION.md notes that text pasted into a script by a function is not in the task hash |
| 5b | Five real-run scenario files had never been used by a run | Run all five combinations from the final tree | done, TESTING.md |
| 6 | 13 of the 35 deliberate breaks passed every stub job (10 of 36 by the records) | Close what stub configs can close | the option-string negatives hold every refused option; the Skyline stub logs the template-check lines and three expectation files pin them; a negative case can pin a second line (`also`); new configs for Osprey's other spellings, the digest string with EncyclopeDIA and Carafe, `fixed = []` with a template of the user's, `skyline.skip`, `msconvert_only`; the rest is listed in TESTING.md, "Known gaps" |
| 7 | `-varMod=2` and `--varMod 2` in `carafe.cli_options` passed the check | Recognise those spellings, for the four modification options | done |
| 8 | Wrong or loose numbers and wording in the docs, TESTING.md, SPECIFICATION.md and the audit | Correct them; count positional isomers by where the phosphate sits | done |
| 9 | Refusals the user docs did not mention; the lists cannot be given on the command line | Document | `modifications.rst`, `workflow_parameters.rst` |
| A | `Acetyl@Protein_N-term` with `Trimethyl@K` or `@R`: would a peptide that starts with a trimethylated K or R be doubled? | Run it; refuse the pair if so | Run with a hand-made library (`ptm5-probe-nterm-trimethyl`): both peptides were in the document twice and `WRITE_QUANT_TABLES` stopped. The pair is refused at startup; a negative stub config |
| B | DIA-NN 2 scores the sites of at most seven modifications | One line under "Limits" | `modifications.rst` |

Not changed, by decision: the stop for the removed Carafe parameters, where the check of the
template runs, the schema (the lists stay arrays).

## 10. The second review (2026-12-23), and what followed

A second independent review looked at commit `0224195`, the result of section 9: the code
written after the first review, the stub configs added for it (73 deliberate breaks of that
code by its records, of which 28 passed every job), every number of the documents against the run outputs,
the documents against the code, what an upgrade does to an existing configuration, and the
runs that had not been made. It asked one question first: can the programs still disagree on
the modifications without a message? They could, in ways that need a template of the user's,
an option written by hand, a library of the user's or Cascadia; none was found with the
default template and a library the workflow predicts. Its report and evidence are in the test
cache (`runs/review2-real/REPORT.md`, cases `rv2-*`). The maintainer decided each finding the
same day:

| # | Finding | Decision | Done |
|---|---|---|---|
| 1 | A template of the user's with a fixed cysteine modification that the parameters do not match loses every cysteine peptide of the library without a message: another fixed modification on cysteine in a default run (new), and fixed carbamidomethyl C with `modifications.fixed = []` (the first case of R92, now run) | Stop both in the Skyline step, for a template of the user's only; the second only when the workflow predicted the library (with a library of the user's the template is left to decide). The default template file is not changed: older versions of the workflow fetch it from `main` | two more stops in `check_skyline_template_modifications`; `SKYLINE_ADD_LIB` is told whether the template is the user's and which fixed modification the library was predicted without; cases in the template test; two stub configs; real runs (TESTING.md) |
| 2 | Every configuration with Carafe that the config builder made is stopped (it always writes `carafe.cli_options`, with `-fixMod 1`), not only DIA-NN ones; the documents named DIA-NN only | Document it, and give the `-fixMod` message the hint about the builder that the `--unimod4` message has | message, `also` in its stub case, docs; the note for the GUI work in section 4 |
| 3 | A `diann.fasta_digest_params` written without `--unimod4` is now given it, without a message | Document only | `modifications.rst`, `workflow_parameters.rst`, `diann_design.rst` |
| 4 | Options that reach a modification and were not refused: `--peptidoforms`, `--no-peptidoforms` (with the second in `diann.search_params` DIA-NN 2.3.0 did not score peptidoforms while `diann.site_scoring` was true, in a run), `--unimod1-var`, `--unimod1-fixed`, `--lib-fixed-mod`, Carafe's `-user_var_mods` and `-mod2mass` | Refuse all seven, each with a hint | `check_modification_options_in_strings()`; the negative stub configs hold them; docs |
| 5 | `Deamidated@N` is given to Skyline as `Deamidated (NQ)` and `Phospho@S` as `Phospho (ST)`: with Cascadia or a library of the user's the other residue's form stays in the document | Document only (Skyline has no narrower name) | `modifications.rst` |
| 6 | The check of the template did not compare a modification of the terminus with one of a residue: `Acetyl@Protein_N-term` asked for and `Trimethyl (K)` in the template passed, the pair of section 9, point A | Give the template check the rule of the startup check | done; the same exact mass in two places (`Acetyl (N-term)` beside `Acetyl (K)`) stays allowed; cases in the template test; a real run |
| 7a | `modifications.fixed = null` was read as no fixed modification | Refuse it, with both ways to write what is meant; `modifications.variable = null` stays none | `requested_modifications()`; a negative stub config; docs |
| 7b | A DIA-NN image tag without a version counts as DIA-NN 2, so with a 1.x image under such a tag the more-than-five check is skipped | No code change; one sentence in the docs | `custom_diann.rst` |
| 8 | Wrong or stale statements and numbers in the documents; a misleading hint in a Carafe run ("with a spectral library of your own"); the note on site scoring printed on the end of another line with Nextflow 26.04 | Correct all, and the two messages | done |
| 9 | The default runs "match the commit before" rested on early snapshots; the EncyclopeDIA case on record was a resume; "Osprey varies by about 1%" rested on a pair that differs in more than chance | After the fixes: the stub suite, every Skyline-only case, the default runs against the commit before, the phospho and EncyclopeDIA cases resumed in their lanes; reword the two statements | done, TESTING.md |
| 10 | 28 of 73 deliberate breaks passed every stub job (8 cannot be caught, 3 were known gaps) | Close the gaps with stub configs; keep the code that cannot be reached today, with a comment | seven configs and more expectation lines (a string of a program the run does not have is left alone; `Acetyl@Protein_N-term` with `Trimethyl@K`; five on DIA-NN 1.8.1, six on DIA-NN 2, six with a library of the user's; a template-check line for each of the 16 Skyline names; three message lines); the rest is in TESTING.md, "Known gaps" |
| 11 | What the review left in the test cache | Keep it; one clean-up for both reviews later | nothing deleted |

Found correct by that review, and not changed: the table and the translators; the startup
order; nearly every number (the exceptions are in row 8); a `-params-file` with a nested
`modifications:` keeps the default fixed modification on all three Nextflow versions; a run
of the commit before resumed with `0224195` repeats `DIANN_BUILD_LIB` and everything after
it and gives the same result; `osprey` had not moved and the branch fast-forwards.

Runs it made that had not been made: eight modifications with DIA-NN 2.3.0 and site scoring
(seven localised, as documented); Cascadia with modifications asked for (completes; its
result held no modified peptide); a Carafe library with `GG@K`, `Deamidated@NQ` and
`Acetyl@K` searched by EncyclopeDIA (the names convert with the right masses; of 2,469
precursors 2,213 are in the document, the others for charge 4, proline cuts and protein
starts).

Still open after it: the two cases of R92 that the workflow cannot see or leaves alone on
purpose; a fixed modification of a template on another residue than cysteine with a predicted
library (closed in section 11); nothing compares the library with the document.

## 11. The third review (2026-12-23 and 24), and what followed

A third independent review looked at commit `d8d0bcc`, the result of section 10, and asked
whether the config GUI work can start. It found the parameter interface final and nothing wrong
with the table, the translators, the evidence behind the documents or the stub suite, and three
more ways in which the programs could disagree without a message. The maintainer decided each
finding on 2026-12-24. The evidence is in the test cache (`runs/review3/`,
`runs/review3-stub-probes/`, cases `rv4-*` and `rv5-*`).

| # | Finding | Decision | Done |
|---|---|---|---|
| 1 | With a predicted library, a template of the user's with another fixed modification than carbamidomethyl C passed when `modifications.fixed = []`, which the message of the stop for it advised; every cysteine peptide was left out (in a run) | Stop on any fixed modification that the parameters do not name, on any residue, when the workflow predicted the library; correct the message | the check is told whether the library was predicted (`predicted_library`, in place of the list of absent modifications) |
| 2 | `Trimethyl@K` with a `.blib` library is searched with the mass of acetyl by DIA-NN and EncyclopeDIA: the converter reads `[+42.0]` as acetyl | Refuse at startup | `check_modifications()`. A `.dlib` given to DIA-NN was meant to be refused as well; a test then showed that it keeps the right masses and only gets the wrong name, which row 3 corrects, so it is accepted |
| 3 | In a library converted from a `.blib` or `.dlib`, GlyGly, methyl, dimethyl and pyro-Glu are unknown to DIA-NN 2, although they are declared (and a run in which GlyGly is identified stops after the search, in `BLIB_BUILD_LIBRARY`) | Give them their UniMod names after the conversion | `diann_library_name_script()`, `ENCYCLOPEDIA_DLIB_TO_TSV` |
| 4 | The check of the template stopped templates that Skyline handles right: modifications put on single peptides by hand, crosslinkers, neutral losses | Ignore the three kinds | the check; a template with all of them in its test |
| 5 | `--mod-no-scoring` and `--proteoforms` change DIA-NN 2's site scoring and were not refused | Refuse both | `check_modification_options_in_strings()` |
| 6 | A modification outside the table (`--mod`) can no longer be scored, because `--peptidoforms` is refused, and the message pointed to `diann.site_scoring` | Say so in the docs and the message | done |
| 7 | 36 of 113 deliberate breaks of the code of `d8d0bcc` were not noticed; five wrong statements in the documents | Close the gaps that matter; correct the statements | new templates and cases, three stub configs, more expectation lines; "Known gaps" |
| 8 | The schema said that the default of `carafe.cli_options` is empty, so the config GUI keeps a copy of its own | Put the real default in the schema | done, with a test that the copies agree (`check-carafe-defaults.py`) |
| 9 | The schema brings Osprey into the GUI's list of search engines | The first GUI release hides it | section 4 |

## 12. The final review (2026-12-24), and what followed

A fourth independent review looked at commit `3f0d216`, the result of section 11, for blocking
problems only: a run that gives wrong answers, or loses results, without saying so. It asked one
question, whether the config GUI work can start, and answered yes: it found no blocking problem.
Its evidence is in the test cache (`runs/final-review/README.md`, cases `fr-*`).

What it checked: the check of the template as it is since section 11 (its own test, and the
fixtures as a template of the user's for a predicted and for a user's library, with Unix and
with Windows line endings); the renaming in a converted library (the real table of
`rv5-blib-230`, and a `.dlib` library in the workflow for the first time, `fr-dlib-230`: the
same table byte for byte and the same 1,340 precursors in the library and the document); the
masses, UniMod ids and program numbers of the table against Carafe's and Osprey's own lists;
that every step is handed its options as an input; the schema's defaults against the config's;
and, from the exact commit, the two small DIA-NN searches with GlyGly, deamidation and
N-terminal acetyl and the Skyline-only case with every modification, each of which `MATCH`ed
its earlier run. Two suspicions were followed and cleared: DIA-NN's GlyGly library holds no
peptide with more missed cleavages than the default template allows (of 29,690 GlyGly peptides
of a predicted library, 1,683 have none and 28,006 one), and Osprey, reading a `.blib` with a
trimethylated lysine, names it acetyl but keeps the library's own precursor and fragment m/z.

| # | Finding | Decision | Done |
|---|---|---|---|
| 1 | `Glu->pyro-Glu@N-term:E` with a `.blib` library is searched 0.011 Da off by DIA-NN and EncyclopeDIA: the converter keeps `E[-18.0]` (7.1 ppm on a doubly charged precursor of m/z 741, in a run of the two conversion commands). The mechanism of section 11, row 2, at a third of the size; no other row of the table is affected | Refuse at startup, like trimethyl | `check_modifications()`: one check and one message for both, with the reason for each; two negative stub configs; docs; audit item R88 |

It also showed a library entry with pyro-Glu from glutamic acid in a Skyline document for the
first time (`fr-probe-pyro-e`), which TESTING.md had listed as not seen.

## 13. The config GUI (2026-12-24 to 27)

Step 6 of section 6, in the repository `nf-skyline-dia-ms-config-gui`, on its `main` and **not
released**: `20955d5` (the work), `323cedf` (the wizard no longer writes a key of its own,
`quant_input_format`, into the file; a bug the released v0.1.11 has too) and `ac90810` (a
warning, below). Section 13 of that repository's `CLAUDE.md` has the design.

Against the list of section 4, all of it was done:

- The schema of this branch, copied by hand. A "Modifications" section and a wizard screen: a
  picker over a copy of the table (without Osprey's column), `modifications.max_variable`,
  `diann.site_scoring`.
- Rules that restate `check_modifications()` and `check_modification_options_in_strings()`,
  with their gates. The checks of a Skyline template of the user's are not there and cannot be.
- `modifications.fixed` is written into every file, `[]` included, never `null`.
- The two option strings the GUI always writes hold no modification option; its own copy of
  the `carafe.cli_options` default is gone.
- A configuration or saved draft made before the change is converted when it is loaded: the
  three Carafe parameters, `--unimod4` and `-fixMod` are taken out, what they asked for is
  carried over, and each change is said.
- Osprey is hidden: not offered as a search engine, its parameters not surfaced.
- No change to the workflow diagram.

Decisions of the maintainer on the way:

- `modifications.fixed` is always written. That is also what tells a new file from an old one.
- An old `diann.fasta_digest_params` without `--unimod4` (section 4: "ask") is asked about by
  a blocking question on the fixed-modification field, the same for a loaded file and for a
  saved draft.
- The wizard has a Modifications screen.
- The old Carafe modification switches in a configuration that sets no Carafe input are
  dropped with a note, not converted: Carafe did not run, so they asked for nothing.
- 2026-12-27: no code for configurations that are written by hand in an obsolete or wrong way
  and differ from the old defaults (a `-maxVar=N` spelled with `=`,
  `modifications.fixed = ''`, the question asked of a hand-written new file). What the old
  defaults give must work, and does.
- 2026-12-27: a warning in the GUI when site scoring is on, a variable modification is chosen
  and the DIA-NN image is a 1.x version, which is where everyone is who ticks a modification
  and changes nothing else. It blocks nothing.

How it was checked against this branch (`9c83e7c`), which nothing does automatically: the GUI's
files were given to stub runs of a copy of the branch. 56 files for chosen settings (22 valid
ones completed, 26 refused ones were stopped with the message of the matching rule, four files
of v0.1.11 were stopped as they were and completed after a load and a write by the new GUI);
120 configurations from a seeded random generator, built in a browser, with no disagreement in
either direction; and this branch's own `test-modifications-*.config` files loaded into the
form. Three independent reviews in a browser followed the work; the last found no major
issue. Nothing in it called for a change to the workflow.

Where the GUI and the workflow differ, by decision or by necessity:

- The checks of a Skyline template of the user's are not mirrored.
- A configuration that sets `carafe.cli_options` and no Carafe input: here Carafe does not run
  and the string is not checked; the GUI reads any `carafe.*` line as "Carafe on", asks for
  the input and reports a refused option in the string.
- The GUI's site scoring warning also covers the DIA-NN search that makes Carafe's training
  data with another search engine, where the same holds; the line this workflow prints at
  startup is for a DIA-NN search only.
- A list given as one text (`modifications.variable = 'Oxidation@M'`) stops a run here; the
  GUI wraps it into a list when it loads the file, with a note.

Seen in the workflow during that work, and not changed:

- One stub run in several hundred died on the Nextflow fault of audit item R80
  (`Index N out of bounds`, in `concat`); the same file completed in three more runs.
- When the schema check fails (`modifications.max_variable = 6`), nf-schema first prints a
  warning that lists every parameter as an invalid input value, and only then the error.
- With `search_engine = 'cascadia'` and a Carafe input, Carafe's DIA-NN steps still run.

The pull request and Nextflow 24 (2026-12-27). Pull request 49 takes this branch into
`osprey`. It was the first run of GitHub's CI on this work, and it failed: the positive
stub-run matrix, every config on every Nextflow version, had 324 jobs with the 25 positive
configs added here, and GitHub starts at most 256 jobs from one matrix and none from a larger
one (audit item R93). The maintainer decided to drop Nextflow 24 from the supported versions:
the matrices have 25.10.4 and 26.04.6, `nextflowVersion` is `'!>=25.10.0'`, and the local
suite script refuses a matrix that is too large. The run after that change passed, all 388
jobs, 216 of them positive, and the branch was merged into `osprey` the same day.

Order of release: this branch reaches `main` first, the GUI is released after it. The new GUI
no longer writes `--unimod4` into `diann.fasta_digest_params`, and on `main` as it is today
that string is where the option comes from, so a GUI released early would have DIA-NN predict
libraries without carbamidomethylated cysteine.
