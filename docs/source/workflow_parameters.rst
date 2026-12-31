===================================
Workflow Parameters
===================================

The workflow parameters should be included in a configuration file, an example
of which can be found at
https://raw.githubusercontent.com/mriffle/nf-skyline-dia-ms/main/resources/pipeline.config

The parameters in this file should be changed to indicate the locations of your data, the
options you'd like to use for the software included in the workflow, and the capabilities and
configuration for the system on which you are running the workflow steps.

The configuration file is roughly organized as:

.. code-block:: groovy

    params {
    ...
    }

    profiles {
    ...
    }

    mail {
    ...
    }

- The ``params`` section includes locations of data and configuration options for a specific run of the workflow.
- The ``profiles`` sections includes parameters that describe the capabilities of the systems that run the steps of the workflow. For example, if running on your local system, this will include things like how many cores and how much RAM may be used by the steps of the workflow. This will not need to be changed for each run of the workflow.
- The ``mail`` section includes configuration options for sending email. This is optional and only necessary if you wish to send emails when the workflow completes. This will not need to be changed for each run of the workflow.

Below is a complete description of all parameters that may be included in these sections.

.. note::

    This workflow can process files stored in **PanoramaWeb**. When specifying directories or file locations, any paths that begin with ``https://`` will be interpreted as being PanoramaWeb locations.

    For example, to process raw files stored in PanoramaWeb, you would have the following in your pipeline.config file:

    .. code-block:: bash

        quant_spectra_dir= 'https://panoramaweb.org/_webdav/path/to/@files/RawFiles/'


    Where, ``https://panoramaweb.org/_webdav/path/to/@files/RawFiles/`` is the WebDav URL of the folder on the Panorama server.


The ``params`` Section
^^^^^^^^^^^^^^^^^^^^^^^

.. list-table:: Parameters for the ``params`` section
   :widths: 5 20 75
   :header-rows: 1

   * - Req?
     - Parameter Name
     - Description
   * -
     - ``spectral_library``
     - That path to the spectral library to use. May be a ``dlib``, ``elib``, ``blib``, ``speclib`` (DIA-NN), ``tsv`` (DIA-NN), or other formats supported by EncyclopeDIA or DIA-NN. If a Carafe library is being generated the Carafe spectral library will override this parameter. EncyclopeDIA needs a library: set this parameter or have Carafe make one (when Carafe makes it, leave this unset). If omitted when using DIA-NN, DIA-NN will be run in library-free mode. A ``blib`` cannot be used for trimethylated peptides with DIA-NN or EncyclopeDIA (see :doc:`modifications`). With Osprey it must be a ``blib``, a DIA-NN ``tsv`` or a DIA-NN 2 ``parquet`` library; if omitted, Osprey predicts a library from the FASTA (see :doc:`osprey`). With Osprey it cannot be combined with ``carafe.spectra_file`` or ``carafe.spectra_dir``. This parameter is ignored when running Cascadia.
   * -
     - ``fasta``
     - The path to the background FASTA file to use. This parameter is required, except when running Cascadia.
   * - ✓
     - ``quant_spectra_dir``
     - The path to the directory containing the raw data to be quantified. If using narrow window DIA and GPF to generated a chromatogram library this is the location of the wide-window data to be searched using the chromatogram library.
       May also be a ``Map`` of batch name to directory (or to a list of directories) to run in multi-batch mode -- see :ref:`multi-batch mode <batch_names>`.
       Supported file formats are ``.mzML``, ``.raw`` (Thermo), ``.d.zip`` (Bruker), and pre-extracted ``.d`` directories (Bruker, local filesystem only). All matched files must share a single extension. Bruker ``.d.zip`` and ``.d`` are only compatible with ``search_engine = 'diann'`` or ``search_engine = null``; EncyclopeDIA and Cascadia do not read Bruker data, and Osprey ignores its ion mobility. Pre-extracted ``.d`` directories (selected with a ``*.d`` glob) must be local — Panorama and Panorama Public Bruker inputs must be supplied as ``.d.zip`` archives.
   * -
     - ``quant_spectra_glob``
     - Which files in this directory to use. Default: ``*.raw``
   * -
     - ``quant_spectra_regex``
     - Use this regex instead of ``quant_spectra_glob`` to select files in ``quant_spectra_dir``.
       If set, ``quant_spectra_glob`` must be set to ``null``. Default: ``null``.
   * -
     - ``files_per_quant_batch``
     - Randomly select ``n`` files per batch in ``quant_spectra_dir``. If ``null`` all the files in ``quant_spectra_dir`` are used. Default is ``null``.
   * -
     - ``chromatogram_library_spectra_dir``
     - If you are creating a chromatogram library using GPF and narrow window DIA, this is the path to the directory containing the narrow-window raw data.
       Accepts the same file formats as ``quant_spectra_dir``, with the same per-engine restrictions (Bruker ``.d.zip`` only with DIA-NN; EncyclopeDIA narrow-window searches require ``.mzML`` or ``.raw``).
       Not available with ``search_engine = 'osprey'``, which has no narrow-window search: the run stops at startup.
   * -
     - ``chromatogram_library_spectra_glob``
     - Which files in this directory to use. Default: ``*.raw``
   * -
     - ``chromatogram_library_spectra_regex``
     - Use this regex instead of ``chromatogram_library_spectra_glob`` to select files in ``chromatogram_library_spectra_dir``.
       If set, ``chromatogram_library_spectra_glob`` must be set to ``null``. Default: ``null``.
   * -
     - ``use_vendor_raw``
     - Skip the ``MSCONVERT`` step to generate mzMLs and use vendor raw files for the search and to generate the Skyline document.
       Only DIA-NN and Osprey read vendor raw files, so this can only be ``true`` when ``search_engine`` is ``'diann'``, ``'osprey'`` or ``null`` (no search; Skyline reads the files). Osprey reads Thermo ``.raw`` files only. With ``'encyclopedia'`` or ``'cascadia'`` the workflow stops at startup.
       This cannot be used with overlapping (staggered) DIA windows: demultiplexing them requires *msconvert*, but the vendor raw files are read directly by the search engine and Skyline, none of which demultiplexes them (Osprey can, but the workflow does not use it; see :doc:`osprey`).
       ``msconvert.do_demultiplex`` must therefore be ``false`` when this is ``true``, and this must be ``false`` when ``msconvert_only`` is ``true``.
       Default is ``false``.
   * -
     - ``vendor_raw_copy``
     - If `use_vendor_raw` is set to true, Nextflow will attempt to use hard links to the raw file, which is required by vendor libraries. However, this is not supported in all environment. If hard links are not supported, set this to true to create physical copies of the files instead of hard links. This will use extra space.
       Osprey's steps do not use this parameter: they give Osprey the file the link points to.
       Default is ``false``.
   * -
     - ``files_per_chrom_lib``
     - Randomly select ``n`` files in ``chromatogram_library_spectra_dir`` to use to build chromatogram library. If ``null`` all the files in ``chromatogram_library_spectra_dir`` are used. Default is ``null``.
   * -
     - ``random_file_seed``
     - The seed used to randomly select files for the ``files_per_chrom_lib`` and ``files_per_quant_batch`` parameters. A seed is used so that if the workflow is re-run the same sequence of files will be randomly selected each time. Default is ``12``.
   * -
     - ``search_engine``
     - Must be set to either ``'encyclopedia'``, ``'diann'``, ``'cascadia'``, ``'osprey'``, or ``null``.
       If set to ``'cascadia'``, ``chromatogram_library_spectra_dir``, ``chromatogram_library_spectra_glob``, and EncyclopeDIA-specific parameters will be ignored.
       If set to ``null``, the workflow will skip the search step and generate Skyline document(s) using ``spectral_library``, ``fasta``, and files in ``quant_spectra_dir``.
       If set to ``'osprey'``, see :doc:`osprey` and the ``params.osprey`` section below.
       Bruker MS input (``.d.zip`` or pre-extracted ``.d`` directories) is only supported with ``'diann'`` or ``null``; ``'encyclopedia'``, ``'cascadia'`` and ``'osprey'`` require ``.mzML`` or ``.raw`` input.
       When ``pdc.study_id`` is set and ``msconvert_only`` is ``false``, this must be ``'diann'``.
       Default: ``'encyclopedia'``.
   * -
     - ``replicate_metadata``
     - Metadata annotations for each ``raw`` or ``mzML`` file. Can be in ``tsv`` or ``csv`` format. See the :ref:`replicate_metadata` section for details of how the file should be formatted, and of the check made on it at the start of the run. If a metadata file is specified it will be used to add annotations to the final Skyline document and can be used to color PCA plots in the QC report by specifying the ``qc_report.color_vars`` parameter. If this parameter is set to ``null`` the skyline document annotation step is skipped.
   * -
     - ``msconvert_only``
     - If set to ``true``, the workflow resolves MS inputs (downloading and converting RAW or extracting Bruker ``.d.zip`` as needed), optionally uploads them to PanoramaWeb if ``panorama.upload`` is also set, and then exits. No search, Skyline document, QC report, or library generation is performed. Useful for pre-staging mzML files. Default: ``false``.
   * -
     - ``email``
     - The email address to which a notification should be sent upon workflow completion. If no email is specified, no email will be sent. To send email, you must configure mail server settings (see below). For notifications that need no mail server, see ``slack.enabled`` under ``params.slack``.


``params.modifications``
========================

The modifications to search for, stated once for the search engine, Carafe and Skyline. :doc:`modifications` has the table
of modifications, which program can do which, what a modification search costs, and what changed for configurations written
before these parameters existed.

.. list-table:: Parameters for modifications. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``modifications.fixed``
     - Modifications on every copy of a residue: ``['Carbamidomethyl@C']`` (carbamidomethylated cysteine) or ``[]`` for none.
       No other fixed modification is supported in this version. Default: ``['Carbamidomethyl@C']``. ``null`` is
       refused (it could be read as the default or as none): write one of the two.
   * - ``modifications.variable``
     - Modifications on some copies of a residue: a list of entries written ``'<UniMod name>@<sites>'``, such as
       ``['Oxidation@M', 'Phospho@STY']``. Also ``'GG@K'``, ``'Deamidated@NQ'``, ``'Acetyl@Protein_N-term'``, and others
       where the program that makes the spectral library supports them; the run stops at startup, with the list of what
       that program can do, when it does not. Default: ``[]`` (none).
   * - ``modifications.max_variable``
     - The most variable modifications on one peptide, all kinds together, from 1 to 5. The spectral library grows fast
       with it. Default: ``1``.

The workflow writes each program's modification options from these parameters. A modification option written into
``diann.fasta_digest_params``, ``diann.search_params``, ``carafe.cli_options`` or one of Osprey's option strings stops the
run at startup (:doc:`modifications` lists the options). The two lists are written in a configuration file or a
``-params-file``; they cannot be given as command-line options. The same entry may not be in both lists.


``params.digestion`` and ``params.precursors``
==============================================
Which peptides to look for. Stated once, for every program: the one that predicts the spectral library (DIA-NN, Carafe or
Osprey), EncyclopeDIA and Skyline. :doc:`digestion` describes them.

.. list-table:: Parameters for the peptides to look for. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``digestion.enzyme``
     - The enzyme the proteins were digested with: ``'trypsin'`` (cuts after K and R, not before P), ``'trypsin/p'`` (also before P),
       ``'lys-c'``, ``'lys-c/p'``, ``'lys-n'``, ``'arg-c'``, ``'asp-n'``, ``'glu-c'`` (after E only) or ``'chymotrypsin'`` (after F, W, Y and
       L, not before P). Default: ``'trypsin'``.
   * - ``digestion.missed_cleavages``
     - The most missed cleavages in one peptide, from 0 to 5. Default: ``1``.
   * - ``digestion.min_length``
     - The shortest peptide that is predicted, in residues, from 7 to 50. Has no effect with a spectral library of your own or with Cascadia, where nothing is predicted. Default: ``8``.
   * - ``digestion.max_length``
     - The longest peptide that is predicted, in residues, from 7 to 50. The same applies. Default: ``30``.
   * - ``precursors.min_charge``
     - The lowest precursor charge, from 1 to 4. Default: ``2``.
   * - ``precursors.max_charge``
     - The highest precursor charge, from 1 to 4. Default: ``3``.

The workflow writes each program's options from these parameters. The same option written into one of the option strings of DIA-NN, Carafe, Osprey or
EncyclopeDIA stops the run at startup, and a Skyline template of your own (``skyline.template_file``) that takes other peptides does too. Write the numbers in a
configuration file: on the command line Nextflow 26.04 passes them as text, which the workflow refuses.


``params.pdc``
==============

.. list-table:: Parameters for getting raw files and metadata from the Proteomics Data Commons. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``pdc.study_id``
     - When this option is set, raw files and metadata will be downloaded from the PDC. Default: ``null``.
       When the PDC branch is used and ``msconvert_only`` is ``false``, ``search_engine`` must be set to ``'diann'``; EncyclopeDIA, Cascadia, and no-search mode are not supported with PDC input.
   * - ``pdc.metadata_tsv``
     - Path to a pre-downloaded PDC study metadata file (``tsv``). When set, the workflow uses this file directly instead of fetching study metadata via the PDC API. Useful for offline runs or when the PDC API is slow/unavailable. Default: ``null``.
   * - ``pdc.study_name``
     - Override the study name used when ``pdc.metadata_tsv`` is supplied. If ``null``, the value of ``pdc.study_id`` is used. Default: ``null``.
       When ``skyline.document_name`` is left at its default, this name is used as the document name, so the rules in :ref:`document_names` apply to it.
   * - ``pdc.gene_level_data``
     - A ``tsv`` file mapping gene names to NCIB gene IDs and gene metadata. Required for PDC gene reports. Default: ``null``.
       The gene reports are written by the last step of the workflow, after the QC step, from a QC database that was built per gene. They therefore need ``skyline.group_by_gene = true``, which also groups the Skyline document by gene. When the gene reports would be made (``qc_report.skip`` or ``batch_report.skip`` is ``false``) and ``skyline.group_by_gene`` is not ``true``, the workflow stops at startup and says so. Before December 2026 such a run failed in its last step.
   * - ``pdc.n_raw_files``
     - If this option is set, only the first ``n`` files from the PDC study's metadata are downloaded for the main quant analysis. The selection is applied Nextflow-side (``PDC_client metadata`` always returns the full study file list). Useful for testing; otherwise should be ``null``. When ``carafe.pdc_files`` references a name outside this set, that file is also downloaded — but the main quant set itself is unchanged.
   * - ``pdc.client_args``
     - Additional command line arguments passed to ``PDC_client``. Default is ``null``.
   * - ``pdc.s3_download``
     - If set to ``true`` download raw files through an S3 transfer instead of over https.
       This option will only work if the workflow execution environment is configured to directly access PDC AWS infrastructure.
       Default is ``false``.
   * - ``pdc.batch_file``
     - A ``tsv`` file that assigns each PDC file to a named batch. The file must have ``file_name`` and ``batch`` columns. When set, the workflow produces a separate Skyline document per batch, following the same multi-batch behavior as when ``quant_spectra_dir`` is a ``Map``. All files in the batch file must match files downloaded from the PDC study, and all downloaded files must be present in the batch file. Default: ``null``.


``params.carafe``
=================

**With** ``search_engine = 'osprey'`` **the Carafe step does not run.** Osprey has Carafe's approach built in, and
``carafe.spectra_file``, or ``carafe.spectra_dir`` with ``carafe.spectra_glob`` or ``carafe.spectra_regex``, name the files on which
it tunes its own prediction models (``.raw`` or ``.mzML``; see :doc:`osprey`). The options of that tuning are in
``osprey.training_params``. The other parameters of this section would have no effect then, so with training files the run stops at startup if one of them is set, and says what to use
instead. The exception is ``carafe.use_gpu``, which also decides whether Osprey predicts and tunes on a GPU, with or without training files.

The modifications of a Carafe library are set with the ``modifications.*`` parameters (:doc:`modifications`). The three
parameters that used to do this (``carafe.include_phosphorylation``, ``carafe.include_oxidized_methionine`` and
``carafe.max_mod_option``) were removed in December 2026; a configuration that still sets one stops at startup with the
lines to write instead. Since then a Carafe library has no oxidized methionine unless ``modifications.variable`` asks for it.

.. list-table:: Parameters for Carafe. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``carafe.spectra_file``
     - Legacy direct ``raw``, ``mzML``, or Bruker ``.d.zip`` file input used by Carafe to generate the final spectral library. This remains supported for backwards compatibility. ``.raw`` files are converted to mzML by *msconvert*; ``.d.zip`` files are extracted to a ``.d`` directory and passed directly to Carafe. If set together with ``carafe.spectra_dir`` the workflow will fail. Default: ``null``.
   * - ``carafe.spectra_dir``
     - Directory, or list of directories, containing the ``raw``, ``mzML``, Bruker ``.d.zip``, or pre-extracted Bruker ``.d`` (local filesystem only) files to use for Carafe. All matched files must share a single extension. Carafe will run once across all matching files. ``.d.zip`` files bypass *msconvert* and are extracted to ``.d`` directories; pre-extracted ``.d`` directories (matched with a ``*.d`` glob) are used as-is. If set to ``null`` and ``carafe.spectra_file`` is also ``null``, Carafe is skipped. Default: ``null``.
   * - ``carafe.spectra_glob``
     - Glob used to select files in ``carafe.spectra_dir``. Only ``*`` is treated as a wildcard. If set, ``carafe.spectra_regex`` must be ``null``. Default: ``*.raw``.
   * - ``carafe.spectra_regex``
     - Use this regex instead of ``carafe.spectra_glob`` to select files in ``carafe.spectra_dir``. If set, ``carafe.spectra_glob`` must be ``null``. Default: ``null``.
   * - ``carafe.peptide_results_file``
     - The path to a DIA-NN ``tsv`` or ``parquet`` precursor report file. If this parameter is set, the DIA-NN search will be skipped and this file used. Default: ``null`` (run DIA-NN).
   * - ``carafe.carafe_fasta``
     - FASTA file used by Carafe to generate final spectral library. If ``null``, ``params.fasta`` is used. With ``search_engine = 'encyclopedia'`` the library is then converted for EncyclopeDIA using ``params.fasta``, and a peptide that is not in ``params.fasta`` is left out of the converted library.
   * - ``carafe.cli_options``
     - Command line options to pass to Carafe. Note: Do not set the ``-ms``, ``-db``, ``-i``, ``-se``, ``-lf_type``, ``-device`` parameters, these are handled by the workflow. Do not set ``-fixMod``, ``-varMod``, ``-maxVar`` or ``-mode`` either: the workflow writes them from the ``modifications.*`` parameters, and the run stops at startup when one of them is found here (``-fixMod 1`` is in every configuration with Carafe that the configuration builder made before this change: make it again, see :doc:`digestion`). ``-user_var_mods`` and ``-mod2mass``, Carafe's options for a modification of your own, stop the run as well. So do ``-enzyme``, ``-miss_c``, ``-minLength``, ``-maxLength``, ``-min_pep_charge`` and ``-max_pep_charge``, which the workflow writes from the ``digestion.*`` and ``precursors.*`` parameters (:doc:`digestion`); they go before these options. ``-I2L`` stops the run when a Skyline document will be made, because Skyline would leave those peptides out. ``-clip_n_m`` (peptides without a protein's first methionine) may be given, but Skyline cannot make those peptides. The default is ``-fdr 0.01 -ptm_site_prob 0.75 -ptm_site_qvalue 0.01 -itol 20 -itolu ppm -rf -rf_rt_win auto -cor 0.8 -min_mz 200 -n_ion_min 2 -c_ion_min 2 -min_pep_mz 300 -max_pep_mz 1800 -lf_frag_mz_min 200 -lf_frag_mz_max 1800 -lf_top_n_frag 20 -lf_min_n_frag 2 -lf_frag_n_min 2 -tf all -nm -nf 4 -min_n 4 -valid -na 0 -ez -fast``
       See the `Carafe GitHub page <https://github.com/Noble-Lab/Carafe>`_ for details on available parameters.
   * - ``carafe.use_gpu``
     - Set to ``true`` to run Carafe on an NVIDIA GPU, which is several times faster than running it on CPUs. The workflow then runs Carafe in its GPU image (``images.carafe_gpu``; a download of about 3.5 GB, where the CPU image is 0.85 GB) and starts the container with access to the GPU: ``--gpus all`` under Docker, ``--nv`` under Apptainer or Singularity. Under Apptainer on Windows Subsystem for Linux (WSL2) the workflow also makes the Windows driver libraries in ``/usr/lib/wsl`` available to the container, which ``--nv`` alone does not. The machine that runs Carafe needs an NVIDIA GPU, an NVIDIA driver for CUDA 12.1 (530.30.02 or newer is recommended), and for Docker the NVIDIA Container Toolkit; the CUDA libraries themselves are in the image. Carafe 2.2.0 cannot use the RTX 50 series or newer cards. If Carafe finds no GPU it can use, it does not fail: it runs on the CPU, and the workflow prints a warning when Carafe has finished (``carafe.stdout`` then has ``GPU is not available! Use CPU instead.`` where a GPU run has ``GPU is enabled!``). A library computed on a GPU agrees closely with one computed on CPUs but is not identical to it. On SLURM or AWS Batch this parameter does not send the Carafe task to a machine with a GPU; do that with a ``withName: 'CARAFE'`` process selector in your configuration (``clusterOptions``, ``queue`` or ``accelerator``). With ``search_engine = 'osprey'`` this parameter does the same for the steps in which Osprey predicts a library or tunes its models, in an image of their own (``images.osprey_gpu``), and needs a newer driver (CUDA 12.8, release 570 or later); see :doc:`osprey`. Default: ``false``.
   * - ``carafe.diann_fasta``
     - The FASTA file used by the DIA-NN search in the Carafe subworkflow. If not set either ``params.carafe_fasta`` or ``params.fasta`` will be used. Default: ``null``.
   * - ``carafe.pdc_files``
     - List of PDC file names (matching entries in the PDC study's metadata) to feed Carafe. Requires ``params.pdc.study_id`` to be set. Files already in the main quant download set (i.e. within ``pdc.n_raw_files`` of the study) are reused; any name outside that set is downloaded additionally for Carafe but does not enter the main quant analysis. Mutually exclusive with ``carafe.spectra_file``, ``carafe.spectra_dir``, and ``carafe.pdc_n_files``. Default: ``null``.
   * - ``carafe.pdc_n_files``
     - Random sample size: pick ``n`` files from the main PDC quant download set to feed Carafe, using ``params.random_file_seed`` for reproducibility. Requires ``params.pdc.study_id`` to be set. Must be ``<= params.pdc.n_raw_files`` when ``pdc.n_raw_files`` is also set. Mutually exclusive with ``carafe.spectra_file``, ``carafe.spectra_dir``, and ``carafe.pdc_files``. Default: ``null``.

``params.msconvert``
====================

.. list-table:: Parameters for Msconvert. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``msconvert.do_demultiplex``
     - If starting with raw files, this is the value used by ``msconvert`` for the ``do_demultiplex`` parameter. Set this to ``true`` if your DIA windows overlap (staggered windows).
       Because demultiplexing is performed by *msconvert*, this must be ``false`` when ``use_vendor_raw`` is ``true``. Default: ``true``.
   * - ``msconvert.do_simasspectra``
     - If starting with raw files, this is the value used by ``msconvert`` for the ``do_simasspectra`` parameter. Default: ``true``.
   * - ``msconvert.mz_shift_ppm``
     - If starting with raw files, ``msconvert`` will shift all mz values by ``n`` ppm when converting to ``mzML``. If ``null`` the mz values are not shifted. Default: ``null``.



``params.diann``
================

When using DIA-NN, the ``chromatogram_library_spectra_dir`` parameter can optionally be used to create a subset library.
The files in ``chromatogram_library_spectra_dir`` are searched first using a spectral library either specified by ``params.spectral_library``, or a predicted library generated in the workflow by Carafe or DiaNN.
That search stops once it has built its library: the subset library, which contains only the precursors identified in those files.
The files in ``quant_spectra_dir`` are then searched once against the subset library, without match-between-runs, as DIA-NN's author advises for a library made from DIA data.
:doc:`diann_design` gives the reasons.

A DIA-NN search can be run on a single MS file.
This applies to ``quant_spectra_dir``, and (when configured) also to ``chromatogram_library_spectra_dir``.
The same steps run as with many files; with one file the second pass has no other file to learn from, so it adds no identifications.
:doc:`diann_design` has the details and what was measured.

.. note::

    The workflow includes DIA-NN 1.8.1. To use a newer version of DIA-NN, see :doc:`custom_diann`.

Every DIA-NN step of a search is run with the same mass accuracies and scan window.
Set them with the parameters below if you know the right values for your instrument and method.
Any that you leave unset is calibrated by the workflow: DIA-NN is first run in automatic mode on the largest files, and the median of what it chooses is used.
Calibration adds run time (the calibration files are searched twice, and no search starts until every file has been converted), and setting all three values of a search skips it.
The values a run used are written to ``calibration.tsv`` (see :doc:`results`), in a form that can be copied into these parameters.
:doc:`diann_design` explains how this works, what it costs and why it is done this way.

DIA-NN's author publishes mass accuracies for some instruments in the DIA-NN README.
These are his values, not measurements made with this workflow, and the READMEs that give them are for DIA-NN 2.x (the workflow's default DIA-NN is 1.8.1, whose README has no such list):

.. list-table:: Mass accuracies from the DIA-NN README, in ppm (read 2026-11-30)
   :widths: 34 16 16 34
   :header-rows: 1

   * - Instrument
     - MS2 (``diann.mass_acc``)
     - MS1 (``diann.mass_acc_ms1``)
     - In the README of
   * - timsTOF
     - 15
     - 15
     - DIA-NN 2.0 and later
   * - Orbitrap Astral
     - 10
     - 4
     - DIA-NN 2.0 and later. From 2.5 on the README adds that the MS1 value assumes 240k MS1 resolution.
   * - TripleTOF 6600, ZenoTOF
     - 20
     - 20
     - DIA-NN 2.5 and later. The READMEs of 2.0 to 2.3 gave 12 for MS1.
   * - Orbitrap at 240k / 120k / 60k / 30k resolution
     - 4 / 7 / 10 / 15
     - 4 / 7 / 10 / 15
     - DIA-NN 2.5 and later, as "a good starting point". The README of 2.8 says to use the resolution of the MS1 scans for MS1 and that of the MS/MS scans for MS2.

The versions quoted are the `2.3-era README <https://github.com/vdemichev/DiaNN/blob/6a082525fd/README.md>`__ and the README of `DIA-NN 2.8 <https://github.com/vdemichev/DiaNN/blob/2e412e78714c472cf461c34ca331139100c4e918/README.md>`__.
For other instruments (the 2.3-era README names Q Exactive and Exploris), or to get the best values for a particular method, the README says to run DIA-NN on several representative runs and read what it reports; that is what the workflow's calibration does, and ``calibration.tsv`` has the result.
No scan window is published per instrument: the README describes it as "the approximate number of DIA cycles during the elution time of an average peptide".
If you set the two mass accuracies and leave ``diann.scan_window`` unset, calibration still runs, and your two values are used with the calibrated scan window.

The values calibration arrives at need not equal the published ones.
They depend on the library that is searched and on the DIA-NN version as well as on the instrument: for the Orbitrap test data of this workflow the calibrated MS2 value ranged from 10 to 20 ppm.

Two things to know when resuming a run with ``-resume``:

* A run that was started with a version of the workflow from before these parameters existed repeats every DIA-NN search step, because the tolerance flags are new on every DIA-NN command. Library prediction is repeated as well, because its options changed at the same time.
* If files are added to a run whose values were calibrated, a new file can be among the largest and move a median. The whole search then runs again, not only the new file. This is always possible when the run has no more files than ``diann.calibration_n_files``. To prevent it, copy the values from ``calibration.tsv`` into the parameters of that search before resuming.

.. list-table:: Parameters for DIA-NN. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``diann.search_params``
     - The parameters passed to DIA-NN in every step of a search. Default: ``'--qvalue 0.01'``

       Do not set the mass accuracies or the scan window here (``--mass-acc``, ``--mass-acc-ms1``, ``--window``): use the parameters below.
       Do not set flags that the workflow passes itself either, such as ``--fasta``, ``--lib``, ``--f``, ``--threads``, ``--use-quant``, ``--gen-spec-lib``, ``--reanalyse``, ``--rt-profiling`` or ``--id-profiling``.
       Do not set a modification option here (``--var-mod``, ``--var-mods``, ``--fixed-mod``, ``--unimod4``, ``--unimod35``, ``--monitor-mod``, ``--unimod1-var``, ``--unimod1-fixed``, ``--lib-fixed-mod``), nor ``--peptidoforms``, ``--no-peptidoforms``, ``--proteoforms`` or ``--mod-no-scoring``: the workflow writes them from the ``modifications.*`` parameters and ``diann.site_scoring``, and stops at startup when it finds one in this string. ``--mod``, which only declares the name and mass of a modification, may be given here.
       The run stops at startup with a message naming the flag if one of these is found; the full list is in :doc:`diann_design`.
   * - ``diann.mass_acc``
     - MS2 mass accuracy in ppm (DIA-NN's ``--mass-acc``) for the search of the files to be quantified (``quant_spectra_dir``).
       Leave unset to have the workflow calibrate it from the largest files. Default: ``null``.
   * - ``diann.mass_acc_ms1``
     - MS1 mass accuracy in ppm (DIA-NN's ``--mass-acc-ms1``) for the same search.
       Leave unset to have the workflow calibrate it. Default: ``null``.
   * - ``diann.scan_window``
     - Scan window radius (DIA-NN's ``--window``), a whole number, for the same search.
       Leave unset to have the workflow calibrate it. Default: ``null``.
   * - ``diann.chrom_lib_mass_acc``
     - As ``diann.mass_acc``, for the narrow-window search (the files in ``chromatogram_library_spectra_dir``).
       The two searches never use each other's values: the value DIA-NN arrives at depends on the library searched as well as on the instrument, and the two searches use different libraries.
       Ignored, with a warning, when ``chromatogram_library_spectra_dir`` is not set. Default: ``null``.
   * - ``diann.chrom_lib_mass_acc_ms1``
     - As ``diann.mass_acc_ms1``, for the narrow-window search. Default: ``null``.
   * - ``diann.chrom_lib_scan_window``
     - As ``diann.scan_window``, for the narrow-window search. Default: ``null``.
   * - ``diann.site_scoring``
     - Whether DIA-NN scores where on the peptide a variable modification sits. With ``true`` the workflow gives every DIA-NN
       search step the variable modifications of ``modifications.variable``, which makes DIA-NN 2 score each candidate site;
       it then reports fewer modified precursors, and fewer positional isomers of the same peptide.
       Used only when ``modifications.variable`` is not empty and the DIA-NN image is version 2 or later; DIA-NN 1.8.1, the
       default, has no site scoring that the workflow can use, and the workflow says so when a run starts.
       See :doc:`modifications`. Default: ``true``.
   * - ``diann.calibration_n_files``
     - How many files each calibration uses. The largest files of the search are taken; all of them when the search has fewer.
       A file DIA-NN could not calibrate is skipped and the next-largest is tried in its place. Default: ``5``.
   * - ``diann.fasta_digest_params``
     - Further options for DIA-NN when it predicts the spectral library. Default: ``null`` (none).
       Note: Do not set the ``--fasta``, ``--predictor``, ``--gen-spec-lib``, ``--fasta-search``, or ``--out-lib`` parameters.
       These parameters are handled by the ``DIANN_BUILD_LIB`` process.

       Do not set ``--cut``, ``--missed-cleavages``, ``--min-pep-len``, ``--max-pep-len``, ``--min-pr-charge`` or ``--max-pr-charge`` here: the workflow writes them from the ``digestion.*`` and ``precursors.*`` parameters, before this string, and stops at startup when it finds one in it or in ``diann.search_params`` (:doc:`digestion`). Until December 2026 they were the default of this parameter.

       Do not set a modification option here (``--unimod4``, ``--var-mod``, ``--var-mods``, ``--fixed-mod``, ``--unimod35``, ``--mod``, ``--monitor-mod``, ``--unimod1-var``, ``--unimod1-fixed``, ``--lib-fixed-mod``, ``--peptidoforms``, ``--no-peptidoforms``, ``--proteoforms``, ``--mod-no-scoring``): the workflow writes them from the ``modifications.*`` parameters and stops at startup when it finds one in this string. Until December 2026 the default held ``--unimod4``; a configuration that copied it must drop that option. A string that was written without ``--unimod4`` is now given it, because carbamidomethylated cysteine is the default of ``modifications.fixed``: for samples that are not alkylated set ``modifications.fixed = []``.

       ``--met-excision`` is deliberately not given by default: Skyline cannot make those peptides. It may be written here.
       ``--semi`` stops the run when a Skyline document will be made, because Skyline would leave those peptides out (:doc:`digestion`).
       See :doc:`diann_design`.


``params.osprey``
=================

These parameters apply when ``search_engine = 'osprey'``. :doc:`osprey` explains how the workflow runs Osprey and why.

Osprey needs ``fasta``. Without ``spectral_library`` it predicts a library from the FASTA, with the options in ``osprey.library_params``.
It can tune its prediction models on MS files of yours first: name them with ``carafe.spectra_file``, or ``carafe.spectra_dir`` with ``carafe.spectra_glob`` or ``carafe.spectra_regex``.
It reads ``.mzML`` and Thermo ``.raw`` files (the latter directly with ``use_vendor_raw``), not Bruker data, and it has no narrow-window search, so ``chromatogram_library_spectra_dir`` cannot be used with it.
Multi-batch mode is supported. A PDC study (``pdc.study_id``) must still be searched with DIA-NN.

Every Osprey step of a search is given the same search options, which Osprey requires.
The options that have a parameter below may not be repeated in ``osprey.search_params``, and neither may the options the workflow passes itself; the run stops at startup with a message that names the option.

.. list-table:: Parameters for Osprey. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``osprey.library_params``
     - Further options for library prediction, used only when Osprey predicts the library. Default: ``null`` (none).

       The options that say which peptides to predict (``--enzyme``, ``--miss-c``, ``--min-length``, ``--max-length``, ``--min-pep-charge``, ``--max-pep-charge``) may not be given here: the workflow writes them from the ``digestion.*`` and ``precursors.*`` parameters, before this string, and stops at startup when it finds one in it (:doc:`digestion`). Until December 2026 they were the default of this parameter. ``--i2l`` stops the run when a Skyline document will be made, because Skyline would leave those peptides out.
       The modification options (``--fix-mod``, ``--var-mod``, ``--max-var``) may not be given here: the workflow writes them from the ``modifications.*`` parameters, after this string, and stops at startup when it finds one in it. Until December 2026 the default held ``--fix-mod 1 --var-mod 0``.
       Osprey predicts for an instrument and a collision energy, by default an Eclipse at NCE 27. Name a training file to have it read both from your data, which is the recommended way (see ``carafe.spectra_file`` and :doc:`osprey`).
       Without training files, set them here with ``--ms-instrument`` and ``--nce``; the workflow prints a warning when either is left at the default.
       With training files neither should be given here: a given ``--ms-instrument`` would be used in place of theirs, and a given ``--nce`` would be used for the final library only if the files record no normalized collision energy.
       Only prediction options may be given here (m/z range, instrument, fragments and the other options of Osprey's "Library Digest" and "Library Prediction" help sections, the ones named above excepted); ``docker run --rm quay.io/protio/osprey:26.1.2.361 osprey --help`` lists them.
   * - ``osprey.training_params``
     - The options of tuning the prediction models on the training files, which ``carafe.spectra_file`` or ``carafe.spectra_dir`` names. Not used without training files. Default: ``'--cor 0.8 --n-ion-min 2 --c-ion-min 2 --valid'``

       That is: train on identifications whose fragments correlate at 0.8 or better and whose most intense fragment passes the filters, and leave out the b1 and y1 ions. They are the values ``carafe.cli_options`` has for the same settings.
       Only the options of Osprey's "Library Tuning" help section may be given here (``--tf rt``, for one, tunes the retention time model alone), and those of its training export (``--training-export-max-q``).
   * - ``osprey.resolution``
     - How spectra are scored: ``'hram'`` (Orbitrap, Astral and TOF instruments), ``'unit'`` (ion traps such as the Stellar), or ``'auto'``, which measures it from each MS file. Set it when the files come from more than one instrument. Default: ``'auto'``.
   * - ``osprey.fragment_tolerance``
     - The fragment m/z tolerance, in the unit ``osprey.fragment_unit`` names. Set both or neither. Default: ``null``, which is Osprey's default for the resolution: 10 ppm for high-resolution data, 0.5 m/z for unit resolution.
   * - ``osprey.fragment_unit``
     - ``'ppm'`` or ``'mz'``, the unit of ``osprey.fragment_tolerance``. Default: ``null``.
   * - ``osprey.run_fdr``
     - The run-level FDR threshold. Default: ``0.01``.
   * - ``osprey.experiment_fdr``
     - The experiment-level FDR threshold: a precursor is reported, and is in the library Skyline imports, when its q-value across all the runs is at most this. Default: ``0.01``.
   * - ``osprey.protein_fdr``
     - The protein-group q-value at which Osprey counts a group as found. It is used when Osprey chooses the peptides that align the retention times of the runs, and for the counts in its log. It is not a filter: a precursor that passes ``osprey.experiment_fdr`` is in the library Skyline imports whether or not its protein group passes this. Default: ``0.01``.
   * - ``osprey.fdr_level``
     - Which experiment-level q-value ``osprey.experiment_fdr`` applies to: ``'precursor'``, ``'peptide'`` (over all charge states of the peptide) or ``'both'`` (the larger of the two). Default: ``'precursor'``.
   * - ``osprey.shared_peptides``
     - How a peptide shared by several protein groups counts in protein inference: ``'all'`` (toward every group), ``'razor'`` (toward the group with the most unique peptides) or ``'unique'`` (toward none). Default: ``'all'``.
   * - ``osprey.search_params``
     - Further Osprey options, passed to every search step. Default: ``null``.

       Do not set here an option that has a parameter above, a prediction option (those go in ``osprey.library_params``), or an option the workflow passes itself: the inputs and outputs, ``--task``, ``--threads``, ``--spectra-cache``, ``--parallel-files`` and ``--demux``. Neither may be set an option that breaks the hand-off between the steps (``--keep-scores-parquet``, ``--training-export``). The run stops at startup for these, for an option the workflow does not know and for a word that belongs to no option. The reports of ``--model-diagnostics`` and ``--fdrbench`` stay in the work directory. ``--decoys-in-library`` belongs here when ``spectral_library`` holds decoys already, as ``osprey.predicted.blib`` from an earlier run does.
       To demultiplex overlapping windows, use ``msconvert.do_demultiplex``.


``params.encyclopedia`` and ``params.cascadia``
===============================================

.. list-table:: Parameters for EncyclopeDIA and Cacsadia. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``encyclopedia.chromatogram.params``
     - If you are generating a chromatogram library for quantification, this is the command line options passed to EncyclopeDIA during the chromatogram generation step. Default: ``'-enableAdvancedOptions -v2scoring'``. For no options set it to ``''`` or ``null``. ``-enzyme`` may not be given here: the workflow writes it from ``digestion.enzyme`` (:doc:`digestion`).
   * - ``encyclopedia.quant.params``
     - The command line options passed to EncyclopeDIA during the quantification step. Default: ``'-enableAdvancedOptions -v2scoring'``. The same applies.
   * - ``encyclopedia.save_output``
     - EncyclopeDIA generates many intermediate files that are subsequently processed by the workflow to generate the final results. These intermediate files may be large. If set to ``true``, all intermediate files are saved in your ``results`` directory; if ``false``, only ``stdout``/``stderr`` logs are saved (the final ``.elib`` is always saved regardless). Default: ``true``.
   * - ``cascadia.use_gpu``
     - If set to ``true``, Cascadia will attempt to use the GPU(s) installed on the system where it is running. Do not set to true unless a GPU is available, otherwise an error will be gernated. Default: ``false``.
   * - ``cascadia.score_threshold``
     - Score threshold applied to Cascadia predictions. Must be between 0 and 1. Default: ``0.8``.

Cascadia has additional behavioral constraints worth knowing:

- Multi-batch mode is not supported. Setting ``quant_spectra_dir`` to a ``Map`` (or using ``pdc.batch_file``) with ``search_engine = 'cascadia'`` will cause the workflow to fail at startup.
- Any user-supplied ``spectral_library`` is ignored with a warning. Cascadia performs *de novo* identification and produces its own library.
- Cascadia generates its own FASTA from identified sequences; ``params.fasta`` is not required when running Cascadia.


``params.skyline``
==================

.. list-table:: Parameters for the ``params.skyline`` section. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``skyline.skip``
     - If set to ``true``, will skip the creation of a Skyline document. Default: ``false``.
   * - ``skyline.document_name``
     - The base of the file name of the generated Skyline document. If set to ``'human_dia'``, the output file name would be ``human_dia.sky.zip``. Note: If importing into PanoramaWeb, this is also the name that appears in the list of imported Skyline documents on the project page. Default: ``final``.
       The name may contain spaces (``'human dia'`` gives ``human dia.sky.zip``). Some characters cannot be used and stop the run at startup; see :ref:`document_names`.
   * - ``skyline.skyr_file``
     - Path(s) (local file system or Panorama WebDAV) to a ``.skyr`` file, which is a Skyline report template. Any reports specified in the ``.skyr`` file will be run automatically as the last step of the workflow and the results saved in your ``results`` directory and (if requested) uploaded to Panorama. The report template(s) can be a single string, or for multiple ``.skyr`` files can be given as a list of strings.
       For example: ``'/path/to/report.skyr'`` for a single file, or
       ``['/path/to/report_1.skyr', '/path/to/report_2.skyr']`` for multiple files.
   * - ``skyline.template_file``
     - The Skyline template file used to generate the final Skyline file. By default a
       pre-made Skyline template file suitable for EncyclopeDIA or DIA-NN will be used. Specify a file
       location here to use your own template. Note: The filenames in the .zip file must match
       the name of the zip file, itself. E.g., ``my-skyline-template.zip`` must contain ``my-skyline-template.sky``.
       The enzyme, missed cleavages and charges of the template must be those of ``digestion.*`` and ``precursors.*``, or the run stops before it starts any step (:doc:`digestion`).
       The modifications of ``modifications.fixed`` and ``modifications.variable`` are added to those of the template;
       a template that already has one of them under another name stops the run in the step that makes the document. See :doc:`modifications`.
   * - ``skyline.group_proteins``
     - If ``true``, proteins that match the same set of peptides are combined into one protein group in the Skyline document. It has no effect when ``skyline.group_by_gene`` is ``true``. Default is ``false``.

       When none of ``skyline.group_proteins``, ``skyline.protein_parsimony`` and ``skyline.group_by_gene`` is ``true``, every protein in the FASTA file that contains a peptide of the document is listed on its own, with all of its peptides. Before December 2026 the proteins of such a document had no accession and no gene name (the Protein Accession and Protein Gene columns of a Skyline report were empty), and a peptide that occurs more than once in the sequence of a protein was listed once for each occurrence, and counted that many times in the protein totals of the QC report. The proteins and the peptides of each are the same as before.
   * - ``skyline.protein_parsimony``
     - If ``true``, protein parsimony is performed in Skyline: the smallest set of proteins that explains all of the peptides is kept. If ``false``, a peptide is listed under every protein of the FASTA file that contains it. With ``skyline.group_by_gene`` the parsimony is applied to genes instead of proteins. Default is ``false``.
   * - ``skyline.fasta``
     - The fasta file to use as a background proteome in Skyline. If ``null`` the same fasta file (``params.fasta``) used for the DIA search is used. Default is ``null``.
   * - ``skyline.group_by_gene``
     - If ``true``, Skyline associates peptides with genes instead of proteins: the document has one entry per gene name (genes that match the same set of peptides share an entry), and proteins in the FASTA file that have the same gene name (``GN=``) are combined into that entry, whatever their accessions. A contaminant that carries the gene name of one of your proteins is combined with it too, so give contaminants gene names of their own. The QC report database is then built per gene as well, which the PDC gene reports (``pdc.gene_level_data``) require. It works with or without ``skyline.protein_parsimony``. Default is ``false``.

       Before December 2026 this parameter changed the Skyline document only when ``skyline.protein_parsimony`` was also ``true``. A configuration with ``skyline.group_by_gene = true`` and ``skyline.protein_parsimony = false`` used to give a protein-level document and now gives a gene-level one; set ``skyline.group_by_gene = false`` to keep the protein-level document.
   * - ``skyline.minimize``
     - If ``true``, the size of the final Skyline document is minimized. Chromatograms for isotopic peaks that are not in the document are removed from the ``skyd`` file and a minimal spectral library is generated by removing spectra that are not in the document. Default is ``false``.
   * - ``skyline.use_hardlinks``
     - On systems that allow it, setting this to ``true`` allows the use of cached Skyline workflow steps and may improve performance on subsequent runs. Note: some systems do not allow this, which will result in an error. Default: ``false``.


``params.qc_report`` and ``params.batch_report``
================================================

.. list-table:: Parameters for QC and batch reports. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``qc_report.skip``
     - If set to ``true``, will skip the creation of a the QC report. Default: ``true``.
   * - ``qc_report.normalization_method``
     - Normalization method to use for plots in QC and batch report(s). This option applies to both the QC and batch reports. Available options are ``DirectLFQ`` and ``median``.
       Default is ``median``.
   * - ``qc_report.imputation_method``
     - Method to use to impute missing precursor peak areas for plots in QC and batch report(s).
       This option applies to both the QC and batch reports.
       Available options are ``KNN``. If set to ``null`` imputation of peaks areas is not performed. Default is ``null``.
   * - ``qc_report.standard_proteins``
     - List of protein names in Skyline document to plot retention times for.

       For example: ``['iRT', 'sp|P00924|ENO1_YEAST']``

       If ``null``, the standard protein retention time plot is skipped. Default is ``null``.
   * - ``qc_report.color_vars``
     - List of metadata variables to color PCA plots by.

       For example: ``['sample_type', 'strain']``

       This option applies to both the QC and batch reports.
       If ``null``, only a single PCA plot colored by file acquisition order is generated.
       Default is ``null``.
   * - ``qc_report.export_tables``
     - Export tsv files containing normalized precursor and protein quantities? Default is ``false``. The unnormalized quantities are written by every run that makes a Skyline document, without this option (see :ref:`quant_tables`).
   * - ``qc_report.report_format``
     - List of formats to render the QC report in. Allowed values are ``'html'`` and ``'pdf'``; either or both may be included. Default: ``['html']``.
   * - ``qc_report.exclude_replicates``
     - List of replicate names to exclude from normalization and batch correction. Default: ``null``.
   * - ``qc_report.exclude_projects``
     - List of batch/project names to exclude from normalization and batch correction. Default: ``null``.
   * - ``batch_report.skip``
     - If set to ``true``, will skip the creation of a the batch report. Default: ``true``.
   * - ``batch_report.batch1``
     - Metadata key for batch level 1. If ``null``, the project name in ``documents`` is used as the batch variable.
   * - ``batch_report.batch2``
     - Metadata key for batch level 2. A second batch level is only supported with ``limma`` as the batch correction method.
   * - ``batch_report.covariate_vars``
     - Metadata key(s) to use as covariates for batch correction.  If ``null``, no covariates are used.
   * - ``batch_report.control_key``
     - Metadata key indicating replicates which are controls for CV plots. If ``null``, all replicates are used in CV distribution plot.
   * - ``batch_report.control_values``
     - Metadata value(s) mapping to ``control_key`` indicating whether a replicate is a control.
   * - ``batch_report.plot_ext``
     - File extension for standalone plots. If ``null``, no standalone plots are produced.


``params.panorama``
===================

.. list-table:: Parameters for uploading pipeline results to PanoramaWeb. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``panorama.upload``
     - Whether or not to upload results to PanoramaWeb Default: ``false``.
   * - ``panorama.upload_url``
     - The WebDAV URL of a directory in PanoramaWeb to which to upload the results. Note that ``panorama.upload`` must be set to ``true`` to upload results.
   * - ``panorama.import_skyline``
     - If set to ``true``, the generated Skyline document will be imported into PanoramaWeb's relational database for inline visualization. The import will appear in the parent folder for the ``panorama.upload_url`` parameter, and will have the name used for the ``skyline.document_name`` parameter. Default: ``false``. Note: ``panorama.upload`` must be set to ``true`` and ``skyline.skip`` must be set to ``false`` to use this feature.


``params.slack``
================

.. list-table:: Parameters for Slack notifications. All parameters in this section are optional.
   :widths: 20 80
   :header-rows: 1

   * - Parameter Name
     - Description
   * - ``slack.enabled``
     - If set to ``true``, a Slack message is sent when the run starts and another when it ends, reporting success or failure. Default: ``false``. This requires a one-time setup of a Slack incoming webhook, stored as the Nextflow secret ``SLACK_WEBHOOK_URL``; see "Optional: Set up Slack notifications" in :doc:`how_to_install`. The webhook URL is not a parameter and must not be placed in the configuration file.

How Slack notifications behave:

- **A Slack problem never stops or fails a run.** If the ``SLACK_WEBHOOK_URL`` secret is missing or is not a valid URL, the webhook has been removed, or Slack cannot be reached, the workflow logs a warning and carries on. Each message attempt gives up after a few seconds.
- The "started" message is sent once the configuration has passed the workflow's checks. A configuration error therefore produces a single "failed" message containing the error, rather than "started" followed by "failed".
- The "failed" message is sent when the run actually ends. With the default settings that is right after the first task fails for good (see :doc:`how_to_run`, "When a step fails"). Stopping a run with Ctrl-C also sends a "failed" message.
- Messages are sent from the computer that runs Nextflow, so that computer needs outbound HTTPS access to Slack. This is true for AWS Batch runs as well; nothing extra needs to be set up in AWS.
- **No message does not mean the run is still going.** If Nextflow itself is killed outright (for example ``kill -9``, a scheduler terminating the job, or the computer shutting down), no message can be sent.
- If ``slack.enabled`` is given a value that is not ``true`` or ``false``, the run stops at startup with a parameter validation error, like any other mistyped parameter.


Running the workflow in multi-batch mode
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The workflow can be run in multi-batch mode if the ``params.search_engine`` supports it.
Among the search engines, ``'diann'`` and ``'osprey'`` support multi-batch mode (every file of every batch is searched together, with one library, and a Skyline document is made per batch); EncyclopeDIA and Cascadia raise an error at startup if invoked with batch inputs (a ``Map``-shaped ``quant_spectra_dir`` or a ``pdc.batch_file``). No-search mode (``search_engine = null``) also accepts batch inputs and produces one Skyline document per batch.

There are two ways to activate multi-batch mode:

Using ``quant_spectra_dir`` as a Map
====================================

For non-PDC runs, ``params.quant_spectra_dir`` must be a ``Map`` where each key, value pair is a batch name and the ms files corresponding to the batch.
For example:

.. code-block:: groovy

    params {
      quant_spectra_dir = ['Plate_1': '<path to mzML/raw files>',
                           'Plate_2': '<path to mzML/raw files>']
    }

A batch may draw its files from more than one directory. Give the batch a list of directories
instead of a single one:

.. code-block:: groovy

    params {
      quant_spectra_dir = ['Plate_1': ['<path to mzML/raw files>',
                                       '<path to more mzML/raw files>'],
                           'Plate_2': '<path to mzML/raw files>']
    }

Even a single batch activates multi-batch mode, so the batch name is appended to the document
name: a ``Map`` with only ``'Plate_1'`` produces ``final_Plate_1.sky.zip``, not ``final.sky.zip``.

**Note:** mzML/raw file names must be unique across every batch and every directory. Nextflow
stages the files for a batch into a shared directory, so duplicate names collide. The workflow
checks this while resolving inputs and stops with a message listing the duplicated names and the
batches they came from, before any file is converted.

.. _batch_names:

Batch names
===========

Batch names become part of a file name (``<document_name>_<batch>.sky.zip``), so they are
checked before the run starts.

Leading and trailing whitespace is trimmed, so ``' Plate_1 '`` names the batch ``Plate_1``
and produces ``final_Plate_1.sky.zip``. Because names are compared after trimming, two keys
that differ only in surrounding whitespace are the same batch and are reported as a
duplicate rather than one of them being silently dropped.

After trimming, a batch name may not:

- be empty
- contain ``/`` or ``\``
- contain control characters

Spaces inside a name are kept, though ``_`` or ``-`` usually makes for easier handling
downstream. The same rules apply to batch names in a ``pdc.batch_file``, whose fields are
trimmed the same way.

Two batch names may also not differ only by a trailing underscore (``Plate1`` and ``Plate1_``)
when the Skyline document is annotated or minimized. The ``_annotated`` and ``_minimized``
suffixes replace a trailing underscore, so both batches would write
``final_Plate1_annotated.sky.zip``. The run stops before it starts and names the two batches.

When a Skyline document is made, a batch name is part of its file name, so it also may not
contain any of the characters that are not allowed in a document name (see
:ref:`document_names`): ``:``, ``*``, ``?``, ``"``, ``<``, ``>``, ``|``, ``'``, a backtick or
``$``. Runs that make no Skyline document (``skyline.skip`` or ``msconvert_only``) do not
have this restriction.

The batch name is used in more than the document name: it is the prefix of that batch's
Skyline reports and QC report (``Plate 1_qc_report.html``) and the name of its ``mzML``
directory when results are uploaded to PanoramaWeb.

.. _document_names:

Document names
==============

``skyline.document_name`` is the start of several file names: the Skyline document
(``<document_name>.sky.zip``, with ``_annotated`` and ``_minimized`` added by those steps and
the batch name added in multi-batch mode), the DIA-NN spectral library
(``<document_name>_diann_lib.blib``) and, when a QC report is made for a run without batches,
the QC report (``<document_name>_qc_report.html``).

The name may contain spaces, and they are kept as they are: ``'human dia'`` produces
``human dia.sky.zip``. It is checked before the run starts, and the run stops with a message
naming the parameter if the name:

- contains ``/``, ``\``, ``:``, ``*``, ``?``, ``"``, ``<``, ``>`` or ``|``. Skyline is a Windows
  program and cannot write a file with these characters in its name.
- contains ``'``, a backtick or ``$``, which are not safe in the commands the workflow runs
- contains control characters
- starts with whitespace or with ``-``

The name is never changed for you. Letters, digits, spaces, ``_``, ``-`` and ``.`` are the
safe choice; other punctuation and non-ASCII letters are not checked and may not work.

On PDC runs the default name ``final`` is replaced by the study name. A name fetched from the
PDC is reduced to letters and underscores first. With ``pdc.metadata_tsv`` the name comes from
``pdc.study_name`` (or ``pdc.study_id``) and gets the check above.

.. _input_file_names:

Spaces in input file names
==========================

The files you give the workflow, and the directories they are in, may have spaces in their
names. That is true of every input the workflow reads:

- the MS files (``.raw``, ``.mzML``, ``.d.zip``) found by ``quant_spectra_dir``,
  ``chromatogram_library_spectra_dir`` and ``carafe.spectra_dir``, and ``carafe.spectra_file``
- ``fasta``, ``skyline.fasta``, ``carafe.carafe_fasta`` and ``carafe.diann_fasta``
- ``spectral_library`` and ``carafe.peptide_results_file``
- ``skyline.template_file`` and ``skyline.skyr_file``
- ``replicate_metadata``
- ``pdc.metadata_tsv`` and ``pdc.batch_file``, and the file names listed in them

Write the path in the configuration file as it is, inside the quotes:

.. code-block:: groovy

    quant_spectra_dir = '/data/Plasma study/raw files'
    fasta = '/data/Plasma study/human proteome.fasta'

Names are never changed for you. An MS file called ``Sample 01.raw`` is converted to
``Sample 01.mzML`` and becomes the replicate ``Sample 01`` in the Skyline document, so
``Sample 01`` is also what goes in the ``Replicate`` column of the replicate metadata. Result
files that are named after an input keep its spaces as well: ``fasta = 'human proteome.fasta'``
gives ``human proteome.predicted.speclib``.

For a file on PanoramaWeb, write each space in the URL as ``%20``. A WebDAV URL copied from
PanoramaWeb already looks like that:

.. code-block:: groovy

    spectral_library = 'https://panoramaweb.org/_webdav/My%20Project/%40files/my%20library.blib'

The file is saved under its real name (``my library.blib``). MS files in a PanoramaWeb folder
are found by listing the folder, so nothing needs to be done for spaces in their names.

Two things to be aware of:

- ``pdc.gene_level_data`` is the exception: its file name cannot contain a space.
- Only spaces are covered. Letters, digits, spaces, ``_``, ``-`` and ``.`` are the safe choice
  for a file name; other punctuation and non-ASCII letters are not checked and may not work.

Using ``pdc.batch_file`` for PDC runs
=====================================

For PDC runs, multi-batch mode is activated by setting ``params.pdc.batch_file`` to a ``tsv`` file that assigns each downloaded PDC file to a batch. The file must have ``file_name`` and ``batch`` columns:

.. list-table:: Example PDC batch file format
   :widths: 50 50
   :header-rows: 1

   * - file_name
     - batch
   * - sample_001.raw
     - BatchA
   * - sample_002.raw
     - BatchA
   * - sample_003.raw
     - BatchB
   * - sample_004.raw
     - BatchB

The workflow validates that all files in the batch file match files downloaded from the PDC study, and that all downloaded files appear in the batch file.

Blank lines in the batch file are ignored, and leading/trailing whitespace around each field is
trimmed, so a trailing newline or a little hand-editing untidiness is not an error. A row that is
missing the ``batch`` or ``file_name`` field is reported with its line number.

For example:

.. code-block:: groovy

    params {
      pdc.study_id = 'PDC000504'
      pdc.batch_file = '/path/to/pdc_batches.tsv'
    }


Differences in result files in multi batch mode
================================================

- A separate Skyline document is generated for each batch, with the batch name appended to the document name.

  * For example, if ``params.skyline.document_name`` is ``'human_dia'`` and using the batches in the example above, 2 documents would be generated:

    #. ``human_dia_Plate_1.sky.zip``
    #. ``human_dia_Plate_2.sky.zip``

  * For PDC runs where ``skyline.document_name`` defaults to the study name, the batch name is appended similarly:

    #. ``study_name_BatchA.sky.zip``
    #. ``study_name_BatchB.sky.zip``

- Any optional Skyline reports will be generated separately for each document.
- A separate QC report is generated for each Skyline document.
- If results are uploaded to PanoramaWeb, any ``mzML`` files generated in the workflow are put into a separate subdirectory for each batch.

.. _replicate_metadata:

Providing replicate metadata
^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The ``replicate_metadata`` file can be a ``tsv`` or ``csv`` file where the first column has the header ``Replicate``. The values under the replicate column should match exactly the names of the mzML or raw files which will be in the Skyline document, with or without the file extension. The headers of subsequent columns are the names of each metadata variable and the values in each column are the annotations corresponding to each replicate.

.. list-table:: Example replicate metadata file format
   :widths: 20 20 20
   :header-rows: 1

   * - Replicate
     - sample_type
     - strain
   * - replicate_1.raw
     - test
     - BALB/cJ
   * - replicate_2.raw
     - test
     - C57BL/6J
   * - replicate_3.raw
     - IBQC
     - Pool

The file is checked at the start of the run, before the search, so that a problem with it
stops the run in the first minute and not hours later when the Skyline document is annotated.

Some problems are repaired for you. The run goes on with a cleaned copy of the file, and your
own file is not changed:

- completely blank rows, and blank lines above the header;
- columns that have no header and no values (a spreadsheet export often ends with a few);
- spaces before or after a column name or a replicate name;
- the byte-order mark that Excel puts at the start of a file saved as "CSV UTF-8".

Everything else stops the run, with a message that names the line or the column:

- a row with fewer or more cells than the header;
- two columns with the same name, or a column that has values but no name;
- the same replicate on two rows, or a row with values but no replicate name;
- an MS file of the run that has no row. Rows for samples that are not in the run are fine: one
  metadata file can serve several runs;
- a first column that is not named ``Replicate`` (the capital R matters);
- a double quote or a line break in a column name, a replicate name or a value. Skyline cannot
  import either. Commas, spaces and non-English letters are fine;
- a file with no annotation columns, a file that is not UTF-8 text, or a file whose name does
  not end in ``.tsv`` or ``.csv`` in lower case;
- a metadata variable named by ``qc_report.color_vars`` or one of the ``batch_report``
  parameters that is not a column of the file.

After fixing the file, start the workflow again with ``-resume``; the work already done is kept.

The cleaned copy and a report listing every repair are written to the ``replicate_metadata``
subdirectory of the results (see :doc:`results`). The cleaned copy is what the annotations are
made from, and what is uploaded to PanoramaWeb with the run.

.. note::

    A replicate name may contain a dot: for ``Sample_1.5ug.raw`` write either ``Sample_1.5ug``
    or ``Sample_1.5ug.raw``. In the cleaned copy such a name is always written with its
    extension, which is how the step that follows needs it.

.. note::

    Two more formats are accepted, though seldom needed: a ``.json`` file of the form
    ``{"replicate": {"variable": value}}``, and an annotations ``.csv`` exported from Skyline
    (its first header is ``ElementLocator``).


The ``profiles`` Section
^^^^^^^^^^^^^^^^^^^^^^^^
The example configuration file includes this ``profiles`` section:

.. code-block:: groovy

    profiles {

        // "standard" is the profile used when the steps of the workflow are run
        // locally on your computer. These parameters should be changed to match
        // your system resources (that you are willing to devote to running
        // workflow jobs).
        standard {
            params.max_memory = '12.GB'
            params.max_cpus = 8
            params.max_time = '240.h'

            params.mzml_cache_directory = '/data/mass_spec/nextflow/nf-skyline-dia-ms/mzml_cache'
            params.panorama_cache_directory = '/data/mass_spec/nextflow/panorama/raw_cache'
        }
    }

These parameters describe the capability of your local computer for running the steps of the workflow. Below is a description of each parameter:

The three ``max_`` parameters are caps: a step that asks for more memory, CPUs or time than a cap is given the cap instead.
They can be set here, at the top level of the ``params`` section, or on the command line (``--max_cpus 16``); all three ways work, on every profile.
(Nextflow 26.04 does not accept a number given on the command line for any parameter of this workflow; with that version set ``max_cpus`` in the configuration file.)
If you set a cap below the workflow's default (12 GB or 8 CPUs; 250 GB or 32 CPUs on the ``aws`` profile), the workflow prints a warning when it starts, because the larger steps will then run with less than they ask for: the DIA-NN search steps ask for at least 16 GB and 8 CPUs, and ``BLIB_BUILD_LIBRARY`` for at least 32 GB.

.. note::

    Until December 2026 these three parameters had no effect when they were set in a configuration file. The run kept the defaults (12 GB and 8 CPUs) whatever the file said; only the command-line form worked.
    The example configuration file of that time set ``params.max_memory = '8.GB'`` and ``params.max_cpus = 4``, so a configuration copied from it has in fact been running with 12 GB and 8 CPUs.
    Now that the parameters work, such a configuration really is limited to 8 GB and 4 CPUs, and the workflow warns about it at startup.
    If the machine has the resources, raise the two values to ``'12.GB'`` and ``8`` or more.

A configuration file may instead set Nextflow's own ``process.resourceLimits`` directive, which is what the configuration builder writes. It takes the place of the three parameters:

.. code-block:: groovy

    profiles {
        standard {
            process.resourceLimits = [ cpus: 8, memory: '12.GB', time: '240.h' ]
        }
    }

.. list-table:: Parameters for the ``profiles/standard`` section
   :widths: 5 20 75
   :header-rows: 1

   * - Req?
     - Parameter Name
     - Description
   * - ✓
     - ``params.max_memory``
     - The most RAM any one step of the workflow may request. Default: 12 gigabytes (250 on the ``aws`` profile).
   * - ✓
     - ``params.max_cpus``
     - The most cores any one step of the workflow may request. Default: 8 cores (32 on the ``aws`` profile).
   * - ✓
     - ``params.max_time``
     - The maximum amount of a time a step in the workflow may run before it is stopped and error generated. Default: 240 hours.
   * - ✓
     - ``params.mzml_cache_directory``
     - When ``msconvert`` converts a RAW file to mzML, the mzML file is cached for future use. This specifies the directory in which the cached mzML files are stored.
   * - ✓
     - ``params.panorama_cache_directory``
     - If the RAW files to be processed are in PanoramaWeb or the PDC, the RAW files will be downloaded to and cached in this directory for future use. Bruker ``.d.zip`` files are also extracted into this directory and the resulting ``.d`` directories are cached here, so the extraction is skipped on subsequent runs. A ``.d.zip`` that the workflow downloads (from PanoramaWeb or the PDC) is not kept after it has been extracted: the cache holds the ``.d`` directory only, and a later run finds it there and downloads nothing. A ``.d.zip`` file left in this directory by a version of the workflow from before December 2026 is no longer used and can be deleted. See :doc:`disk_space` for how large the two cache directories get and when they can be deleted.


The ``process`` Section
^^^^^^^^^^^^^^^^^^^^^^^

In Nextflow the default compute resources allocated to a process can be adjusted in the ``process`` section using the ``withName`` selector.
The following processes will dynamically adjust the requested memory and run time to fit the number and size of the files being processed.
Nextflow will try to allocate resources using the formulas below up to the maximum values specified by ``params.max_memory``, ``params.max_time`` and ``params.max_cpus``.

.. list-table:: Default resources for processes with custom labels
   :widths: 15 5 50 30
   :header-rows: 1

   * - Process
     - CPUs
     - Memory
     - Walltime
   * - ``DIANN_CALIBRATE``, ``DIANN_FIRST_PASS``
     - 8
     - Maximum of 16 GB and 2 times the sum of the sizes of the MS and spectral library files
     - 4 hours, times the attempt number
   * - ``DIANN_SECOND_PASS``
     - 8
     - Maximum of 8 GB and 2 times the sum of the sizes of the MS and spectral library files, times the attempt number
     - 4 hours, times the attempt number
   * - ``DIANN_ASSEMBLE_LIBRARY``, ``DIANN_SUMMARY``
     - 8
     - Maximum of 16 GB and 2 times the sum of the sizes of the library and the ``.quant`` files, times the attempt number
     - 4 hours, times the attempt number
   * - ``BLIB_BUILD_LIBRARY``
     - 2
     - Maximum of 32 GB and 5 times the size of the precursor report file
     - 2 hours, times the attempt number
   * - ``ENCYCLOPEDIA_SEARCH_FILE``
     - 8
     - 16 GB
     - 4 hours
   * - ``ENCYCLOPEDIA_CREATE_ELIB``
     - 32
     - Maximum of 32 GB and 4 times the number of MS files
     - 24 hours
   * - ``SKYLINE_ADD_LIB``
     - 8
     - Maximum of 8 GB and 10 times the spectral library size
     - 4 hours
   * - ``SKYLINE_IMPORT_MS_FILE``
     - 8
     - Maximum of 8 GB and the sum of the MS file and skyline template with spectral library
     - 2 hours
   * - ``SKYLINE_MERGE_RESULTS``
     - 32
     - Maximum of 8 GB and 1.5 times the sum of the sizes of the .skyd files
     - 8 hours
   * - ``SKYLINE_ANNOTATE_DOCUMENT``
     - 8
     - Maximum of 8 GB and 1.5 times the size of the skyline zip file
     - 4 hours
   * - ``SKYLINE_RUN_REPORTS``
     - 8
     - Maximum of 8 GB and 1.5 times the size of the skyline zip file
     - 4 hours
   * - ``MERGE_REPORTS``
     - 2
     - Maximum of 8 GB and the sum of the sizes of the precursor reports
     - 8 hours
   * - ``FILTER_IMPUTE_NORMALIZE``
     - 8
     - Maximum of 8 GB and 2 times the size of the batch database
     - 4 hours
   * - ``GENERATE_QC_QMD``
     - 2
     - Maximum of 8 GB and 2 times the size of the batch database
     - 2 hours
   * - ``GENERATE_BATCH_REPORT``
     - 2
     - Maximum of 8 GB and 2 times the size of the batch database
     - 4 hours
   * - ``EXPORT_TABLES``
     - 2
     - Maximum of 8 GB and 2 times the size of the batch database
     - 2 hours
   * - ``RENDER_QC_REPORT``
     - 2
     - Maximum of 8 GB and 2 times the size of the batch database
     - 2 hours
   * - ``EXPORT_GENE_REPORTS``
     - 2
     - Maximum of 8 GB and 2 times the size of the batch database
     - 2 hours

``DIANN_FIRST_PASS`` and ``DIANN_SECOND_PASS`` are the two per-file DIA-NN search steps: the search against the starting library, and the search against the empirical library.
They are one process under two names, so that each can be configured on its own with ``withName``; ``withName: DIANN_FILE_SEARCH`` selects both.
Until December 2026 the per-file step was called ``DIANN_QUANT``, and the second pass was one task, ``DIANN_MBR``, that searched every file in turn.
**A configuration that still has** ``withName: DIANN_QUANT`` **or** ``withName: DIANN_MBR`` **no longer matches anything**, and Nextflow does not say so.
Replace ``DIANN_QUANT`` with ``DIANN_FIRST_PASS``, ``DIANN_SECOND_PASS`` or both.
Replace ``DIANN_MBR`` with ``DIANN_SECOND_PASS`` (the per-file searches it used to do) or with ``DIANN_ASSEMBLE_LIBRARY`` and ``DIANN_SUMMARY`` (the two steps that read the results of every file).
Which steps a run uses is described in :doc:`diann_design`.

In most cases there is no need for users to adjust the default values.
One instance where adjusting these parameters could be useful is to select the AWS batch queue to be used for a specific process.
No DIA-NN step downloads all the MS files to a single EC2 instance any more: each per-file task gets one MS file, and the two steps that combine the results of every file (``DIANN_ASSEMBLE_LIBRARY`` and ``DIANN_SUMMARY``) get only the small ``.quant`` files.
A queue with a large disk, which the former ``DIANN_MBR`` step needed for runs with many files, is no longer necessary for DIA-NN.
A process can still be sent to a queue of its own, for example:

.. code-block:: groovy

    process {
       withName:DIANN_FIRST_PASS {
           queue = "nextflow_basic_ec2_1tb"
       }
   }

The resource requirements allocated to a process can be fully customized by adding a ``withName`` selector to the ``process`` section of the pipeline config file.
For example, to override the default memory and wall time for ``DIANN_SUMMARY`` you could add the following to the pipeline config:

.. code-block:: groovy

    process {
        withName:DIANN_SUMMARY {
            memory = 64.GB
            time = 48.h
        }
    }

.. note::

    If you run DIA-NN 2.x on AWS Batch or another cloud service, read what DIA-NN's author says about licensing DIA-NN 2.0 and later for use in a cloud, at the end of his reply in `DIA-NN issue 1669 <https://github.com/vdemichev/DiaNN/issues/1669>`__.


The ``mail`` Section
^^^^^^^^^^^^^^^^^^^^^^^
This is a more advanced and entirely optional set of parameters. When the workflow completes, it can optionally send an email to the address specified above in the ``params`` section.
For this to work, the following parameters must be changed to match the settings of your email server. You may need to contact your IT department to obtain the appropriate settings.

The example configuration file includes this ``mail`` section:

.. code-block:: groovy

    mail {
        from = 'address@host.com'
        smtp.host = 'smtp.host.com'
        smtp.port = 587
        smtp.user = 'smpt_user'
        smtp.password = 'smtp_password'
        smtp.auth = true
        smtp.starttls.enable = true
        smtp.starttls.required = false
        mail.smtp.ssl.protocols = 'TLSv1.2'
    }

Below is a description of each parameter:

.. list-table:: Parameters for the ``profiles/standard`` section
   :widths: 5 20 75
   :header-rows: 1

   * - Req?
     - Parameter Name
     - Description
   * - ✓
     - ``from``
     - The email address **from** which the email should be sent.
   * - ✓
     - ``smtp.host``
     - The internet address (host name or ip address) of the email SMTP server.
   * - ✓
     - ``smtp.port``
     - The port on the host to connect to. Most likely will be ``587``.
   * -
     - ``smtp.user``
     - If authentication is required, this is the username.
   * -
     - ``smtp.password``
     - If authentication is required, this is the password.
   * - ✓
     - ``smtp.auth``
     - Whether or not (true or false) authentication is required.
   * - ✓
     - ``smtp.starttls.enable``
     - Whether or not to enable TLS support.
   * - ✓
     - ``smtp.starttls.required``
     - Whether or not TLS is required.
   * - ✓
     - ``smtp.ssl.protocols``
     - SSL protocol to use for sending SMTP messages.
