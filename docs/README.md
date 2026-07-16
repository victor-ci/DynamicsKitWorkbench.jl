# DynamicsKitWorkbench documentation

A browser workbench for interactive bifurcation analysis, built on
[`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl). A Julia HTTP server pairs with a
React single-page app to run DynamicsKit's analyses interactively and drive the
**atlas → select → preview → apply** refinement loop.

Start with the [project README](../README.md) to install and launch; these pages document what the
workbench does and how it works.

## Contents

- **[Analyses](analyses.md)** — the analysis catalog: what each method computes, its inputs, and how
  it renders. Covers the continuation/branch-structure methods, one- and two-parameter sweeps, and
  the fixed-point diagnostics.
- **[Using the workbench](workflow.md)** — a run start to finish: choosing a system, analysis, and
  preset; the Configure panel; the atlas refinement loop; cross-analysis actions; the Inspect tabs;
  sessions; exports; and importing custom systems.
- **[Architecture](architecture.md)** — how it fits together: the client/server split, the analysis
  flow, the DynamicsKit boundary, result caching, sessions and snapshots, payload shaping, imported
  systems, and threading.
- **[Development](development.md)** — testing, the frontend workflow, local DynamicsKit
  co-development, releasing, and conventions.

## Concepts at a glance

- **System** — the dynamical model under study: a discrete map or a continuous ODE with a Poincaré
  section. Eleven are built in, and custom systems can be imported.
- **Analysis** — a computation over a system (a sweep, a map, a continuation, a diagnostic). A
  system offers only the analyses it supports.
- **Preset** — a curated starting configuration for a given (system, analysis) pair, tuned to that
  system's studied regime.
- **Session** — one run's result plus its history and view state; sessions can be saved and
  reopened.
- **Branch structure** — the periodic-orbit branches (stable and unstable) that continuation and the
  atlas recover, as opposed to only the attractor a brute-force trajectory settles onto.
