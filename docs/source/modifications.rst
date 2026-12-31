===================================
Modifications
===================================

This page describes how to tell the workflow which modifications to search for: oxidized
methionine, phosphorylation, the GlyGly remnant of ubiquitin, and so on. They are stated once,
in three parameters, and the workflow writes each program's own options from them: for DIA-NN,
Carafe, Osprey and Skyline.

.. code-block:: groovy

    params {
        modifications.fixed        = ['Carbamidomethyl@C']           // the default
        modifications.variable     = ['Oxidation@M', 'Phospho@STY']  // the default is none: []
        modifications.max_variable = 2                               // the default is 1
    }

Each section says **what the workflow does**, **why**, and **what it means for you**. A number
marked *measured* is from our own runs (the programs and versions are named with it); a
statement marked *author* is from a program's own documentation. The tests are described at
the end of the page.

.. contents::
   :local:
   :depth: 1


The parameters
==============

.. list-table::
   :widths: 26 74
   :header-rows: 1

   * - Parameter
     - Description
   * - ``modifications.fixed``
     - Modifications that are on every copy of a residue. ``['Carbamidomethyl@C']``
       (carbamidomethylated cysteine, the default) or ``[]`` for none. No other fixed
       modification is supported in this version. ``null`` is refused, because it could be
       read as either: write one of the two, or leave the parameter out for the default.
   * - ``modifications.variable``
     - Modifications that are on some copies of a residue: a list of entries from the table
       below. Default: ``[]``, no variable modification.
   * - ``modifications.max_variable``
     - The most variable modifications on one peptide, all kinds together: 1 to 5. Default: 1.
       Not used without a variable modification.
   * - ``diann.site_scoring``
     - Whether DIA-NN scores where on the peptide a variable modification sits. Used only with a
       variable modification and DIA-NN 2 or later. Default: ``true``. See
       `Positional isomers and site scoring`_.

**How an entry is written.** ``<name>@<sites>``.

* The name is the modification's title in `UniMod <https://www.unimod.org>`_, written as UniMod
  writes it, capitals included: ``Oxidation``, ``Phospho``, ``Acetyl``, ``Deamidated``, ``GG``.
  ``GlyGly`` is accepted for ``GG``.
* The sites are one of: residue letters (``M``, ``STY``); ``Protein_N-term`` (the first residue
  of a protein); ``N-term:Q`` (that residue when it is the first of a peptide).
* ``'Phospho@STY'`` and ``'Phospho@S', 'Phospho@T', 'Phospho@Y'`` mean the same, and
  ``'Phospho@ST'`` is phosphorylation of serine and threonine only. The order of the entries
  does not matter.
* A modification is fixed or variable, not both: the same entry in both lists stops the run.
  To search a residue with and without a modification, leave it out of
  ``modifications.fixed`` and name it in ``modifications.variable``. That works for
  carbamidomethylated cysteine too: ``modifications.fixed = []`` with
  ``modifications.variable = ['Carbamidomethyl@C']``.
* The two lists are written in a configuration file (or a ``-params-file``), as above. They
  cannot be given as command-line options: ``--modifications.variable Oxidation@M`` hands the
  workflow a text where it needs a list, and the run stops.

**Which modifications there are.** The workflow has one table of modifications. An entry that is
not in it stops the run at startup.

.. list-table:: The modifications the workflow knows, and which program can make a library with them
   :widths: 30 8 13 13 13 13
   :header-rows: 1

   * - Entry
     - UniMod
     - DIA-NN's predictor
     - Carafe
     - Osprey's predictor
     - Cascadia's model
   * - ``Carbamidomethyl@C``
     - 4
     - yes
     - yes
     - yes
     - always
   * - ``Oxidation@M``
     - 35
     - yes
     - yes
     - yes
     - always
   * - ``Phospho@S``, ``@T``, ``@Y``
     - 21
     - yes
     - yes
     - yes
     - no
   * - ``GG@K``
     - 121
     - yes
     - yes
     - yes
     - no
   * - ``Deamidated@N``, ``@Q``
     - 7
     - yes
     - yes
     - yes
     - always
   * - ``Acetyl@Protein_N-term``
     - 1
     - yes
     - yes, for a DIA-NN search; no for an EncyclopeDIA search
     - yes
     - no
   * - ``Acetyl@K``
     - 1
     - no
     - yes
     - yes
     - no
   * - ``Gln->pyro-Glu@N-term:Q``
     - 28
     - no
     - no
     - yes
     - no
   * - ``Glu->pyro-Glu@N-term:E``
     - 27
     - no
     - no
     - yes
     - no
   * - ``Methyl@K``, ``@R``; ``Dimethyl@K``, ``@R``; ``Trimethyl@K``, ``@R``
     - 34, 36, 37
     - no
     - no
     - no
     - no

**Which column applies to your run.** It is decided by what makes the spectral library:

.. list-table::
   :widths: 46 24 30
   :header-rows: 1

   * - Your run
     - The library is made by
     - A modification must have a "yes" under
   * - ``search_engine = 'diann'``, no ``spectral_library``, no Carafe input
     - DIA-NN's predictor
     - DIA-NN's predictor
   * - a Carafe input is set (``carafe.spectra_file``, ``carafe.spectra_dir`` or a PDC one), with a
       DIA-NN or an EncyclopeDIA search, or without a search
     - Carafe
     - Carafe
   * - ``search_engine = 'osprey'``, no ``spectral_library``
     - Osprey's predictor
     - Osprey's predictor
   * - ``spectral_library`` is set, with a DIA-NN, EncyclopeDIA or Osprey search and no Carafe
       input; and a run without a search and without a Carafe input
     - you
     - nothing: every entry of the table is accepted, except trimethylation and pyro-Glu from
       glutamic acid with a ``.blib`` that DIA-NN or EncyclopeDIA searches (below)
   * - ``search_engine = 'cascadia'``
     - Cascadia's model
     - Cascadia's model ("always")

So methylation, which none of the predictors knows, can be used with a library of your own.
**Trimethylation and pyro-Glu from glutamic acid cannot be searched with a** ``.blib``
**library**, with DIA-NN or with EncyclopeDIA: the run stops at startup. A ``.blib`` writes a
mass with one decimal, and the conversion the library goes through before the search puts the
exact mass back from a list of its own. For these two it does not: trimethyl and acetyl are
written alike (``[+42.0]``) and both are read as acetyl, and pyro-Glu from glutamic acid
(``E[-18.0]``) keeps the rounded number. Such a peptide would be searched with the wrong mass
(*measured*, EncyclopeDIA 2.12.30: 24 ppm off for a trimethylated peptide, 7 ppm for one with
pyro-Glu from glutamic acid). Pyro-Glu from glutamine is converted exactly, like every other
entry of the table. Give the library as a ``.dlib`` or, for DIA-NN, as a ``.tsv`` (not a
``.dlib`` that was itself converted from a ``.blib``). Osprey reads a ``.blib`` itself and is not
affected, and neither is a run without a search.
A library that is given beside a Carafe input is not used (Carafe's library takes its place),
and Cascadia does not use one: in those runs the column is Carafe's or Cascadia's.

**Why a closed list.** Each of the three predicting programs can predict spectra only for a
short list of modifications of its own, and each fails badly when it is asked for another.
*Measured:* DIA-NN 1.8.1 leaves the peptides out of the library with one warning line; DIA-NN
2.3.0 predicts them as if they were unmodified and says nothing; Carafe 2.2.0 stops after its
training; all with nothing in the results to show it. Skyline is given a modification by name,
and only UniMod names can be given on its command line. So the workflow accepts what it knows
every program involved can do, and stops at startup, with a message that names the program and
lists what it can do, for anything else.

**What it means for you.**

* With no ``modifications.*`` parameter in your configuration the defaults apply:
  carbamidomethylated cysteine is fixed and nothing is variable. That is what a run searched
  before, with three exceptions. A Carafe library used to contain oxidized methionine and no
  longer does. Skyline is now told as well: a Skyline template of your own is given
  carbamidomethylated cysteine as a fixed modification if it does not have it. And a
  ``diann.fasta_digest_params`` that was written without ``--unimod4``, for samples that are
  not alkylated, is now given it: set ``modifications.fixed = []`` for such samples. See `What
  changed for existing configurations`_.
* A modification that is not in the table cannot be searched with these parameters. It can
  still be used in a run without them, if the library is your own and the Skyline template
  (``skyline.template_file``) is one in which you have defined the modification. DIA-NN 2 does
  not score where it sits: its site scoring is only available for the modifications of the
  table, because ``--peptidoforms`` cannot be given by hand (below).
* The parameters do not check a library of your own. They say what is in it; if it holds a
  modification that you did not name, Skyline leaves those peptides out of the document
  without a message, as it always did.


What each program is given
==========================

**What the workflow does.** For ``modifications.variable = ['Oxidation@M', 'Phospho@STY']`` and
``modifications.max_variable = 2``, with the default ``modifications.fixed``:

.. list-table::
   :widths: 30 70
   :header-rows: 1

   * - Program and step
     - Options the workflow adds
   * - DIA-NN, library prediction
     - ``--unimod4 --var-mod UniMod:35,15.994915,M --var-mod UniMod:21,79.966331,STY --var-mods 2``,
       after ``diann.fasta_digest_params``. With ``GG@K`` also ``--no-cut-after-mod UniMod:121``
       (trypsin does not cut after a lysine that carries the remnant; DIA-NN's own interface
       adds this option too).
   * - DIA-NN, every search step
     - With DIA-NN 2 and ``diann.site_scoring``: the two ``--var-mod`` options again, after
       ``diann.search_params``. Otherwise nothing.
   * - Carafe
     - ``-fixMod 1 -varMod 2,7,8,9 -maxVar 2 -mode phosphorylation``, before
       ``carafe.cli_options``. The DIA-NN search that makes Carafe's training data is given the
       modifications as well, as far as it can take them (below).
   * - Osprey, the prediction steps
     - ``--fix-mod 1 --var-mod 2,7,8,9 --max-var 2``, after ``osprey.library_params``. Osprey's
       search steps take no modification option.
   * - EncyclopeDIA
     - Nothing. EncyclopeDIA has no modification option: it searches what the library holds.
   * - Cascadia
     - Nothing. Cascadia cannot be told what to search; the request is only checked against what
       its model searches.
   * - Skyline, when the document is made
     - ``--pep-add-mod="Carbamidomethyl (C)" --pep-add-mod-variable=False``, then
       ``--pep-add-mod="Oxidation (M)"``, ``--pep-add-mod="Phospho (ST)"`` and
       ``--pep-add-mod="Phospho (Y)"``, each with ``--pep-add-mod-variable=True``.

The workflow prints these lines when a run starts, and writes them into
``nextflow_run_details.txt`` in the results.

**Why the options are the workflow's alone.** A modification that is searched and then left out
of the Skyline document is the failure these parameters exist to prevent. *Measured* (DIA-NN
2.3.0, three phosphopeptide-enriched files, oxidation and phosphorylation given to DIA-NN by
hand, the default Skyline template): the search found 4,448 precursors, 4,074 of them
phosphorylated, and the Skyline document had 343, none of them modified. No log said so. For that
reason a modification option written into one of the option strings stops the run at startup:
it would reach one program and not the others.

.. list-table::
   :widths: 30 70
   :header-rows: 1

   * - Option string
     - Options that stop the run when they are written there
   * - ``diann.fasta_digest_params``
     - ``--unimod4``, ``--fixed-mod``, ``--var-mod``, ``--unimod35``, ``--var-mods``,
       ``--monitor-mod``, ``--unimod1-var``, ``--unimod1-fixed``, ``--lib-fixed-mod``,
       ``--peptidoforms``, ``--no-peptidoforms``, ``--proteoforms``, ``--mod-no-scoring``, ``--mod``
   * - ``diann.search_params``
     - The same, except ``--mod``, which is allowed there (below)
   * - ``carafe.cli_options``
     - ``-fixMod``, ``-varMod``, ``-maxVar``, ``-mode``, ``-user_var_mods``, ``-mod2mass``
   * - ``osprey.library_params``, ``osprey.search_params``, ``osprey.training_params``
     - ``--fix-mod``, ``--var-mod``, ``--max-var``

A string is checked when the run has the program it belongs to: the two DIA-NN strings in a
DIA-NN search (``diann.fasta_digest_params`` also when Carafe makes the library, with any
search engine), ``carafe.cli_options`` when the Carafe step runs, the Osprey strings in an
Osprey search. A string of a program the run does not have is left alone.

``diann.search_params`` reaches every DIA-NN search step. A ``--var-mod`` there would switch
site scoring on whatever ``diann.site_scoring`` says, and so would ``--peptidoforms``;
``--no-peptidoforms`` switches it off (*measured*, DIA-NN 2.3.0: with that option written into
the string and ``diann.site_scoring`` left at ``true``, DIA-NN logged "Peptidoform scoring will
not be enabled automatically" while the workflow said the sites would be scored).
``--mod-no-scoring`` takes one modification out of the scoring (*measured*, DIA-NN 2.3.0: it was
no longer in the list of modifications DIA-NN says it localises), and ``--proteoforms`` puts
another scoring mode in its place, for which the workflow has no parameter.
``--monitor-mod`` is the option that left the library for Skyline without a single modified
peptide in a test with DIA-NN 1.8.1 (*measured*). ``--unimod1-var`` and ``--unimod1-fixed`` are
DIA-NN 1.8.1's own options for acetylation of the protein N-terminus, and ``--lib-fixed-mod``
changes the modifications of a library. Carafe's ``-user_var_mods`` adds a modification that
the search engine and Skyline would not know, and ``-mod2mass`` changes the mass of one of the
table. ``--mod`` only tells DIA-NN the name and mass of a modification and changes
nothing else, so it may be written into ``diann.search_params``: a library of your own with a
modification that is not in the table needs it with DIA-NN 2, which otherwise reports an
unknown modification and switches part of its scoring off (*measured*, DIA-NN 2.3.0). The
name has to be the one the library uses: that is yours to know in a DIA-NN ``.tsv``, and a
whole number (``+100``) in a ``.blib`` or ``.dlib``, which the workflow converts.

**A library of your own in the** ``.blib`` **or** ``.dlib`` **format, with DIA-NN.** The workflow
converts it to a table for DIA-NN, in which a modification is a whole number, ``K[+114]``. DIA-NN
knows only some of those numbers, so the workflow gives the modifications you asked for in
``modifications.variable`` their UniMod names in that table. *Measured* (DIA-NN 2.3.0): without
that, GlyGly, methyl, dimethyl and pyro-Glu were unknown modifications to DIA-NN, which switched
off part of its scoring for the whole search, and a run in which GlyGly was identified stopped
after the search, with DIA-NN 1.8.1 as well. A modification that is in the library and not in
your list keeps its number.

**Carafe's training search.** Carafe tunes its models on what DIA-NN finds in the training
files, so that search is given the modifications too. Two are left out of it: ``Acetyl@K``,
which DIA-NN's predictor does not know, and ``GG@K``, on which Carafe stops when it reads the
search result (*measured*, Carafe 2.2.0). Carafe then predicts those two with models that were
tuned on the other peptides. If the training search finds nothing at all, the run stops there
and says so; the usual cause is training files that are enriched for a modification you did not
name (*measured*, DIA-NN 1.8.1: a phosphopeptide-enriched file searched without
phosphorylation gave no precursor at 1% FDR. DIA-NN 2.3.0 found 126 in the same file, so
there the run goes on to Carafe; what Carafe makes of so few was not tried).

**What it means for you.**

* Do not put modification options into the option strings of the table above. The message at
  startup names the option and the parameter to use.
* N-terminal methionine excision (DIA-NN's ``--met-excision``, Carafe's ``-clip_n_m``, Osprey's
  ``--clip-n-m``) is not a modification and stays where it was. Skyline cannot follow it; see
  :doc:`digestion`.
* The options that say which peptides to look for (``--cut``, ``-enzyme`` and the others) stop the run in the same way: :doc:`digestion`.


Skyline and your template
=========================

**What the workflow does.** The modifications are given to Skyline in the one step that makes
the document (``SKYLINE_ADD_LIB``), on top of what the template has.

* With the default template, which has carbamidomethylated cysteine and nothing else, the
  document gets exactly what the parameters say. With ``modifications.fixed = []`` the default
  template's carbamidomethylated cysteine is removed first.
* With a template of your own (``skyline.template_file``) the modifications are **added** to
  those of the template. Nothing is taken out of your template, also not with
  ``modifications.fixed = []``.
* That holds for the default as well: ``modifications.fixed`` is ``['Carbamidomethyl@C']``
  unless you change it, so a template of your own that has no fixed carbamidomethylated
  cysteine is given one.
* If your template allows fewer variable modifications on a peptide than
  ``modifications.max_variable``, the document's limit is raised to it. It is never lowered.
* If your template already has one of the modifications **under another name** (one you made
  in Skyline, say "My phospho (STY)"), or has it as a fixed modification where the parameters
  ask for it as a variable one (or the other way round), the step stops with a message that
  names both. So it does when the template has a modification that a spectral library cannot
  tell from one of the parameters': acetyl and trimethyl are both written ``[+42.0]``, on a
  lysine and also where an acetyl of the N-terminus meets a trimethylated first residue.
* With a template of your own the step also stops in two cases in which every peptide with
  the residue would be left out of the document:

  * **the workflow predicted the library** (DIA-NN, Carafe, Osprey, or Cascadia's result) and
    the template has a **fixed modification that** ``modifications.fixed`` **does not name**, on
    any residue: carbamidomethylated cysteine with ``modifications.fixed = []``,
    N-ethylmaleimide on cysteine, a TMT label on lysine. The library holds what the parameters
    say and nothing else, and the document would have the modification on every copy.
  * the library is **your own**, the template has **another fixed modification on cysteine**
    (N-ethylmaleimide, say) and ``modifications.fixed`` is the default. The document would have
    both on every cysteine.

* Modifications that Skyline does not put on peptides by itself are no reason to stop: one
  that you put on single peptides by hand, a crosslinker, a neutral loss.

* This step comes after the search, because it needs the library the search wrote.

**Why the step stops on a second name.** *Measured* (SkylineCmd 26.1.1.120): with the same
modification in the document under two names, every library peptide that carries it enters the
document twice, and a peptide with two such sites four times. The same modification under
Skyline's own name is left as it is.

**Why it stops on a fixed modification that does not fit.** A fixed modification is on every
copy of its residue in the document, whatever the library holds. *Measured* (SkylineCmd
26.1.1.120, a library made by hand with one peptide that has a carbamidomethylated cysteine
and one with a free cysteine): a template with N-ethylmaleimide as its fixed cysteine
modification, in a run with the default ``modifications.fixed``, gave a document with neither
peptide; a template with carbamidomethylated cysteine and ``modifications.fixed = []`` gave a
document with the first and not the second. With a fixed label on lysine beside
carbamidomethylated cysteine, no peptide with a lysine was in the document. Nothing in any log
said so.

**What it means for you.**

* With the default template you need to do nothing about Skyline.
* If your samples are **not alkylated** and you use a template of your own without
  carbamidomethylated cysteine, set ``modifications.fixed = []``. With the default, Skyline
  is given carbamidomethylated cysteine as a fixed modification, and a fixed modification is
  on every cysteine: the peptides of your library with a free cysteine would be left out of
  the document, without a message (*measured*, the same library; the workflow cannot see
  this one, because the template is in order and it does not read a library of yours).
* If your cysteines carry **another fixed modification**, you need a library of your own that
  holds it: none of the predictors can make one. Have the modification in your template and
  set ``modifications.fixed = []``. Without a library of your own the run stops.
* With a library of your own and ``modifications.fixed = []``, a fixed modification in your
  template is left to decide. Make sure it is the one the library has.
* If the step stops because of your template, correct the template (or the parameters) and
  start the run again with ``-resume``. A changed template repeats only the Skyline steps;
  the search is kept. A changed ``modifications.fixed`` repeats library prediction and the
  search as well, if the workflow predicts the library.
* **Two of Skyline's names cover more than you may have asked for.** ``Deamidated@N`` alone is
  given to Skyline as ``Deamidated (NQ)``, and ``Phospho@S`` or ``Phospho@T`` alone as
  ``Phospho (ST)``: Skyline has no narrower name. With a library the workflow predicts this
  changes nothing, because the library holds only what you asked for and only forms that are
  in the library are kept. With a library of your own, or with Cascadia, a peptide with the
  other residue modified stays in the document if the library has it.
* A template of your own should either leave the modifications to the parameters, or have them
  under Skyline's own names (``Oxidation (M)``, ``Phospho (ST)``, ``Phospho (Y)``, ``GG (K)``,
  ``Deamidated (NQ)``, ``Acetyl (N-term)``, ``Acetyl (K)``).
* Skyline's reports, and the quantity tables made from them (:doc:`results`), write a
  modification as a whole number: ``S[+80]``, ``M[+16]``, ``K[+114]``.
* Two modifications of one residue with the same whole-number mass cannot be told apart in
  the library given to Skyline or in its reports. ``Acetyl@K`` together with ``Trimethyl@K``
  (both ``K[+42]``) is therefore refused at startup. So is ``Acetyl@Protein_N-term`` together
  with ``Trimethyl@K`` or ``Trimethyl@R``: to Skyline the N-terminal acetyl is one of the first
  residue of any peptide, so a peptide that starts with a trimethylated lysine or arginine is
  taken for both (*measured*, SkylineCmd 26.1.1.120, a library made by hand: the peptide was
  in the document twice, and the step that writes the quantity tables stopped on it).
  ``Acetyl@Protein_N-term`` with ``Acetyl@K`` is fine: the two have one mass, and such a
  peptide is in the document once.


What a modification search costs
================================

**Why the default is no variable modification.** Every variable modification makes the
predicted library larger, the search slower, and changes which unmodified peptides are found.

.. list-table:: *Measured:* precursors in the library DIA-NN predicts from a FASTA of 5,108 human proteins, default digest
   :widths: 46 18 18 18
   :header-rows: 1

   * - Variable modifications
     - ``max_variable`` 1
     - 2
     - 3
   * - none
     - 0.58 million
     -
     -
   * - ``Oxidation@M``
     - 0.78
     - 0.82
     - 0.82
   * - ``Phospho@STY``
     - 2.1
     - 4.3
     - 7.0
   * - ``Oxidation@M``, ``Phospho@STY``
     - 2.3
     - 5.1
     - 8.8
   * - ``GG@K``
     - 0.80
     -
     - 0.82
   * - ``Deamidated@NQ``
     - 1.4
     -
     - 2.4
   * - ``Oxidation@M``, ``Phospho@STY``, ``Deamidated@NQ``
     -
     -
     - 19.8

* *Measured* (DIA-NN 1.8.1 and 2.3.0, two files, 8 threads): the first-pass search of a file
  took about one minute and 1.2 GB against the library without modifications, and about five
  minutes and 4 to 7 GB against the library with oxidation and phosphorylation at
  ``max_variable`` 2. Unmodified identifications fell by 2 to 3%, and by 4% with DIA-NN 2.3.0
  and site scoring.
* *Measured* (Osprey 26.1.1.348, same FASTA): 0.58 million precursors without a variable
  modification and 2.1 million with phosphorylation at ``max_variable`` 1. Osprey's library
  holds a decoy for every one of them, so it has twice as many entries (1.2 and 4.2 million).
  Predicting it took 5 and 13 GB of memory. In the workflow, on three files, the steps of an
  Osprey search took 2 to 4 GB without a variable modification, and 7 to 11 GB with oxidation
  and phosphorylation at ``max_variable`` 1 (a library of 4.5 million entries).
* *Author:* DIA-NN needs "just under 0.5Gb RAM to store 1 million library precursors"; and of
  the settings, "allowing max 5 variable modifications, while having methionine oxidation,
  phospho and deamidation enabled simultaneously, is probably not a good idea" (DIA-NN README).

**What it means for you.**

* Ask for the modifications the experiment is about, not for every one the sample might have.
* Keep ``modifications.max_variable`` low. With a whole proteome every number above is about
  four times larger.
* The memory each step asks for follows the size of the library, and a step that runs out is
  tried again with more. A resource cap that is too low for the library stops the run
  (``params.max_memory``; see :doc:`workflow_parameters`).


Positional isomers and site scoring
===================================

**What the workflow does.** A peptide with a phosphate on its third residue and the same peptide
with it on its fifth are two entries of the library, and two peptides of the Skyline document
if the search reports both. Nothing in the Skyline document says how sure the position is.

With **DIA-NN 2** and ``diann.site_scoring = true`` (the default) the workflow gives every
DIA-NN search step the variable modifications, which makes DIA-NN score each candidate site and
report a peptide with a modification only when the evidence supports it at that position.
With ``diann.site_scoring = false`` the search steps are not told, and every form DIA-NN matches
is reported.

**Why it is on by default.** *Author:* DIA-NN's documentation calls declaring the variable
modifications in the search "essential" for a search for modifications, and says it leads to "a
somewhat slower processing and a slight decrease in identification numbers". *Measured* (DIA-NN
2.3.0, three phosphopeptide-enriched files, oxidation and phosphorylation, ``max_variable`` 2):

.. list-table::
   :widths: 52 24 24
   :header-rows: 1

   * -
     - ``diann.site_scoring = false``
     - ``true``
   * - Phosphorylated precursors in the library given to Skyline
     - 4,074
     - 3,266
   * - Distinct phosphopeptide sequences among them
     - 2,450
     - 2,439
   * - Peptides (sequence, charge, number of phosphates) reported with their phosphates at more
       than one set of positions
     - 518 of 3,291
     - 82 of 3,050

So site scoring removed a fifth of the phosphorylated precursors and almost none of the
phosphopeptides: what went were mostly further positional isomers of peptides that stayed.

**What it means for you.**

* **DIA-NN 1.8.1, the workflow's default DIA-NN, has no site scoring that the workflow can
  use.** The modified peptides are searched all the same, and positional isomers come as they
  are matched. *Measured*, on the same three files, counted as in the table: 14% of the
  phosphopeptides of a DIA-NN 1.8.1 search were reported with their phosphates at more than
  one set of positions (413 of 3,010), 16% with DIA-NN 2.3.0 without site scoring, 3% with it,
  and 27% with Osprey (560 of 2,083). The workflow says so when a run starts. To get site
  scoring, use a DIA-NN 2 image (:doc:`custom_diann`).
* Osprey and EncyclopeDIA have no site scoring either. Osprey keeps, of two isomers that claim
  the same peak, the one with the higher score.
* DIA-NN's own site confidence values are in its report (``quant.parquet`` in the results,
  columns ``PTM.Site.Confidence`` and ``Site.Occupancy.Probabilities``). They are not carried
  into the Skyline document.
* With DIA-NN 2 and a variable modification the setting changes the options of every DIA-NN
  search step, so changing it repeats the search steps of a resumed run. In any other run it
  changes nothing.


Limits
======

* **A fixed modification other than carbamidomethylated cysteine** is not supported yet.
* **An arbitrary mass**, or a modification that is not in the table, cannot be given.
* **One maximum for all variable modifications together.** There is no maximum per
  modification: with ``max_variable`` 2, a peptide may carry two phosphates, or two oxidations.
* **Acetylation of the protein N-terminus is only partly covered.** In cells it mostly sits on
  the second residue of a protein, after the first methionine has been removed. Skyline makes
  its peptides from the FASTA and has no methionine removal, so those peptides cannot reach
  the document, and the workflow does not search them (see :doc:`diann_design`). What is
  covered are N-termini that keep their methionine. Skyline also knows no protein terminus: its
  ``Acetyl (N-term)`` applies to the first residue of any peptide, which is harmless here,
  because only forms that are in the library are kept. A peptide with both the acetyl and an
  oxidized first methionine is lost in Skyline (two variable modifications cannot share a
  residue there). If you put Carafe's option that removes the first methionine (``-clip_n_m``, a default until December 2026) into
  ``carafe.cli_options``, it predicts and
  DIA-NN finds the acetylated second residues, and Skyline then leaves them out. *Measured*
  (Carafe 2.2.0, DIA-NN 1.8.1, three files that are not enriched): of 31 N-terminally acetylated
  precursors in the search result, the 26 without their methionine were not in the document
  and the 5 others were. With Osprey these peptides are searched without a paired decoy
  (*measured:* 9,812 of 646,835 targets of a library with this modification and pyro-Glu), and
  what that does to their false discovery rate was not measured.
* **EncyclopeDIA and Cascadia cannot be steered.** With EncyclopeDIA the library decides, so
  with a Carafe library the modifications are those Carafe was given, and with a library of
  your own the parameters tell Skyline only. Cascadia's model always searches oxidized
  methionine and deamidated asparagine and glutamine, asked for or not; what was not asked for
  is left out of the Skyline document, except that asking for one of the two deamidations
  keeps the other as well (Skyline has one name for both). It has no phosphorylation.
* **Deamidation with Osprey** takes its retention times from another model than the rest of the
  library; whether the two agree was not measured.
* **DIA-NN 1.8.1** takes at most five variable modifications when it predicts a library; a
  request for more stops the run at startup. With the workflow's table that is every
  modification its predictor knows together with ``Carbamidomethyl@C`` as a variable one.
* **DIA-NN 2 scores the sites of at most seven modifications** (*measured*, DIA-NN 2.3.0: "Only
  7 modifications can be localised"). More than seven can only be asked for with a library of
  your own that holds the methylations; the others are then searched without site scoring.
* **Cascadia** reads every cysteine as carbamidomethylated, so ``modifications.fixed = []``
  stops a Cascadia run at startup.


What changed for existing configurations
========================================

The modification parameters were added in December 2026. A configuration written before that
is affected in these ways.

* **The three Carafe modification parameters are gone**: ``carafe.include_phosphorylation``,
  ``carafe.include_oxidized_methionine`` and ``carafe.max_mod_option``. A configuration that
  still sets one stops at startup, and the message has the lines to write instead:
  ``modifications.variable = ['Oxidation@M', 'Phospho@STY']`` and
  ``modifications.max_variable = 2``, for example. **This stops a configuration that sets
  them to** ``false`` **as well, whatever its search engine** (only a run with
  ``msconvert_only`` is not checked), and the example configuration
  the workflow offered for download until December 2026 (``pipeline.config``) did exactly
  that, in two lines: ``carafe.include_phosphorylation = false`` and
  ``carafe.include_oxidized_methionine = false``. If your configuration began as a copy of
  that file, delete the two lines; nothing has to be written in their place.
* **A Carafe library no longer contains oxidized methionine unless you ask for it.** Before, a
  Carafe library had oxidized methionine, at most one per peptide, whatever
  ``carafe.include_oxidized_methionine`` said: with the switch off the workflow gave Carafe no
  modification option, and Carafe's own default is oxidized methionine. *Measured:* 2.6 of
  10.1 million lines of a default library. Those entries were searched and then left out of
  the Skyline document. To have them, and to have them in the document as well now, set
  ``modifications.variable = ['Oxidation@M']``.
* **The option strings lost their modification options, and may not hold one.** The default of
  ``diann.fasta_digest_params`` no longer has ``--unimod4``, that of ``carafe.cli_options`` no
  ``-fixMod 1``, that of ``osprey.library_params`` no ``--fix-mod 1 --var-mod 0``; the workflow
  adds them. **A configuration that sets one of these strings with such an option stops at
  startup.** That includes every DIA-NN configuration made with the configuration builder
  before this change, which writes ``diann.fasta_digest_params`` into the file: make it again (:doc:`digestion`), because that line holds digestion options that stop the run too. It also includes every configuration with Carafe made with
  the builder, for a DIA-NN or an EncyclopeDIA search, because the builder writes
  ``carafe.cli_options`` into the file as well: make that one again too. The same
  goes for a modification option in ``diann.search_params``, where ``--var-mod`` was the way
  to have DIA-NN 2 score sites: that is ``diann.site_scoring`` now, and on by default.
* **A** ``diann.fasta_digest_params`` **that was written without** ``--unimod4`` **is given
  it**, without a message, because carbamidomethylated cysteine is the default of
  ``modifications.fixed`` and the workflow writes the option from that. If the option was
  left out on purpose, for samples that are not alkylated, set ``modifications.fixed = []``.
  The lines the workflow prints at startup show which it is ("Fixed modifications: ...").
* **A Skyline template of your own that has the modifications** keeps working when it has them
  under Skyline's own names. If the search options were written by hand before, name the
  modifications in ``modifications.variable`` now.
* **A Skyline template of your own is given carbamidomethylated cysteine as a fixed
  modification**, because that is the default of ``modifications.fixed`` and Skyline is now
  told what was searched. A template that has it already, under Skyline's name
  ``Carbamidomethyl (C)``, is unchanged. A template without it gains it: right for a search of
  alkylated samples, whose cysteine peptides such a template used to leave out, and wrong for
  samples that are not alkylated, which need ``modifications.fixed = []``. A template that has
  it under another name, or as a variable modification, or that has a fixed modification the
  library is without, stops the run in the step that makes the document; see `Skyline
  and your template`_.
* **A resumed run repeats** library prediction (DIA-NN, Carafe and its training search, Osprey)
  and everything after it, and the Skyline steps: the commands of those steps changed.


How this was tested
===================

Programs: DIA-NN 1.8.1 and 2.3.0, Carafe 2.2.0, Osprey 26.1.1.348, SkylineCmd 26.1.1.120. Data:
three phosphopeptide-enriched HeLa files (ProteomeXchange PXD014525, Q Exactive HF-X, 15 minute
gradient) and three pancreas files that are not enriched (CPTAC), with a FASTA of 5,108 human
proteins or a part of it. All of it is *measured* in December 2026.

* **Runs without a variable modification give what they gave before.** DIA-NN 1.8.1, DIA-NN
  2.3.0, Osprey and a run without a search were compared with the workflow as it was before
  these parameters, and again after every later change to it: the same Skyline documents and
  reports, and for DIA-NN byte-identical libraries and quantity tables. A Carafe library lost its oxidized methionine entries and
  kept the same precursors otherwise (for a few hundred of 630,000 a predicted intensity or
  retention time differed in its last digit).
* **The parameters give what hand-written options gave.** Each phospho search was run twice:
  with the options written by hand into the option strings and a Skyline template made for
  them, as had to be done before, and with the parameters and the default template. With
  DIA-NN the library and DIA-NN's report were byte-identical in each pair (1.8.1; 2.3.0 with and
  without site scoring), and every precursor of the library was in the Skyline document: 4,018,
  4,448 and 3,626 precursors. With Osprey the predicted library had the same 4.5 million
  entries and 2,965 of about 2,990 precursors of the result were the same; Osprey's results
  vary by about that much from run to run.
* **The other modifications.** GlyGly, deamidation and acetylation of the protein N-terminus
  were searched with DIA-NN 1.8.1 and 2.3.0 and with Osprey, the last also with acetylated
  lysine and pyro-Glu, on the files that are not enriched: each program took its options, and
  every modified precursor it reported was in the document (48 deamidated precursors of 2,312
  with DIA-NN 1.8.1, 147 of 1,641 with Osprey, for example). Methylation was tried with a
  library of the user's on DIA-NN 2.3.0, which took the options and reported no unknown
  modification; no methylated peptide was identified in that test, so one going through DIA-NN
  into a document has not been seen.
* **Carbamidomethylated cysteine as a variable modification**
  (``modifications.fixed = []``, ``modifications.variable = ['Carbamidomethyl@C', 'Oxidation@M']``)
  was searched with DIA-NN 1.8.1 and 2.3.0, Osprey and a Carafe library on the files that are
  not enriched. Each program took its options, and every precursor of the DIA-NN and Osprey
  results was in the document, the two or three with a free cysteine included (2,203, 2,148
  and 1,517 precursors).
* **A Carafe library** with phosphorylation was searched by DIA-NN 1.8.1 (the same result as
  with hand-written options, byte for byte in Carafe's library and in DIA-NN's report), by
  DIA-NN 2.3.0 with site scoring, and by EncyclopeDIA (6,273 precursors, 6,011 of them
  phosphorylated). The precursors of these results that were not in the Skyline document, 8
  to 9%, were all of charge 4, cut before a proline, or from the start of a protein: Carafe's
  default digest is wider than the default template's, with or without modifications. A
  Carafe library with GlyGly, deamidation and acetylated lysine was searched by EncyclopeDIA
  as well, on the files that are not enriched: Carafe's names for the three were converted
  with the right masses, and of 2,469 precursors 2,213 were in the document, the others for
  the same three reasons.
* **A library of the user's in the** ``.blib`` **format**, with GlyGly, pyro-Glu, deamidation and
  acetylation, was searched with DIA-NN 1.8.1 and 2.3.0: every precursor of the results was in
  the document (1,488 and 1,340, of them 4 and 3 with GlyGly, 17 and 10 with pyro-Glu).
* **Skyline** was given every name of the table with a library made by hand that has a
  peptide for each modification but two (trimethylated arginine and pyro-Glu from glutamic
  acid): the peptides reached the document except those listed under `Limits`_ and `Skyline
  and your template`_, and Skyline took the two other names. The cases of `Skyline and your
  template`_ were run as well: a template with the modifications under Skyline's names, one
  with names of its own (stopped), no fixed modification, a limit above the template's, and
  the templates whose fixed modification does not fit (each first without the stop, to see
  what the document loses, and then with it).
* **Eight modifications at once**, with DIA-NN 2.3.0, site scoring and a library of the
  user's: DIA-NN took all eight and scored the sites of the first seven, as it says.
  **Cascadia** was run with oxidation and deamidation asked for: the run completes; its
  result on the two short test files held no modified peptide, so none has been seen in a
  document.

The identifications of the phospho searches were also compared with those the authors of the
data published (Spectronaut): 57 to 72% of the phosphopeptides they found, that these settings
could find, were found here. That is a second opinion; nothing here knows the right answer.
