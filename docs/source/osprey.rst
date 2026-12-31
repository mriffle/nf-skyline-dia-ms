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
what was measured was measured on 2026-12-13 with Osprey 26.1.1.346, and the tests were run
again on 2026-12-14 with Osprey 26.1.1.348 and on 2026-12-28 with Osprey 26.1.2.361, the
default image now, on
three Thermo Orbitrap ``.raw`` files of human pancreas tissue from PDC study PDC000504 and a
FASTA of 5,108 human proteins (a quarter of the human proteome). Some sections also report tests on
Orbitrap Astral data and say so. No other Osprey version, and no timsTOF, Sciex or unit-resolution
(ion trap) data, was tested.

**Osprey 26.1.2.361 integrates some peaks over a wider window than the versions before it.** Where
a peak's boundaries in one run were narrower than that peptide's usual peak width over the runs,
it widens them. With the three test files it found 8,158 precursors, all of them among the
8,183 that 26.1.1.348 found; of their peak areas in the Skyline document 78% were the same, 20%
larger and 2% smaller. Do not compare the areas of a search made with one of these versions
with those of a search made with the other.

.. contents:: On this page
   :local:
   :depth: 1


Osprey in the workflow
======================

Osprey is written in C# on .NET 10. The workflow runs it natively on Linux, without Wine, in an
image of its own (``images.osprey``, ``quay.io/protio/osprey``), which is built from the
ProteoWizard source code (`osprey-docker <https://github.com/mriffle/osprey-docker>`__). The tag
of the image is the Osprey version. A second image (``images.osprey_gpu``) is used only with
``carafe.use_gpu`` (see `Using a GPU`_).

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

* **Predicted by Osprey from the FASTA**, when no ``spectral_library`` is given. Osprey digests the FASTA and predicts the spectra with AlphaPeptDeep and the
  retention times with Chronologer, inside Osprey, on the CPU or on a GPU (see `Using a GPU`_). The prediction options are in
  ``osprey.library_params`` (see below). The prediction models can be tuned on MS files of yours
  first (see the next section). The predicted library holds a decoy for each target, which the
  search steps are told about.
* **Given by you** with ``spectral_library``: a ``.blib`` (Skyline, BiblioSpec or Osprey), a
  DIA-NN ``.tsv`` library or a DIA-NN 2 ``.parquet`` library. Osprey adds a decoy for each
  target itself. Osprey does not read EncyclopeDIA libraries (``.dlib``, ``.elib``) or DIA-NN
  ``.speclib`` files, and the run stops at startup if it is given one.

With a library of yours, ``osprey.library_params`` plays no part, and ``digestion.*`` and ``precursors.*`` tell Skyline only (:doc:`digestion`).

**A library without decoys gives too many false matches.** Osprey then makes the decoys itself,
by reversing the peptides and copying the retention times of the targets. *Measured* on the three
test files with an entrapment database, at a nominal FDR of 1%: an estimated 1.2 to 1.6% of the
precursors were false with such a library, and 0.7 to 0.9% with a library Osprey predicted with its
decoys. This holds for most libraries from other programs, a Carafe library included. The workflow prints a
warning at startup when a library is given without ``--decoys-in-library`` in ``osprey.search_params``.

The library Skyline imports is the one Osprey writes at the end of the search,
``osprey.blib``: one entry for each precursor that passed the experiment-level FDR, with the
peak boundaries Osprey chose in each run, which Skyline uses. Its spectra are those of the
library that was searched (predicted or given), not spectra observed in your data. There is no
separate step that builds a library for Skyline, as there is for DIA-NN.

*Measured:* the three files searched against a ``.blib`` made by an earlier DIA-NN run gave a
document of 1,163 proteins and 7,659 precursors, where the predicted library gave 1,063 and
8,183.


Tuning the prediction on your own files
=======================================

Osprey can tune its prediction models on DIA files from your instrument before it predicts the
library. **This is the recommended way to predict a library:** it also gives Osprey the instrument
and the collision energy of your data, which it otherwise does not know. Name the files with the
Carafe parameters:

.. code-block:: groovy

    params {
        search_engine = 'osprey'
        fasta = '/data/human.fasta'
        quant_spectra_dir = '/data/raw'
        quant_spectra_glob = '*.raw'

        carafe.spectra_file = '/data/raw/sample_05.raw'
    }

or with ``carafe.spectra_dir`` and ``carafe.spectra_glob`` (or ``carafe.spectra_regex``) for
several files. One file is usual. It may be one of the files to be quantified or another run of the
same method; one that is not among the files to be quantified is used for the tuning only and is
not in the results.

**The Carafe step itself does not run.** Osprey has Carafe's approach built in: it predicts a
library with the pretrained models, searches the training files with it, trains the models on
what it found there, and predicts the library again. That takes the place of *Carafe* and of the
DIA-NN search that goes before it. The other ``carafe.*`` parameters would have no effect, so a run with training files
stops at startup if one of them is set, and says which Osprey parameter to use.

**What the library takes from the training files:**

* the instrument and the collision energy. Without training files Osprey assumes an Orbitrap
  Eclipse at NCE 27 unless ``osprey.library_params`` says otherwise, and the workflow prints a
  warning;
* the gradient length, and the range of precursor m/z that the method isolates. Precursors outside
  that range are not predicted, so the training files must cover the range of the files to
  be quantified;
* the tuned retention time model, and the tuned spectrum model if it predicts spectra it was not
  trained on better than the pretrained one. Osprey keeps the pretrained one otherwise.

``osprey-tune-model.stderr`` says what was read and which models were kept. Do not set ``--nce`` or
``--ms-instrument`` in ``osprey.library_params`` with training files: the given collision energy is used for
the library the training files are searched with, and for the final library only if the files record no normalized
collision energy, while the given instrument is used in place of theirs. The workflow warns about both.

**Several training files** should come from one method: Osprey takes the collision energy of the last of
them, in the order of their names.

The options of the tuning are in ``osprey.training_params``. The training files are searched with the
search parameters of the run, and their identifications at ``osprey.run_fdr`` are trained on.

The tuned models are published as ``osprey.model.zip``. The workflow has no parameter to use them
in another run; to reuse the result, give the predicted library back (see `What is published, and
what is uploaded`_).

**What it gains,** *measured* on 2026-12-15 and 16 with Osprey 26.1.1.348: the precursors in
``osprey.blib`` at 1% FDR. "Correct settings" is the pretrained prediction with the instrument and
collision energy of the method in ``osprey.library_params``.

.. list-table::
   :header-rows: 1
   :widths: 37 21 21 21

   * - Files
     - Pretrained, Osprey's default settings
     - Pretrained, correct settings
     - Tuned on one file
   * - 3 Orbitrap Exploris 480 files (NCE 31), a quarter of the human proteome
     - 7,847
     - 8,335
     - 8,502
   * - The same with an entrapment database (tuned twice)
     - 7,833
     - 8,169
     - 8,783 and 8,819
   * - 4 Orbitrap Astral files (NCE 27), human proteome
     - 139,383
     - as the default
     - 141,608
   * - 3 Orbitrap Astral files of another laboratory (NCE 25), human proteome; the training file
       not among them
     - 147,735
     - 151,624
     - 151,584

Two runs of one search can differ by about 1%, so small differences in this table mean nothing. What it
shows:

* **The correct instrument and collision energy matter most,** and a training file is the
  reliable way to have them: they are read from the data. Without one, set them in
  ``osprey.library_params``; that gave most of the gain in these tests, but nothing checks that the values
  are right.
* **The tuning itself adds from nothing to about 8%.** On the Exploris files it depended on
  whether Osprey kept the tuned spectrum model.
* **More training files are not better as such.** All three Exploris files together, with the
  entrapment database, gave 8,382: Osprey kept the pretrained spectrum model then.

**The false matches do not increase.** With the entrapment database, at a nominal FDR of 1%, an
estimated 0.7 and 0.8% of the precursors were false with the tuned library, and 0.8 and 0.9% with
the pretrained ones. The four Astral
files, searched the same way against a quarter of the human proteome, gave 0.6% tuned (39,666 precursors) and 0.7% pretrained
(39,165).

**What it costs:** a second prediction, a search of the training file and the training. The Astral
searches above took 76 and 82 minutes with tuning and 37 and 37 without, on one machine with 64 cores.
Part of the cost comes back: the final library is smaller (it is limited to the m/z range of the method), so it
is predicted, and sometimes searched, faster. A GPU shortens it further (next section).


Using a GPU
===========

With ``carafe.use_gpu = true`` Osprey predicts the library, and tunes its models, on an NVIDIA GPU.
The parameter is the one that runs *Carafe* on a GPU with the other search engines. It applies with
and without training files, and has no effect when you give a ``spectral_library``, because
nothing is predicted then. The search itself does not use a GPU.

.. code-block:: groovy

    params {
        search_engine = 'osprey'
        carafe.use_gpu = true
    }

**What the workflow does.** ``OSPREY_PREDICT_TRAINING_LIBRARY``, ``OSPREY_TUNE_MODEL`` and
``OSPREY_PREDICT_LIBRARY`` run in the image ``images.osprey_gpu``, the same Osprey with NVIDIA's CUDA
libraries added, and their containers are given the GPU. That image is a download of about 4.3 GB
(6.9 GB on disk) where the other is 0.3 GB, so it is downloaded only when this parameter is set.

**What the host needs:** an NVIDIA GPU from about 2018 or later (compute capability 7.0), an NVIDIA
driver for CUDA 12.8 (release 570 or later), and for Docker the NVIDIA Container Toolkit. This is a
newer driver than *Carafe* needs.

``nextflow_run_details.txt`` says where each of these steps ran, for example ``Osprey predicted the library on:
GPU``.

**If Osprey cannot use a GPU,** the run goes on: the step runs on the CPU, and when it has finished the
workflow prints a warning with Osprey's reason, for example that no GPU was found or that the driver is too
old.

**On a cluster** the parameter does not ask for a machine with a GPU. Do that in your configuration:

.. code-block:: groovy

    process {
        withName: 'OSPREY_PREDICT_LIBRARY|OSPREY_PREDICT_TRAINING_LIBRARY|OSPREY_TUNE_MODEL' {
            clusterOptions = '--gres=gpu:1'     // whatever your cluster uses
        }
    }

*Measured* on 2026-12-16 on an RTX 4090, with 16 CPUs and nothing else running, for the full human
proteome and one small training file:

.. list-table::
   :header-rows: 1
   :widths: 50 25 25

   * - Work
     - CPU
     - GPU
   * - Predicting the library for the training files
     - 20 min
     - 10 min
   * - Searching the training file (no GPU)
     - 9 min
     - 10 min
   * - Training
     - 2.4 min
     - 2.0 min
   * - Predicting the final library
     - 10 min
     - 7 min

The models themselves ran about 5 times as fast in the predictions. Writing the library to disk, which the CPU
does, then took most of the time. A large training file gains more: with one Astral file, training took
4.4 minutes in place of 18.7, and the whole search of four Astral files 52 minutes in place of 76 (the CPU
run was made a day earlier with a version of the workflow that used the CPUs less efficiently).

**Results on a GPU agree closely with those on CPUs but are not identical.** *Measured,* as precursors in
``osprey.blib`` at 1% FDR, with training files: 8,820 on the GPU and 8,502 to 8,622 on CPUs (three Exploris
files), and 141,355 and 141,608 (four Astral files). With an entrapment database an estimated 0.7% of the
precursors were false on the GPU and 0.7 to 0.8% on CPUs. Two CPU runs of the same search differ by as much
as 1 to 2% too.

Prediction settings match the Skyline template
==============================================

**What the workflow does.** It writes the options that say which peptides Osprey predicts from the
``digestion.*`` and ``precursors.*`` parameters (:doc:`digestion`), and gives Skyline the same enzyme, missed cleavages and
charges. With the defaults Osprey is given::

    --enzyme 1 --miss-c 1 --min-length 8 --max-length 30 --min-pep-charge 2 --max-pep-charge 3

That is trypsin, one missed cleavage, peptides of 8 to 30 residues, precursor charges 2 and 3.
Osprey's own defaults differ: two missed cleavages and 7 to 35 residues. ``osprey.library_params`` comes after these options. It is
empty by default, and one of these options in it stops the run at startup.

The modifications are written in the same way: Osprey's ``--fix-mod``,
``--var-mod`` and ``--max-var`` come last, from ``modifications.fixed``, ``modifications.variable``
and ``modifications.max_variable`` (:doc:`modifications`): with the defaults,
``--fix-mod 1 --var-mod 0 --max-var 1``, which is carbamidomethylated cysteine and no variable
modification. All three are always written, because Osprey's own defaults are
carbamidomethylated cysteine and oxidized methionine. They go to the prediction steps only;
Osprey takes no modification option in a search step. Until December 2026 the default string
held ``--fix-mod 1 --var-mod 0`` itself; a configuration that still has a modification option
in ``osprey.library_params`` stops at startup.

**Why.** Skyline keeps a precursor of the library only if the settings of the Skyline document
allow it. A precursor that is predicted
beyond those settings is searched, takes time and memory, and is then dropped from the document
without a message. The defaults also keep the library smaller than Osprey's own would: Osprey's defaults predicted 4.1 million
precursors for the FASTA of these tests, the workflow's 1.2 million (targets and decoys).

**What it means for you.**

* For another enzyme, more missed cleavages or other charges set the ``digestion.*`` and ``precursors.*`` parameters. A
  Skyline template of your own (``skyline.template_file``) must agree with them, or the run stops.
* Modifications are set with the ``modifications.*`` parameters, for Osprey and Skyline
  together. Osprey can predict a library with carbamidomethylated cysteine, oxidized methionine,
  phosphorylation of S, T and Y, GlyGly on lysine, deamidated N and Q, acetylation of the
  protein N-terminus and of lysine, and pyro-Glu from an N-terminal Q or E; the run stops at
  startup for any other. See :doc:`modifications`, also for what a modification costs: with
  phosphorylation the library of these tests grew from 1.2 to 4.2 million entries (0.58 to
  2.1 million precursors, each with a decoy).
* Osprey predicts fragment intensities for an instrument and a collision energy. Its default is
  ``--ms-instrument Eclipse --nce 27``, which was used for the Orbitrap files of these tests.
  With training files it takes both from them (see above). Without, add ``--ms-instrument`` and ``--nce`` for your instrument and method. According to Osprey's
  help, an instrument name selects one of five groups the model knows: QE (QE, QE+, QEHF,
  QEHFX, Exploris), Lumos (Lumos, Fusion, Eclipse, Astral, Stellar, Velos, Elite and the other
  Tribrids), timsTOF, SciexTOF and ThermoTOF. For an Astral, ``--ms-instrument Astral`` is the
  same group as the default, so the collision energy is the setting to check.
* ``osprey.library_params`` may hold only prediction options. A search option, a tuning option, an
  input or an output there stops the run at startup, and so does an option the workflow does not know (a
  misspelled one, say) or a word that belongs to no option.
* The FASTA must be named ``.fasta`` or ``.fa``: Osprey predicts from no other name, and the run stops at startup.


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
   * - ``OSPREY_PREDICT_TRAINING_LIBRARY`` (once)
     - Predicts the library the training files are searched with, from the pretrained models. Runs
       only with training files.
   * - ``OSPREY_TUNE_MODEL`` (once)
     - Searches the training files, one after another, and tunes the prediction models on what it
       found. Runs only with training files.
   * - ``OSPREY_PREDICT_LIBRARY`` (once)
     - Predicts the library from the FASTA, with the tuned models if there are any. Runs only when
       no library is given.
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
tuned models ``osprey.model.zip`` and the log of the tuning when there were training files, the
logs of the prediction and of the second-pass FDR step, ``osprey_version.txt`` and
``output_file_stats.txt``, and in ``osprey/logs/`` the logs of every per-file step and of the
first-pass FDR step. Osprey writes its log to standard error, so the ``.stderr`` files are the
ones to read; the ``.stdout`` files are empty in a run that went well.

The intermediate files the steps hand each other (per-run scores, calibration, models) are not
published; they stay in the work directory.

``file_checksums.tsv`` has ``osprey.blib`` and the MS files that were searched.

With ``panorama.upload``, ``results/osprey/`` on PanoramaWeb gets ``osprey.blib``, the
predicted library, the tuned models and the logs of the tuning, prediction and second-pass steps. The predicted library
is large: 1.65 GB for the FASTA of these tests.

The predicted library can be given back to the workflow as ``spectral_library`` to skip
prediction in a later run with the same FASTA, ``digestion.*``, ``precursors.*``, ``modifications.*`` and ``osprey.library_params``. It holds Osprey's
decoys beside the targets, and Osprey refuses a library with decoys unless it is told about
them, so add ``--decoys-in-library`` to ``osprey.search_params`` then. Searched that way, the
library of the Astral test below gave exactly the same result as in the run that predicted it.


Known limitations
=================

**Results vary a little from run to run.** Two Osprey searches of the same files with the same
settings can report slightly different results. With Osprey 26.1.1.348, three searches of the
three test files from mzML gave documents of 8,183, 8,229 and 8,183 precursors, and two from
``.raw`` 8,229 and 8,183; searches on a single thread differed too. The difference starts
where Osprey removes candidate peaks that a stronger candidate in the same isolation window
already claimed, and it has been reported to Osprey's authors (ProteoWizard issue 5147), where
it is still open. With Osprey 26.1.2.361 one search from mzML and one from ``.raw`` gave the
same precursors and areas; that is two searches, not evidence that the variation is gone.
Compare two runs with a tolerance, not exactly: the totals of two runs differ by 1 to 2%, and about 3% of
the precursors each run reports are not in the other.

**A file with nothing to find stops the run.** When Osprey finds nothing to score in an MS file (a blank or a
failed acquisition), the run stops and names the file. With ``osprey.resolution = 'auto'`` each file's
resolution is measured from that file, and one that has only a few peaks can be taken for unit-resolution data.
The first-pass FDR then stops, because the files were "scored with different search settings". In both
cases leave the file out of the files to be quantified, or in the second set ``osprey.resolution``, and run
again with ``-resume``.

**Reading Thermo** ``.raw`` **files needs Osprey 26.1.2.361 or newer.** Nextflow hands each step
its input files as symbolic links, and an older Osprey cannot open a ``.raw`` file through one
("Thermo RAW file reports IsError"). The default image can (ProteoWizard pull request 5143), and
the workflow gives Osprey the files as they are; until 2026-12-28 it gave the file the link
points to instead. This matters only if you set ``images.osprey`` to an older image and use
``use_vendor_raw`` or a ``.raw`` training file. Osprey 26.1.1.346 also could not use the library
or its own intermediate files through a link, and could crash while predicting a large library;
both are fixed since 26.1.1.348, and the workarounds the workflow had for them are gone.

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
   * - ``OSPREY_PREDICT_TRAINING_LIBRARY``
     - 16
     - 16 GB
   * - ``OSPREY_TUNE_MODEL``
     - 16
     - 16 GB, or 1.25 times the largest training file and the library if that is more
   * - ``OSPREY_PREDICT_LIBRARY``
     - 16
     - 16 GB
   * - ``OSPREY_SCORE``
     - 16
     - 16 GB, or 1.25 times the MS file and the library if that is more
   * - ``OSPREY_FIRST_PASS_FDR``
     - 8
     - 16 GB, or 1.25 times the library and the scores of all files if that is more
   * - ``OSPREY_RESCORE``
     - 8
     - as ``OSPREY_SCORE``
   * - ``OSPREY_SECOND_PASS_FDR``
     - 8
     - 16 GB, or 1.25 times the library and the re-scored results of all files if that is more

**CPUs.** To change how many CPUs each task can request, set ``params.max_cpus`` in your
configuration file. If your configuration sets ``process.resourceLimits``, change its ``cpus``
entry instead. For example, scoring requests 16 CPUs. With the default cap of 8 on the
``standard`` and ``slurm`` profiles, each scoring task gets ``--threads 8`` and
``DOTNET_PROCESSOR_COUNT=8``. The workflow sets both automatically for every Osprey step.

Why both? When Docker uses CPU shares, .NET can see every CPU on the host. ``--threads``
sets Osprey's thread count, while ``DOTNET_PROCESSOR_COUNT`` tells .NET how many CPUs to
plan for. The steps that predict a library or tune the models also get ``OMP_NUM_THREADS``, because the
library that runs the prediction models follows neither of the two. Docker shares determine how competing tasks share CPU time. If you need a hard
limit on CPU time, configure a quota in Docker or your job scheduler.

**Memory.** The default ``max_memory`` on the ``standard`` and ``slurm`` profiles is 12 GB.
**12 GB is not enough to search Orbitrap Astral data against a library predicted from a
whole human proteome.** The re-scoring step runs out of memory. Set ``max_memory`` to at least
``16.GB``. The workflow warns at startup when an Osprey search will run under less. In a test
with three smaller Orbitrap files and a library predicted from a quarter of the human proteome,
no step used more than 4.5 GB with Osprey 26.1.1.348.

With Osprey 26.1.2.361 (2026-12-28) the four Astral files below, searched against the library
below under a 16 GB cap, peaked at 13.4 to 13.6 GB while scoring and 12.8 to 13.0 GB while
re-scoring (16.5 and about 15 GB in the list that follows, which has the figures of the earlier
versions), and found 139,100 precursors where 26.1.1.346 found 139,383. Times were not
compared: other work was running beside it.

*Measured* on 2026-12-13, on one machine with 64 cores, with four HeLa runs from an Orbitrap
Astral (6.3 GB ``.raw`` files, 2 m/z windows, 20 minute gradient; PRIDE PXD056793) read
directly (``use_vendor_raw``), and the human Swiss-Prot FASTA (20,429 proteins) with the
default settings:

* prediction: 4,488,454 precursors (targets and decoys; a 6.4 GB library) in 16.6 minutes with
  16 CPUs, peak 21.4 GB. With 8 CPUs and a 12 GB cap it took 21 minutes and peaked at 10 GB.
  Osprey 26.1.1.348 peaked at 9.6 GB with 16 CPUs: the workflow no longer needs a setting of
  the .NET garbage collector that 26.1.1.346 needed against a crash in prediction, and that
  cost memory.
* with one training file (2026-12-15, 26.1.1.348, 16 CPUs and a 16 GB cap), before the figures
  below: the training library 18 to 19.5 minutes, the tuning 33 to 34 minutes at about 16 GB, and the
  final library 9 to 11 minutes.
* scoring, per file: 10.6 to 12.1 minutes with 8 threads, 8.6 to 9.0 with 16, 7.2 to 7.9 with
  32. Reading a ``.raw`` file is single-threaded, so more threads help less and less. With no
  cap a task held about 24.5 GB; under a 16 GB cap it held 16.5 GB and took no longer, the .NET
  garbage collector working within the cap. Under 12 GB it failed with Osprey 26.1.1.346 and
  completed with 26.1.1.348, which holds less in memory while it scores.
* the first-pass FDR: 2.3 minutes, 8 GB. Re-scoring, per file: about 3 minutes, 15 GB, 3 to 5
  cores busy; under a 12 GB cap it ran out of memory, with 26.1.1.348 too. The second-pass FDR:
  1.5 to 2.2 minutes, 8.4 GB.
* the whole Osprey search of the four files took about 33 minutes with each file's steps in
  parallel; the Skyline import that followed took 7 to 8 minutes per file. The document had
  10,537 proteins and 148,849 precursors.

**A step that runs out of memory is run again with more**, up to ``max_memory``: twice the first request,
then three and four times.

**The size of the library decides the memory of every search step**, the two FDR steps included: each
loads the whole library. *Measured* on 2026-12-17 with a library of 15.9 million precursors (24 GB; the
human proteome with oxidized methionine, two missed cleavages and charges 2 to 4): every search step
asked for about 29 GB and held about 20 GB. The number of files matters little: with 100 files and a
small library the two FDR steps held 2.3 and 2.1 GB.

Not measured yet: MS files of 10 GB or more, and SLURM.
