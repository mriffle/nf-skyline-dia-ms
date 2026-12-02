
// How a DIA-NN search is run here, and why it is not one DIA-NN job.
//
// DIA-NN's match-between-runs (MBR) is two passes: search every file against the starting
// library and build an empirical library from what was found, then search every file again
// against that library. Run as one DIA-NN job the second pass is serial, needs every MS file
// on one machine, and cannot be resumed part-way. The workflow runs the same thing as
// separate steps, with the per-file searches in parallel:
//
//   half A (build_library.nf)          DIANN_FIRST_PASS per file, then DIANN_ASSEMBLE_LIBRARY
//   half B (search_and_summarise.nf)   DIANN_SECOND_PASS per file, then DIANN_SUMMARY
//
// For large experiments DIA-NN's author recommends reproducing MBR in two steps. README
// (2.3 and master): "MBR is just a convenience feature, for large experiments we recommend
// to reproduce it with a two-step procedure". What the README describes there is a library
// made from a selection of runs and then a search with it; building the library from every
// file, one task per file, is the layout of his cluster recipe
// (https://github.com/bigbio/quantms/issues/164), and combining the two is ours. Issue 1669: "first and second MBR passes can definitely be run
// separately on different instances" (https://github.com/vdemichev/DiaNN/issues/1669).
// Our measurements: on DIA-NN 2.3.0 the report and the library are byte-identical to
// built-in MBR. On 1.8.1 the library is identical and 0.3 to 0.9% of the rows of either
// report are missing from the other (next to none with a user-supplied library), most of
// them just under the 1% q-value threshold.
// The maintainer chose one code path for every DIA-NN version, with no opt-out parameter.
//
// Without narrow-window data both halves run on the files to be quantified, with one set of
// tolerances. With narrow-window data half A runs on the narrow-window files and half B on
// the files to be quantified: the same two halves, each called once.
//
// See docs/source/diann_design.rst.
include { diann_build_library } from "./build_library"
include { diann_search_and_summarise } from "./search_and_summarise"

// Calibration runs once per search, each against the library that search uses. Included
// under two names because Nextflow refuses a second call of one workflow name.
include { diann_calibrate as diann_calibrate_quant } from "./calibrate"
include { diann_calibrate as diann_calibrate_subset } from "./calibrate"

// modules
include { DIANN_BUILD_LIB } from "../../modules/diann"
include { ENCYCLOPEDIA_BLIB_TO_DLIB } from "../../modules/encyclopedia"
include { ENCYCLOPEDIA_DLIB_TO_TSV } from "../../modules/encyclopedia"
include { BLIB_BUILD_LIBRARY } from "../../modules/diann"

// functions
include { run_is_aborted } from "../../modules/utils.nf"

// The library profiling mode of the narrow-window search (the `subset_library`).
//
// `--rt-profiling`, the mode every other library of the workflow is built with. Until
// 2026-12 this search used `--id-profiling`. The choice is the maintainer's (2026-12-01),
// made from our own comparison of the two modes on one real narrow-window dataset: with
// `--rt-profiling` the search of the files to be quantified found 3,686 precursors against
// 3,243 on DIA-NN 1.8.1 and 3,589 against 3,567 on 2.3.0, and observed retention times were
// closer to the library's. DIA-NN's author has said nothing about narrow-window data for
// either mode that we found; his README (1.9.2 and later) says of this mode that it "is
// strongly recommended for almost all workflows"
// (https://github.com/vdemichev/DiaNN/blob/1.9.2/README.md).
// See docs/source/diann_design.rst, "The profiling mode of the narrow-window library".
def narrow_library_profiling() {
    return '--rt-profiling'
}

workflow diann {
    take:
        fasta
        spectral_library
        wide_ms_file_ch
        narrow_ms_file_ch
        use_batch_mode

    main:
        if (!params.fasta) {
            error "The parameter \'fasta\' is required when using diann."
        }

        // The workflow asks for at least 2 MS files in each DIA-NN search: the files to be
        // quantified and, when configured, the narrow-window files. File counts are only
        // knowable once the resolver channels materialize (PDC/Panorama listings,
        // optional sampling), so build a combined deferred validator that names exactly
        // which input(s) are too small, and gate both search-input channels on it via
        // .first() so the same value channel can be reused.
        def wide_count_ch = wide_ms_file_ch.toList().map { it.size() }
        def narrow_count_ch
        if (params.chromatogram_library_spectra_dir != null) {
            narrow_count_ch = narrow_ms_file_ch.toList().map { it.size() }
        } else {
            // Sentinel: -1 means "narrow input was not configured; skip the narrow check".
            narrow_count_ch = Channel.value(-1)
        }

        def validation_ch = wide_count_ch.combine(narrow_count_ch).map { counts ->
            // In an aborted run the counts are of channels that were cut short, 0 if the error
            // was raised while the workflow was being built (see run_is_aborted()).
            if (run_is_aborted()) {
                return true
            }
            def wide = counts[0]
            def narrow = counts[1]
            def problems = []
            if (wide < 2) {
                problems << "wide-window quant input ('quant_spectra_dir') has ${wide} file${wide == 1 ? '' : 's'}"
            }
            if (narrow >= 0 && narrow < 2) {
                problems << "narrow-window/GPF input ('chromatogram_library_spectra_dir') has ${narrow} file${narrow == 1 ? '' : 's'}"
            }
            if (problems) {
                error "The DIA-NN search needs at least 2 MS files for each input it searches. Found:\n" +
                      "  - ${problems.join('\n  - ')}\n" +
                      "Provide additional MS files, or use a different search engine."
            }
            true
        }.first()

        wide_ms_file_ch = wide_ms_file_ch.combine(validation_ch).map { it[0] }
        if (params.chromatogram_library_spectra_dir != null) {
            narrow_ms_file_ch = narrow_ms_file_ch.combine(validation_ch).map { it[0] }
        }

        if (params.encyclopedia.quant.params != null) {
            log.warn "The parameter 'encyclopedia.quant.params' is set to a value (${params.encyclopedia.quant.params}) but will be ignored."
        }

        if (params.encyclopedia.chromatogram.params != null) {
            log.warn "The parameter 'encyclopedia.chromatogram.params' is set to a value (${params.encyclopedia.chromatogram.params}) but will be ignored."
        }

        if (params.carafe.spectra_file || params.carafe.spectra_dir ||
                params.carafe.pdc_files || params.carafe.pdc_n_files) {
            spectral_library_to_use = spectral_library
            predicted_speclib = Channel.empty()
        }
        else if (params.spectral_library) {

            // convert spectral library to required format for dia-nn
            if(params.spectral_library.endsWith(".blib")) {
                ENCYCLOPEDIA_BLIB_TO_DLIB(
                    fasta,
                    spectral_library
                )

                ENCYCLOPEDIA_DLIB_TO_TSV(
                    ENCYCLOPEDIA_BLIB_TO_DLIB.out.dlib
                )

                spectral_library_to_use = ENCYCLOPEDIA_DLIB_TO_TSV.out.tsv

            } else if(params.spectral_library.endsWith(".dlib")) {
                ENCYCLOPEDIA_DLIB_TO_TSV(
                    spectral_library
                )

                spectral_library_to_use = ENCYCLOPEDIA_DLIB_TO_TSV.out.tsv

            } else {
                spectral_library_to_use = spectral_library
            }
            predicted_speclib = Channel.empty()
        } else {
            // create predicted spectral library from fasta
            DIANN_BUILD_LIB(
                fasta,
                params.diann.fasta_digest_params
            )
            spectral_library_to_use = DIANN_BUILD_LIB.out.speclib
            predicted_speclib = DIANN_BUILD_LIB.out.speclib
        }

        // Each search has its own mass accuracies and scan window: `diann.chrom_lib_*` for the
        // narrow-window search, `diann.mass_acc`, `diann.mass_acc_ms1` and `diann.scan_window`
        // for the wide-window one. Neither search ever uses the other's values. A search with
        // all three set runs no calibration; otherwise the unset ones are calibrated against
        // the library that search uses, because the value DIA-NN arrives at depends on the
        // library as well as on the instrument (our measurement: same files, MS2 10 ppm
        // against a predicted library and 18.5 against an empirical one on DIA-NN 2.3.0).
        // See docs/source/diann_design.rst.
        def wide_tolerances = [
            values: [mass_acc: params.diann.mass_acc,
                     mass_acc_ms1: params.diann.mass_acc_ms1,
                     scan_window: params.diann.scan_window],
            params: [mass_acc: 'diann.mass_acc',
                     mass_acc_ms1: 'diann.mass_acc_ms1',
                     scan_window: 'diann.scan_window'],
            search: "wide-window search ('quant_spectra_dir')"]

        if (params.chromatogram_library_spectra_dir) {
            diann_calibrate_subset(
                narrow_ms_file_ch,
                fasta,
                spectral_library_to_use,
                [values: [mass_acc: params.diann.chrom_lib_mass_acc,
                          mass_acc_ms1: params.diann.chrom_lib_mass_acc_ms1,
                          scan_window: params.diann.chrom_lib_scan_window],
                 params: [mass_acc: 'diann.chrom_lib_mass_acc',
                          mass_acc_ms1: 'diann.chrom_lib_mass_acc_ms1',
                          scan_window: 'diann.chrom_lib_scan_window'],
                 search: "narrow-window search ('chromatogram_library_spectra_dir')"],
                'subset_library/calibration'
            )

            // The narrow-window search stops once it has built its library: first pass and
            // library assembly, no second pass. DIA-NN's README (1.8.1, 1.9.2): "MBR should
            // not be used for non-quantitative experiments, that is when you only want to
            // create a spectral library". Our measurement: the library is the same with or
            // without the second pass, which the workflow used to run and then discard.
            //
            // narrow_library_profiling() is the profiling mode of this library; see the
            // note where it is defined, and docs/source/diann_design.rst.
            diann_build_library(
                narrow_ms_file_ch,
                fasta,
                spectral_library_to_use,
                diann_calibrate_subset.out.tolerance_flags,
                narrow_library_profiling(),
                'subset_library',
                'subset_library'
            )

            // The files to be quantified are searched ONCE against the narrow-window library,
            // with match-between-runs off. DIA-NN's README (2.0 to 2.3): "Always use MBR for
            // quantitative analyses..., unless you are analysing with a DIA-based empirical
            // library (in that case do not use MBR)." Our measurement: MBR on top of an
            // empirical library lost 2% (2.3.0) and 11% (1.8.1) of precursors on stand-in
            // data. So this is the second half only, and the search is calibrated against
            // the library it searches. See docs/source/diann_design.rst.
            diann_calibrate_quant(
                wide_ms_file_ch,
                fasta,
                diann_build_library.out.library,
                wide_tolerances,
                'calibration'
            )
            diann_search_and_summarise(
                wide_ms_file_ch,
                fasta,
                diann_build_library.out.library,
                diann_calibrate_quant.out.tolerance_flags
            )
        } else {
            // Without narrow-window data both halves run on the files to be quantified, and
            // with the same tolerances: one calibration, against the starting library.
            diann_calibrate_quant(
                wide_ms_file_ch,
                fasta,
                spectral_library_to_use,
                wide_tolerances,
                'calibration'
            )

            // The empirical library of the main search is made with --rt-profiling: the
            // mode DIA-NN's author recommends. In his cluster recipe it is the mode "which I
            // strongly recommend" (https://github.com/bigbio/quantms/issues/164), and the
            // README from 1.9.2 on says "IDs, RT & IM profiling is strongly recommended for
            // almost all workflows". It is also what the workflow passed to its MBR job.
            diann_build_library(
                wide_ms_file_ch,
                fasta,
                spectral_library_to_use,
                diann_calibrate_quant.out.tolerance_flags,
                '--rt-profiling',
                'first_pass_library',
                'first_pass'
            )
            diann_search_and_summarise(
                wide_ms_file_ch,
                fasta,
                diann_build_library.out.library,
                diann_calibrate_quant.out.tolerance_flags
            )
        }

        search_speclib = diann_search_and_summarise.out.speclib
        search_report  = diann_search_and_summarise.out.precursor_report
        search_quant   = diann_search_and_summarise.out.quant_files
        search_stdout  = diann_search_and_summarise.out.stdout
        search_stderr  = diann_search_and_summarise.out.stderr
        search_version = diann_search_and_summarise.out.diann_version
        search_stats   = diann_search_and_summarise.out.output_file_stats

        // create compatible spectral library for Skyline, if needed
        if(!params.skyline.skip) {
            BLIB_BUILD_LIBRARY(search_speclib,
                               search_report)

            final_speclib = BLIB_BUILD_LIBRARY.out.blib
        } else {
            final_speclib = Channel.empty()
        }

        // all files to upload to panoramaweb (if requested). The .quant files are those of
        // the second pass, the search against the empirical library.
        search_file_ch = search_speclib.concat(
            search_report
        ).concat(
            search_quant.flatten()
        ).concat(
            final_speclib
        ).concat(
            search_stdout
        ).concat(
            search_stderr
        ).concat(
            predicted_speclib
        )

    emit:
        final_speclib
        diann_version = search_version
        search_file_stats = search_stats
        search_files = search_file_ch
}
