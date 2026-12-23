# Global PTM parameters: feasibility research

Research only (2026-12-21 and 22, branch `ptm-params`, cut from `osprey` so that all four search
engines are present). No workflow code was changed. The question: can the workflow take one set of
parameters, in one syntax, for post-translational modifications ("phospho on S, T, Y", "oxidized
M") and translate it for every search program and for Skyline?

The evidence is in the test cache, `nf-skyline-dia-ms-test/ptm-dev/`: one folder and one `README.md`
per program (`diann/`, `carafe/`, `osprey/`, `encyclopedia/`, `cascadia/`, `skyline/`), `syntax/`
for prior art, and `e2e/` for the real workflow runs described below. Each README says for every
claim whether it was run, read in source, or read in documentation. "Checked here" below means
checked a second time for this summary; everything else is from those reports.

## Answer

**Feasible for a closed list of modifications; not feasible for "any modification".**

- Three of the programs predict a library (DIA-NN, Carafe, Osprey) and each can only predict for
  a short built-in list. The lists overlap on six modifications: carbamidomethyl C, oxidation M,
  phospho S/T/Y, GlyGly K, deamidation N/Q, and acetylation of the protein N-terminus (the last
  with reservations, below).
- EncyclopeDIA and Cascadia take no modification setting at all. For EncyclopeDIA the library
  decides; for Cascadia the trained model decides.
- Skyline is the reason to do this. Today a modified peptide that a search finds is dropped from
  the document with no message unless the user has made a template of their own. Skyline can be
  given the modifications on the command line of the one step that builds the document.

## What was proven by real workflow runs

Data: three phospho-enriched HeLa runs (PRIDE PXD014525, Q Exactive HF-X, 15 min gradient;
`nf-skyline-dia-ms-test/data/phospho/`), the quarter-size human FASTA, the workflow as it is on
this branch. The modifications were given the only way a user can give them today: in
`diann.fasta_digest_params` or `osprey.library_params`, plus a Skyline template with the
modifications added. Configs: `ptm-dev/e2e/configs/`; outputs: `out/ptm-*`.

| Run | Variable modifications | Precursors in the library given to Skyline | Phospho | In the Skyline document | Phosphopeptides also found by the data's authors |
|---|---|---|---|---|---|
| DIA-NN 1.8.1 | oxidation, phospho, at most 2 | 4,018 | 3,647 | 4,018 (all) | 1,629 of 2,229 |
| DIA-NN 2.3.0 | the same | 4,448 | 4,074 | 4,448 (all) | 1,749 of 2,450 |
| DIA-NN 2.3.0, options also in the search steps | the same | 3,626 | 3,266 | 3,626 (all) | 1,742 of 2,439 |
| Osprey 26.1.1.348 | oxidation, phospho, at most 1 | 2,990 | 2,789 | 2,990 (all) | 1,436 of 1,791 |
| Carafe 2.2.0 library, DIA-NN 1.8.1 search | oxidation, phospho, at most 1 | 4,348 | 4,014 | 4,012 | 1,808 of 2,803 |
| DIA-NN 2.3.0 with the **default** template | oxidation, phospho, at most 2 | 4,448 | 4,074 | **343, none modified** | |

- The authors' Spectronaut analysis has 2,527 phosphopeptide sequences in these runs that these
  settings could find (in the quarter FASTA, 8 to 30 residues, charge 2 or 3). It is a second
  opinion, not ground truth.
- The Carafe row loses 336 precursors in Skyline because Carafe's default digest (charge 2 to 4,
  7 to 35 residues) is wider than the default template's. That mismatch exists today and has
  nothing to do with modifications.
- Row 3 against row 2: with the `--var-mod` options repeated in `diann.search_params`, DIA-NN 2.3.0
  scores each site. It reported 20% fewer phospho precursors but the same number of distinct
  phosphopeptide sequences (2,439 against 2,450); what went were mostly extra positional isomers
  (groups with more than one isomer: 208 of 3,050 against 640 of 3,291).
- The last row is today's behaviour for any user who adds modification options and keeps the
  default template: the search works, 92% of its result never reaches the document, and no log
  says so.

## What each program can do

| Program | How it is told | Set of modifications | Where in the workflow |
|---|---|---|---|
| DIA-NN 1.8.1, 2.3.0 | `--var-mod UniMod:21,79.966331,STY`, `--fixed-mod`, `--var-mods N`; sites are residues, `n` (peptide N-terminus), `*n` (protein N-terminus) | The digest takes anything. The predictor knows only carbamidomethyl C, oxidation M, N-terminal acetyl, phospho S/T/Y, GlyGly K, deamidation N/Q | Library prediction (`DIANN_BUILD_LIB`, also used for Carafe's training search). Search steps need nothing; in 2.x the options there switch on site scoring |
| Carafe 2.2.0 | `-fixMod`, `-varMod` with numbers from its table, `-maxVar`, `-mode phosphorylation` | Closed: carbamidomethyl C, oxidation M, deamidation N/Q, acetyl protein N-terminus, acetyl K, phospho S/T/Y, GlyGly K | The `CARAFE` step; its training search must match |
| Osprey 26.1.1.348 | `--fix-mod`, `--var-mod` with numbers, `--max-var`, `--clip-n-m` | Closed: the same as Carafe plus pyro-Glu from N-terminal E or Q | The three prediction steps only (`osprey.library_params`); the search steps refuse the options |
| EncyclopeDIA 2.12.30, 3.0.0 | Not at all. `-fixed` is in the help but is never read; there is no `-variable` | Whatever the library holds | Nowhere. Only what makes the library (Carafe, or the user) |
| Cascadia 0.0.8 | Not at all | Fixed by the model: carbamidomethyl C always; oxidation M, deamidation N/Q and four N-terminal modifications always searched; nothing else, so no phospho | Nowhere |
| Skyline (SkylineCmd 26.1.1.120) | `--pep-add-mod="Phospho (ST)"`, `--pep-add-mod-variable`, `--pep-max-variable-mods` | Closed on the command line: Skyline's 1,956 UniMod names. An arbitrary mass needs a template | `SKYLINE_ADD_LIB` only |

Which modification each can honour (yes = run and seen):

| Modification | DIA-NN prediction | Carafe | Osprey | Skyline command line |
|---|---|---|---|---|
| Carbamidomethyl C, fixed | yes | yes | yes | yes |
| Oxidation M | yes | yes | yes | yes |
| Phospho S, T, Y | yes | yes | yes | yes, as two names: `Phospho (ST)`, `Phospho (Y)` |
| GlyGly K | yes | yes (not in a training search) | yes | yes, as `GG (K)` |
| Deamidated N, Q | yes | yes | yes (retention time from a fallback model) | yes |
| Acetyl, protein N-terminus | yes (`*n`) | yes, DIA-NN format only | variable only; those targets get no paired decoy | any peptide N-terminus; see below |
| Acetyl K | no | yes | yes | yes |
| Methyl, dimethyl, trimethyl K/R | no | no | no | yes |
| Gln to pyro-Glu, N-terminal Q | no (cannot be limited to the N-terminus) | no | yes | yes |
| Arbitrary mass | no | awkward, and its consumers mishandle the name | no | template only |

"No" for DIA-NN's predictor is not harmless: 1.8.1 drops those peptides with one warning, and 2.3.0
predicts them as if unmodified, both with exit status 0.

## What the translation would be

For a request "fixed carbamidomethyl C; variable oxidation M and phospho S/T/Y; at most 2":

| Program | Options |
|---|---|
| DIA-NN | `--unimod4 --var-mod UniMod:35,15.994915,M --var-mod UniMod:21,79.966331,STY --var-mods 2` in the prediction step. Entries of one modification must be merged into one option: a second option with the same name is ignored without a message |
| Carafe | `-fixMod 1 -varMod 2,7,8,9 -maxVar 2 -mode phosphorylation`, and the same modifications in the DIA-NN search that makes its training data |
| Osprey | `--fix-mod 1 --var-mod 2,7,8,9 --max-var 2` in `osprey.library_params` |
| EncyclopeDIA | nothing; it searches what the library holds |
| Cascadia | nothing; a startup check against the model's list |
| Skyline | `--pep-add-mod="Oxidation (M)" --pep-add-mod="Phospho (ST)" --pep-add-mod="Phospho (Y)" --pep-max-variable-mods=2` in `SKYLINE_ADD_LIB` |

The workflow would hold one table, keyed by UniMod id and site, with each program's spelling, and
would stop at startup when the chosen program cannot do what was asked. Every program's failure
for an unsupported modification is either silent or comes after the search.

## Limits a parameter cannot remove

1. **No site localization reaches Skyline.** In every run above 16 to 27% of the
   phosphopeptide/charge groups are in the library as more than one positional isomer, each a
   separate peptide in the document. Some are real; nothing tells which. DIA-NN 2.x can score sites, which cut the groups with
   several isomers from 19% to 7% (row 3 of the first table); 1.8.1, Osprey and EncyclopeDIA cannot. In an EncyclopeDIA search 179 of 282 phospho
   precursors had the retention time of an isomer, 129 of them the identical intensity.
2. **Cost.** On the quarter FASTA, DIA-NN's library goes from 0.58 million precursors to 0.78
   (oxidation), 2.1 / 4.3 / 7.1 (phospho, at most 1 / 2 / 3) and 5.1 (both, at most 2). Osprey:
   1.2 to 4.2 million and 5 to 13 GB of memory for phospho at most 1. First-pass DIA-NN search
   per file: 60 s and 1.2 GB to 300 s and 4 to 7 GB. Unmodified identifications fall 2 to 5%.
3. **Protein N-terminal acetylation is weak everywhere.** It mostly sits on residue 2 after the
   initiator methionine is removed. Skyline cannot make those peptides from a FASTA (it has no
   methionine excision; this is why `--met-excision` is not in the DIA-NN default), it applies
   `Acetyl (N-term)` to any peptide N-terminus, and it loses a peptide that has both the acetyl
   and an oxidized first methionine.
4. **EncyclopeDIA and Cascadia can only be checked, not steered.** With EncyclopeDIA and a
   library of the user's, the parameter could at most compare the library with the request.
5. **A user's own library** (`spectral_library`) is searched as it is by every program. The
   parameter would still be needed for Skyline.
6. **Two modifications of the same nominal mass** (acetyl and trimethyl K, both `K[+42.0]` in a
   `.blib`) are confused by Skyline unless BlibBuild is given `-H`; the workflow does not give
   it. Not an issue inside the six-modification list.
7. **Skyline's reports write whole-number masses** (`S[+80]`, `M[+16]`) in the column the
   quantity tables and the QC report read. Fine for the six; ambiguous for the pair in item 6.

## Syntax

Prior art (details and sources in `ptm-dev/syntax/README.md`): nf-core/quantms uses OpenMS names,
one residue per name, and has had real defects where sites or positions were lost on the way to
DIA-NN; SearchGUI keeps a full record per modification and one translator per engine that stops
on what an engine cannot do; AlphaPeptDeep (the ancestor of Carafe's and Osprey's predictors)
writes `Phospho@S`; Skyline, MaxQuant and UniMod write `Phospho (ST)`-style names that differ
from each other (`GG (K)` against `GlyGly (K)`). Only the UniMod id is the same everywhere.

Two candidates:

```groovy
// A. name@sites
modifications.fixed        = ['Carbamidomethyl@C']
modifications.variable     = ['Oxidation@M', 'Phospho@STY']
modifications.max_variable = 2

// B. names from a fixed list, as most biologists write them
modifications.fixed        = ['Carbamidomethyl (C)']
modifications.variable     = ['Oxidation (M)', 'Phospho (STY)']
modifications.max_variable = 2
```

With a closed list the two differ little: either is a list of strings checked against a table.
A leaves room for sites to be chosen (`Phospho@ST`) and for a later open form (`UNIMOD:34@K`);
B looks like Skyline's and MaxQuant's names without being either list.

## Decisions to make

1. The list for a first version. The six that every predicting program has, or fewer (protein
   N-terminal acetyl is the doubtful one), or more with per-program refusals (acetyl K works
   with Carafe and Osprey but not with DIA-NN's own prediction).
2. The syntax (A, B or another).
3. What an unsupported request does. Recommended: stop at startup, naming the program and its
   list.
4. What becomes of the settings that exist: `carafe.include_phosphorylation`,
   `carafe.include_oxidized_methionine`, `carafe.max_mod_option`, modification options written
   into `diann.fasta_digest_params` or `osprey.library_params`, and a user's Skyline template
   that already has modifications (adding the same modification under another name doubles every
   site).
5. The default. Today it differs by program: DIA-NN and Osprey none, Carafe oxidized M (see
   below), Cascadia its whole list, Skyline's template none.
6. Site localization: accept isomers as they come, or use DIA-NN 2.x's scoring where there is
   one, or leave it for later.
7. Whether the workflow's memory requests hold for a modified library. The evidence disagrees:
   in the Osprey research scoring peaked at 2.75 times the size of a 1.8 GB library file; in
   the real run here it peaked at 10.2 GB with a 6.7 GB library, inside the 16 GB the workflow
   asked for. A task that runs out is retried with more.

## Defects found on the way

None is fixed. They are in `AUDIT-2026-04-14.md` as R81 to R89, with what was and was not checked.

1. **Skyline drops modified peptides without a message** with the default template (run, last
   row of the first table).
2. **Carafe's default library contains oxidized methionine** although
   `carafe.include_oxidized_methionine` is false: the workflow then passes no `-varMod`, and
   Carafe's own default is oxidation with at most one per peptide. Checked here: in
   `out/local-carafe-gpu`, 2.6 of 10.1 million library lines carry `UniMod:35`. The entries are
   searched and, with the default template, dropped.
3. **`carafe.include_phosphorylation` fails on phospho-enriched data.** The training search is
   given no modification, found 0 precursors at 1% FDR in an enriched run, and Carafe stopped
   with `Unrecognized Column: 'File.Name'` (`out/ptm-carafe-phos`). With the modifications also
   in `diann.fasta_digest_params` the same run completed (`out/ptm-carafe-phos-trainmods`). On
   unenriched data the switch runs, but Carafe trains on unmodified peptides only.
4. **Cascadia** (reported by the Cascadia research; items a and the formula in b were checked
   here by reading `fix_scan_numbers.py`, the rest was not):
   a. every prediction with an N-terminal modification is deleted before BlibBuild;
   b. library spectra are assigned by `int(scan / 3)`, which the research found gives the right
      spectrum to 12 of 149 rows (21 precursors in the document against 118 with the right ones);
   c. Cascadia's score multiplies in extra factors for each modified residue, so almost no
      modified prediction passes the 0.8 threshold;
   d. Cascadia downloads a UniMod file from the internet after inference.
5. **EncyclopeDIA's library converters turn an unknown modification name into mass zero**
   silently (the workflow checks for this in the Carafe conversion only), and its `.blib`
   converter turns trimethyl K into acetyl K.
6. **The default msconvert demultiplexing stops on the phospho test files** ("Number of
   demultiplexing windows changed"); their windows overlap by 1 m/z and are not staggered, so
   demultiplexing is the wrong setting for them, but the message does not say so.
