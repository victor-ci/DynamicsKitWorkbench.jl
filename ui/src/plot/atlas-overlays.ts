// Atlas decoration builders for the overlay plot (ported from app.ts
// atlasOverlayShapes/atlasSeedTrace): window/gap interval rectangles pinned to
// the full plot height, and the seed-point diamond markers. Pure — the
// caller decides when they apply (bifurcation axes, i.e. x = param).
import type { AtlasOverlaySpec } from './types'
import { decimateIndexedValues } from './decimation'

export const MAX_RENDERED_ATLAS_SEEDS = 2500

export interface AtlasLayerToggles {
  showAtlasWindows: boolean
  showAtlasGaps: boolean
  showAtlasSeedPoints: boolean
}

/** Interval rectangles for atlas windows (blue, green-tinted once recovered)
 * and unresolved gaps (red dotted), drawn under the data across the full
 * plot height. */
export function atlasOverlayShapes(
  atlas: AtlasOverlaySpec | undefined,
  toggles: Pick<AtlasLayerToggles, 'showAtlasWindows' | 'showAtlasGaps'>,
): Record<string, unknown>[] {
  if (!atlas) return []
  const shapes: Record<string, unknown>[] = []
  if (toggles.showAtlasWindows) {
    for (const window of atlas.windows ?? []) {
      shapes.push({
        type: 'rect',
        xref: 'x',
        yref: 'paper',
        x0: window.paramMin,
        x1: window.paramMax,
        y0: 0,
        y1: 1,
        line: { color: 'rgba(96, 165, 250, 0.32)', width: 1 },
        fillcolor: window.status === 'recovered' ? 'rgba(34, 197, 94, 0.08)' : 'rgba(96, 165, 250, 0.08)',
        layer: 'below',
      })
    }
  }
  if (toggles.showAtlasGaps) {
    for (const gap of atlas.gaps ?? []) {
      shapes.push({
        type: 'rect',
        xref: 'x',
        yref: 'paper',
        x0: gap.paramMin,
        x1: gap.paramMax,
        y0: 0,
        y1: 1,
        line: { color: 'rgba(248, 113, 113, 0.42)', width: 1.2, dash: 'dot' },
        fillcolor: 'rgba(239, 68, 68, 0.10)',
        layer: 'below',
      })
    }
  }
  return shapes
}

/** Diamond markers at each atlas branch seed (param, x1), gold when the
 * reconnaissance confidence is high, red otherwise; decimated to a cap. */
export function atlasSeedPointTrace(
  atlas: AtlasOverlaySpec | undefined,
  pointSize: number,
): Record<string, unknown> | null {
  const seeds = atlas?.seedPoints ?? []
  if (!seeds.length) return null
  const sampled = decimateIndexedValues(seeds, MAX_RENDERED_ATLAS_SEEDS)
  return {
    type: 'scattergl',
    mode: 'markers',
    x: sampled.items.map((seed) => seed.x),
    y: sampled.items.map((seed) => seed.y),
    name: sampled.decimated
      ? `Atlas seed points (${sampled.items.length}/${sampled.originalCount})`
      : 'Atlas seed points',
    marker: {
      color: sampled.items.map((seed) => ((seed.confidence ?? 0) >= 0.75 ? '#facc15' : '#fb7185')),
      size: Math.max(pointSize + 2, 5),
      symbol: 'diamond',
      line: { color: 'rgba(15,23,42,0.85)', width: 0.9 },
      opacity: 0.9,
    },
    hovertemplate: 'Atlas seed<br>param=%{x:.5f}<br>x=%{y:.5f}<extra></extra>',
    showlegend: false,
  }
}
