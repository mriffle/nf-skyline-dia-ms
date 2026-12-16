===================================
Disk Space
===================================

A run writes to four places. Only one of them, the results directory, holds what you came for;
the other three exist to save time on a later run, and each can be deleted when that time is no
longer worth the space.

.. list-table::
   :widths: 18 30 32 20
   :header-rows: 1

   * - Place
     - Where it is
     - What it holds
     - Size
   * - Download cache
     - ``params.panorama_cache_directory``
     - Every MS file the workflow downloaded from PanoramaWeb or the PDC: ``.raw`` files as they
       are, Bruker archives as extracted ``.d`` directories. Empty when your MS files are in a
       local directory.
     - The size of the MS files.
   * - mzML cache
     - ``params.mzml_cache_directory``
     - The mzML file *msconvert* made from each ``.raw`` file. Not used with ``use_vendor_raw``
       or for Bruker data.
     - A little more than the ``.raw`` files (1.1 times in our runs).
   * - Work directory
     - ``work/`` in the directory you started the run from
     - Everything every step wrote, including a second copy of all that is in the results.
     - The largest of the four. See the example below.
   * - Results
     - ``params.result_dir`` (``results/nf-skyline-dia-ms`` by default)
     - The Skyline document, the search results, reports and logs. See :doc:`results`.
     - See the example below.

All four exist at the same time while a run is going, so that is when the most space is needed.

What can be deleted, and when
=============================

**The work directory, after a run you are satisfied with.** It is needed for one thing only:
``-resume``, which reuses the steps that have already finished when a run is started again.
Once the results are what you wanted, delete ``work/`` and the hidden ``.nextflow/`` directory
beside it. Until then keep it: a run that stopped halfway, or one you want to repeat with other
Skyline or report settings, picks up from it. Nothing in the results directory points into
``work/``; published files are copies.

When the workflow runs under Docker, some files that the Skyline steps wrote in ``work/`` belong
to ``root``, and deleting them needs administrator rights (``sudo rm -rf work``).

**The two caches, when you are done with a data set.** They are what makes a second run on the
same MS files start at the search instead of at the download. Things to know:

- The mzML cache has one subdirectory for each combination of *msconvert* settings and
  ProteoWizard version. Changing a setting (demultiplexing, for one) converts every file again
  into a new subdirectory, and the old one stays until you delete it.
- Deleting only the downloaded ``.raw`` files and keeping their mzML files does not save a
  download: the workflow looks for the downloaded file first, and fetches it again when it is
  missing. Delete both caches for a data set, or neither.
- With ``use_vendor_raw`` the downloaded files are what the search and Skyline read, and there
  is no mzML cache.
- Both caches are shared by every run that uses the same two directories, so make sure no other
  project still needs the files.

**Nothing in the results directory needs to be deleted,** but two things in ``diann/`` are large
and are kept for reuse rather than for reading: the predicted library
(``*.predicted.speclib``), which is a library that ``spectral_library`` accepts, so that a later
run with the same FASTA and digestion settings can skip prediction, and the per-file ``.quant``
files of the second pass. With Osprey the large file is ``osprey/osprey.predicted.blib``, the
library Osprey predicted: 1.65 GB for a quarter of the human proteome with the default settings.
It too can be given back as ``spectral_library``, with ``--decoys-in-library`` in
``osprey.search_params`` (see :doc:`osprey`). When Osprey tunes its models on training files, a
second library of at least that size, the one the training files are searched with, stays in the
work directory.

How much space to allow
=======================

It depends on the size of the MS files, on how many there are, and on how many precursors end up
in the Skyline document, which in turn depends on the FASTA. Two runs we measured, both on
Thermo ``.raw`` files of about 0.3 GB each from one PDC study, searched with DIA-NN 1.8.1:

.. list-table::
   :widths: 40 30 30
   :header-rows: 1

   * -
     - 3 files, a quarter of the human proteome
     - 12 files, the whole human proteome
   * - Downloaded ``.raw`` files
     - 0.9 GB
     - 3.5 GB
   * - mzML cache
     - 1.0 GB
     - 3.9 GB
   * - Work directory
     - 0.9 GB
     - 7.6 GB or more (see below)
   * - Results
     - 0.3 GB
     - about 3.3 GB

The larger run is the better guide for a real experiment: all four together came to about five
times the size of the raw files. Its work directory figure counts only the files that steps pass
on to later steps, because that run was made in a mode that keeps nothing else; an ordinary run
on a workstation or cluster also keeps what the Skyline steps leave behind, so allow more. In
the smaller run, which was an ordinary one, the Skyline steps wrote 60% of the work directory.

Three things grow with the size of the experiment and are worth knowing before a large one:

- **The Skyline steps handle the whole document at once.** The steps that merge the imported
  files, annotate the document and export reports each hold the document with all its
  chromatograms, and some hold it twice (the document they read and the one they write, or a
  ZIP file and its contents). In the larger run the biggest of these steps needed about 0.5 GB
  per MS file, with its input copied into the task; without that copy it is less. On a
  workstation these files are in ``work/`` with everything else. On a cluster where each task
  has its own scratch disk, that disk has to be large enough for this step.
- **The predicted library does not grow with the number of files,** only with the FASTA and the
  digestion settings: 0.6 GB for the whole human proteome with the default settings. It is in
  the work directory and again in the results.
- **Each resumed run adds to the work directory.** With the default settings Skyline removes
  the per-file chromatogram caches when it merges them, so a run started again with ``-resume``
  imports the MS files into Skyline again, even if nothing changed.
  ``skyline.use_hardlinks = true`` is meant to prevent that, but it does not work on every
  system (see :doc:`workflow_parameters`).
