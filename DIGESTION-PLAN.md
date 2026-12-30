# Precursor charges and digestion as central settings: plan

Written on 2026-12-30 on branch `central-settings` (made from `osprey` at `865ccea`). It is the plan
for cases 1 to 5 of `CENTRAL-SETTINGS.md`, which go into the same release as Osprey (maintainer,
2026-12-30). **No workflow code has been changed yet.** The maintainer accepted the
suggestions of section 4 the same day, so the work can start at step 2 of section 8. Later that day
five points were found wrong or unclear, checked with new runs, and corrected here; what they were is at
the end of [section 10](#10-evidence).

Contents: [in short](#1-in-short) · [what the programs do](#2-what-the-programs-really-do) ·
[parameters and defaults](#3-the-parameters-and-their-defaults) · [decisions](#4-decisions-2026-12-30) ·
[implementation](#5-implementation) · [testing](#6-testing) · [config GUI](#7-the-config-gui) ·
[order of work](#8-order-of-work) · [limits](#9-what-this-version-will-not-do) · [evidence](#10-evidence)

## 1. In short

- Six parameters say which peptides to look for: enzyme, missed cleavages, shortest and longest
  peptide, lowest and highest precursor charge.
- The workflow gives them to every program that needs them: DIA-NN's library prediction, Carafe, the
  DIA-NN search that trains Carafe, Osprey's library prediction, EncyclopeDIA and Skyline.
- The same options written into a program's option string stop the run, as the modification
  options do now.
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
| DIA-NN never predicts charge 5 or higher. It accepts the option and says nothing | run, all three versions | stop at startup, when DIA-NN predicts |
| DIA-NN 1.8.1 predicts no peptide shorter than 7. Versions 2.2.0 and 2.3.0 predict 5 and 6 | run | stop at startup, when DIA-NN 1.x predicts |
| From a library that it is **given**, DIA-NN does search charge 5 and peptides of 5 and 6 residues: from a Carafe library 1.8.1 found 9 and 75 of them, 2.3.0 found 6 and 33 | run, both versions | the two limits are of its prediction, not of its search |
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

**The values that are allowed** (accepted by the maintainer, 2026-12-30) are the ones the digest test covered. The schema holds these; what a program
of the run cannot do is stopped on top of them (section 5).

| | From | To |
|---|---|---|
| `digestion.missed_cleavages` | 0 | 5 |
| `digestion.min_length`, `digestion.max_length` | 5 | 50 |
| `precursors.min_charge`, `precursors.max_charge` | 1 | 6 |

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
| Length | 8 to 30 → same | 8 to 30 → same | 7 to 35 → **8 to 30** | 8 to 40 → 8 to 30, **no effect** |
| Charge | 2 to 3 → same | 2 to 3 → same | 2 to 4 → **2 to 3** | 2, 3 → same |
| First methionine removed | no → same | no → same | yes → **no** | cannot |

For DIA-NN and Osprey the workflow will write **the same option string, character for character**, as
today's default. For Skyline, the defaults were given to SkylineCmd on a real library: the document had
the same 10,546 peptides and 11,488 precursors as without them.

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
- Two Carafe runs of the same settings differ by 1 to 2% in themselves (11,160 here, 10,972 on
  2026-12-22), because of the training.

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
    precursors.max_charge      = 3           // DIA-NN can predict up to 4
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
| 2 | A Skyline template of the user's whose enzyme, missed cleavages or charges are not those of the parameters | **stop in the first minute**, and print the lines that would make the two agree |
| 3 | A spectral library of the user's | nothing is predicted; the parameters go to Skyline, and the enzyme also to EncyclopeDIA when it does the search. (Discussed again and confirmed by the maintainer the same day; the first version said Skyline only) |
| 4 | Removal of the first methionine | no parameter. Taken out of Carafe's default. Still possible for DIA-NN, Carafe and Osprey, in their option strings (the maintainer wants it kept possible, not least because Skyline can be skipped). When a document will be made there is a warning that Skyline will drop those peptides |
| 5 | The names | `digestion.*` and `precursors.*` |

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
  `nextflow_run_details.txt`.
- What makes the library is already answered by `modification_library_source()`.

### What each part is given

| Part | Given |
|---|---|
| `DIANN_BUILD_LIB` | the generated options, then `diann.fasta_digest_params` (default now empty), then the modification options. With the defaults the string is today's |
| `DIANN_BUILD_LIB` for Carafe's training | the same settings, narrowed to what DIA-NN can predict: a highest charge above 4 becomes 4, and with DIA-NN 1.x a shortest peptide under 7 becomes 7. It only makes training data. When nothing is left (a lowest charge above 4; with 1.x a longest peptide under 7) the run stops at startup. No training search, and so none of this, with `carafe.peptide_results_file` |
| DIA-NN search steps | nothing: they ignore it |
| `CARAFE` | the generated options **before** `carafe.cli_options`, which loses `-enzyme`, `-miss_c`, `-clip_n_m`, `-minLength`, `-maxLength`, `-min_pep_charge` and `-max_pep_charge` from its default |
| Osprey's three prediction steps | the generated options, then `osprey.library_params` (default now empty). With the defaults the string is today's |
| `ENCYCLOPEDIA_SEARCH_FILE`, whatever made the library | `-enzyme`, only for an enzyme that is not trypsin and that EncyclopeDIA has under the same rule: `trypsin/p`, `lys-c`, `lys-n`, `arg-c`. (Its `Glu-C`, `Asp-N` and `Chymotrypsin` are other rules, and it has no `lys-c/p`: it is told nothing for those, and the startup lines say so.) The command of a trypsin run does not change |
| `ENCYCLOPEDIA_CREATE_ELIB`, the EncyclopeDIA conversions | nothing: they do not use it |
| Cascadia | nothing. Skyline leaves out its predictions with another charge or more missed cleavages, as today, but none for its length. (Its FASTA is made of its own peptides, so the enzyme only decides how many missed cleavages one has) |
| `SKYLINE_ADD_LIB` | with the default template: enzyme, missed cleavages, lengths and charges, in the call that imports the FASTA. With a template of the user's: nothing, because it was checked to agree |

### Startup stops (`check_digestion()`)

One message that lists every problem found. The ranges of section 3 and the names of the enzymes are in the
schema; the function has what depends on the run:

| Stop | When |
|---|---|
| a lowest value above its highest | always |
| a charge above 4 | DIA-NN predicts the library of the search |
| a lowest charge above 4 | DIA-NN predicts for Carafe's training search |
| a length under 7 | DIA-NN 1.x predicts the library of the search |
| a longest peptide under 7 | DIA-NN 1.x predicts for Carafe's training search |
| a charge outside 2 to 4, a longest peptide above 30 | Cascadia: it asks for peptides that Cascadia can never find. (Any other length that is not the default is only warned about, below: it leaves peptides in, and loses none) |
| one of these options in an option string of a program the run has | always |

The strings are `diann.fasta_digest_params`, `diann.search_params`, `carafe.cli_options`,
`osprey.library_params`, `encyclopedia.quant.params` and `encyclopedia.chromatogram.params` (only `-enzyme` in
the last two), in every spelling the program reads. (Osprey's two other strings refuse them already.) The
message shows the option, its value and **the line to write instead**, for example `--max-pr-charge 4` →
`precursors.max_charge = 4`.

The existing check for modification options moves into the same pass, so that an old configuration gets
**one** message with everything to change, not one after another.

Warnings:

- `--met-excision`, `-clip_n_m` or `--clip-n-m` in an option string, only when a document will be made (not with
  `skyline.skip`): Skyline will drop those peptides. They are still in the search program's own results;
- a length that is not the default in a run where nothing is predicted (a library of the user's, Cascadia):
  it has no effect.

### A template of the user's: `CHECK_SKYLINE_TEMPLATE` (new process)

It runs only when `skyline.template_file` is set and a document will be made. It reads the settings from
the template and compares the enzyme **by its rule**, the missed cleavages and the charges; and the
lengths only if the template applies them (`pick` is `filter` or `both`). It starts with the run, so a
mismatch does not show up after a search of many hours. It uses the ProteoWizard image, which has `unzip`
and which the run needs anyway (`ubuntu:22.04` has none); on a machine that does not have the image yet,
"the first minute" starts when it has been pulled. The shell functions go into a file of their
own, pasted into the script and tested on saved templates, as `skyline_template_modifications.sh` is.

### Everything that lands with it

- `nextflow.config`, `nextflow_schema.json`, `resources/pipeline.config`, and the copy of Carafe's
  default in `main.nf`.
- Docs: a page "Peptides and charges" (`docs/source/digestion.rst`) with the table of enzymes and of
  what each program can do; `workflow_parameters.rst`; the passages in `diann_design.rst` and
  `osprey.rst` that tell users to match the template by hand; what to do with an old configuration.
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
- **C.** With a predicted library, everything that is found is in the Skyline document. (Today that is so for
  DIA-NN, 10,019 of 10,019, and Osprey, 7,822 of 7,822.)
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

Cases to add to the ones there are: charge 3 only for every program (only DIA-NN has it), and 50 residues with
5 missed cleavages, the corner of what section 3 allows. DIA-NN's own limits stay in the test as cases that
must come out **short** (charge 5 and 6; 5 and 6 residues with 1.8.1), so that a DIA-NN that can do more
is noticed. About fifteen minutes in all.

### Layer 3. Stub runs (A, D), in CI

New cases go into existing configs where they fit. The expectations check the text of every command:

- defaults: DIA-NN's and Osprey's strings are today's, character for character;
- **`resources/pipeline.config` itself**, with only its paths replaced: every program must be given
  the same options as in a run without it;
- all six parameters away from their defaults, once for each library source (DIA-NN 1.8.1 and 2,
  Carafe with DIA-NN and with EncyclopeDIA, Osprey with and without training files, a library of the
  user's, no search, Cascadia), with the value in every command that needs it and in none that must not have it;
- negative cases: each stop of section 5, every refused option in every spelling, and a configuration
  written by GUI v0.1.11 for DIA-NN and for Carafe, which must get one message with all the changes to make;
- the narrowed training search: Carafe with DIA-NN 1.8.1, a highest charge of 5 and a shortest peptide of 6;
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
   Osprey, the missing are held to the numbers in its log (no acceptable decoy; too few fragments);
2. every precursor of the library given to Skyline is in the document (**nothing lost**);
3. nothing in the document is outside the settings (the lengths only when the library was predicted);
4. the quantity table has the same precursors as the document.

| Settings | Runs |
|---|---|
| Defaults | Carafe with DIA-NN 1.8.1, DIA-NN 2.3.0 and EncyclopeDIA. For Carafe also the counts of section 3 |
| Charge 2 to 4 | DIA-NN 1.8.1 and 2.3.0, Carafe, Osprey |
| Charge 3 only; missed cleavages 0 and 2; length 7 to 35 | DIA-NN 2.3.0, Osprey |
| Charge 2 to 5, 8 to 30 residues | Osprey |
| Charge 2 to 5, 6 to 30 residues | Carafe with DIA-NN 1.8.1, whose training search is narrowed to 2 to 4 and 7 to 30 |
| `trypsin/p`; `lys-c` | DIA-NN 1.8.1 and 2.3.0, Carafe, Osprey, on the same tryptic files. Lys-C finds fewer (about half here), but whatever it finds must follow the rule and be in the document |
| `lys-c` with `GG@K`; `Acetyl@Protein_N-term` | DIA-NN, Osprey: digestion together with modifications |

One Carafe run with the entrapment FASTA before and after, to see that the share of false matches does
not rise. Bruker (`bruker-pdc + diann-2.3.0`) once with the defaults.

### Layer 6. The user's own template and library (C, D)

- Templates: one that agrees (passes, and the document is unchanged); one that differs in the enzyme, in
  the charges, in the missed cleavages (stops within the first minute, before the search, with lines that
  work when pasted); an enzyme under another name with the same rule (passes); one that picks by filter;
  `.sky.zip` files from other Skyline versions.
- Libraries (`.blib`, `.dlib`, `.tsv`, DIA-NN 2 `.parquet`) with charge 4 and long peptides: with the
  defaults exactly today's document, and with `precursors.max_charge = 4` the charge-4 precursors too. With
  `digestion.max_length = 20` the warning, and the same document.

### Layer 7. Review and CI

An independent review of the code and of the tests, repeated until one finds no major issue, as for
the modifications. Then a pull request, so that the whole suite runs on GitHub on both Nextflow versions.

### When something does not match

It is explained before anything goes on: by which program, for which precursor, and why. "Close enough" is
accepted only where a program is known not to repeat itself (Osprey, and Carafe's training), and then the
variation is measured with two runs of the same code.

## 7. The config GUI

The GUI must be ready before the workflow reaches `main`. It needs:

- the six fields, in a section of their own and in the wizard, with their defaults **always written**
  into the file, as in `pipeline.config`;
- `diann.fasta_digest_params` and `carafe.cli_options` no longer always written, now that they hold
  only extras;
- the rules of `check_digestion()`, restated;
- **conversion of old files and drafts.** v0.1.11 writes both strings into every such file. The options in
  them become the parameters: `--max-pr-charge 4` is `precursors.max_charge = 4`. If the string is the
  old default, nothing needs to be said for DIA-NN; for Carafe a note says what is different now. If the
  DIA-NN and the Carafe string disagree, the user is asked;
- tests: unit tests, a comparison with stub runs on random settings (as for the modifications and
  Osprey), files written by v0.1.11, and a review in the browser.

## 8. Order of work

1. Section 4 is confirmed (done, 2026-12-30).
2. The table and the translators, proved with layer 2 before anything uses them; the six parameters in
   `nextflow.config`, the schema, `resources/pipeline.config` and the parameter table of the docs, with
   layer 1. After this step the parameters exist and do nothing yet, so it is not a state to release or merge.
3. The startup check, the wiring into each program and the emptied default strings (in one change, with the
   last check of layer 1), the template check. Layer 3 as it goes.
4. Layer 4. **Stop here and report**: this is the proof that default results do not change.
5. Layers 5 and 6. Docs, specification, audit.
6. Independent review.
7. The GUI, and its review.
8. Merge `central-settings` into `osprey`; pull request; CI. Then the release as planned: the Osprey image,
   the workflow, the GUI.

Nothing is committed, pushed, merged or released without the maintainer's word.

## 9. What this version will not do

- Enzymes outside the list, semi-specific or non-specific digestion, two enzymes together. This takes something
  away: until now any rule could be written into DIA-NN's `--cut`, and any enzyme number into Carafe's and
  Osprey's strings. Accepted by the maintainer for this version (2026-12-30). One more single enzyme is a row of the table and a
  digest test, if every program has its rule.
- A list of charges with a gap in it (the predictors take a range).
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

**Not known yet**: how any of this does on real data from an enzyme other than trypsin; how templates of other
Skyline versions are written; whether DIA-NN, which with `GG@K` does not cut after a modified lysine
(`--no-cut-after-mod`), then makes peptides with more missed cleavages than Skyline allows (layer 5 has that
case); whether DIA-NN finds charge 6 from a library that has it (it found none, among 106,354 in the library,
and few would be expected).

**Corrected on 2026-12-30, after the plan was accepted.** Evidence: `digest/result-ambiguous.txt`,
`real-libraries/`, `given-library/`.

| What the plan said | What is so |
|---|---|
| nothing about lengths where nothing is predicted; that Cascadia's predictions outside the settings are left out | the two length parameters have no effect there: a warning, and sections 3, 4 and 9 say it |
| "Skyline only" for a user's library in section 4, EncyclopeDIA's `-enzyme` in section 5 | section 5 holds; `-enzyme` goes to the search step only, and is refused in the two `encyclopedia.*` strings |
| no highest length or number of missed cleavages | 50 and 5, the highest tested |
| Osprey leaves out 5 of 9,143 for want of a decoy | 2 for that, 1 for too few fragments, and 2 were not its to make (they are next to an X). All differences in all runs are explained; Carafe's real library lacks 0.1% for too few fragments, which the first version of layer 5 would have reported as an error |
| Carafe's training search: the charge "held at 4" | narrowed at the top, and a stop when nothing is left; DIA-NN's limits are of its prediction only, so charge 5 and 6 are allowed with a Carafe library |
