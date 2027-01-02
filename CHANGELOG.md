# Changelog

Notable changes to DynamicsKitWorkbench.jl. Versions follow [Semantic Versioning](https://semver.org).
The release workflow publishes each section below as the notes of the matching GitHub Release.

## [Unreleased]

## [0.1.1] - 2027-01-02

- The quick start checks out the latest release; `main` is the development branch.
- The release workflow no longer pushes to `main`: the version in `Project.toml` is set in the
  release pull request, and the workflow only tags and publishes.
- Lyapunov diagrams start from the configured initial point, as brute-force diagrams do.
  This changes the diagrams of the Ćuk and SEPIC converters, which used to start from zero.
- A loaded session keeps its system options. Running it again used to fall back to the default
  options.
- A run whose log file cannot be written no longer blocks later runs.
- Log files are closed after each entry. Previously, a long session could reach the system limit on
  open files.

## [0.1.0] - 2026-12-02

First public release, built on DynamicsKit 0.5.

- Twenty DynamicsKit analyses in a browser interface, covering branch atlases, continuation,
  codimension-two curves, bifurcation and Lyapunov diagrams, two-parameter maps, basins of
  attraction, phase portraits and robust-chaos certificates. [docs/analyses.md](https://github.com/victor-ci/DynamicsKitWorkbench.jl/blob/main/docs/analyses.md)
  lists them all.
- Thirteen built-in systems with presets, and import of user models from a Julia file or the
  switching-circuit template.
- Atlas refinement: preview a recomputation over a selected region, then apply or discard it, with a
  per-session history of applied steps. Follow-up analyses can be started from the current result.
- Saved sessions, content-keyed result caching, and PNG, SVG and CSV export from the full result.
- Configuration through `DYNAMICSKIT_WORKBENCH_*` environment variables. Variables under the
  project's former name (`BIFURCATION_EXPLORER_*`, `BIFURCATIONEXPLORER_WORKBENCH_*`) are still read
  when the new ones are unset.
