===================================
Peptides and charges
===================================

This page describes how to tell the workflow which peptides to look for: which enzyme cut the
proteins, how many cleavage sites it may have missed, how long a peptide may be, and which
precursor charges to expect. They are stated once, in six parameters, and the workflow writes each
program's own options from them: for DIA-NN, Carafe, Osprey, EncyclopeDIA and Skyline.

.. code-block:: groovy

    params {
        digestion.enzyme           = 'trypsin'   // these are the defaults
        digestion.missed_cleavages = 1
        digestion.min_length       = 8           // residues
        digestion.max_length       = 30
        precursors.min_charge      = 2
        precursors.max_charge      = 3
    }

Each section says **what the workflow does**, **why**, and **what it means for you**. A number
marked *measured* is from our own runs; the programs and versions are named with it.

.. contents::
   :local:
   :depth: 1


The six parameters
==================

.. list-table::
   :widths: 30 14 14 42
   :header-rows: 1

   * - Parameter
     - Default
     - Allowed
     - Meaning
   * - ``digestion.enzyme``
     - ``'trypsin'``
     - table below
     - What the enzyme cuts
   * - ``digestion.missed_cleavages``
     - 1
     - 0 to 5
     - The most cleavage sites inside one peptide that were not cut
   * - ``digestion.min_length``
     - 8
     - 7 to 50
     - The shortest peptide that is predicted, in residues
   * - ``digestion.max_length``
     - 30
     - 7 to 50
     - The longest peptide that is predicted
   * - ``precursors.min_charge``
     - 2
     - 1 to 4
     - The lowest precursor charge
   * - ``precursors.max_charge``
     - 3
     - 1 to 4
     - The highest precursor charge

The limits are those that every program can do, so they do not depend on which one makes your
library: DIA-NN predicts no charge above 4, and DIA-NN 1.8.1 no peptide shorter than 7 (*measured*, DIA-NN
1.8.1, 2.2.0 and 2.3.0). A value outside them stops the run at startup, and so do a lowest value above its highest and a
``null``: leave a parameter out for its default.

**On the command line** (``--digestion.max_length 25``) the numbers can only be given with Nextflow
25. Nextflow 26.04 passes them to the workflow as text, and the run stops with ``Value is [string] but should
be [integer]``. Write them in a configuration file.

**The enzymes.**

.. list-table::
   :widths: 24 50 26
   :header-rows: 1

   * - ``digestion.enzyme``
     - Cuts
     - Skyline's name for it
   * - ``'trypsin'``
     - after K and R, not before P
     - Trypsin
   * - ``'trypsin/p'``
     - after K and R, also before P
     - Trypsin/P
   * - ``'lys-c'``
     - after K, not before P
     - LysC
   * - ``'lys-c/p'``
     - after K, also before P
     - LysC/P
   * - ``'lys-n'``
     - before K
     - LysN
   * - ``'arg-c'``
     - after R, not before P
     - ArgC
   * - ``'asp-n'``
     - before D
     - AspN
   * - ``'glu-c'``
     - after E only, also before P
     - Staph protease
   * - ``'chymotrypsin'``
     - after F, W, Y and L, not before P
     - Chymotrypsin

The names in Skyline are only for a template of your own (below). They are not always what you would expect: what Skyline calls
``GluC`` cuts after D as well as E, which is another rule than ``'glu-c'`` here.


Which program is given what
===========================

**What the workflow does.**

.. list-table::
   :widths: 30 38 32
   :header-rows: 1

   * - Your spectral library is
     - Enzyme, missed cleavages and charges go to
     - The lengths go to
   * - predicted by DIA-NN, Carafe or Osprey
     - the prediction and Skyline
     - the prediction
   * - your own (``spectral_library``)
     - Skyline
     - nothing
   * - made by Cascadia
     - Skyline
     - nothing

* With Carafe, the DIA-NN search that makes its training data is given the same settings.
* An EncyclopeDIA search is told the enzyme too. EncyclopeDIA uses it for one of its scores (the number of missed
  cleavages) and for nothing else. It has no enzyme with the rule of ``'lys-c/p'``, ``'asp-n'``, ``'glu-c'`` or ``'chymotrypsin'``, and is told
  nothing for those.
* The search steps of DIA-NN and Osprey are told nothing: what is in the library is searched.
* What each program was given is printed when a run starts and is in ``nextflow_run_details.txt`` in the results.

**Why.** Skyline makes its own list of peptides from the FASTA. It keeps a precursor of the library
only if its enzyme, missed cleavages and charges allow it, and leaves out the rest without a message. When each program
had its own setting they did not agree: *measured* (Carafe 2.2.0, DIA-NN 1.8.1, three Exploris files, a quarter of the
human proteome), 993 of 12,153 precursors that were found with a default Carafe library were not in the Skyline
document. With these parameters none is missing, unless an option string asks for more (the first methionine, below).

The settings are translated by what the enzyme cuts, not by its name. For all nine enzymes and up to the limits above, the peptides and charges
that DIA-NN, Carafe, Osprey and Skyline make were compared with a digest written from the
cleavage rules alone. They are the same, with one exception: Osprey leaves out a few precursors for which it can make no usable decoy, or
of which it predicts fewer than two fragments (3 of 9,141 with the default settings). In a real library Carafe leaves
out the second kind as well (432 of 399,382). Beside an X, B or Z in the FASTA the programs differ too: Carafe and Osprey take such a letter
for every residue it can stand for, and may predict a peptide there that Skyline does not make. (There was none in the human FASTA files of our tests.)

**What it means for you.**

* **Another enzyme or more charges need no Skyline template of your own** any more: set the parameter.
* **A wider search has a price.** Each more missed cleavage or charge makes the predicted library larger, and every search
  step slower. *Measured* for the default FASTA of our tests: charges 2 to 4 give a library about 40% larger than 2 and 3.
* **Where nothing is predicted the lengths have no effect.** Skyline does not apply a limit on length when a library picks the
  peptides, as in the default template, and the workflow does not filter a library. So with a library of your own, or with
  Cascadia, a peptide of any length that is found is in the document. A warning says so when you set a length that is not the default.
* **A library of your own is not compared with the parameters.** If it has charge-4 precursors and ``precursors.max_charge`` is
  3, they are searched and are then missing from the document without a message. Set the parameters to what is in the library.
* **Cascadia looks for charges 2 to 4 and for peptides of up to 30 residues**, whatever you ask for. Asking for more finds no more; asking for
  less leaves the others out of the document.
* **The predictors were trained mostly on tryptic peptides.** That they make the right peptides for another enzyme is tested. How good
  their predicted spectra are for such peptides is not; we have no data from another enzyme.
* **Osprey with** ``'lys-n'`` **or** ``'asp-n'``: Osprey makes a decoy by reversing all but the last residue, so the decoy of a peptide that starts with K
  does not start with K. What that does to the share of false matches is not known.


A Skyline template of your own
==============================

**What the workflow does.** With ``skyline.template_file`` the workflow never changes these settings of your template. It
compares them with the parameters, and when they differ the run stops before any step starts. (A template on Panorama that needs a
login has to be downloaded first; then the run stops as soon as it is there.) The message has the lines to write, for example::

    The Skyline template and the parameters for the peptides to look for do not agree.
      In the template:
      - its enzyme is `LysC` (cuts after K, not before P); digestion.enzyme is 'trypsin'.
      - its precursor charges are 2, 3, 4; precursors.min_charge is 2 and precursors.max_charge is 3.
      If the template is right, write in the configuration:
          digestion.enzyme = 'lys-c'
          precursors.min_charge = 2
          precursors.max_charge = 4

The enzyme is compared by what it cuts, so one that you gave a name of your own is recognized. The lengths are compared only if your template applies them, that
is, if its peptides are picked by filter (*Pick peptides matching: Filter*, or *Library and Filter*, in Skyline's library settings).

**A template can have settings that the parameters cannot express**: semi-specific digestion, another of
Skyline's enzymes, *Exclude potential ragged ends*, charges with a gap (2 and 4), charges above 4, more than 5 missed cleavages.

* With a library of your own they are used as they are, with a warning: you made the library and the template for each other.
* When a program predicts the library, or with Cascadia, the run stops, because the workflow cannot give the program the same settings.

**Why.** To let the parameters win would change your template silently: a Lys-C template would become a trypsin one, because trypsin
is the default, and nearly every peptide would be lost. To let the template win would mean two places for one setting.

**What it means for you.**

* If the run stops, decide which of the two is right, and change the other.
* If the file cannot be read, a warning says that it was not compared, and the run goes on.
* The other limits of a template are yours: its fewest fragments, the most peptides per protein or *Exclude N-terminal AAs*, for example, can leave peptides out as before.


What may not be written into an option string
=============================================

**What the workflow does.** The options below stop the run at startup, and the message names the parameter each has become.

.. list-table::
   :widths: 34 66
   :header-rows: 1

   * - Option string
     - Options that stop the run when they are written there
   * - ``diann.fasta_digest_params``, ``diann.search_params``
     - ``--cut``, ``--missed-cleavages``, ``--min-pep-len``, ``--max-pep-len``, ``--min-pr-charge``, ``--max-pr-charge``
   * - ``carafe.cli_options``
     - ``-enzyme``, ``-miss_c``, ``-minLength``, ``-maxLength``, ``-min_pep_charge``, ``-max_pep_charge``
   * - ``osprey.library_params``, ``osprey.search_params``, ``osprey.training_params``
     - ``--enzyme``, ``--miss-c``, ``--min-length``, ``--max-length``, ``--min-pep-charge``, ``--max-pep-charge``
   * - ``encyclopedia.quant.params``, ``encyclopedia.chromatogram.params``
     - ``-enzyme``

A string is checked when the run has the program it belongs to.

**Why.** An option in one string reaches one program, and the others are not told. DIA-NN's search steps ignore these options altogether, without a
message (*measured*, DIA-NN 1.8.1 and 2.3.0).

**The first methionine.** The start of a protein without its methionine is a peptide that DIA-NN (``--met-excision``), Carafe
(``-clip_n_m``) and Osprey (``--clip-n-m``) can predict and Skyline cannot make. So no program does it by default, there is no parameter for
it, and you can still ask for it in the program's option string. The peptides are then in the results of the search
program and not in the Skyline document; a warning says so when a document is made.

**Semi-specific digestion** (peptides of which only one end was cut by the enzyme) is not supported yet for a library that the workflow predicts. DIA-NN 2.3.0
does it with ``--semi`` (1.8.1 and 2.2.0 ignore the option), but Skyline is given the enzyme as fully specific: *measured*, 3,059 of 8,339 precursors were not in the document. So
``--semi`` in ``diann.fasta_digest_params`` stops the run when DIA-NN predicts the library and a document will be made. With ``skyline.skip = true`` you can use it. A
semi-specific library of your own works with a Skyline template that is semi-specific too (above).

**Isoleucine as leucine.** Carafe's ``-I2L`` and Osprey's ``--i2l`` turn every isoleucine (I) into leucine (L) in the library they predict. Skyline looks for the
sequences of the FASTA: *measured*, it kept 5,302 of 10,017 precursors of a library changed in this way. In ``carafe.cli_options`` and
``osprey.library_params`` they stop the run when that program predicts the library and a document will be made.


Configurations from before December 2026
========================================

These parameters were added in December 2026.

* **A configuration from before should be made again**, with the configuration builder or from the
  `example configuration <https://raw.githubusercontent.com/mriffle/nf-skyline-dia-ms/main/resources/pipeline.config>`__. The
  builder wrote ``diann.fasta_digest_params`` into every DIA-NN configuration, and ``carafe.cli_options`` into every one with Carafe. Both held
  options that now stop the run. The workflow does not convert them. If you only delete the options, know that every parameter you do not
  set has the default above, whatever the string held.
* **Results with the defaults are the same as before**, except with a Carafe library. *Measured*: thirteen runs with DIA-NN, Osprey,
  EncyclopeDIA, Cascadia and no search, each compared with the version before. (Osprey's scoring does not give exactly the same result
  twice, whatever the version. The three runs in which it predicts the library differed by 0.4 to 1.7% of the precursors for that reason; with
  the same Osprey results the documents were the same.)
* **A Carafe library has other peptides than before**, because Carafe's old defaults were the ones that did not agree with Skyline:

  .. list-table::
     :widths: 40 30 30
     :header-rows: 1

     * - Carafe
       - Before
       - Now
     * - Enzyme
       - trypsin, also before P
       - trypsin
     * - Peptide length
       - 7 to 35
       - 8 to 30
     * - Precursor charge
       - 2 to 4
       - 2 to 3
     * - First methionine removed
       - yes
       - no

  *Measured* (as above): the search finds 10,754 precursors where it found 12,153, and all of them are in the document,
  which had 11,160. What is no longer there is mostly peptides of 7 residues (528). Of 8 to 30 residues there are
  more than before: 10,754 against 10,625. To have the short ones too, set ``digestion.min_length = 7``, which now holds for every program.
* **A resumed run** (``-resume``) repeats the Carafe step and what follows it, and the Skyline steps.


What this does not do
=====================

* Enzymes that are not in the table, semi-specific or non-specific digestion, and two enzymes together. A library of your own with a template
  of your own can still have them (above).
* Charges above 4 and peptides of 5 or 6 residues.
* A list of charges with a gap: the programs that predict take a range.
* The m/z range of the precursors. Carafe takes it from its training files, and so does Osprey when it has any; DIA-NN
  and Osprey have defaults of their own. The default Skyline template takes m/z 50 to 1500, and DIA-NN predicts up to 1800: with isolation windows
  above 1500, precursors there would be missing from the document (not tested).


How the digest was tested
=========================

* The digest test: 44 settings (each enzyme with 0, 1, 2 and 5 missed cleavages, lengths from 7 to 50, charges from 1 to 4) in DIA-NN 1.8.1, 2.2.0 and
  2.3.0, Carafe 2.2.0, Osprey 26.1.2.361 and Skyline 26.1.1.120, each compared precursor by precursor with a digest written from the cleavage rules.
* Thirty real runs with a predicted library, DIA-NN 1.8.1 and 2.3.0, Carafe and Osprey on three Exploris files: the defaults (with Carafe), charges 2 to 4 and 3 only, 0 and 2 missed
  cleavages, 7 to 35 residues, trypsin/p, Lys-C, the limits (charges 1 to 4 and 7 to 50 residues), Lys-C with GlyGly on lysine, and N-terminal acetylation. In every one the predicted library held only
  peptides that the settings allow, each missing one had one of the two reasons above, and every precursor that was found was in the Skyline document.
* Your own libraries (``.blib``, ``.dlib``, ``.tsv``, ``.parquet``) and templates in the same way; the settings of 36 published Skyline documents, from 30 versions of Skyline (2.5 to
  25.1), are read correctly.
* The share of false matches with a Carafe library did not rise: an estimated 1.2% at a threshold of 1%, and 1.4% before (an entrapment database, DIA-NN 1.8.1).
