# DynamicsKitWorkbench.jl

[![CI](https://github.com/victor-ci/DynamicsKitWorkbench.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/victor-ci/DynamicsKitWorkbench.jl/actions/workflows/CI.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

An interactive browser workbench for bifurcation analysis of discrete maps and continuous-time
systems. It runs the analyses of [DynamicsKit.jl](https://github.com/victor-ci/DynamicsKit.jl) from
a point-and-click interface: pick a system, configure a sweep or a continuation, inspect the result,
refine it, and export the figure.

The workbench is a Julia HTTP server with a React front end. All numerical work happens in
DynamicsKit; the workbench adds the interface, session management, result caching and export.

![Branch atlas of a voltage-mode buck converter: brute-force cloud with the continued period-1, 6 and 7 branches, their bifurcation points and the refinement panel](docs/images/branch-atlas.png)

## What you can do with it

- **Explore parameter space**: one-parameter bifurcation and Lyapunov diagrams, two-parameter
  period maps (uniform or adaptive) and Lyapunov fields, basins of attraction, phase portraits and
  power spectra.
- **Trace branch structure**: periodic-orbit continuation by shooting or collocation, an automatic
  branch atlas that finds periodic windows and continues every branch it recovers, codimension-two
  bifurcation curves with their organising points, and homoclinic loci.
- **Refine interactively**: select a region of an atlas plot, preview a recomputation there, then
  apply or discard it. Every applied step is kept in the session history.
- **Assess robustness**: robust-chaos certificates over parameter intervals and two-parameter
  regions, basin reachability of each branch, tolerance and regime-boundary maps, comparison with
  measured mode sequences, and a search for design values that meet a chaos specification.
- **Work with your own models**: import a Julia file that builds a DynamicsKit system, or start from
  the built-in switching-circuit template.
- **Export**: PNG, SVG and CSV from the full stored result, matching what is on screen.

Thirteen systems are built in, from the Hénon and Ikeda maps to DC-DC converters, the
Vilnius and Colpitts oscillators and a memristive diode-bridge circuit, each with ready-made
presets over its studied parameter ranges.

## Quick start

You need [Julia](https://julialang.org/downloads/) 1.12, the version the committed `Manifest.toml`
was resolved with. Node.js is only needed to work on the front end; the built app is committed.
Clone the repository and check out the latest
[release](https://github.com/victor-ci/DynamicsKitWorkbench.jl/releases), which CI has tested with
exactly the dependency versions in its `Manifest.toml`:

```sh
git clone https://github.com/victor-ci/DynamicsKitWorkbench.jl
cd DynamicsKitWorkbench.jl
git checkout -q "$(git describe --tags --abbrev=0 --match 'v[0-9]*' origin/main)"
julia --project=. -e 'using Pkg; Pkg.instantiate()'
./run-pinned.sh
```

The tag lookup needs the full history, so do not clone with `--depth`. The first start precompiles
the dependency stack and takes several minutes. The workbench then opens in your browser at
<http://127.0.0.1:9384>. Without a POSIX shell (on Windows, for example), launch it directly:

```sh
julia --threads auto,2 --project=. examples/workbench.jl
```

The `auto,2` thread setting keeps an interactive thread free, so the **Stop** button can cancel a run
while every worker thread is busy. Pass a different spec with `./run-pinned.sh --threads 8,1`.

To move to a newer release later, fetch it, check out the latest tag again and instantiate:

```sh
git fetch --tags
git checkout -q "$(git describe --tags --abbrev=0 --match 'v[0-9]*' origin/main)"
julia --project=. -e 'using Pkg; Pkg.instantiate()'
```

### Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `DYNAMICSKIT_WORKBENCH_HOST` | `127.0.0.1` | IP address the server binds to |
| `DYNAMICSKIT_WORKBENCH_PORT` | `9384` | Port |
| `DYNAMICSKIT_WORKBENCH_OPEN_BROWSER` | `true` | Open a browser tab on start |
| `DYNAMICSKIT_WORKBENCH_VAR_DIR` | `var/` in the repository | Root for logs, results, caches, saved sessions and uploads |

Each part of `var/` can be moved on its own with `DYNAMICSKIT_WORKBENCH_LOG_DIR`, `_RESULT_DIR`,
`_SESSION_DIR`, `_UPLOAD_DIR`, `_GRID_CACHE_DIR`, `_SWEEP_CACHE_DIR` and `_SKELETON_CACHE_DIR`.
Results are cached by content, so repeating a run with the same settings loads the stored result.

GPU acceleration for eligible sweeps comes from DynamicsKit. Load `CUDA.jl` or `AMDGPU.jl` in the
Julia session before launching and the device is offered as a compute backend; see the
[DynamicsKit GPU notes](https://victor-ci.github.io/DynamicsKit.jl/stable/performance/#Use-a-GPU).

### Security

The workbench is a single-user desktop tool. Imported models are ordinary Julia code and run with
your user's permissions, and the session endpoints read and write files on the server's disk. Keep
the default `127.0.0.1` binding and do not expose the port on a shared network.

Other web pages cannot start actions in the workbench or read its data. Open it at localhost or an IP
address; other host names are refused. Scripts that send POST requests need the header
`Content-Type: application/json`.

## Documentation

- [Using the workbench](docs/workflow.md): a run from start to finish, the refinement loop,
  sessions, exports and model import.
- [Analyses](docs/analyses.md): what each analysis computes, its main inputs and how it is drawn.
- [Architecture](docs/architecture.md): the client and server, caching, sessions and the boundary
  with DynamicsKit.
- [Development](docs/development.md): tests, the front-end workflow and working against a local
  DynamicsKit checkout.

The methods themselves (continuation settings, classification rules, certificates) are documented
with [DynamicsKit](https://github.com/victor-ci/DynamicsKit.jl/tree/main/docs).

## Development

Development happens on `main`, which can be ahead of the latest release. Skip the `git checkout`
step of the quick start to work on it.

```sh
./test-pinned.sh              # Julia test suite against the committed dependency versions
npm --prefix ui install
npm run verify:ui             # front-end type check, unit tests and build
npm run dev:ui                # live-reload front end on :5173, proxying /api to the server
```

The server serves the built front end from `src/assets`. After changing anything in `ui/`, run
`npm run build:ui` so the served app picks it up. [docs/development.md](docs/development.md) has the
details.

## Citing

If the workbench helps your research, please cite it with the metadata in
[CITATION.cff](CITATION.cff) and cite [DynamicsKit.jl](https://github.com/victor-ci/DynamicsKit.jl),
which computes the results.

## License

[MIT](LICENSE) © Victor Iheanacho.
