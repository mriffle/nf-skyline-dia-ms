=========================================
How the workflow runs DIA-NN, and why
=========================================

This page explains the choices the workflow makes when it runs DIA-NN: what it does, why, where
the reason comes from, and what it means for you. The parameters themselves are described in
:doc:`workflow_parameters`.

Two kinds of reason appear below and they are kept apart:

* **What DIA-NN's author says.** Statements quoted from DIA-NN's README, and from GitHub
  discussions and issues, are by Vadim Demichev, the author of DIA-NN. Each quotation was copied
  from the linked page on 2026-11-30. The README is linked at a version tag where one exists,
  because the ``master`` copy changes; a statement is only attributed to the versions whose
  README contains it.
* **What we measured.** Where a choice is the workflow's own, it says so. The measurements were
  made on 2026-11-30 with DIA-NN 1.8.1 (the default image) and 2.3.0, on six human DIA files
  from PDC study PDC000504 (Thermo Orbitrap). No other DIA-NN version, and no timsTOF or Sciex
  data, was tested.

.. contents:: On this page
   :local:
   :depth: 1


The steps
=========

For each DIA-NN search the workflow runs these steps:

1. **Calibration** (``DIANN_CALIBRATE``), only when one of the search's three tolerance
   parameters is not set: DIA-NN is run on a few files in automatic mode to find the mass
   accuracies and scan window to use.
2. **Per-file search** (``DIANN_QUANT``): one DIA-NN task per MS file, which writes a ``.quant``
   file.
3. **Match between runs** (``DIANN_MBR``): one DIA-NN task that reads every ``.quant`` file,
   builds an empirical library, searches every file again with it, and writes the report.

With narrow-window data (``chromatogram_library_spectra_dir``) the three steps are run twice:
first on the narrow-window files, to make a library, then on the files to be quantified, with
that library.


The same mass accuracies and scan window in every step of a search
===================================================================

**What the workflow does.** Every DIA-NN task of a search is given the same three values:
``--mass-acc`` (MS2 mass accuracy, ppm), ``--mass-acc-ms1`` (MS1 mass accuracy, ppm) and
``--window`` (scan window radius). They come from ``diann.mass_acc``, ``diann.mass_acc_ms1`` and
``diann.scan_window``, or from calibration (next section) for any of them that is not set. The
narrow-window search has its own three parameters, ``diann.chrom_lib_mass_acc``,
``diann.chrom_lib_mass_acc_ms1`` and ``diann.chrom_lib_scan_window``; the two searches never use
each other's values.

**Why.** The per-file step writes ``.quant`` files and the later step reuses them. DIA-NN's
README (`1.8.1 <https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md>`__,
`1.9.2 <https://github.com/vdemichev/DiaNN/blob/1.9.2/README.md>`__ and the
`2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__) says of that:

    Important: it is strongly recommended to only reuse .quant files when both mass accuracies
    and the scan window are fixed to some values (non-zero), otherwise DIA-NN will perform
    optimisation of these yet again using the first run for which a .quant file has not been
    found.

In `discussion 708 <https://github.com/vdemichev/DiaNN/discussions/708>`__ (2023) the author
wrote: "leaving mass acc & scan window settings on auto does not make sense for any 'final'
analysis of an experiment and slows the processing of the second file in this case".

DIA-NN 2.3.0 also says so in its own log when the two are combined (1.8.1 prints nothing)::

    WARNING: combining reuse of .quant files with automatic optimisation of mass accuracies or
    scan window will lead to results that are different from those of the original analysis that
    produced the .quant files and is strongly not recommended

Before this was fixed, the workflow passed none of the three flags. Each per-file task
optimised for its own file (7 to 12 ppm for MS2 on DIA-NN 2.3.0, 9 to 22 ppm on 1.8.1, for the
same six files), and the match-between-runs task then optimised once more, on the
alphabetically first file, and applied that to all of them.

*Our measurement:* with the three values fixed, the workflow's two steps give a report and a
library that are byte-for-byte the same as those of a single DIA-NN job on the same files, on
both DIA-NN versions. With the values left on automatic, 4 to 5% of the report's rows differed.

**What it means for you.**

* Do not put ``--mass-acc``, ``--mass-acc-ms1`` or ``--window`` in ``diann.search_params``. The
  run stops at startup if they are there, and tells you which parameters to set instead. A
  config that set the tolerances that way has to be changed.
* If you know the right values for your instrument and method, set all three. No calibration
  then runs.
* Results differ slightly from those of earlier versions of the workflow, because every file
  is now searched with the same tolerances.


Calibration when a value is not set
===================================

**What the workflow does.** If any of the three values of a search is not set, the workflow
finds the missing ones itself before the search starts:

1. It takes the ``diann.calibration_n_files`` largest MS files of that search (default 5; all
   of them when the search has fewer).
2. It runs DIA-NN on each of them separately, in automatic mode, with the library the search
   uses and with none of the three flags.
3. It reads from each log what DIA-NN chose: the lines ``Optimised mass accuracy`` (MS2),
   ``Recommended MS1 mass accuracy setting`` and ``Scan window radius set to``.
4. For each value that is not set it takes the **median** over the files, and rounds it: MS2
   mass accuracy to a whole ppm, MS1 to the nearest 0.5 ppm, the scan window to a whole number.
   A value you did set is used exactly as given.

The values of each file, the medians and the values used are written to ``calibration.tsv`` in
the results (see :doc:`results`).

**Why.** This is what DIA-NN's README (`1.8.1 <https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md>`__
and `1.9.2 <https://github.com/vdemichev/DiaNN/blob/1.9.2/README.md>`__) describes doing by hand:

    So what we prefer to do in most cases is run DIA-NN on several acquisitions from the
    experiment, with any spectral library (can choose some small one which allows for quick
    analysis), see what mass accuracies DIA-NN sets automatically (it prints its
    recommendations), and set the values to approximate averages of these.

The `2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__ names the
log lines to read: "see what 'Optimised mass accuracy' and 'Recommended MS1 mass accuracy' it
reports for those runs in the log". Several files are used, not one, because, in the author's
words, "automatic mass accuracy inference is noisy"
(`discussion 274 <https://github.com/vdemichev/DiaNN/discussions/274>`__, 2021).

The details are **our own choices**, not the author's:

* *The median, not the mean* (the README says "approximate averages"), so that one odd file
  does not move the value.
* *The largest files*, to keep blanks and failed injections out of the calibration.
* *Skipping a file DIA-NN could not calibrate.* When DIA-NN finds too few peptides in a file it
  prints ``Cannot perform mass calibration, too few confidently identified precursors``, still
  exits normally, and still prints a scan window that is not to be trusted. Such a file
  contributes nothing. The same goes for a file whose log says ``Too few confident
  identifications, neural networks will not be used``: against a library of 120 precursors,
  DIA-NN 1.8.1 printed mass accuracies for two of three files without the first message,
  from 14 and 10 identifications (7.2 and 4.1 ppm for MS2, where the real library gives 9 to
  17 ppm). That line was in every log of that test and in none of 27 ordinary calibration
  logs. The next-largest file is tried in place of a skipped one, for up to two further
  rounds. If no file could be calibrated the run stops and asks you to set the three
  parameters. (A very small spectral library causes this, and so does ``--verbose 0`` in
  ``diann.search_params``, because calibration reads DIA-NN's log.) A file for which DIA-NN
  prints only ``Cannot perform MS1 mass calibration`` is kept: DIA-NN 1.8.1 did so for one
  ordinary narrow-window file with 404 identifications, whose MS1 value (17.6 ppm) was the
  highest of its five, and the median is there for exactly that.
* *The rounding.* Finer values would be false precision for a number that differs by several
  ppm from file to file.

**What the calibrated value is, and is not.** It is not "the instrument's mass accuracy". The
value DIA-NN arrives at also depends on the library it searches with. *Our measurement,* same
six files: a median MS2 value of 10 ppm against the predicted library and 18.5 ppm against an
empirical library on DIA-NN 2.3.0; 19.7 and 12.1 ppm on 1.8.1. (MS1, at 4 to 5 ppm, and the
scan window, at 5, did not move.) That is why each search is calibrated against the library it
uses, and why the narrow-window search has parameters of its own.

**What it costs.**

* The calibration files are searched twice: once to calibrate and once, with the fixed values,
  as part of the search.
* Files are chosen by size, and a file's size is known only once it has been downloaded and
  converted. So no search task starts until every file of that search is ready and calibration
  has finished.
* On the default ``standard`` profile, which runs one task at a time, a run of three files
  takes roughly twice as long for its first pass as it would with the values set.

Setting the three parameters avoids all of this.

**What it means for you.**

* *Mixed instruments or methods.* A search is calibrated as a whole; batches are not calibrated
  separately. A run that mixes instruments or acquisition methods gets one compromise value
  unless you set the values.
* *Adding files to a run and resuming it.* A new file can enter the set of largest files and
  move a median. Every search step then runs again, not just the new file's. This is always
  possible when the run has no more files than ``diann.calibration_n_files``. To prevent it,
  copy the values from ``calibration.tsv`` into the parameters of that search (its last three
  lines give them as settings to put inside ``params { }``). The resumed run then uses exactly
  the same DIA-NN commands, so nothing that already ran is repeated.
* *Instruments and versions.* The three log lines were checked for DIA-NN 1.8.1 and 2.3.0 on
  Orbitrap data converted to mzML and read from Thermo ``.raw`` files. timsTOF and Sciex data
  have not been checked, and no DIA-NN newer than 2.3.0 has been run. The README on ``master``
  (`DIA-NN 2.8 <https://github.com/vdemichev/DiaNN/blob/2e412e78714c472cf461c34ca331139100c4e918/README.md>`__)
  says that for unconverted raw files DIA-NN now takes the mass accuracies "from the instrument
  settings recorded in the first raw data file"; whether it still prints the lines calibration
  reads in that case is not known. If calibration finds no usable file, set the three
  parameters.
* *Resuming a run started with an earlier version of the workflow.* The tolerance flags are
  new on every DIA-NN command, so a resumed run repeats every DIA-NN search step. Library
  prediction is not repeated.


Why a separate calibration step
===============================

DIA-NN's author describes a cheaper way to get the same three numbers. In his step-by-step
recipe for running DIA-NN on a cluster
(`quantms issue 164 <https://github.com/bigbio/quantms/issues/164>`__, 2022, DIA-NN 1.8.1) the
per-file step is run in automatic mode with ``--individual-mass-acc`` and
``--individual-windows``, and the library step then prints one line to read: "Averaged
recommended settings for this experiment". The README on ``master``
(`DIA-NN 2.8 <https://github.com/vdemichev/DiaNN/blob/2e412e78714c472cf461c34ca331139100c4e918/README.md>`__)
points users at that line. It needs no extra searches.

The workflow does not do it that way. These reasons are **ours**:

* With that route the per-file step still runs with a different tolerance for every file. Only
  the setup with the same fixed values in every step was shown to give the output of a single
  DIA-NN job (previous section).
* In our test of that route DIA-NN 2.3.0 printed its "strongly not recommended" warning in the
  library step as well.
* The quantms developers, who use the recipe, note in their code that from DIA-NN 2.5 the
  averaged line is unreliable, and read the per-file logs instead
  (`workflows/dia.nf <https://github.com/bigbio/quantmsdiann/blob/b920876b7f6c68273f4fc9db0f1db4ceda5d3e51/workflows/dia.nf>`__).

The price is the extra searches described above. The maintainer chose this knowing the cost.


Flags that may not be in ``diann.search_params``
================================================

``diann.search_params`` is passed to every DIA-NN step of a search. The run stops at startup if
it contains a flag that the workflow passes itself, or one that would break a step:

* the tolerances, which have their own parameters: ``--mass-acc``, ``--mass-acc-ms1``,
  ``--window``;
* flags that change how the tolerances are found: ``--individual-mass-acc``,
  ``--individual-windows``, ``--quick-mass-acc``, ``--mbr-fix-settings``;
* flags that belong to one step only: ``--reanalyse``, ``--use-quant``, ``--gen-spec-lib``,
  ``--rt-profiling``, ``--id-profiling``, ``--smart-profiling``, ``--full-profiling``;
* inputs, outputs and resources: ``--f``, ``--dir``, ``--lib``, ``--fasta``, ``--threads``,
  ``--temp``, ``--out``, ``--out-lib``, ``--cfg``;
* flags for other kinds of DIA-NN job: ``--predictor``, ``--fasta-search``, ``--convert``;
* flags that switch off an output a later step reads: ``--no-quant-files``,
  ``--no-main-report``, ``--no-skyline``, ``--individual-reports``.

The check compares whole words, and it is made only when ``search_engine`` is ``'diann'``.


Carafe's own DIA-NN search
==========================

When Carafe makes the library and no peptide results file is given, the workflow first runs a
small DIA-NN search of Carafe's input files. That search is a single DIA-NN job, so its files
already share one mass accuracy and scan window, and it is never calibrated. If you have set
all three of ``diann.mass_acc``, ``diann.mass_acc_ms1`` and ``diann.scan_window``, they are
passed to it as well; otherwise it stays on DIA-NN's automatic mode.

Two things follow. Setting the three parameters in a run that was started without them makes
Carafe's search and training run again when the run is resumed. And Carafe's training files can
be different data from the files being quantified, so values that suit one may not suit the
other.
