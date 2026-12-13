=========================================
Searching with Osprey
=========================================

`Osprey <https://github.com/ProteoWizard/pwiz/tree/master/pwiz_tools/Osprey>`__ is the DIA
search engine of ProteoWizard, from the MacCoss lab. It searches DIA data against a spectral
library and writes the results as a BiblioSpec library (``.blib``) that Skyline imports as it
is. With ``search_engine = 'osprey'`` the workflow searches your MS files with Osprey and makes
the Skyline document from that library.

This page says what the workflow does with Osprey, why, and what that means for you. The
parameters themselves are listed in :doc:`workflow_parameters`. Unless a section says otherwise,
what was measured was measured on 2026-12-13, with Osprey 26.1.1.346 (the default image), on
three Thermo Orbitrap ``.raw`` files of human pancreas tissue from PDC study PDC000504 and a
FASTA of 5,108 human proteins (a quarter of the human proteome). No other Osprey version, and
no Astral, timsTOF or Sciex data, was tested.

.. contents:: On this page
   :local:
   :depth: 1


Osprey in the workflow
======================

Osprey is written in C# on .NET 10. The workflow runs it natively on Linux, without Wine, in an
image of its own (``images.osprey``, ``quay.io/protio/osprey``), which is built from the
ProteoWizard source code (`osprey-docker <https://github.com/mriffle/osprey-docker>`__). The tag
of the image is the Osprey version.

The image contains Thermo Fisher's RawFileReader, which is what lets Osprey read ``.raw``
files, under Thermo's own licence. By using the image you agree to that licence; it is in the
image as ``/opt/osprey/EULA.Thermo.txt``.

To search with Osprey, set ``search_engine`` and give a FASTA file. Osprey needs one whether
or not a spectral library is given: the run stops at startup without it.

.. code-block:: groovy

    params {
        search_engine = 'osprey'
        fasta = '/data/human.fasta'
        quant_spectra_dir = '/data/raw'
        quant_spectra_glob = '*.raw'
    }

Everything after the search is as for the other search engines: the Skyline document,
replicate metadata, the quantity tables, the QC report and the upload to PanoramaWeb.


The MS files Osprey reads
=========================

* **Thermo** ``.raw`` **files** are read by Osprey itself. By default they are converted to
  mzML first, as for every search engine; with ``use_vendor_raw = true`` the conversion is
  skipped and Osprey and Skyline read the ``.raw`` files. Of the search engines, DIA-NN and
  Osprey read vendor files.
* **mzML** files are read as they are, so they must be centroided. The mzML files the workflow
  makes with *msconvert* are. Data from other instruments (Sciex, for one) has to be given to
  the workflow as centroided mzML.
* **Bruker** ``.d.zip`` **and** ``.d`` input is refused at startup. Osprey can read a Bruker
  ``.d`` directory, but it ignores the ion mobility of the data, which leaves it no sensible way
  to search timsTOF data. Use DIA-NN for Bruker data.

**Overlapping (staggered) windows** are demultiplexed by *msconvert*
(``msconvert.do_demultiplex``), as for the other search engines. Osprey has a demultiplexer of
its own (``--demux``), which the workflow does not use: it writes cache files that do not
survive the hand-off between the workflow's Osprey steps. ``--demux`` may therefore not be put
in ``osprey.search_params``. As with DIA-NN, ``use_vendor_raw`` cannot be combined with
``msconvert.do_demultiplex``: the run stops at startup and says which one to turn off.

*Measured:* the same three files searched from ``.raw`` (``use_vendor_raw``) and from mzML
gave 1,069 and 1,063 proteins, and 8,237 and 8,183 precursors, in the Skyline document.


The spectral library
====================

Osprey searches a spectral library. Where it comes from:

* **Predicted by Osprey from the FASTA**, when no ``spectral_library`` is given and Carafe is
  not used. Osprey digests the FASTA and predicts the spectra with AlphaPeptDeep and the
  retention times with Chronologer, inside Osprey, on the CPU. The prediction options are in
  ``osprey.library_params`` (see the next section). The predicted library holds a decoy for
  each target, which the search steps are told about.
* **Given by you** with ``spectral_library``: a ``.blib`` (Skyline, BiblioSpec or Osprey), a
  DIA-NN ``.tsv`` library or a DIA-NN 2 ``.parquet`` library. Osprey adds a decoy for each
  target itself. Osprey does not read EncyclopeDIA libraries (``.dlib``, ``.elib``) or DIA-NN
  ``.speclib`` files, and the run stops at startup if it is given one.
* **Made by Carafe** (``carafe.spectra_dir`` and the other Carafe parameters). Carafe then
  writes its library in DIA-NN's ``.tsv`` format, which Osprey reads as it is.

With a library of yours or Carafe's, ``osprey.library_params`` plays no part.

The library Skyline imports is the one Osprey writes at the end of the search,
``osprey.blib``: one entry for each precursor that passed the experiment-level FDR, with the
peak boundaries Osprey chose in each run, which Skyline uses. Its spectra are those of the
library that was searched (predicted or given), not spectra observed in your data. There is no
separate step that builds a library for Skyline, as there is for DIA-NN.

*Measured:* the three files searched against a ``.blib`` made by an earlier DIA-NN run gave a
document of 1,163 proteins and 7,659 precursors, where the predicted library gave 1,063 and
8,183.


Prediction settings match the Skyline template
==============================================

**What the workflow does.** The default ``osprey.library_params`` is::

    --enzyme 1 --miss-c 1 --min-length 8 --max-length 30 --min-pep-charge 2 --max-pep-charge 3 --fix-mod 1 --var-mod 0

That is trypsin, one missed cleavage, peptides of 8 to 30 residues, precursor charges 2 and 3,
carbamidomethylated cysteine and no variable modification (``--var-mod 0``). Osprey's own
defaults differ: two missed cleavages, 7 to 35 residues and oxidized methionine.

**Why.** Skyline keeps a precursor of the library only if the settings of the Skyline document
allow it. The defaults match the default Skyline template (trypsin, one missed cleavage,
carbamidomethylated cysteine, no variable modification, charges 2 and 3) and the length range of
DIA-NN's default prediction (``diann.fasta_digest_params``). A precursor that is predicted
beyond those settings is searched, takes time and memory, and is then dropped from the document
without a message. They also keep the library smaller: Osprey's defaults predicted 4.1 million
precursors for the FASTA of these tests, the workflow's 1.2 million (targets and decoys).

**What it means for you.**

* With a Skyline template of your own (``skyline.template_file``), set ``osprey.library_params``
  to match its digestion, modifications and charges. The enzymes and modifications are given by
  number; ``docker run --rm quay.io/protio/osprey:26.1.1.346 osprey --help`` lists them.
* Osprey predicts fragment intensities for an instrument and a collision energy. Its default is
  ``--ms-instrument Eclipse --nce 27``, which was used for the Orbitrap files of these tests.
  Add ``--ms-instrument`` and ``--nce`` for your instrument and method. According to Osprey's
  help, an instrument name selects one of five groups the model knows: QE (QE, QE+, QEHF,
  QEHFX, Exploris), Lumos (Lumos, Fusion, Eclipse, Astral, Stellar, Velos, Elite and the other
  Tribrids), timsTOF, SciexTOF and ThermoTOF. For an Astral, ``--ms-instrument Astral`` is the
  same group as the default, so the collision energy is the setting to check.
* ``osprey.library_params`` may hold only prediction options. A search option, an input or an
  output there stops the run at startup.


The search parameters
=====================

Osprey's search settings have parameters of their own: ``osprey.resolution``,
``osprey.fragment_tolerance`` with ``osprey.fragment_unit``, ``osprey.run_fdr``,
``osprey.experiment_fdr``, ``osprey.protein_fdr``, ``osprey.fdr_level`` and
``osprey.shared_peptides``. Their defaults are Osprey's own. Any other Osprey option goes in
``osprey.search_params``.

**Every Osprey step of a search is given the same options.** Osprey records a hash of the
search options and of the library in every file it writes, and its two FDR steps refuse a file
whose hash differs. So the workflow builds the option string once and hands the same string to
every step. For the same reason ``osprey.search_params`` may not hold an option that has a
parameter of its own, an option the workflow passes itself (the inputs and outputs,
``--task``, ``--threads``, ``--demux``, ``--spectra-cache`` and the
like), or a prediction option. The run stops at startup with a message that names the option
and says where it belongs.

``osprey.fragment_tolerance`` and ``osprey.fragment_unit`` are set together or not at all.
With neither, Osprey uses its default for the resolution: 10 ppm for high-resolution data,
0.5 m/z for unit-resolution data (an ion trap such as the Stellar).

With ``osprey.resolution = 'auto'``, the default, each scoring and re-scoring step measures the
resolution from its own MS file, and the two FDR steps read it from what the scoring steps
recorded. If your files come from more than one instrument, set ``'hram'`` or ``'unit'`` so that
every file is scored the same way.


The steps, and why the search is split
======================================

Osprey can search a whole experiment in one process. It is also built to be run one stage at
a time (its ``--task`` option), so that a cluster or a workflow engine can spread the work, and
its author documents that the stages run this way give the same library as one process. The
workflow runs the stages as separate steps:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Process
     - What it does
   * - ``OSPREY_PREDICT_LIBRARY`` (once)
     - Predicts the library from the FASTA. Runs only when no library is given and Carafe is
       not used.
   * - ``OSPREY_SCORE`` (per file)
     - Calibrates one MS file against the library, searches it, and trains that run's
       first-pass model.
   * - ``OSPREY_FIRST_PASS_FDR`` (once)
     - The experiment-level first-pass FDR over every file's scores.
   * - ``OSPREY_RESCORE`` (per file)
     - Scores one MS file again with what the first-pass FDR decided for the experiment.
   * - ``OSPREY_SECOND_PASS_FDR`` (once)
     - The second-pass FDR, protein inference and protein FDR over every file, and
       ``osprey.blib``, the library Skyline imports.

**Why split it.** Scoring is the long stage, and as separate steps the files are scored at the
same time, on several machines under SLURM. A per-file step needs the memory of one file, not
of the experiment. And a resumed run repeats only what did not finish. Each MS file is read
twice, once to score and once to re-score, which is also what Osprey does in one process since
version 26.1.1.346, which no longer writes a spectra cache by default.

The two FDR steps are given the names of the MS files, not the files, always in the same
sorted order: Osprey's result depends on the order of the runs.

*Measured,* with the image, before the workflow was written: the stages run as separate
processes gave the same library content as one Osprey process, with a predicted library and
with a DIA-NN ``.tsv`` library, and a search of one file gave the same as one process of one
file.

**A single MS file** is searched with the same steps; the two FDR steps then have one file.
*Measured:* the first of the three files alone gave 844 proteins and 5,898 precursors.

**Multi-batch mode** is supported, as with DIA-NN: every file of every batch is searched in one
Osprey search, with one library, and a Skyline document is made for each batch.


What is not supported
=====================

* A narrow-window (chromatogram library) search: Osprey has none.
  ``chromatogram_library_spectra_dir`` stops the run at startup; use DIA-NN or EncyclopeDIA for
  that.
* The PDC branch: a run with ``pdc.study_id`` must use DIA-NN, as before (``msconvert_only``
  aside).
* Bruker data (see above).


What is published, and what is uploaded
=======================================

Osprey's results are in ``osprey/`` in the results directory (see :doc:`results`):
``osprey.blib``, the predicted library ``osprey.predicted.blib`` when Osprey predicted one, the
logs of the prediction and of the second-pass FDR step, ``osprey_version.txt`` and
``output_file_stats.txt``, and in ``osprey/logs/`` the logs of every per-file step and of the
first-pass FDR step. Osprey writes its log to standard error, so the ``.stderr`` files are the
ones to read; the ``.stdout`` files are empty in a run that went well.

The intermediate files the steps hand each other (per-run scores, calibration, models) are not
published; they stay in the work directory.

``file_checksums.tsv`` has ``osprey.blib`` and the MS files that were searched.

With ``panorama.upload``, ``results/osprey/`` on PanoramaWeb gets ``osprey.blib``, the
predicted library and the logs of the prediction and second-pass steps. The predicted library
is large: 1.65 GB for the FASTA of these tests.

The predicted library can be given back to the workflow as ``spectral_library`` to skip
prediction in a later run with the same FASTA and ``osprey.library_params``. It holds Osprey's
decoys beside the targets, and Osprey refuses a library with decoys unless it is told about
them, so add ``--decoys-in-library`` to ``osprey.search_params`` then. Searched that way, the
library of the Astral test below gave exactly the same result as in the run that predicted it.


Known limitations
=================

**Library prediction can crash.** Osprey 26.1.1.346 can crash part-way through predicting a
large library, with a message from libtorch (``Expected false to be true`` and ``toFloat``).
The cause is a defect in TorchSharp, the library Osprey predicts through, which is to be
reported to Osprey's authors. A small prediction never crashed in our tests; a prediction for
the full settings of Osprey (4.1 million precursors) crashed three times out of three, after 9
to 57 minutes. The workflow does two things about it:

* it makes .NET collect garbage less often (``DOTNET_GCgen0size``), which leaves the defect
  fewer chances to strike. With it, the prediction that had crashed three times completed, at
  the one attempt made. It costs memory: that prediction peaked at 29 GB;
* the prediction step is tried up to three times. A crash leaves nothing to start again from,
  so a retry predicts the whole library again.

**Workarounds for symbolic links.** Nextflow hands each step its input files as symbolic
links, and Osprey 26.1.1.346 cannot use some files that way: it identifies the library by the
size and time of the link rather than of the file, it calls a linked intermediate file
"missing or unreadable", and Thermo's reader cannot open a ``.raw`` file through a link. Each
step therefore gives Osprey the file the link points to, or a hard link or copy of it. This is
invisible in a run that works. It is to be reported to Osprey's authors, and the workarounds can
go when Osprey is fixed.

**No GPU.** The image predicts on the CPU only. Osprey can predict on an NVIDIA GPU, but the
image does not contain the GPU libraries, and the workflow has no parameter for it.

**Fewer identifications than DIA-NN on the test data.** On the three files of these tests the
document had 8,183 precursors with Osprey and 11,266 with DIA-NN 2.3.0 (1,063 and 1,326
proteins), with Osprey's default instrument for prediction. That was not investigated, and three
files of one study are no basis for a comparison of the two programs.


Resources
=========

What each step asks for:

.. list-table::
   :header-rows: 1
   :widths: 30 10 60

   * - Step
     - CPUs
     - Memory
   * - ``OSPREY_PREDICT_LIBRARY``
     - 16
     - 32 GB
   * - ``OSPREY_SCORE``
     - 16
     - 16 GB, or 1.25 times the MS file and the library if that is more
   * - ``OSPREY_FIRST_PASS_FDR``
     - 8
     - 16 GB, or 1.5 times the scores of all files if that is more
   * - ``OSPREY_RESCORE``
     - 8
     - as ``OSPREY_SCORE``
   * - ``OSPREY_SECOND_PASS_FDR``
     - 8
     - 16 GB, or 4 times the re-scored results of all files if that is more

A step never gets more than ``max_cpus`` and ``max_memory`` allow. On the ``standard`` and
``slurm`` profiles these are 8 CPUs and 12 GB unless your configuration raises them, and **12 GB
is not enough to search Orbitrap Astral data against a library predicted from a whole human
proteome**: the scoring step runs out of memory. Set ``max_memory`` to at least ``16.GB``. The
workflow warns at startup when an Osprey search will run under less. Smaller data need less:
three Orbitrap files against a library predicted from a quarter of the human proteome peaked at
6 GB.

*Measured* on 2026-12-13, on one machine with 64 cores, with four HeLa runs from an Orbitrap
Astral (6.3 GB ``.raw`` files, 2 m/z windows, 20 minute gradient; PRIDE PXD056793) read
directly (``use_vendor_raw``), and the human Swiss-Prot FASTA (20,429 proteins) with the
default ``osprey.library_params``:

* prediction: 4,488,454 precursors (targets and decoys; a 6.4 GB library) in 16.6 minutes with
  16 CPUs, peak 21.4 GB. With 8 CPUs and a 12 GB cap it took 21 minutes and peaked at 10 GB.
* scoring, per file: 10.6 to 12.1 minutes with 8 threads, 8.6 to 9.0 with 16, 7.2 to 7.9 with
  32. Reading a ``.raw`` file is single-threaded, so more threads help less and less. With no
  cap a task held about 24.5 GB; under a 16 GB cap it held 16.5 GB and took no longer, the .NET
  garbage collector working within the cap. Under 12 GB it failed.
* the first-pass FDR: 2.3 minutes, 8 GB. Re-scoring, per file: about 3 minutes, 15 GB, 3 to 5
  cores busy. The second-pass FDR: 1.5 to 2.2 minutes, 8.4 GB.
* the whole Osprey search of the four files took about 33 minutes with each file's steps in
  parallel; the Skyline import that followed took 7 to 8 minutes per file. The document had
  10,537 proteins and 148,849 precursors.

Not measured yet: dozens or hundreds of files (the two FDR steps read every file's results, and
their memory grows with them), MS files of 10 GB or more, and SLURM.
