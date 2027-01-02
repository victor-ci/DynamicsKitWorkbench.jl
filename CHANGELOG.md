# Changelog

Notable changes to DynamicsKitWorkbench.jl. Versions follow [Semantic Versioning](https://semver.org).
The release workflow publishes each section below as the notes of the matching GitHub Release.

## [Unreleased]

## [0.1.2] - 2027-01-02

- Lyapunov diagrams saved with 0.1.0 were computed from the default state of the model (zero for maps),
  even if the session shows another initial point. Please run those again.
- An initial point with the wrong number of values is refused. Continuous systems used to return a
  plausible but wrong diagram or map.
- A slice of a 2D map keeps the system, the system options and the initial point of the map. It used to
  run with the default options and the default initial point.
- A region certificate for the Ćuk and SEPIC converters starts from the initial point that was entered. It
  used the preset point instead.
- After a restart, loading a session of an imported model selects that model for the next run.
- Sessions saved on another computer or by another user can be loaded. Copy the `.history` files of
  a session along with it. A session of an imported model also needs the model file at its original path.
- A run no longer stops when its log file cannot be written. If the run fails for another reason,
  the message names that reason.
- The session list no longer shows the history files of atlas sessions, and deleting a session
  deletes them too. A session that is still open keeps its history.
- Exporting a PNG of a map, a basin or a Lyapunov field no longer starts a plot window program in the
  background. On Julia 1.13 the next calculation could hang after it. Plot windows that are open in the
  same Julia session are closed.
- Deleting a session works on Windows. It used to be refused.
- The initial point can be set for Lyapunov spectra, and the descriptions of both initial-point fields
  name the preset point that a blank field uses.

## [0.1.1] - 2027-01-02

- **Security:** the server answers only requests addressed to localhost or an IP address, and other web
  pages can no longer start actions in the workbench or read its data. In 0.1.0, a web page open in a
  browser on the same computer could send requests to a running workbench. One of these requests
  imports a model, which runs Julia code. Please update.
- Other web pages cannot embed the workbench.
- API requests other than GET and HEAD need `Content-Type: application/json`.
- Sessions are saved by name in the session folder. The save request no longer accepts a file path.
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
