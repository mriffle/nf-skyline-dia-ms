# Central settings: one place for a setting that several programs share

Written on 2026-12-29 on branch `central-settings`, which was made from `osprey` at `865ccea`.
This is an exploration: it says what we want, how we mean to get there, and which settings are
candidates. Parameter names in this document are sketches, but for those of cases 1 to 5, which are **built** (2026-12-31, on this branch;
`DIGESTION-PLAN.md`, and "Peptides and charges" in `SPECIFICATION.md`). The text of those cases describes the code before that.

**Decided on 2026-12-30 (maintainer): cases 1 to 5, precursor charges and digestion, come first
and go into the same release as Osprey.** Their plan is `DIGESTION-PLAN.md`. Reading the programs'
source and testing them for that plan corrected this document in one place: Skyline's peptide
length limits do not drop anything in our runs (case 4).

Contents: [purpose](#1-purpose) · [rules](#2-the-rules) · [approach](#3-how-we-approach-it) ·
[central already](#4-what-is-central-already) · [cases found](#5-cases-found) ·
[looked at, not proposed](#6-looked-at-and-not-proposed) · [open questions](#7-open-questions) ·
[order of work](#8-suggested-order-of-work) · [evidence](#9-evidence-and-what-was-not-checked)

## 1. Purpose

Some settings describe the experiment, not a program: which enzyme was used, which precursor
charges to look for, which modifications to expect. Several programs of one run need each of
them: the one that predicts the library, the one that searches, and Skyline, which makes the
document. Today the user has to give such a setting to each program separately, in that
program's own spelling, and has to know that all of them need it.

When the programs disagree, nothing stops. What one program finds and Skyline's settings do not
allow is left out of the document without a message.

So: **a setting that applies to more than one part of the workflow is stated once, as a
parameter of the workflow. The workflow knows how to configure each program from it, and makes
sure that they agree.** The user should not need to know that DIA-NN, Carafe and Skyline each
have a setting for it.

This should make the workflow easier to use and remove a kind of error that users cannot see.

It is a real problem, not a theoretical one. These audit items all have this one cause:

| Audit item | The setting | What went wrong |
|---|---|---|
| R30 | precursor charge | DIA-NN searched charge 4; Skyline dropped 2,315 of 53,843 library precursors |
| R91 | enzyme rule | Carafe cuts before proline; Skyline does not, and drops those peptides |
| R81, R82, R83 | modifications | 92% of a phospho search missing from the document; Carafe searching a modification nobody asked for (fixed by `modifications.*`) |
| R71 | gene or protein level | Skyline and the QC step read one parameter differently, and a real run stopped |
| R33 | FDR threshold | a looser `--qvalue` for DIA-NN never reaches Skyline |

And it happens with the defaults. Measured for this document (section 9): in a run with a Carafe
library and nothing else changed, **991 of the 11,963 precursors that were found (8.3%) are not in
the Skyline document.** With Skyline given the settings Carafe used, 36 are missing (0.3%).

## 2. The rules

1. **Stated once.** A setting that two or more programs need is one parameter, named for what it
   means and not for a program (`modifications.variable`, not `diann.var_mod`).
2. **The workflow translates.** It writes each program's own options. The user never writes them.
3. **Every part that needs it gets it**, Skyline included, and steps the user may not think of
   (the DIA-NN search that makes Carafe's training data).
4. **What cannot be done stops the run at startup**, with a message that names the program and
   what it can do. No silent approximation.
5. **There is no second way in.** The same option written into a program's option string
   (`diann.fasta_digest_params`, `carafe.cli_options`, `osprey.library_params`, ...) stops the run,
   with the parameter to use instead. Otherwise the two can disagree again.
6. **The defaults agree with each other** and with the default Skyline template.
7. **It is visible.** The startup log and `nextflow_run_details.txt` say what each program was given.
8. **Program-specific settings stay with their program.** A setting that only one program has
   (`diann.scan_window`), or that looks alike in two programs but means different things, is not
   made central. A wrong common setting is worse than two honest separate ones.

### Is a setting a candidate?

It is when all three are true:

- it describes the experiment, the data or the machine, not how one algorithm works;
- at least two parts of one run use it (Skyline counts as one);
- there is one right value for all of them, or the workflow can work out each one's from it.

## 3. How we approach it

`modifications.*` (December 2026, on branch `osprey`) is the model: one table, one translator per
program, one startup check (`modules/modifications.nf`; `PTM-PLAN.md`). What it taught:

- **Find out how each program behaves by running it.** Help texts were wrong or silent on several
  points (EncyclopeDIA lists `-fixed` and never reads it).
- **Which programs apply depends on what makes the library**: DIA-NN's, Carafe's or Osprey's
  predictor, or the user. `modification_library_source()` answers that and can be reused.
- **The same name can mean different things** in two programs. See the enzyme table in case 2.
- **The user's own Skyline template and own library are the hard cases**, and most of what the
  reviews found was there. Decide them first (section 7).
- **It breaks existing configurations**, because of rule 5. The config GUI
  writes `diann.fasta_digest_params` into every DIA-NN file it makes and `carafe.cli_options` into
  every file with Carafe.
- **Each change is a change to both the workflow and the config GUI.**

For each case: confirm the options with the images we ship, decide the open questions, build the
workflow side with stub configs, prove it with real runs in which the library and the document are
compared precursor by precursor, then do the GUI.

## 4. What is central already

| Setting | Parameter | Goes to |
|---|---|---|
| Modifications | `modifications.*` | DIA-NN, Carafe and its training search, Osprey, Skyline; a check for Cascadia |
| Enzyme, missed cleavages, peptide length, precursor charges | `digestion.*`, `precursors.*` | DIA-NN, Carafe and its training search, Osprey, EncyclopeDIA (enzyme), Skyline (not the lengths); a check of a Skyline template of the user's |
| Protein sequences | `fasta` | every program; `skyline.fasta`, `carafe.carafe_fasta` and `carafe.diann_fasta` can replace it on purpose |
| Demultiplexing, m/z shift | `msconvert.do_demultiplex`, `msconvert.mz_shift_ppm` | the mzML files, which every program reads |
| Gene or protein level | `skyline.group_by_gene` | Skyline and the QC report (central in effect, though named for Skyline) |

## 5. Cases found

"Effect today" is what happens with default settings unless it says otherwise.

| # | Setting | Set today in | Effect today | Strength |
|---|---|---|---|---|
| 1 | Precursor charges | DIA-NN, Carafe, Osprey, Cascadia, Skyline | Carafe and Cascadia look for 4+, Skyline drops it | **strong** |
| 2 | Enzyme | DIA-NN, Carafe, Osprey, EncyclopeDIA, Skyline | Carafe's rule differs, Skyline drops the peptides | **strong** |
| 3 | Missed cleavages | DIA-NN, Carafe, Osprey, Skyline | they agree (1), kept so by hand | **strong** |
| 4 | Peptide length | DIA-NN, Carafe, Osprey, Skyline | four settings, three different ranges; nothing is dropped for it | **strong** (stated once), no loss today |
| 5 | Removal of the first methionine | DIA-NN, Carafe, Osprey; Skyline cannot | Carafe does it, Skyline drops the peptides | **strong**, with a limit |
| 6 | Precursor m/z range | DIA-NN, Carafe, Osprey, Skyline | a third of what DIA-NN and untuned Osprey predict cannot be found | **low; measured 2026-12-31, no parameter for now** |
| 7 | Ion mobility | DIA-NN, Skyline | Skyline ignores it for Bruker data | good; may be a defect |
| 8 | FDR threshold | DIA-NN, BlibBuild, EncyclopeDIA, Osprey, Carafe | all 1%; changing one does not change the others | good |
| 9 | Mass tolerance and MS2 resolution | DIA-NN, EncyclopeDIA, Osprey, Carafe, Skyline | agree for Orbitrap data; other instruments need several changes | needs thought |
| 10 | GPU | `carafe.use_gpu`, `cascadia.use_gpu` | one fact about the machine, two parameters | easy |
| 11 | Hard links or copies | `vendor_raw_copy`, `skyline.use_hardlinks` | one fact about the storage, two parameters with opposite meaning | easy |
| 12 | Training files and filters | `carafe.*`, `osprey.training_params` | parameters named for a program that does not run | naming |
| 13 | Semi-specific digestion | DIA-NN 2.3.0; Skyline | not offered; `--semi` for DIA-NN stops the run, because Skyline would drop 37% (measured) | **good; explore after the release with Osprey** (maintainer, 2026-12-31) |

Cases 1 to 5 belong together: they say which peptides exist. They are the best place to start.

### The options today

| | DIA-NN prediction | Carafe | Osprey prediction | Skyline (default template) | SkylineCmd option |
|---|---|---|---|---|---|
| Where | `diann.fasta_digest_params` | `carafe.cli_options` | `osprey.library_params` | `skyline.template_file` | (not used by the workflow today) |
| Enzyme | `--cut 'K*,R*,!*P'` | **`-enzyme 2`: also cuts before P** | `--enzyme 1` | Trypsin, not before P | `--pep-digest-enzyme` |
| Missed cleavages | 1 | 1 | 1 | 1 | `--pep-max-missed-cleavages` |
| Length | 8 to 30 | **7 to 35** | 8 to 30 | **8 to 40** | `--pep-min-length`, `--pep-max-length` |
| Charge | 2 to 3 | **2 to 4** | 2 to 3 | 2, 3 | `--tran-precursor-ion-charges` |
| First methionine removed | no | **yes** (`-clip_n_m`) | no | cannot | none |
| Precursor m/z | DIA-NN's default | from the training file | 300 to 2000 | 50 to 1500 | `--instrument-min-mz`, `--instrument-max-mz` |

Bold marks a disagreement. The last column answers a question the audit had left open: **every one
of these but methionine removal can be given to Skyline on the command line of the step that makes
the document** (`SKYLINE_ADD_LIB`). This was run, with the image we ship.

Two things follow from the table:

- `diann.fasta_digest_params` and `osprey.library_params` hold nothing by default but settings of
  cases 1 to 4. Once those are central, **both strings are empty by default.**
- `carafe.cli_options` keeps its training options and loses seven digest and charge options (its two m/z options have no effect
  and stay).

### Case 1. Precursor charges

- DIA-NN `--min-pr-charge`, `--max-pr-charge`; Carafe `-min_pep_charge`, `-max_pep_charge`; Osprey
  `--min-pep-charge`, `--max-pep-charge`; Cascadia `-c` (highest charge; the workflow does not pass
  it, and its default is 4); Skyline a list.
- **Carafe**: 28% of its predicted library is charge 4 (178,733 of 631,603 precursors). It is
  predicted and searched, and none of it can reach the document. 478 charge-4 precursors were
  found and dropped in the run that was measured.
- **Cascadia**: 8 of 183 library entries in our test run were charge 4 and were dropped. Its `-c`
  must not be used: the script that gives its results their spectra divides by the number of
  charges Cascadia tries, which it takes to be 3 (charges 2, 3 and 4).
- **EncyclopeDIA, and any library of the user's**: the library decides which charges are searched.
  Only Skyline can be told.
- Asking for 4+ today means changing the option string of the right program **and** making a
  Skyline template. Doing only the first looks as if it worked.
- Sketch: `precursors.min_charge = 2`, `precursors.max_charge = 3`. The predictors take a range, so
  a list with a gap in it cannot be offered.

### Case 2. Enzyme

- The wrong default in Carafe is a plain mismatch: `-enzyme 2` is trypsin that also cuts before
  proline, `-enzyme 1` is trypsin as Skyline, DIA-NN and Osprey have it. In the measured run 493 of
  the 991 lost precursors have such a cut (some of them for another reason as well).
- A user with another enzyme has to change up to four settings in four notations.
- **Names are not enough.** The rules, read in the source of Skyline and of Carafe 2.2.0 (whose
  help lists only numbers 0 to 7):

  | Enzyme | DIA-NN | Carafe and Osprey number | Skyline name | Same rule? |
  |---|---|---|---|---|
  | Trypsin | `K*,R*,!*P` | 1 | `Trypsin` | yes |
  | Trypsin, also before P | `K*,R*` | 2 | `Trypsin/P` | yes |
  | Lys-C | `K*,!*P` | 7 | `LysC` | yes |
  | Lys-C, also before P | `K*` | 8 | `LysC/P` | yes |
  | Arg-C | `R*,!*P` | 3 | `ArgC` | yes |
  | Lys-N | `*K` | 9 | `LysN` | yes |
  | Asp-N | `*D` | 10 | `AspN` | yes |
  | Chymotrypsin | `F*,W*,Y*,L*,!*P` | 12 | `Chymotrypsin` | yes |
  | Glu-C | `E*` | 6: after E, also before P | `GluC`: after **D and** E, **not** before P | **no.** `Staph protease` is Skyline's name for Carafe's rule |

  All nine rows were then run in every program against an independent digest, and they agree
  (`DIGESTION-PLAN.md`, section 2). Osprey's digester is a port of Carafe's.
- The predictors were trained mostly on tryptic peptides. How good a predicted library is for
  another enzyme is a separate question.
- EncyclopeDIA's `-enzyme` feeds one of its scoring features and nothing else: with the wrong
  enzyme a test file gave 6,948 peptides in place of 6,956. Cascadia has no enzyme.
- Sketch: `digestion.enzyme = 'trypsin'`, a closed list with one table, as for modifications.

### Case 3. Missed cleavages

- All four agree today at 1. Comments in `nextflow.config` and three pages of the user docs ask the
  user to keep them so by hand.
- Raising it for one program only searches peptides that Skyline then drops.
- Sketch: `digestion.missed_cleavages = 1`.

### Case 4. Peptide length

- Predicted 8 to 30 (DIA-NN, Osprey) or 7 to 35 (Carafe); the document takes 8 to 40. Cascadia
  has a fixed limit of 30.
- **Skyline does not apply its length limits when a library picks the peptides**, which is how the
  default template is set (`pick="library"`). Its source says so, and it was run: with limits of 12
  to 15 the document still had peptides of 7 to 35. So the disagreement loses nothing today. (An
  earlier version of this document said that peptides of 7 were lost. That was wrong.)
- A template of the user's that is set to pick by filter does apply them.
- The setting still belongs here: it decides what three programs predict, in three spellings.
- Sketch: `digestion.min_length = 8`, `digestion.max_length = 30`.

### Case 5. Removal of the first methionine

- The three predictors can also make the start of a protein without its methionine. Skyline's
  digest cannot. DIA-NN's author recommends it; the workflow leaves it off for DIA-NN and Osprey
  for this reason. Carafe has it on: 36 of the 991 lost precursors.
- A parameter that turns it on cannot be honest until Skyline can hold these peptides. Until then
  the consistent setting is off everywhere, so `-clip_n_m` should leave Carafe's default.
- Worth exploring later: Skyline could be given the shortened proteins as sequences of their own.

### Case 6. Precursor m/z range

- A precursor outside the range that the instrument isolated cannot be found. Predicting it costs
  time and memory in every search step. DIA-NN's README gives the same advice: the range should
  not be wider than the method's.
- Our local test files were acquired from m/z 398.5 to 1001.5. Of the library Osprey predicts for
  them with the defaults, **365,185 of 1,163,900 entries (31%) are outside that range.** DIA-NN is
  given no range either; its share was not measured.
- Carafe takes the range from its training file by itself, and so does Osprey when it is tuned. (The
  `-min_pep_mz 300 -max_pep_mz 1800` in `carafe.cli_options` therefore has no effect.)
- The best value is in the MS files. A step that reads it is possible, but library prediction
  would then have to wait for the first file. A parameter alone is simpler.
- Skyline's limits (50 to 1500) are for precursors and fragments together, so the precursor range
  must **not** be given to it. Only DIA-NN and Osprey would get it.
- This one saves time. It does not lose anything today.

**Measured on 2026-12-31** (`central-settings-dev/mz-range/`; three Exploris files with windows from m/z 399 to 1001, a quarter of the human
proteome, default settings, and the range 398 to 1002 given in the option strings):

| | Range not given | 398 to 1002 |
|---|---|---|
| DIA-NN, precursors predicted | 581,528 | 399,805 |
| DIA-NN, prediction (1.8.1, 2.3.0) | 46 s, 45 s | 33 s, 32 s |
| DIA-NN, search of one file (1.8.1, 2.3.0) | 29 s, 40 s | 27 s, 38 s |
| DIA-NN 1.8.1, precursors found | 4,543 | the same 4,543 |
| DIA-NN 2.3.0, precursors found | 4,645 | 4,643 (4,527 in both) |
| Osprey without training files, whole run (two runs each) | 13.3 and 13.2 min | 10.4 and 10.4 min |
| Osprey, prediction | 5.9 and 5.6 min | 3.8 and 3.8 min |
| Osprey, precursors found | 7,822 and 7,873 | 8,026 and 8,026 |

- DIA-NN's `--min-pr-mz` and `--max-pr-mz` work in both versions. The range saves DIA-NN only prediction time: its search sets aside what a file did
  not measure by itself (398,827 precursors "in range" either way). So the first point above, that it costs time in every search step, does not hold for DIA-NN.
- Osprey without training files gains about a fifth of the run time and finds 2 to 3% more, which is more than its runs differ by themselves.
  Whether the additional ones are as reliable is not known (no entrapment run was made).
- Osprey with training files, the recommended way, and Carafe gain nothing: they have the range already.

**Conclusion (maintainer, 2026-12-31): low priority, no parameter for now.** Who runs Osprey without training files can write `--min-pep-mz` and
`--max-pep-mz` into `osprey.library_params` today. Look at it again if many people run Osprey in that way, or if an entrapment run shows that the
additional precursors are good. A parameter that the user has to set would be a new way to lose peptides without a message (a range that is too
narrow), so a solution should read the range from the MS files; the prediction would then have to wait for them.

### Case 7. Ion mobility

- For Bruker data DIA-NN uses ion mobility and writes it into the library. The default Skyline
  template has no ion mobility setting, and Skyline's default is then not to use the library's.
- In our real Bruker run all 23,905 library entries have a mobility value, and the document has no
  mobility filter. By Skyline's source its chromatograms are then taken over the whole mobility
  range, with whatever else is at that m/z. **The effect on the peak areas has not been measured,
  and should be first**: it may be a defect worth fixing on its own.
- `--ims-library-res=30` turns it on in SkylineCmd (run). 30 is the value in
  `resources/imputation_template.sky.zip`, a template in this repository that nothing uses.
- Whether the data has ion mobility is known from the file type, so this may need no parameter:
  the workflow could simply do it for `.d` input.

### Case 8. FDR threshold

- Where 1% is set today: `--qvalue 0.01` in `diann.search_params`; the same, fixed in the code, for
  Carafe's training search; `-fdr 0.01` in `carafe.cli_options`; `osprey.run_fdr`,
  `osprey.experiment_fdr`, `osprey.protein_fdr`; EncyclopeDIA's own default
  (`-percolatorThreshold`); and BlibBuild's own default when it makes the library for Skyline.
- A user who sets `--qvalue 0.05` gets DIA-NN's report at 5% and a document at 1% (R33).
- BlibBuild has an option for its threshold (`-c`). Whether it works for DIA-NN's files was not run.
- These are not all the same quantity: per run or per experiment, precursor or protein. Cascadia's
  `score_threshold` is a score and not an FDR. A central `fdr` should mean one of them, most
  likely the experiment-level precursor FDR of what reaches Skyline.
- Carafe's training threshold should stay its own: it chooses training data, not results.

### Case 9. Mass tolerance and MS2 resolution

- Skyline extracts at 10 ppm. EncyclopeDIA and Osprey use 10 ppm by default. Carafe uses 20 ppm for its
  training. DIA-NN is calibrated per run (10 to 20 ppm for MS2 on our Orbitrap files).
- **One number for all would be wrong.** DIA-NN's value is a guide for its own algorithm, and its
  best value depends on the library. That is rule 8.
- What is shared is the **kind of instrument**. For an ion trap (Stellar) a user has to know to set
  `osprey.resolution`, EncyclopeDIA's tolerance and its unit, in two strings, and a Skyline template
  with other analyzer settings. For timsTOF, DIA-NN's author recommends 15 ppm and Skyline stays at 10.
- Possible later: one setting for the kind of MS2 data (`high` or `unit` resolution) that picks each
  program's values. It needs test data that we do not have.

### Cases 10 and 11. Facts about the machine

- **GPU.** `carafe.use_gpu` is for Carafe and for Osprey, `cascadia.use_gpu` for Cascadia. One
  `use_gpu` would do.
- **Hard links.** `vendor_raw_copy = false` means DIA-NN gets hard links, unless told otherwise.
  `skyline.use_hardlinks = false` means Skyline gets symbolic links, unless told otherwise. Whether
  the storage allows hard links is one fact. One parameter could say it, but the two defaults
  differ, so one of them would change.
- Neither affects results. They are small, and they fit the principle.

### Case 12. Training files and filters

- With Osprey, `carafe.spectra_file` and `carafe.spectra_dir` name the files that *Osprey* learns
  from, and Carafe does not run. The names were kept to avoid a second set of parameters.
- The filters of the training are in two strings with the same values (`-cor 0.8 -n_ion_min 2
  -c_ion_min 2 -valid`, in `carafe.cli_options` and `osprey.training_params`).
- By rule 1 the files would be `library.training_files` or similar. This is only naming, and it
  changes many configurations, so it should wait for a release that breaks them anyway.

### Case 13. Semi-specific digestion

Added on 2026-12-31, when the review of cases 1 to 5 found it. **The maintainer wants it explored after the release that brings Osprey**, as one
parameter for the whole workflow, not as an option of one program.

- A peptide is semi-specific when only one of its ends was cut by the enzyme. Such peptides come from degradation and from other proteases in the sample.
- What each part can do:

  | Part | Semi-specific | Known from |
  |---|---|---|
  | DIA-NN 2.3.0, prediction | yes, `--semi` | run |
  | DIA-NN 1.8.1 and 2.2.0, prediction | no: "--semi will have no effect when digesting a FASTA, disabled" | run (reviewer) |
  | Carafe 2.2.0 | no option for it; `-enzyme 0` is no enzyme at all | help |
  | Osprey 26.1.2.361 | no option for it; `--enzyme 0` is no enzyme at all | help, source |
  | Skyline | `--pep-digest-enzyme="Trypsin (semi)"`. No other enzyme has a semi form in SkylineCmd's list; a template can have one | run |
  | EncyclopeDIA, Cascadia | not looked at | |

- **It works in Skyline**: a library of 8,339 precursors that DIA-NN 2.3.0 found with `--semi`, 3,059 of them semi-specific. Given `Trypsin`
  Skyline takes 5,280; given `Trypsin (semi)` it takes all 8,339 (`central-settings-dev/skyline-semi/`).
- Sketch: `digestion.semi = false`. True: DIA-NN 2.3.0 gets `--semi`, Skyline gets `Trypsin (semi)`, a semi-specific template of the user's agrees; any
  other program that predicts stops the run. With a library of the user's it would only tell Skyline, so it would help every search engine.
- To find out first:
  - the size: the digest FASTA (128 proteins) gives 9,148 precursors, and 173,641 with `--semi`. How long does a human proteome take, and is it usable?
  - the share of false matches with a library that much larger, with an entrapment FASTA;
  - whether newer DIA-NN versions behave like 2.3.0, and whether Carafe or Osprey can be asked for it upstream;
  - whether an allowed setting that only some programs can do is wanted. Cases 1 to 5 were limited to what every program can do, on purpose.
- Until then `--semi` in `diann.fasta_digest_params` stops the run when DIA-NN predicts and a document will be made (`check_digestion()`).
- The config GUI needs the field, and today's stop.

## 6. Looked at and not proposed

| Setting | Why not |
|---|---|
| Collision energy and instrument model for prediction | Carafe and tuned Osprey read them from the training file. Only untuned Osprey needs them. Tuning is the chosen way (maintainer, 2026-12-16) |
| Which fragments are kept (number, charge, lowest ion, m/z) | The programs differ, but nothing was lost for it: charge, enzyme rule, length and methionine explain all 991 lost precursors. Look again if a case turns up |
| Protein inference | DIA-NN, Osprey and Skyline use different algorithms. Skyline's decides the document. Rule 8 |
| Retention time window | Only Skyline's is set, by the template |
| DIA-NN's narrow-window and wide-window tolerances | Separate on purpose (`docs/source/diann_design.rst`) |
| Settings of the QC report | That code is to be replaced |

## 7. Open questions

Question 1, the release, was decided on 2026-12-30: cases 1 to 5 go out with Osprey. The questions
that concern those cases (a template or a library of the user's, the defaults, what an option string
may still hold, the names) are in `DIGESTION-PLAN.md`, section 4, with what has been learned since.
The other cases have no open question that needs an answer now.

## 8. Suggested order of work

1. **Cases 1 to 5 together** (`DIGESTION-PLAN.md`), as one group with one table and one check. They
   share the option strings, the Skyline step and the tests. This also closes R91 and a planned enhancement of the
   audit ("One set of digest parameters for every program").
2. **Case 7**: first measure what the missing mobility filter does to the areas in the Bruker run.
3. **Case 8**, after a test of BlibBuild's `-c`. Closes R33.
4. **Case 6** was measured on 2026-12-31 and is of low priority (no parameter for now).
5. **Cases 10 to 12** with whichever release breaks configurations anyway.
6. **Case 9** only when there is low-resolution test data.

**Case 13** is to be explored after the release that brings Osprey (maintainer, 2026-12-31). Its place among cases 6 to 12 is not decided.

## 9. Evidence, and what was not checked

In the test cache, `nf-skyline-dia-ms-test/central-settings-dev/` (its `README.md` says how to repeat
it): the scripts and logs of the Skyline probe, and the help texts of SkylineCmd 26.1.1.120, Carafe
2.2.0 and Osprey 26.1.2.361, taken from the images the workflow uses.

**The measured loss.** The library that a finished run handed to Skyline
(`cand2-local-carafe-gpu`: three Exploris files, a Carafe library, DIA-NN 1.8.1, default
parameters) was given to SkylineCmd twice with the options of `SKYLINE_ADD_LIB`:

| Settings given to Skyline | In the document | Lost |
|---|---|---|
| none, as today | 10,972 of 11,963 | **991 (8.3%)** |
| Trypsin/P, 7 to 35 residues, charges 2 to 4 (what Carafe used) | 11,927 of 11,963 | **36 (0.3%)**, all from methionine removal |

Why the 991 were lost: charge 4 only, 462; cut before proline only, 446; cut before proline and
also shorter than 8, 31; charge 4 and cut before proline, 16; methionine removal, 36. None is
unexplained. (Being short was not the reason for any of them: case 4.)

This shows that the cause is right and that SkylineCmd can be steered. It widens Skyline to what
Carafe did; the proposal is the other direction as well, one setting for both. No whole workflow run
was made for this document.

**Other counts**: the charge-4 share from `carafe_spectral_library.tsv` of the same run; the m/z
share from `osprey.predicted.blib` of `o361-local` (targets and decoys), with the acquired range
from Osprey's log of a tuned run on the same files; ion mobility from the library and the document
of `bruker-pdc-230`; Cascadia from `ptm-dev/cascadia/README.md`.

**Not checked**: real data from another enzyme than trypsin; the effect of the mobility filter on the
areas; BlibBuild's `-c`; how good predictions are for charge 4 or for other enzymes. (The digests of the other enzymes were
checked on 2026-12-30.)

**Found on the way, not fixed**

- Case 7: no ion mobility filter in the document of a Bruker run (audit item R109).
- `msconvert.mz_shift_ppm` does nothing with `use_vendor_raw`, because msconvert does not run, and
  no message says so (read in `main.nf`, not run). `msconvert.do_demultiplex` has a check for the
  same situation. Audit item R110.
- R91 asks whether Carafe has an enzyme that does not cut before proline: it has, `-enzyme 1`.
