# DynamicsKitWorkbench documentation

Installation and launch are covered in the [project README](../README.md). These pages describe
what the workbench does and how it is built.

- [Using the workbench](workflow.md): a first run, presets, refining an atlas, follow-up analyses,
  the Inspect panel, sessions, export, importing your own model and settings.
- [Analyses](analyses.md): every analysis, grouped by what it produces, with its main inputs.
- [Architecture](architecture.md): client and server, the DynamicsKit boundary, the life of a run,
  caching, sessions, plot payloads, imported models and threading.
- [Development](development.md): repository layout, tests, front-end workflow, updating DynamicsKit
  and working against a local checkout.

## Terms used in these pages

- **System**: the model under study, either a discrete map or an ODE observed through a Poincaré
  section. Thirteen are built in and more can be imported.
- **Analysis**: one computation on a system, such as a sweep, a two-parameter map, a continuation or
  a single-point diagnostic.
- **Preset**: a saved configuration of one analysis for one system, chosen to show that system's
  typical behaviour.
- **Session**: the result of one run with its history and view settings. Sessions can be saved and
  reopened.
- **Branch**: a curve of periodic orbits followed through parameter space, stable or unstable.
  Continuation and the atlas produce branches; a brute-force diagram shows only attractors.
