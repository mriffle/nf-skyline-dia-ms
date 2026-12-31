# Precursor charges and digestion as central settings: plan

Written on 2026-12-30 on branch `central-settings` (made from `osprey` at `865ccea`). It is the plan
for cases 1 to 5 of `CENTRAL-SETTINGS.md`, which go into the same release as Osprey (maintainer,
2026-12-30). **Steps 2 to 7 of section 8 are done** (2026-12-30 and 31): the parameters reach every program, what cannot be done
stops the run, default results have not changed, and with other settings every program and the document agree. What is left is the merge and the release. The maintainer accepted the
suggestions of section 4 the same day. It was then checked again, reviewed by an independent reviewer and made simpler;
[section 10](#10-evidence) ends with what changed. The work goes on at step 8 of section 8.

Contents: [in short](#1-in-short) · [what the programs do](#2-what-the-programs-really-do) ·
[parameters and defaults](#3-the-parameters-and-their-defaults) · [decisions](#4-decisions-2026-12-30) ·
[implementation](#5-implementation) · [testing](#6-testing) · [config GUI](#7-the-config-gui) ·
[order of work](#8-order-of-work) · [limits](#9-what-this-version-will-not-do) · [evidence](#10-evidence)

## 1. In short

- Six parameters say which peptides to look for: enzyme, missed cleavages, shortest and longest
  peptide, lowest and highest precursor charge.
- The workflow gives them to every program that needs them: DIA-NN's library prediction, Carafe, the
  DIA-NN search that trains Carafe, Osprey's library prediction, EncyclopeDIA (the enzyme only) and Skyline (all but the
  two lengths, which it would not apply).
- The same options written into a program's option string stop the run, as the modification
  options do now. Nothing converts an old configuration: users are told to make a new one.
- **The defaults are today's.** DIA-NN, Osprey, EncyclopeDIA, Cascadia and no-search runs give the
  same results as before. Only a run with a Carafe library changes, because Carafe's defaults are
  the ones that disagree with the rest.
- The defaults are written out in `resources/pipeline.config`, and a test keeps every copy of them
  the same.

## 2. What the programs really do

Read in source where there is source, and **run** in every case. DIA-NN is not open source (the last
public code calls itself 1.7.12), so for DIA-NN only behaviour counts: everything said about it
here was measured, on 1.8.1, 2.2.0 and 2.3.0 separately.

**The digest test.** 128 proteins, eight of them made up to hold every awkward case (KP, KK, a site at
either end, U, X, B and Z), were digested by every program for nine enzymes at 0, 1 and 2 missed
cleavages, and for other lengths and charges. Each list of precursors was compared with a reference
digest written from the cleavage rules alone.

| Program | Runs | Result |
|---|---|---|
| DIA-NN 1.8.1, 2.2.0, 2.3.0 | 35 each | **exactly the reference**, but for the limits below |
| Skyline 26.1.1.120 | 33 | **exactly the reference** |
| Carafe 2.2.0 | 33 | **exactly the reference** with one rule added, for X, B and Z (below) |
| Osprey 26.1.2.361 | 33 | the same digest as Carafe; a few precursors are left out afterwards, each for one of two known reasons (3 of 9,141 with the defaults) |

So one set of settings can be translated for all of them, and "they agree" can be tested exactly.

- **The rule for X, B and Z.** To Carafe and Osprey such a letter is every residue it can stand for (X any,
  B = D or N, Z = E or Q). `K` before an X is not cut, because the X could be a proline; after an X there is a
  cut, because it could be a K. DIA-NN and Skyline take the letter as it is. With this rule in the
  reference all 33 Carafe runs agree without an exception.
- **What Osprey leaves out.** (1) A peptide for which it can make no acceptable decoy, at every charge:
  `EEEEEEEK` reversed is itself. Its log counts them. (2) A precursor when it or its decoy has fewer than two
  predicted fragments: with `--lf-min-n-frag 0` exactly these come back. In all 33 runs nothing is left
  unexplained, and nothing is ever extra.

**The same comparison on real predicted libraries** (quarter human FASTA, the default settings, m/z range of
each program):

| Library | Expected | In it | Missing | Extra | Why missing |
|---|---|---|---|---|---|
| DIA-NN 1.8.1 | 581,508 | 581,508 | 0 | 0 | |
| Carafe 2.2.0, tuned | 399,382 | 398,950 | 432 (0.1%) | 0 | all 432 have fewer than two usable fragments in Carafe's own prediction (`-lf_min_n_frag 2`), and every precursor with two or more is in the library |
| Osprey 26.1.2.361 | 582,002 | 581,951 | 51 | 0 | 37 are of the 23 peptides without an acceptable decoy, 14 have too few fragments; its log has the same 23 and 14 |

A predicted library is therefore never larger than the reference, and may be smaller by these two kinds only.

**What else was found, and what it means for the design**

| Finding | How known | Consequence |
|---|---|---|
| DIA-NN never predicts charge 5 or higher. It accepts the option and says nothing | run, all three versions | the highest charge that can be asked for is 4, for every program |
| DIA-NN 1.8.1 predicts no peptide shorter than 7. Versions 2.2.0 and 2.3.0 predict 5 and 6 | run | the shortest length that can be asked for is 7, for every program |
| **DIA-NN's search steps ignore every one of these options**: reports byte-identical with right, wrong and no options, for a trypsin and a Lys-C library | run, 1.8.1 and 2.3.0 | the options go to library prediction only; refuse them in `diann.search_params` |
| **Skyline ignores its length limits when a library picks the peptides**, as in the default template (`pick="library"`; also `either`). It applies them with `filter` and `both`. Charge, enzyme and missed cleavages always remove peptides | source and run | no peptide is lost for its length; and where nothing is predicted, the two length parameters have **no effect** |
| Skyline takes 0 to 9 missed cleavages, a longest peptide of 5 to 200, charges 1 to 80 | source | wider than the limits of section 3 |
| Skyline's `GluC` cuts after D and E. Carafe's and Osprey's Glu-C cuts after E only. Skyline calls that rule `Staph protease` | source and run | translate by rule, not by name |
| Of an option given twice Carafe uses the first | run | the workflow's options go first |
| Carafe takes the m/z range from the training file | source and run | not part of this |
| Cascadia tries charges 2, 3 and 4. `fix_scan_numbers.py` divides by 3 because of it | source | **never pass Cascadia's `-c`**: spectra would be assigned to the wrong peptides |
| Cascadia cannot be told a length either, and its peptides of 7 residues are in the document today | run | the length parameters have no effect with Cascadia |
| EncyclopeDIA's `-enzyme` is used for one thing, the count of missed cleavages that is one of the scoring features of the per-file search. Its decoys, its library conversions and its combine step do not use it | source; run: 6,956 peptides, 6,948 with the wrong enzyme | pass it; it matters little |
| Of an option given twice EncyclopeDIA uses the last | source | refuse `-enzyme` in the user's strings |
| No program but Skyline drops anything **for these settings** after prediction | run | Skyline is where agreement must be proved |

## 3. The parameters and their defaults

```groovy
digestion.enzyme           = 'trypsin'   // cuts after K and R, not before P
digestion.missed_cleavages = 1
digestion.min_length       = 8           // residues
digestion.max_length       = 30
precursors.min_charge      = 2
precursors.max_charge      = 3
```

`digestion.enzyme` is one of: `trypsin`, `trypsin/p`, `lys-c`, `lys-c/p`, `lys-n`, `arg-c`, `asp-n`,
`glu-c` (after E only), `chymotrypsin` (after F, W, Y and L, not before P). `/p` means that it also cuts
before proline. All nine passed the digest test in all four programs.

**The values that are allowed** (maintainer, 2026-12-30) are those that every program can do, so that no check has to depend
on which program predicts. Inside them every program and DIA-NN version gives the reference digest, for all nine enzymes at 5
missed cleavages, 7 to 50 residues and charge 1 to 4 (run by the second reviewer), but for what Osprey leaves out
(section 2): 16 to 87 precursors of 13,103 to 111,736. The schema holds the limits.

| | From | To |
|---|---|---|
| `digestion.missed_cleavages` | 0 | 5 |
| `digestion.min_length`, `digestion.max_length` | 7 | 50 |
| `precursors.min_charge`, `precursors.max_charge` | 1 | 4 |

**What each parameter reaches, by what makes the library:**

| Library made by | Enzyme, missed cleavages, charges | Lengths |
|---|---|---|
| DIA-NN, Carafe or Osprey | the prediction, and Skyline (and the enzyme EncyclopeDIA, when it searches a Carafe library) | the prediction |
| the user, or Cascadia | Skyline only (and the enzyme EncyclopeDIA, when it searches) | **nothing**: a peptide of any length that is found is in the document |

The last cell has one exception: a Skyline template of the user's that picks peptides by filter
applies its own length limits, which are then checked to be those of the parameters.

### The defaults before and after

| | DIA-NN | Osprey | Carafe | Skyline (default template) |
|---|---|---|---|---|
| Enzyme | trypsin → same | trypsin → same | trypsin/p → **trypsin** | trypsin → same |
| Missed cleavages | 1 → same | 1 → same | 1 → same | 1 → same |
| Length | 8 to 30 → same | 8 to 30 → same | 7 to 35 → **8 to 30** | 8 to 40 → not touched, **no effect** |
| Charge | 2 to 3 → same | 2 to 3 → same | 2 to 4 → **2 to 3** | 2, 3 → same |
| First methionine removed | no → same | no → same | yes → **no** | cannot |

For DIA-NN and Osprey the workflow will write **the same option string, character for character**, as
today's default. Skyline is given the enzyme, the missed cleavages and the charges, and not the lengths, which
it would not apply. With the defaults that changes nothing at all: SkylineCmd says "Document unchanged", and
the document and the number of entries in its audit log are the same as without the options (run on a real library; with the
lengths there would be one more entry in the audit log of every document).

### What changes for a Carafe run

Five real runs of today's code, with nothing changed but the option strings (three Exploris files,
quarter human FASTA, DIA-NN 1.8.1):

| Run | Found by the search | In the document | Lost | Of those in the document, 7 residues | Library file |
|---|---|---|---|---|---|
| Carafe, today's defaults | 12,153 | 11,160 | **993** | 528 | 872 MB |
| **Carafe, the common defaults (8 to 30)** | 10,754 | 10,754 | **0** | 0 | 534 MB |
| Carafe, common defaults but 7 to 35 | 11,104 | 11,104 | 0 | 529 | 549 MB |
| **DIA-NN, today's and the common defaults** | 10,019 | 10,019 | 0 | 0 | |
| DIA-NN, 7 to 35 | 10,376 | 10,376 | 0 | 534 | |

- With the common defaults a Carafe run loses nothing any more, and finds **more** peptides of 8 to 30
  residues (10,754 against 10,625). It no longer finds those of 7, about 530, and 7 longer than 30.
  In all, 3.6% fewer precursors in the document, and 1,424 proteins against 1,427.
- Making 7 the common default would spare Carafe users that, and would change **every** DIA-NN and
  Osprey run instead (3.6% more precursors here). That is further from today.
- Whoever wants them sets `digestion.min_length = 7`, once, for every program.
- Carafe repeats itself: two separate runs of the common defaults, in different lanes, gave a byte-identical library. (This said
  that two runs differ by 1 to 2% because of the training. The 11,160 here and the 10,972 of 2026-12-22 are not of the same
  settings: DIA-NN's search for the training data was given fixed mass accuracies and a scan window there, and other CPUs and memory.)

### In `resources/pipeline.config`

The six go into the example configuration as **live lines, not comments**, beside the
modifications (whose three lines become live as well, with their defaults):

```groovy
    // Which peptides to look for. Stated once here: the workflow gives these to the program
    // that predicts the spectral library (DIA-NN, Carafe or Osprey), to EncyclopeDIA and to
    // Skyline, so that a peptide that is found is also in the Skyline document.
    // These are the workflow's defaults.
    digestion.enzyme           = 'trypsin'   // also: 'trypsin/p', 'lys-c', 'arg-c', 'glu-c', ... (see the docs)
    digestion.missed_cleavages = 1
    digestion.min_length       = 8           // shortest peptide, in residues
    digestion.max_length       = 30          // longest peptide
    precursors.min_charge      = 2
    precursors.max_charge      = 3           // up to 4
```

`nextflow.config` has the same values, for a run that does not set them. A test compares all copies
(section 6, layer 1). A configuration made from the example then holds its values, and a later
change of the defaults will not reach it. That is what "explicit" means, and it is good for
repeating an analysis.

## 4. Decisions (2026-12-30)

Suggested with this plan and accepted by the maintainer.

| # | Question | Decision |
|---|---|---|
| 1 | The default values, and with them the change for Carafe runs (section 3) | trypsin, 1, 8 to 30, 2 to 3 |
| 2 | A Skyline template of the user's whose enzyme, missed cleavages or charges are not those of the parameters | **stop before the first task** (a template on Panorama: as soon as it is downloaded), and print the lines that would make the two agree. If the template has something the parameters cannot express, see "On 2" |
| 3 | A spectral library of the user's | nothing is predicted; the parameters go to Skyline, and the enzyme also to EncyclopeDIA when it does the search. (Discussed again and confirmed by the maintainer the same day; the first version said Skyline only) |
| 4 | Removal of the first methionine | no parameter. Taken out of Carafe's default. Still possible for DIA-NN, Carafe and Osprey, in their option strings (the maintainer wants it kept possible, not least because Skyline can be skipped). When a document will be made there is a warning that Skyline will drop those peptides |
| 5 | The names | `digestion.*` and `precursors.*` |
| 6 | Configurations made before this change, by hand or with the GUI | not supported: they are not converted, by the workflow or by the GUI. An option that has become a parameter stops the run with a message; users are told to make a new configuration. A compatibility problem is only worth solving when it is serious, meets many users **and** the solution is simple (maintainer, after the review) |

**On 1.** Why 8 and not 7: only because it is what DIA-NN's and Osprey's prediction and the default
template have today, so that those runs do not change and layer 4 of the tests can prove it. There is no
scientific reason, and the one given in the comments of `nextflow.config` and in the docs (Skyline would
drop shorter peptides) is wrong for the default template: **correct those texts.** Going to 7 is a possible
change of its own later (about 3.5% more precursors in the runs of section 3). Not tested for it: Osprey,
and the share of false matches.

**On 2.** `CENTRAL-SETTINGS.md` first suggested that the parameters always win. With live defaults in
every configuration that is dangerous: someone with a Lys-C template and a library of their own would
have the template silently changed to trypsin, and lose nearly everything. To let the template win
would bring back two places for one setting. To stop is safe, and costs the user one edit. A template
that agrees passes, and is not changed.

A template can have what no value of the parameters expresses: semi-tryptic digestion, one of Skyline's other
enzymes, `exclude_ragged_ends`, charges with a gap (2 and 4), more than 5 missed cleavages, a charge above 4, or, where it
picks by filter, lengths outside 7 to 50. Then no edit could make the two agree. **When nothing is predicted** (a library of
the user's), that setting of the template is used as it is, with a warning (confirmed by the maintainer): the user made
template and library for each other, and it works today. When a program predicts
the library, or with Cascadia, the run stops, and the message says that the template cannot be used. Each setting is
judged by itself: a semi-tryptic template with charges 2 to 4 is still stopped for its charges if
`precursors.max_charge` is 3.

**On 3.** With the default template and the default values this is exactly today's behaviour. It also
gives something new: a Lys-C or a charge-4 library no longer needs a template made by hand.
What it does not give is a limit on length: Skyline does not apply one there, and the workflow does not
filter a library. So a length that is not the default gets a **warning** in such a run, and the docs say it.
Nor does anything compare the library with the parameters: a charge-4 library with the default charges still
loses its charge-4 precursors in the document without a message, as today. The docs say that too.

## 5. Implementation

### One table and its translators: `modules/digestion.nf` (new, functions only)

- `enzyme_table()`: one row per enzyme with its rule (cuts after, cuts before, not before), and each
  program's spelling: DIA-NN's `--cut` value, the number for Carafe and Osprey, Skyline's name,
  EncyclopeDIA's name or none. The parser, the messages, the translators and the check of a
  template all come from it.
- `diann_digestion_options()`, `carafe_digestion_options()`, `osprey_digestion_options()`,
  `encyclopedia_digestion_options()`, `skyline_digestion_args()`.
- `check_digestion()`: the startup check. `digestion_report()`: the lines for the log and
  `nextflow_run_details.txt` (without single quotes, as in `modification_report()`: that file is written through single quotes,
  and DIA-NN's `--cut` value has them). They give the six values and what each program is told, so a Carafe user who
  changed nothing sees the new settings there.
- `check_template_digestion()`: the check of a template of the user's (below).
- What makes the library is already answered by `modification_library_source()`.
- **Which file includes which.** `digestion.nf` includes from `modifications.nf`, never the other way round: two
  modules that include each other end in a `StackOverflowError` (run, 25.10.4 and 26.04.6). So the functions
  that join a program's whole option string (digestion, the user's string, modifications) live in
  `digestion.nf`, and `diann_digest_params_with_modifications()` moves there from `modifications.nf` (as `diann_library_options()`).

### What each part is given

| Part | Given |
|---|---|
| `DIANN_BUILD_LIB` | the generated options, then `diann.fasta_digest_params` (default now empty), then the modification options. With the defaults the string is today's |
| `DIANN_BUILD_LIB` for Carafe's training | the same generated options |
| DIA-NN search steps | nothing: they ignore it |
| `CARAFE` | the generated options **before** `carafe.cli_options`, which loses `-enzyme`, `-miss_c`, `-clip_n_m`, `-minLength`, `-maxLength`, `-min_pep_charge` and `-max_pep_charge` from its default |
| Osprey's three prediction steps | the generated options, then `osprey.library_params` (default now empty). With the defaults the string is today's |
| `ENCYCLOPEDIA_SEARCH_FILE`, whatever made the library | after the user's string (which `resources/pipeline.config` sets to null: the word "null" must not get in): `-enzyme`, only for an enzyme that is not trypsin and that EncyclopeDIA has under the same rule: `trypsin/p`, `lys-c`, `lys-n`, `arg-c`. (Its `Glu-C`, `Asp-N` and `Chymotrypsin` are other rules, and it has no `lys-c/p`: it is told nothing for those, and the startup lines say so.) The command of a trypsin run does not change. (Corrected in step 3: a null string was never written as the word `null`. It stopped the run before any task: "A process input channel evaluates to null", on 25.10.4 and 26.04.6, so an EncyclopeDIA run that starts from `resources/pipeline.config` could not run. Now a null is an empty string, in the combine step too) |
| `ENCYCLOPEDIA_CREATE_ELIB`, the EncyclopeDIA conversions | nothing: they do not use it (but no null either) |
| Cascadia | nothing. Skyline leaves out its predictions with another charge or more missed cleavages, as today, but none for its length. (Its FASTA is made of its own peptides, so the enzyme only decides how many missed cleavages one has) |
| `SKYLINE_ADD_LIB` | with the default template: enzyme, missed cleavages and charges, in the call that imports the FASTA. With a template of the user's: nothing, because it was checked |

### Startup stops (`check_digestion()`)

The schema holds the ranges of section 3 and the names of the enzymes. The option strings are checked first, by their own
function (below). `check_digestion()` then lists every problem with the values in one message:

| Stop | When |
|---|---|
| one of the six is null (nf-schema lets a null through) | always. The message says to remove the line, which gives the default |
| a lowest value above its highest | always |
| `--semi` in `diann.fasta_digest_params` (added after the review, 2026-12-31) | DIA-NN predicts the library and a document will be made |
| `-I2L` in `carafe.cli_options`, `--i2l` in `osprey.library_params` (added 2026-12-31): every I becomes L, and Skyline kept 5,302 of 10,017 precursors | that program predicts the library and a document will be made |

The first two do not depend on the search engine. It is not called in `msconvert_only` mode, as `check_modifications()` is not.
Cascadia always tries charges 2 to 4 and peptides of up to 30 residues; asking for more finds no more, and the docs say so.

The strings are `diann.fasta_digest_params`, `diann.search_params`, `carafe.cli_options`,
`osprey.library_params`, `encyclopedia.quant.params` and `encyclopedia.chromatogram.params` (only `-enzyme` in
the last two). They are checked by the function that refuses the modification options today
(`check_modification_options_in_strings()`, now `check_shared_options_in_strings()`): its table gets the new options and the two EncyclopeDIA strings,
and its message a text that fits both. It already reads each program's spellings, and Osprey's camel case is refused as an
unknown option. Osprey's two other strings refuse these options already, but `check_osprey_params()` tells the user to put them
in `osprey.library_params`: that text changes to name the parameters.

The message names the options found and the parameter each has become, for example `--max-pr-charge`:
`precursors.max_charge`. **It does not work out values.** An option string replaces the whole default, so what an old one
left out came from the program's own default (DIA-NN: charges 1 to 4, 7 to 30 residues), and lines made from only
what is written would change the search without a word. Instead the message says that a configuration from before
this version should be made again, with the GUI or from `resources/pipeline.config`, and that every one of the six
that is not set has the workflow's default. If several strings hold such options the user meets them one after
another, as with the modification options now.

Warnings:

- `--met-excision`, `-clip_n_m` or `--clip-n-m` in an option string, only when a document will be made (not with
  `skyline.skip`): Skyline will drop those peptides. They are still in the search program's own results;
- a length that is not the default in a run where nothing is predicted (a library of the user's, Cascadia):
  it has no effect. With a template of the user's this warning comes from the check of the template, which knows
  whether the template applies its lengths. A running workflow does not know which of its values are defaults, so `digestion.nf` has a copy
  of the two default lengths, and of the limits for the check of a template; layer 1 compares both.

### A template of the user's: `check_template_digestion()`

It runs only when `skyline.template_file` is set and a document will be made. It reads the settings from
the template and compares

- the enzyme **by its rule**: Skyline's `cut`, `no_cut`, `sense` (and the pair of them for each terminus, where an enzyme
  has both) **and `semi`**: `Trypsin (semi)` has trypsin's rule and is not trypsin;
- the missed cleavages and the charges;
- `exclude_ragged_ends`, which stands beside the missed cleavages: Skyline applies it in the digest, also when a library picks
  the peptides, and 7,372 of 10,019 precursors were left in the document with it (run by the reviewer). The parameters cannot
  express it, so it is treated like `semi`;
- the lengths, only if the template applies them (`pick` is `filter` or `both`).

**It is not a process.** It is a function, called where the template is resolved (`subworkflows/get_input_files.nf`):

- a local template, or one given as a URL: called while the workflow is being built, like the other startup checks, so
  before any task can start;
- a template that a task downloads from Panorama: in a `map` on that task's output, which is how the workflow makes its
  other checks inside channels (SPECIFICATION.md, "Checks inside channels"; it asks `run_is_aborted()` first).

A process would have to wait its turn: the `standard` profile runs one task at a time (`executor.queueSize = 1`), and in
the reviewer's four stub runs it was the first task twice, the 7th and the 11th. A prototype of the function was run
on 25.10.4 and 26.04.6 with 24 raw files and one task at a time: with a template that differs no task was
submitted, in every run, both ways of calling it; one that agrees passed, a local one and one given as a URL. It needs no image.

It opens the ZIP and reads the block `<settings_summary>`, with which a `.sky` file starts, so the size of the document
does not matter. (In a template that holds results the `.skyd` may come first in the ZIP and is read through.) If the block
cannot be read, for whatever reason (not a ZIP, no `.sky`, an exception), the run goes on with a warning: `SKYLINE_ADD_LIB` has its own message for a
ZIP that is not a template. The function must be written without loops and without `finally`, which 26.04.6
does not compile. Prototype: `central-settings-dev/template-check/`.

### Everything that lands with it

- `nextflow.config`, `nextflow_schema.json`, `resources/pipeline.config`, and the copy of Carafe's
  default in `main.nf`.
- Docs: a page "Peptides and charges" (`docs/source/digestion.rst`) with the table of enzymes and of
  what each program can do; `workflow_parameters.rst`; the passages in `diann_design.rst` and
  `osprey.rst` that tell users to match the template by hand; that configurations from before this version
  should be made again, and what differs for Carafe; the limits of section 9 that a user can meet.
- `SPECIFICATION.md`, `TESTING.md`; the audit: R91 closed, the planned enhancement on digest
  parameters done.
- Stub configs, CI.

**What a resumed run repeats**: `CARAFE` and what follows it; the Skyline steps. DIA-NN and Osprey
prediction keep their task hash against the `osprey` branch, because their string is unchanged.

## 6. Testing

What must be true at the end:

- **A.** Default runs with DIA-NN, Osprey, EncyclopeDIA, Cascadia, no search and PDC give the results
  of the commit before.
- **B.** For any allowed setting, every program that **predicts** works with the same set of peptides and
  charges, but for the two kinds of precursor that have no usable prediction (section 2).
- **C.** With a predicted library and the default Skyline template, everything that is found is in the document. (A template of
  the user's can have other limits that leave peptides out, as today: its own `min_ion_count`, the most peptides per protein.) (Today that is so for
  DIA-NN, 10,019 of 10,019, and Osprey, 7,822 of 7,822.)
  Skyline also leaves out a precursor with fewer than 3 fragments in the library (`min_ion_count` of the default template),
  and the predictors may give 2. Inside the limits none was lost for it (of 5,185 found at charge 1 to 4 and 7 to 50 residues,
  the fewest fragments were 3; only peptides of 5 and 6 residues had 2). It is the first thing to look at if layer 5
  finds a loss.
- **D.** What a program cannot do stops the run before anything is computed.
- **E.** Every copy of the defaults is the same.

### Layer 1. The defaults (E), in CI, seconds

`check-carafe-defaults.py` becomes `check-defaults.py`. It fails unless:

- the six values (and the three of `modifications.*`) are the same in `nextflow.config`, the schema,
  `resources/pipeline.config` (as live lines) and the docs;
- **the default Skyline template itself has them**: it opens `template.sky.zip` and compares enzyme,
  missed cleavages and charges, and that the library picks the peptides;
- no default option string holds an option that the workflow refuses. This one is switched on in step 3 of
  section 8, together with the change that empties the strings: until then they hold those options.

### Layer 2. The digest (B), run before every release and after any change of an image

The digest test of section 2 goes into the repository (`test-resources/real-runs/digest-test/`), with
one important change: **the options come from the workflow's own translators**, not from a list in the
test. Otherwise it would test a copy. For every enzyme, 0 to 2 missed cleavages, and the limits of
length and charge, in every program and DIA-NN version: the precursors must be **exactly** those of
the reference digest. The options go through a shell, as in a task, so that the quotes are tested
as well (`'*K'`, `'K*,R*,!*P'`).

| Program | What must hold |
|---|---|
| DIA-NN, each version; Skyline | nothing missing, nothing extra, for peptides of the twenty residues. Peptides that hold another letter are counted and not compared |
| Carafe | the same, with the rule for X, B and Z in the reference |
| Osprey | the same rule; nothing extra; a missing precursor must come back with `--lf-min-n-frag 0`, or its peptide must be missing at every charge there too, and those peptides may not be more than its log counts as "no acceptable decoy". Anything else fails |

Cases to add to the ones there are: charge 3 only for every program (only DIA-NN has it), and the corners of what section 3
allows, for every enzyme: charge 1 to 4 with 7 to 50 residues at 5 missed cleavages. About fifteen minutes in all.

### Layer 3. Stub runs (A, D), in CI

New cases go into existing configs where they fit. The expectations check the text of every command (the stubs of `CARAFE` and
`ENCYCLOPEDIA_SEARCH_FILE` first have to write the options they are given into their log):

- defaults: DIA-NN's and Osprey's strings are today's, character for character;
- **`resources/pipeline.config` itself**, with only its paths replaced: every program must be given
  the same options as in a run without it;
- all six parameters away from their defaults, once for each library source (DIA-NN 1.8.1 and 2,
  Carafe with DIA-NN and with EncyclopeDIA, Osprey with and without training files, a library of the
  user's, no search, Cascadia), with the value in every command that needs it and in none that must not have it;
- negative cases: each stop of section 5, a null, every refused option in every spelling;
- a template of the user's: one that agrees, one that differs (the run must stop with **no task run**, with one task at a
  time), and one that the parameters cannot express, once with a library of the user's (a warning) and once with a predicted
  one (a stop). `check_template_digestion()` itself is tested on saved templates by a small pipeline of its own,
  as `join_or_fail()` is: every enzyme of Skyline's list, `semi`, charges with a gap, each value of `pick`;
- the warning for a length that has no effect, with a library of the user's and with Cascadia, and that it
  is not printed with the defaults;
- first methionine removal in each of the three option strings reaches its program; the warning is printed
  when a document is made, and not with `skyline.skip`.

Then small faults are put into the new code at random, as was done for the stub suite on 2026-12-29.
Each must be caught by layer 1, 2 or 3; one that is not gets a test.

### Layer 4. Real runs that must not change (A)

Each against the commit before, with `compare-runs.sh`:

| Run | Must be |
|---|---|
| `local`, `local + diann-2.3.0 + metadata + minimize`, `pdc`, `gpf` | `MATCH`; predicted library byte-identical |
| `local + osprey`, `+ carafe-raw`, `+ library-blib` | the predicted library has the same precursors; the result within Osprey's own variation (it does not repeat exactly) |
| `local + encyclopedia`, `local + library-blib`, `local + no-search`, `cascadia` | `MATCH` |
| `phospho` with DIA-NN and with Osprey | the same, so that the modifications still work |

### Layer 5. Real runs that must change, and how (B, C)

A new script, `check-digestion.py <case>`, reads a finished run and checks, precursor by precursor:

1. every precursor of the **predicted** library is in the reference digest for the requested settings, within
   the program's m/z range: no exception. The other way round: DIA-NN, none may be missing; Carafe, a missing
   one must have fewer than two usable fragments in Carafe's own prediction, which is in the task's directory;
   Osprey, a missing one must come back when the library is predicted again with `--lf-min-n-frag 0`, or be one of the peptides
   its log counts as without an acceptable decoy, as in layer 2 (the number of dropped precursors in the log is only a lower
   bound: it leaves out a pair of which neither side has enough fragments);
2. every precursor of the library given to Skyline is in the document (**nothing lost**);
3. nothing in the document is outside the settings (the lengths only when the library was predicted);
4. the quantity table has the same precursors as the document.

| Settings | Runs |
|---|---|
| Defaults | Carafe with DIA-NN 1.8.1, DIA-NN 2.3.0 and EncyclopeDIA. For Carafe also the counts of section 3 |
| Charge 2 to 4 | DIA-NN 1.8.1 and 2.3.0, Carafe, Osprey |
| Charge 3 only; missed cleavages 0 and 2; length 7 to 35 | DIA-NN 2.3.0, Osprey |
| The limits: charge 1 to 4, 7 to 50 residues, 2 missed cleavages | Carafe with DIA-NN 1.8.1, Osprey (5 missed cleavages are in layer 2 only: the library would be very large) |
| `trypsin/p`; `lys-c` | DIA-NN 1.8.1 and 2.3.0, Carafe, Osprey, on the same tryptic files. Lys-C finds fewer (about half here), but whatever it finds must follow the rule and be in the document |
| `lys-c` with `GG@K`; `Acetyl@Protein_N-term` | DIA-NN, Osprey: digestion together with modifications |

One EncyclopeDIA run with `trypsin/p`, to see its option in the real command and in its log. One Carafe run with the entrapment FASTA before and after, to see that the share of false matches does
not rise. Bruker (`bruker-pdc + diann-2.3.0`) once with the defaults.

### Layer 6. The user's own template and library (C, D)

- Templates: one that agrees (passes, and the document is unchanged); one that differs in the enzyme, in
  the charges, in the missed cleavages (stops before any task, and the lines it prints, pasted into the
  configuration, make it pass); an enzyme under another name with the same rule (passes); one that picks by filter;
  a semi-tryptic one with a library of the user's (warns, and the document is today's); one on Panorama Public;
  `.sky.zip` files from other Skyline versions.
- Libraries (`.blib`, `.dlib`, `.tsv`, DIA-NN 2 `.parquet`) with charge 4 and long peptides: with the
  defaults exactly today's document, and with `precursors.max_charge = 4` the charge-4 precursors too. With
  `digestion.max_length = 20` the warning, and the same document.

### Layer 7. Review and CI

An independent review of the code and of the tests, repeated until one finds no major issue, as for
the modifications. Then a pull request, so that the whole suite runs on GitHub on both Nextflow versions.

### When something does not match

It is explained before anything goes on: by which program, for which precursor, and why. "Close enough" is
accepted only where a program is known not to repeat itself (Osprey; Carafe does repeat itself), and then the
variation is measured with two runs of the same code.

## 7. The config GUI

The GUI must be ready before the workflow reaches `main`. It needs:

- the six fields, in a section of their own and in the wizard, with their defaults **always written**
  into the file, as in `pipeline.config`;
- `diann.fasta_digest_params` and `carafe.cli_options` no longer always written, now that they hold
  only extras;
- the rules of `check_digestion()`, restated, with the stops for `--semi`, `-I2L` and `--i2l`; the text of the Osprey rule that sends these options to `osprey.library_params`; and
  no more note about an empty `osprey.library_params` on upload (`osprey-empty-option-string`), because empty is the default now;
- **no conversion of old files or saved drafts** (decision 6). An option string that holds one of these options is an
  error on its field, by the same rule as in the workflow, and says that the file is from an older version and
  should be made again. Nothing is dropped or changed silently, because the string stays in the field as it was. (The
  conversion of the modification options, which exists already, stays as it is);
- tests: unit tests, a comparison with stub runs on random settings (as for the modifications and
  Osprey), one file written by v0.1.11, which must show the errors, and a review in the browser.

## 8. Order of work

1. Section 4 is confirmed (done, 2026-12-30).
2. The table and the translators, proved with layer 2 before anything uses them; the six parameters in
   `nextflow.config`, the schema, `resources/pipeline.config` and the parameter table of the docs, with
   layer 1. After this step the parameters exist and do nothing yet, so it is not a state to release or merge.
   **Done, 2026-12-30.** Digest test: 44 cases in each of the six programs and versions, nothing missing and nothing extra
   but the 525 of 584,587 that Osprey leaves out for its two known reasons; three mistakes put into the translators were all
   caught. Defaults: 36 single changes to the copies, all caught. EncyclopeDIA's names were compared with its source only
   (run in step 3: it takes `Trypsin/p`, `Lys-N` and `Arg-C` as it took `Trypsin` and `Lys-C`, and stops on a name it does not know).
3. The startup check, the wiring into each program and the emptied default strings (in one change, with the
   last check of layer 1), the template check. Layer 3 as it goes.
   **Done, 2026-12-30.** Whole stub suite: 330 jobs, none failed. Of 65 small mistakes put into the new code 62 were caught; one more has a
   test now, one was in a condition that was taken out, and one changes nothing (an unreadable template is reported either way). The digest
   test was run again and passes. What a stub cannot show: that the real script of `SKYLINE_ADD_LIB` has the three options (layer 4 did), and
   a template on Panorama that needs a login (its stub is an empty file: the warning shows that it is looked at).
4. Layer 4. **Stop here and report**: this is the proof that default results do not change.
   **Done, 2026-12-31** (`central-settings-dev/layer4/`). All 13 scenarios of section 6, against `66a384e`. In all of them every command of every task
   is the same but that of `SKYLINE_ADD_LIB`, which has its three new options. `MATCH` for the four DIA-NN runs, `phospho` with DIA-NN,
   EncyclopeDIA, a `.blib`, no search, Cascadia and Osprey with a `.blib`; DIA-NN's predicted libraries are byte-identical. The three runs in
   which Osprey predicts have identical predicted libraries (every spectrum, for the two on `local`) and search results that differ by 0.4 to 1.7%
   of the precursors, because Osprey does not repeat its scoring (pwiz #5147): one scoring step of the old run, repeated ten times, gave three
   different results. The old runs resumed with the new code take every Osprey task from the cache and are then a `MATCH` as well.
5. Layers 5 and 6. Docs, specification, audit.
   **Done, 2026-12-31** (`central-settings-dev/layer5/` and `layer6/`). Layer 5: 30 runs with a predicted library, and one with a `.blib` and EncyclopeDIA for its option, checked with `check-digestion.py`; in none is there a precursor that the
   settings do not allow, a missing one without a checked reason, or one that was found and is not in the document. A default Carafe run gives the
   numbers of section 3 exactly (10,754 found, none lost). Entrapment with Carafe: 1.43% before, 1.18% after, and 1.11% against 1.18% in the
   same range of peptides (83, 60 and 59 false ones counted, so no difference). Bruker with the defaults: `MATCH`. Layer 6: a template that agrees, one with its
   enzyme under another name, one that picks by library and filter, a semi-tryptic one with a library of the user's (`MATCH` with the commit before), one on
   Panorama Public; libraries as `.blib` (with the defaults and with another length a `MATCH` with the commit before), `.dlib`, `.tsv` and `.parquet`,
   with charge 4 and 7 to 35 residues. Templates of 30 Skyline versions, 2.5 to 25.1, are read as an XML parser of its own reads them. Not run: a template on
   Panorama that needs a login. One run had to be repeated because GitHub could not be reached (R19); one Skyline import hung and was retried (R111).
6. Independent review.
   **Done, 2026-12-31** (`central-settings-dev/review-step6/` and `review-step6b/`). The first reviewer found one major issue: with `--semi` DIA-NN 2.3.0
   predicts semi-specific peptides, which Skyline drops (3,059 of 8,339). It stops the run now, and so do `-I2L` and `--i2l` (section 5). The second, new
   reviewer found no major issue. The minor findings of both are worked in. Left as they are: a value written `2.0` passes the schema and stops SkylineCmd
   after the search; no warning about lengths with `skyline.skip` and a template; a few rare options that add peptides (DIA-NN's `--mutate-fasta`, Osprey's
   `--entrapment`); a wrong EncyclopeDIA name for `trypsin/p`, `lys-n` or `arg-c` would only be seen in a real run. `check-digestion.py` was shown to fail on
   16 planted mistakes and one real bad run; for Osprey it had to be made stricter first, and the ten Osprey runs of layer 5 pass that too.
7. The GUI, and its review.
   **Done, 2026-12-31**, on the GUI's branch `osprey` (section 15 of its `CLAUDE.md`): a "Peptides and charges" section and wizard screen, eleven rules, two of
   them warnings. Checked against this workflow with files the GUI wrote, given to stub runs (157 settings and 240 random configurations built in a browser,
   90 of them by the reviewer: no disagreement), and by an independent reviewer, who found no major issue. Not possible there: the comparison with a Skyline template of the user's.
8. Merge `central-settings` into `osprey`; pull request; CI. Then the release as planned: the Osprey image,
   the workflow, the GUI.

Nothing is committed, pushed, merged or released without the maintainer's word.

## 9. What this version will not do

- Semi-specific digestion. To be explored after this release as a parameter for the whole workflow (maintainer, 2026-12-31): case 13 of
  `CENTRAL-SETTINGS.md`. DIA-NN 2.3.0 can do it (`--semi`), and until then that option stops the run when a document will be made.
- Enzymes outside the list, non-specific digestion, two enzymes together. This takes something
  away: until now any rule could be written into DIA-NN's `--cut`, and any enzyme number into Carafe's and
  Osprey's strings. Accepted by the maintainer for this version (2026-12-30). One more single enzyme is a row of the table and a
  digest test, if every program has its rule.
- Charge 5 and higher, and peptides of 5 and 6 residues, although Osprey, Carafe and DIA-NN 2 could predict some of them: left
  out to keep the code simple (maintainer, 2026-12-30). A library of the user's that has them needs a Skyline template of the
  user's (section 4, "On 2").
- A list of charges with a gap in it (the predictors take a range). A template of the user's may have one, and any
  other enzyme of Skyline's, with a library of the user's (section 4, "On 2").
- Convert configurations made before this change (section 4, decision 6).
- Make Osprey's decoys right for `lys-n` and `asp-n`. Osprey reverses all but the last residue, whatever the enzyme,
  so a peptide that starts with K gets a decoy that does not: none of 1,071 did. What that does to the share of false
  matches is not known; the docs say so where the enzymes are listed.
- Peptides from a protein start without its methionine in the Skyline document.
- A limit on peptide length where nothing is predicted (a library of the user's, Cascadia).
- Bring the programs together next to an X, B or Z in the FASTA: Carafe and Osprey can predict a peptide there
  that Skyline does not make. There was none in the human FASTA of section 2.
- The precursor m/z range, ion mobility, FDR and the other cases of `CENTRAL-SETTINGS.md`.
- Say how good a predicted library is for an enzyme other than trypsin. The digest is proved; the
  predictions for such peptides are the programs' business. We have no real data from another enzyme.
  One public data set would be a good addition, if there is a suitable one (not looked for yet).
- DIA-NN newer than 2.3.0 has not been tested (audit item R40). Layer 2 is what to run when it is.

## 10. Evidence

In the test cache, `nf-skyline-dia-ms-test/central-settings-dev/` (its `README.md` says how to repeat
each): `digest/` (the digest test, all lists of precursors), `search-flags/` (DIA-NN's search steps),
`encyclopedia-enzyme/`, `defaults/` with `loss.py` (the five real runs, `out/cs-*`), `skyline-probe/`.

Source read: Skyline at `bb3c999` (`Enzyme.cs`, `PeptideGroup.cs`, `SrmSettings.cs`,
`TransitionSettings.cs`), Carafe 2.2.0 (`DBGear.java`, `AIGear.java`), Osprey at `289621b`
(`CarafeSharp.Proteome`: `Digester.cs`, `Enzyme.cs`, `EnzymeTable.cs`), EncyclopeDIA 2.12.30, Cascadia
as in its image, and DIA-NN 1.7.12 for ideas of what to test only.

**Not known yet**: how any of this does on real data from an enzyme other than trypsin. Known since layers 5 and 6: templates of other Skyline
versions are written in the same way; and DIA-NN, which with `GG@K` does not cut after a modified lysine (`--no-cut-after-mod`), counts that
lysine as a missed cleavage (none of 166,858 GG precursors of a Lys-C library had more than allowed), so Skyline takes them.

**What changed since the plan was accepted** (all on 2026-12-30; the older text is in git, `30bf80a`):

- Checked again: the length parameters have no effect where nothing is predicted; EncyclopeDIA is told the enzyme; every
  difference between the programs and the reference digest has a named reason (`digest/result-ambiguous.txt`,
  `real-libraries/`).
- After the first review: old configurations are not converted (`omitted-options/` shows what a conversion would have changed
  silently); a template that the parameters cannot express is used with a library of the user's; the check of a template is a
  function and not a process (`template-check/`); Skyline is not given the lengths (`skyline-defaults/`); which module
  includes which. The reviewer signed off after a second round.
- After that, to keep the code simple: charge 1 to 4 and 7 to 50 residues for every program (`digest/result-narrow-limits.txt`).
  With it went the narrowed settings of Carafe's training search, four stops that depended on the program, and their tests.
- A second, independent reviewer signed off on that version (`72dfa02`) with no major issue. Its minor points are worked in; one
  makes the plan simpler still: the two stops for Cascadia are gone.
