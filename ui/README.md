# Workbench front end

The React, TypeScript and Vite source of the workbench interface. The Julia server returns the built
app from `../src/assets`; routing is hash-based, so no server-side fallback is needed.

## Running it

```sh
# terminal 1: the Julia server, which provides /api
julia --threads auto,2 --project=. examples/workbench.jl

# terminal 2: this app with live reload
cd ui
npm install
npm run dev        # http://localhost:5173, proxying /api to 127.0.0.1:9384
```

Without a running server the app starts in offline mode and retries the connection every ten
seconds.

## Checking and building

```sh
npm run check      # type check and lint
npm test           # Vitest suite
npm run build      # type check and build into ../src/assets
```

Rebuild after every change (`npm run build:ui` from the repository root), because the server only
sees the built files. CI fails when the committed build is out of date.

## Layout

- `src/api/`: typed client for the server API
- `src/schema/`: reading the option schema (defaults, applicability, parsing and validation) and
  grouping fields into sections
- `src/plot/`: figure construction for every plot kind; Plotly is bundled from npm and loaded on
  demand
- `src/store/`: Zustand stores, one per concern
- `src/components/`, `src/pages/`: the shell, the Configure panel, the Inspect tabs and the pages
  of the navigation rail
- `src/theme/tokens.css`, `src/styles/shell.css`: design tokens and styles; components use the CSS
  variables and never hard-code colours

Logic that does not touch the DOM lives in its own module with a Vitest file under `__tests__/`.
