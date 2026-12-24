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
  made on 2026-11-30 and 2026-12-01 with DIA-NN 1.8.1 (the default image) and 2.3.0. Unless a
  section says otherwise the data was three or six human DIA files from PDC study PDC000504
  (Thermo Orbitrap); the sections on narrow-window data used six gas-phase-fractionation files
  and three wide-window files of human CSF (Orbitrap Exploris 480). No other DIA-NN version,
  and no timsTOF or Sciex data, was tested.

.. contents:: On this page
   :local:
   :depth: 1


The steps
=========

A DIA-NN search has two halves, and each half has a step that runs once per MS file and a step
that runs once for all of them:

.. list-table::
   :header-rows: 1
   :widths: 22 28 50

   * - Half
     - Process
     - What it does
   * - Build an empirical library
     - ``DIANN_FIRST_PASS`` (per file)
     - Searches one file against the starting library (predicted from the FASTA, supplied by
       you, or made by Carafe) and writes its ``.quant`` file.
   * -
     - ``DIANN_ASSEMBLE_LIBRARY`` (once)
     - Reads every ``.quant`` file and writes the empirical library: the precursors that were
       found, with their observed retention times.
   * - Search and summarise
     - ``DIANN_SECOND_PASS`` (per file)
     - Searches one file against the empirical library and writes its ``.quant`` file.
   * -
     - ``DIANN_SUMMARY`` (once)
     - Reads every ``.quant`` file and writes the report that, with the library, becomes the
       spectral library Skyline uses.

Before either half, ``DIANN_CALIBRATE`` runs on a few files if one of the search's three
tolerance parameters is not set (see `Calibration when a value is not set`_).

**Without narrow-window data** both halves run on the files to be quantified: every file is
searched twice, first against the starting library and then against the empirical library
built from all of them. This is DIA-NN's match-between-runs (MBR), run as separate steps (see
`The second pass is a per-file step`_).

**With narrow-window data** (``chromatogram_library_spectra_dir``) the first half runs on the
narrow-window files and the second half on the files to be quantified. Each file is searched
once.

``DIANN_FIRST_PASS`` and ``DIANN_SECOND_PASS`` are the same process under two names (it was
called ``DIANN_QUANT`` before). The two names exist so that each pass can be given its own
resources in a configuration file; see :doc:`workflow_parameters`.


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
  prediction is repeated as well, unless your configuration sets ``diann.fasta_digest_params``
  itself: its default changed at the same time (see `The default digest: charge 2 and 3, and
  no methionine excision`_). *Our measurement* (three files, DIA-NN 1.8.1, default digest): a
  run made with the earlier version and resumed with this one repeated library prediction and
  every DIA-NN, BlibBuild and Skyline step. Only the converted mzML files, which are kept in
  a cache of their own, were reused.
* *Error strategies.* If a configuration sets ``errorStrategy = 'ignore'`` for
  ``DIANN_CALIBRATE`` and a calibration task fails, no values can be chosen and that search
  does not start: the run ends without DIA-NN results (with Skyline on, it stops with a
  ``Join mismatch`` error). It never searches without the three values. Set the three
  parameters, or leave the error strategy at its default, which stops the run on the failure.


Why a separate calibration step
===============================

DIA-NN's author describes a cheaper way to get the same three numbers. In his step-by-step
recipe for running DIA-NN on a cluster
(`quantms issue 164 <https://github.com/bigbio/quantms/issues/164>`__, April 2022) the
per-file step is run in automatic mode with ``--individual-mass-acc`` and
``--individual-windows``, and the library step then prints one line to read: "Averaged
recommended settings for this experiment". Done that way it needs no extra searches. The README
on ``master``
(`DIA-NN 2.8 <https://github.com/vdemichev/DiaNN/blob/2e412e78714c472cf461c34ca331139100c4e918/README.md>`__)
points users at the same line, there as the result of a separate run on several representative
files.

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


The second pass is a per-file step
==================================

**What the workflow does.** DIA-NN's match-between-runs is two passes: search every file against
the starting library and build an empirical library from what was found, then search every file
again against that library. DIA-NN can do both in one job (``--reanalyse``). The workflow
instead runs them as the four steps in the table above, on every DIA-NN version, so the second
pass is one task per file, like the first.

Until December 2026 the second pass was a single task, ``DIANN_MBR``, that searched the files
one after another.

**Why.** One job for the second pass searches the files in series, needs every MS file on one
machine, and cannot be resumed part-way; with hundreds of files it becomes the longest step of
the run. For large experiments DIA-NN's author recommends reproducing MBR in two steps. README
of the 2.3 release and on ``master``
(`2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__; not in
earlier READMEs):

    Note that during MBR search DIA-NN only stores .quant files on disk during the first pass,
    whereas during the second pass they are stored in-memory, increasing RAM usage for large
    experiments. MBR is just a convenience feature, for large experiments we recommend to
    reproduce it with a two-step procedure (create an empirical library and then analyse with
    this library) as described above.

And elsewhere:

* `Issue 1669 <https://github.com/vdemichev/DiaNN/issues/1669>`__ (2025): "first and second MBR
  passes can definitely be run separately on different instances".
* `Discussion 1414 <https://github.com/vdemichev/DiaNN/discussions/1414>`__ (2025): "just use
  the created empirical lib to analyse .d files anew (with MBR off), i.e. this way manually
  'reproducing' DIA-NN's MBR strategy."
* `Discussion 616 <https://github.com/vdemichev/DiaNN/discussions/616>`__ (2023): "You can
  always reproduce the MBR manually with two pipeline steps though (results will not be
  identical but will be similar in performance)."
* `quantms issue 164 <https://github.com/bigbio/quantms/issues/164>`__ (2022) gives the steps
  one by one.

What the README describes "above" that sentence is an empirical library made from a selection
of 20 to 100 good runs, then a search of the whole experiment with it. The workflow keeps the
two steps but builds the library from every file and runs each step as one task per file,
which is the layout of the quantms recipe. That combination is **ours**, not a recommendation
of the author's.

*Our measurements*, against DIA-NN's own one-job MBR on the same files with the same
tolerances:

* **DIA-NN 2.3.0:** the report and the empirical library are byte-for-byte identical, with a
  library predicted from the FASTA (three files, and six files with the full human FASTA),
  with vendor raw input, and with a Carafe library.
* **DIA-NN 1.8.1:** the empirical library is identical; the report is not quite. A small
  share of its rows (a run and a precursor) is in one report and not in the other:

  .. list-table::
     :header-rows: 1
     :widths: 46 18 18 18

     * - Search
       - Rows only in the one-job report
       - Rows only in the new report
       - Median q-value of those rows
     * - Three files, predicted library, reduced FASTA
       - 0.27%
       - 0.31%
       - 0.009
     * - Six files, predicted library, full human FASTA
       - 0.61%
       - 0.60%
       - 0.008
     * - Three files, user-supplied ``.blib`` library
       - 1 row of 21,277
       - 1 row of 21,277
       - 0.010
     * - Three files, Carafe library
       - 0.86%
       - 0.81%
       - 0.006

  Most of the rows that differ sit just under the 1% q-value threshold, but not all of them:
  with six files a twentieth of them had a q-value below 0.0005, and with the Carafe library
  below 0.0002. With the Carafe library the rows the two reports share also differed more
  than elsewhere (``Precursor.Quantity`` by more than two-fold in 1.3% of them, against 0.04%
  and 0.16% in the first two rows of the table). For the small differences of the first two
  rows the cause was not found (library format, FASTA, protein inference and thread count
  were ruled out). The maintainer accepted these differences, the Carafe one included
  (2026-12-01), in exchange for one way of running DIA-NN on every version; there is no
  parameter to switch back to the one-job second pass.

**DIA-NN 1.8.1 with a Carafe library: the second pass scores with fewer fragments.** This is
the one case where the two forms were found to do something different, not merely to land on
either side of a threshold. *Our measurement,* three files, the same Carafe library and
tolerances on both sides:

* In 62% of the rows the two reports share (17,911 of 29,070), the new per-file second pass
  quantified the precursor with fewer fragment ions than the one-job form had, and in no row
  with more: 9.1 fragments per row on average against 10.1. With a library predicted by
  DIA-NN the two forms used the same number of fragments in every row.
* The one-job form used up to 12 of the fragments the Carafe library lists for the precursor
  (a Carafe library entry has a median of 12 fragments and up to 20). The per-file form used
  the fragments of the empirical library that DIA-NN wrote to disk after the first pass, and
  that library has fewer for many precursors (9.7 on average). *Our reading of this, not
  something DIA-NN's author has said:* in one job, DIA-NN 1.8.1 runs the second pass from the
  library it holds in memory, with the original fragment lists, while a separate second pass
  can only load what was saved. Why DIA-NN saves fewer fragments was not established.
* What it changed: precursors at 1% global q-value in DIA-NN's report 12,517 with the one-job
  form and 12,473 with the per-file form (0.35% fewer); precursors in the Skyline document
  11,531 and 11,498 (0.3% fewer). Of the precursor and replicate pairs in both Skyline
  documents, 1.2% had a fragment peak area more than 10% apart and 0.09% more than two-fold;
  0.3% had a retention time more than 0.1 minute apart. DIA-NN's own quantities differed
  more than that, but the workflow does not use them: Skyline integrates the peaks, and the
  spectra it is given are the same in both forms.
* **DIA-NN 2.3.0 does not show this.** With a Carafe library its two forms gave byte-identical
  reports, although the saved empirical library is shorter than the Carafe library there too.
* Not measured: a user-supplied library in a text format with long fragment lists, on 1.8.1.
  It may behave as the Carafe library does. A user-supplied ``.blib`` library did not (one
  row of 21,277 differed).

**What it means for you.** If you use Carafe with the default DIA-NN image (1.8.1), expect
about 0.3% fewer precursors than the one-job second pass gave, on the evidence of one
three-file test. With a DIA-NN 2.x image there is no difference.

**The library is made with** ``--rt-profiling``. In the author's cluster recipe that is the
mode "which I strongly recommend", and the README from 1.9.2 on says "IDs, RT & IM profiling is
strongly recommended for almost all workflows" (the README of 1.8.1 recommended smart profiling
instead). It is also what the workflow passed to its one-job second pass before.

**How much each step asks for.** The per-file steps ask for 8 CPUs; the second pass asks for
less memory than the first (at least 8 GB against 16 GB), because it searches a small library.
On how many cores such a search can use, the author
(`issue 1669 <https://github.com/vdemichev/DiaNN/issues/1669>`__): "Library-based, second-pass,
etc - it will often be that the actual search takes just several seconds, and the time-limiting
steps are raw data load from disk, NN training, etc - in this case instances with may cores
make little sense." (the typo is the original's). He is speaking of searches that load raw
data, not of the library and summary steps, and not of memory; those figures are ours.
*Our measurements,* six files and a library
of 3.1 million precursors: the second pass stayed under 1.2 GB and stopped getting faster
beyond 8 threads on 2.3.0 and 4 on 1.8.1; the library and summary steps used at most 3 GB and 5
cores. Their memory with hundreds of files has not been measured.

**What it means for you.**

* A configuration with ``withName: DIANN_MBR`` no longer matches anything. Use
  ``DIANN_SECOND_PASS`` for the per-file searches of the second pass, or
  ``DIANN_ASSEMBLE_LIBRARY`` and ``DIANN_SUMMARY`` for the two steps that read every file's
  result. See :doc:`workflow_parameters`.
* No step needs all the MS files on one machine any more.
* The first half's files are published under ``diann/first_pass/``, without its ``.quant``
  files; the ``.quant`` files in ``diann/``, and uploaded to Panorama, are those of the second
  pass (see :doc:`results`).
* On DIA-NN 1.8.1 a small share of identifications changes, as described above.
* Resuming a run that was started before this change repeats every DIA-NN search step.
* On every DIA-NN 2.x version each per-file task that searches a parquet library also writes a
  copy of that library in Skyline's format, and a one-file report, into its work directory.
  They are not published, but with many files they add up on the disk that holds ``work/``.


A search of a single file
=========================

**What the workflow does.** A DIA-NN search of one MS file runs the same steps as a search of
many: calibration when a tolerance is not set, the first pass, the library, the second pass and
the summary, each on the one file. The same holds for a narrow-window search of one file. Until
December 2026 the workflow stopped a run in which a DIA-NN search had fewer than two files.

**Why.** The old rule came from DIA-NN's own match-between-runs. Given one file, DIA-NN turns it
off (``WARNING: MBR turned off, at least two files are required`` on 2.3.0) and searches once.
What that one job writes cannot be made into a library for Skyline:

* DIA-NN 2.3.0 does not write the ``.skyline.speclib`` that BlibBuild reads.
* The report lists precursors that the library does not hold. On one file of our test data the
  report had 8,466 precursors and the library 7,778 on DIA-NN 1.8.1, and 8,733 against 7,951 on
  2.3.0. BlibBuild then stops with ``could not find precursorId``: seen on 1.8.1 with those
  two files, and on 2.3.0 with the report and the library our own library step makes from the
  same pass, which held 8,340 precursors.

The workflow's own steps do not use DIA-NN's match-between-runs, and the report of the second
pass lists only precursors of the library that was searched, so they work on one file as they
are. Running them on one file is **our** choice and our measurement. DIA-NN's author has said
nothing about a second pass over a single file that we found, beyond turning it off in DIA-NN's
own.

**What it means for you.**

* One file in ``quant_spectra_dir`` is enough, and so is one in
  ``chromatogram_library_spectra_dir``.
* With one file the second pass has no other file to learn from, so it adds nothing and can
  lose a little. Measured on one file (human, Orbitrap, the reduced FASTA of our test data): of
  the precursors a single pass reports at 1% FDR, the final report held 8,462 of 8,466 on
  DIA-NN 1.8.1 and 8,312 of 8,733 on 2.3.0, and no precursor that the single pass did not
  have. On 2.3.0 most of the difference is already there in the library DIA-NN wrote from the
  first pass, which held 8,340 of them.
* Calibration then rests on that one file: there is no median over several.


What a resumed run repeats
==========================

Measured with DIA-NN 2.3.0 on three files, then with a fourth file added to the same run
(``-resume``):

.. list-table::
   :header-rows: 1
   :widths: 34 66

   * - Change
     - DIA-NN steps that run again
   * - Nothing
     - None. (The Skyline import, merge and report steps always run again.)
   * - A file added, the three tolerance parameters set
     - The new file's first pass; the library step; the second pass of **every** file (the
       library changed); the summary step; then the Skyline library and document.
   * - A file added, tolerances calibrated
     - As above, and also: the calibration of the new file if it is among the largest, and,
       **if a median moves, the first pass of every file**. In the test the new file moved the
       MS2 value from 10 to 11 ppm, and all four first-pass searches ran again.
   * - The values from ``calibration.tsv`` copied into the parameters, nothing else changed
     - None.

So with tolerances set, adding files costs one first-pass search per new file plus a second
pass of everything, which is cheap. With tolerances calibrated it can cost a full run. If you
expect to add files, set the three parameters (see `Calibration when a value is not set`_).


Narrow-window data: build the library, then search once
=======================================================

**What the workflow does.** The narrow-window files are searched to build a library and nothing
more: a first pass over each file, then the library. The files to be quantified are then
searched **once** against that library, with match-between-runs (MBR) off.

Before this change both searches were full two-pass searches: the narrow-window search ran a
second pass whose result was thrown away, and the files to be quantified were searched against
the narrow-window library with MBR on.

**Why the narrow-window search stops at its library.** DIA-NN's README
(`1.8.1 <https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md>`__ and
`1.9.2 <https://github.com/vdemichev/DiaNN/blob/1.9.2/README.md>`__):

    MBR should not be used for non-quantitative experiments, that is when you only want to
    create a spectral library, which you would then use on some other dataset.

*Our measurement:* the library is the same whether or not the second pass runs.

**Why the files to be quantified are searched once.** The narrow-window library is an empirical
library made from DIA data, and DIA-NN's author says, repeatedly, not to use MBR with one:

* README of the 2.0 to 2.3 releases
  (`2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__): "Always
  use MBR for quantitative analyses (as opposed to analyses just aimed at creating an empirical
  library), unless you are analysing with a DIA-based empirical library (in that case do not
  use MBR)."
* README on ``master``
  (`DIA-NN 2.8 <https://github.com/vdemichev/DiaNN/blob/2e412e78714c472cf461c34ca331139100c4e918/README.md>`__):
  "MBR should be turned off when analysing using an empirical library generated by DIA-NN."
* `Discussion 493 <https://github.com/vdemichev/DiaNN/discussions/493>`__ (2022): "in general
  don't want to use MBR with highly-specific libs, like most DIA-derived libs are."
* `Discussion 444 <https://github.com/vdemichev/DiaNN/discussions/444>`__ (2022), about a second
  search against a library made by a first: "here it must be off, as the newly created
  DIA-based lib is super project-specific".

*Our measurement,* on stand-in data (the six PDC files, searched against an empirical library
made from them): with MBR on, 52,829 precursors against 53,985 with it off on DIA-NN 2.3.0, and
43,295 against 48,581 on 1.8.1.

*Our measurement of the whole change,* on real narrow-window data (the CSF files described
under `The profiling mode of the narrow-window library`_, the earlier code against this one,
tolerances the same on both sides): precursors at 1% global q-value in DIA-NN's report went
from 2,580 to 3,686 on DIA-NN 1.8.1 and from 3,395 to 3,589 on 2.3.0. Two things about those
numbers. On 1.8.1 most of the step is not new identifications: the earlier report held 3,243
precursors in all, of which its second pass left 2,580 under 1% global q-value, and a single
pass has the same 3,243 under it; only the rest, 3,243 to 3,686, comes from the profiling
mode. And on 2.3.0 the number of precursors found in **all three** files fell, from 3,040 to
2,826 (on 1.8.1 it rose, from 2,485 to 3,000): a single pass does not fill in across runs as
MBR did.

**What it means for you.**

* Results of runs with narrow-window data change, as measured above on one dataset.
* The narrow-window search's files are published under ``diann/subset_library/``, without
  the ``.quant`` files of the narrow-window files, and the library has a new name there (see
  :doc:`results`).
* The ``.quant`` files in ``diann/``, which are also what is uploaded to Panorama, are those of
  the search against the narrow-window library.
* Resuming a run that was started before this change repeats every DIA-NN search step.


The library and summary steps get file names, not files
=======================================================

**What the workflow does.** ``DIANN_ASSEMBLE_LIBRARY`` and ``DIANN_SUMMARY`` are given the
``.quant`` files and the *names* of the MS files. The MS files themselves are not copied or
linked to those tasks.

**Why.** DIA-NN does not read the MS files in these steps, so staging them only costs disk,
transfer time (on AWS Batch every input is downloaded to the instance) and a large machine.
DIA-NN's author, in his recipe for running DIA-NN on a cluster
(`quantms issue 164 <https://github.com/bigbio/quantms/issues/164>`__, 2022), on the library
step:

    No access to the raw data is required, if DIA-NN is supplied with the --rt-profiling command,
    which I strongly recommend.

and, of the files listed with ``--f``: "they don't need to be accessible, these file names are
only used to infer .quant files file names". On the final step
(`discussion 1414 <https://github.com/vdemichev/DiaNN/discussions/1414>`__, 2025): "referencing
all raw files (don't need to be present on the PC) with --f".

*Our own findings:* it works on DIA-NN 1.8.1 and 2.3.0, and with ``--id-profiling`` as well as
``--rt-profiling``. And one thing that needed guarding: **DIA-NN does not fail when a ``.quant``
file is missing or cannot be used.** It tries to open the MS file, cannot, leaves that run out,
and finishes normally. The result would be a library or a report built from fewer runs than you
gave it. So both steps check, before DIA-NN runs, that the ``.quant`` file of every MS file is
there, and afterwards that DIA-NN's log says it read all of them; either check failing stops
the run.

**What it means for you.** These two steps no longer need the disk space or the instance size
that the MS files would. Two warnings that DIA-NN 2.3.0 prints in them are expected:
``it is strongly recommended to enable MBR when analysing with a large library`` in the library
step, and ``FASTA is provided while protein inference is disabled`` in the summary step.


The profiling mode of the narrow-window library
===============================================

**What the workflow does.** The library made from the narrow-window files is built with
``--rt-profiling`` (in DIA-NN's interface, "IDs, RT & IM profiling"), the mode used for every
other library the workflow builds. Until this change it was built with ``--id-profiling``.

**Why.** This choice is **the maintainer's, made from our own measurement on one dataset**
(2026-12-01). It does not rest on anything DIA-NN's author has said about narrow-window data;
we found no such statement for either mode. The narrow-window test data (six
gas-phase-fractionation files and three wide-window files of human CSF, Orbitrap Exploris 480)
was run both ways with everything else the same, tolerances included. What the search of the
three wide-window files against each library gave:

.. list-table::
   :header-rows: 1
   :widths: 40 15 15 15 15

   * -
     - 1.8.1, IDs
     - 1.8.1, RT
     - 2.3.0, IDs
     - 2.3.0, RT
   * - Precursors at 1% global q-value (DIA-NN's report)
     - 3,243
     - 3,686
     - 3,567
     - 3,589
   * - Of those, found in all three files
     - 2,610
     - 3,000
     - 2,776
     - 2,826
   * - Protein groups those precursors belong to
     - 416
     - 477
     - 408
     - 412
   * - Protein groups at 1% global protein-group q-value (``Global.PG.Q.Value``)
     - 329
     - 401
     - 372
     - 380
   * - Precursors in the Skyline document
     - 3,014
     - 3,423
     - 3,291
     - 3,315
   * - Median difference between the observed retention time and the one DIA-NN predicts
       from the library (``Predicted.RT``), minutes
     - 0.274
     - 0.051
     - 0.225
     - 0.105

"IDs" is ``--id-profiling`` and "RT" is ``--rt-profiling``. With ``--rt-profiling`` the search
found more on both versions (14% more precursors on 1.8.1, under 1% more on 2.3.0), and the
retention times predicted from the library were closer to those observed in the wide-window
files.

**The nearest statements by DIA-NN's author** are about library generation in general. The
README of `1.9.2 <https://github.com/vdemichev/DiaNN/blob/1.9.2/README.md>`__ and the
`2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__:

    IDs, RT & IM profiling is strongly recommended for almost all workflows. When analysing
    with a high-quality project-specific library, can switch to IDs profiling.

The `1.8.1 README <https://github.com/vdemichev/DiaNN/blob/1.8.1/README.md>`__ said the same
of another mode: "Smart profiling is strongly recommended for almost all workflows. When
analysing with a high-quality project-specific library, can switch to IDs profiling or IDs, RT
and IM profiling." Neither says which mode suits a library built from narrow-window data.

**What it means for you.** Results of runs with narrow-window data differ from those of
earlier versions of the workflow. One dataset from one instrument decided this. The mode
is not a parameter, and the profiling flags are among those that may not be put in
``diann.search_params`` (see below).


How the report and the library are paired for Skyline
=====================================================

The first two choices here are **ours entirely**; DIA-NN's author has said nothing about them
that we found. The third follows from something he has said.

* **The summary step does not generate a library.** Its report is paired, for BlibBuild, with
  the speclib of the library that was searched. A report from a single-pass search paired with a
  library generated in that same step makes BlibBuild fail with ``could not find precursorId``.
* **``--direct-quant`` in the library step and ``--no-prot-inf`` in the summary step**, on DIA-NN
  versions that write parquet files (1.9 and later). With these two the library and the report
  are byte-for-byte what DIA-NN's built-in match-between-runs writes on 2.3.0.
  ``--direct-quant`` skips the training of DIA-NN's QuantUMS quantification, which nothing
  downstream uses: Skyline does the quantification. On DIA-NN 1.8.1 neither flag is passed and
  protein inference stays on; in the author's recipe it happens at the final step
  (`quantms issue 164 <https://github.com/bigbio/quantms/issues/164>`__).
* **File names are sorted before every step that takes more than one file.** DIA-NN's author
  says that the order of the runs affects the library made from DIA data (a minor effect) and
  quantification (a major one), and that this is by design
  (`issue 914 <https://github.com/vdemichev/DiaNN/issues/914>`__). A fixed order also keeps a
  resumed run from repeating these steps.


The default digest: charge 2 and 3, and no methionine excision
===============================================================

**What the workflow does.** When DIA-NN predicts the starting library from the FASTA, the
default ``diann.fasta_digest_params`` now limits precursors to charges 2 and 3
(``--max-pr-charge 3``). It does not ask for N-terminal methionine excision
(``--met-excision``).

**Why charge 3.** This one is **ours**. The default Skyline template accepts precursor charges 2
and 3 only, and Skyline keeps a library precursor only if its own settings allow it. Without the
limit DIA-NN predicted and searched charge 4 as well, and every such precursor was then dropped
from the document: *our count* on six test files was 2,315 of 53,843 library precursors, exactly
the difference between the library and the document. Limiting the charge also makes the
predicted library about 28% smaller, so prediction and the first pass are quicker. On what it
costs, DIA-NN's author, asked whether limiting the charge range to 2-3 reduces identifications
(`discussion 446 <https://github.com/vdemichev/DiaNN/discussions/446>`__, 2022, about a
phosphopeptide search with DIA-NN 1.8.1): "No or 1-2% loss of IDs in most cases".

**Why not** ``--met-excision``. DIA-NN's README
(`2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__; the 2.0
README has the same sentence, and later ones say it in slightly different words) says of
this option: "Always use this when the database contains actual proteins, rather than just a
set of individual peptides." The workflow still leaves it out, and this is **our** choice:
Skyline builds its peptide list by digesting the FASTA itself, and its digest has no N-terminal
methionine excision, so those peptides would be searched, put in the library, and then dropped
from the document, the same waste the charge limit removes. This was established by reading
Skyline's code, not by a run. Making these peptides usable end to end is on the list of planned
enhancements.

**What it means for you.**

* The defaults assume the default Skyline template: precursor charges 2 and 3, peptide length 8
  to 40, one missed cleavage. **If you use a template of your own with other settings, change**
  ``diann.fasta_digest_params`` **to match**, or precursors will be dropped from the document
  (or never searched) without a message.
* If you want methionine-excised peptides in DIA-NN's own report, add ``--met-excision`` to
  ``diann.fasta_digest_params``. They will not reach the Skyline document.
* **With a Carafe library the charge limit does not apply.** These parameters shape only the
  library DIA-NN predicts. Carafe's own defaults still produce charge-4 precursors (600 of the
  13,362 precursors of the final library in *our* one test, three files on DIA-NN 2.3.0), and
  the default Skyline template drops them as before.
* **A configuration made with the configuration builder keeps the old digest string.** The
  builder writes ``diann.fasta_digest_params`` into every DIA-NN configuration, so an existing
  file pins the value it was made with, and loading it into the new builder keeps it. To get
  the new default, add ``--max-pr-charge 3`` to that line yourself, or delete the line.
* **The modification options are not part of this string any more** (December 2026). The
  default used to hold ``--unimod4`` (carbamidomethylated cysteine); the workflow now writes
  that option, and the options for variable modifications, itself, from the ``modifications.*``
  parameters (:doc:`modifications`). A ``diann.fasta_digest_params`` that holds a modification
  option stops the run at startup, with a message that names the option. That is the case for
  every DIA-NN configuration made with the configuration builder before this change: delete
  ``--unimod4`` from that line, or delete the line. A string that was written without
  ``--unimod4`` is given it now: for samples that are not alkylated, set
  ``modifications.fixed = []``.
* Resuming a run that was started before this change repeats library prediction and everything
  after it. With Carafe, that includes Carafe's own library, search and training.


Modifications: which DIA-NN step is told, and site scoring
==========================================================

**What the workflow does.** The modifications are parameters of the workflow
(``modifications.fixed``, ``modifications.variable``, ``modifications.max_variable``;
:doc:`modifications`), and it writes DIA-NN's options from them:

* **Library prediction** is given ``--unimod4`` for carbamidomethylated cysteine, one
  ``--var-mod UniMod:<id>,<mass>,<sites>`` for each variable modification, and
  ``--var-mods <most per peptide>``. With ``GG@K`` it also gets ``--no-cut-after-mod UniMod:121``.
  These are what make modified precursors exist; nothing else does.
* **Every search step** (calibration, both passes, library assembly, summary) is given the same
  ``--var-mod`` options again when the DIA-NN image is version 2 or later and
  ``diann.site_scoring`` is ``true`` (the default). With DIA-NN 1.8.1 the search steps are
  given no modification option.
* With DIA-NN 2 and ``diann.site_scoring = false`` the search steps are given no ``--var-mod``.
  They are given one thing: ``--mod UniMod:<id>,<mass>`` for a modification whose name DIA-NN
  does not know (methylation, which only a library of your own can hold), so that DIA-NN does
  not report an unknown modification.
* ``--monitor-mod`` is never given.
* You may not write these options yourself, in ``diann.fasta_digest_params`` or in
  ``diann.search_params``: the run stops at startup (:doc:`modifications`). The one exception
  is ``--mod`` in ``diann.search_params``, for a library of your own with a modification that
  is not in the workflow's table.

**Why one option per modification.** *Ours:* DIA-NN ignores a second ``--var-mod`` with the same
name, without a message (DIA-NN 1.8.1 and 2.3.0: acetyl on the protein N-terminus and, in a
second option, on lysine gave the N-terminal one only). So the sites of one modification are
joined in one option, ``STY``.

**Why the search steps are told, with DIA-NN 2.** The *author's* documentation (README of the
DIA-NN 2.3 time, "PTMs and peptidoforms"): "Essential: the variable modifications you are looking
for must be specified as variable ... both when generating an in silico predicted library and
also when analysing the raw data using any predicted or empirical library." Declaring them in a
search step is what switches peptidoform scoring and site localization on in DIA-NN 2. *Ours:*
without the options DIA-NN 2.3.0 still finds the modified precursors, because they are in the
library, but it does not test where the modification sits, and it fills the confidence columns
of its report with constants that read as certainty (``PTM.Site.Confidence`` 1 and
``Peptidoform.Q.Value`` 0 in every row). With them it reported a fifth fewer phosphorylated
precursors and nearly the same phosphopeptides (:doc:`modifications` has the numbers). The
workflow makes this a parameter, on by default, because the cost is real and the choice is
the user's.

**Why not with DIA-NN 1.8.1.** *Ours*, on two files: ``--var-mod`` in the search steps of 1.8.1
changed nothing (the final reports were the same but for the file path column). The option
that does switch its modification scoring on, ``--monitor-mod``, changes how ``Global.Q.Value``
is computed, which is the one column BlibBuild filters on when it makes the library for
Skyline: of 8,921 spectra 1,108 were left, and no modified peptide. So with 1.8.1 nothing is
added, and the workflow says at startup that site scoring needs a DIA-NN 2 image.

**Why** ``--mod``. *Ours* (DIA-NN 2.3.0): a search step that is given a library with a
modification name DIA-NN does not know, and is not told about it, prints "ERROR: below are the
unknown modifications found in the library" and "disabling all algorithms that rely on library
peptide fragmentation", and carries on with exit status 0. DIA-NN 1.8.1 says nothing.

**What it means for you.**

* Do not write modification options into ``diann.fasta_digest_params``: the run stops at
  startup when it finds one there.
* The predictor of DIA-NN knows carbamidomethylated cysteine, oxidized methionine,
  phosphorylation of S, T and Y, GlyGly on lysine, deamidated N and Q and acetylation of the
  protein N-terminus. *Ours:* for any other modification DIA-NN 1.8.1 leaves the peptides out
  of the library with one warning line, and 2.3.0 predicts them as if they were unmodified
  without a word, both with exit status 0. The workflow therefore refuses them at startup when
  DIA-NN predicts the library.
* DIA-NN 2 writes site tables (``report.phosphosites_90.tsv`` and others) beside its report
  when it scores sites. The workflow does not collect them.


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
  ``--no-main-report``, ``--no-skyline``, ``--individual-reports``;
* the modification options, which the workflow writes from the ``modifications.*`` parameters
  and ``diann.site_scoring``: ``--var-mod``, ``--var-mods``, ``--fixed-mod``, ``--unimod4``,
  ``--unimod35``, ``--monitor-mod``, ``--unimod1-var``, ``--unimod1-fixed``,
  ``--lib-fixed-mod``, and the four that change DIA-NN 2's peptidoform scoring whatever
  ``diann.site_scoring`` says, ``--peptidoforms``, ``--no-peptidoforms``, ``--proteoforms`` and
  ``--mod-no-scoring``.
  ``--mod``, which only declares the name and mass of a modification, is allowed
  (:doc:`modifications`).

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

The outputs of this search, and the library DIA-NN predicts for it, are published in
``carafe/diann_search/``, so that ``diann/`` holds the main search only. The search outputs used
to be written to ``diann/`` itself, where its logs and those of the main search overwrote each
other, and for a short time to ``diann/carafe_search/``.
