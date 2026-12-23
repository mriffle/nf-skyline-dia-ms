# Skyline templates for `check-template-modifications.sh`

The `.sky` files of seven Skyline templates (the document without its `.skyl` and `.sky.view`),
read by `test-resources/check-template-modifications.sh`. No workflow run uses them.

| File | What it is |
|---|---|
| `default.sky` | the `.sky` of `resources/template.sky.zip`: fixed `Carbamidomethyl (C)`, at most 3 variable modifications |
| `oxidation-phospho.sky` | the default, to which SkylineCmd 26.1.1.120 added `Oxidation (M)`, `Phospho (ST)` and `Phospho (Y)` as variable modifications (`--pep-add-mod`) |
| `own-names.sky` | the default with modifications under names of the user's own, as the Skyline GUI writes them: `My phospho (STY)` (a formula), `My mass (W)` (a mass), `My protein N-term acetyl` (a terminus); at most 4 variable modifications |
| `carbamidomethyl-variable.sky` | edited by hand from the default: `Carbamidomethyl (C)` as a variable modification, no `max_variable_mods`, and two heavy (isotope) modifications, which the check must not read |
| `other-fixed.sky` | edited by hand from the default: another fixed modification on cysteine in place of carbamidomethyl, `Nethylmaleimide (C)`, and `Trimethyl (K)` as a variable modification, which a spectral library cannot tell from an acetyl (both `[+42.0]`) |
| `acetyl-k.sky` | edited by hand from the default: `Acetyl (K)` added as a variable modification, which has the exact mass of `Acetyl (N-term)` |
| `carbamidomethyl-old-name.sky` | edited by hand from the default: the fixed modification under the name older versions of Skyline gave it, `Carbamidomethyl Cysteine` |
