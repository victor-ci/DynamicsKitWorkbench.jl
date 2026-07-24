/** Viewport level-of-detail for dense brute-force clouds. Legacy/session
 * payloads can still be sampled locally; current sessions fetch an already
 * bounded viewport sample from the server. Both use the same detail target:
 * coverage (one representative per occupied grid cell, so no populated region
 * can vanish or alias away) then density fill (stride over the remaining
 * in-window points up to the budget). Zooming resamples, so detail grows
 * where you look. */
import type { CloudSamplePayload, SessionPayload } from '../api/types'
import type { PlotControlsState } from '../store/plot-controls'
import { periodColor } from './color-utils'
import { plotAvailableProperties } from './build-figure'
import type { OverlayPlotSpec, PlotSpec, ScatterPlotSpec } from './types'

export {
  CLOUD_LOD_DEFAULT_TARGET,
  CLOUD_LOD_MAX_TARGET,
  CLOUD_LOD_MIN_TARGET,
} from '../api/cloud-contract'

export const CLOUD_GREY = 'rgba(148, 163, 184, 0.55)'

/** Dense clouds need fine markers so overplotting reveals branch structure;
 * sparse clouds need the normal size or they vanish under the overlays. */
export const DENSE_CLOUD_MARKER_THRESHOLD = 60_000
export function cloudMarkerSize(pointCount: number, pointSize: number): number {
  return pointCount > DENSE_CLOUD_MARKER_THRESHOLD ? Math.max(1, pointSize - 1.6) : Math.max(1, pointSize - 1)
}

export interface CloudLODSource {
  xFull: number[]
  yFull: number[]
  periodFull: number[] | null
  colorByPeriod: boolean
  baseOpacity: number
  totalCount?: number
  remote?: boolean
}

export interface CloudSample {
  x: number[]
  y: number[]
  color: string[]
  periods: number[]
  count: number
  windowTotal: number
}

export interface RemoteCloudRequest {
  x: string
  y: string
  revision: string
  totalCount: number
}

function requiredManifestRevision(manifest: Record<string, unknown>): string | null {
  const revision = typeof manifest.revision === 'string' ? manifest.revision.trim() : ''
  return revision || null
}

export function cloudCountNote(rendered: number, windowTotal: number, total: number): string {
  if (rendered >= total) return `${total.toLocaleString()} pts`
  if (windowTotal >= total) return `${total.toLocaleString()} pts · ${rendered.toLocaleString()} rendered (LOD)`
  return `${total.toLocaleString()} pts · ${rendered.toLocaleString()} of ${windowTotal.toLocaleString()} in view (LOD)`
}

export function cloudViewportSample(
  src: CloudLODSource,
  viewX: [number, number] | null,
  viewY: [number, number] | null,
  target: number,
): CloudSample {
  const { xFull, yFull, periodFull, colorByPeriod } = src
  const n = Math.min(xFull.length, yFull.length)

  // Grid binning needs finite bounds; fall back to the full data extent.
  let xlo = viewX ? Math.min(viewX[0], viewX[1]) : NaN
  let xhi = viewX ? Math.max(viewX[0], viewX[1]) : NaN
  let ylo = viewY ? Math.min(viewY[0], viewY[1]) : NaN
  let yhi = viewY ? Math.max(viewY[0], viewY[1]) : NaN
  if (!viewX || !viewY) {
    let minX = Infinity
    let maxX = -Infinity
    let minY = Infinity
    let maxY = -Infinity
    for (let i = 0; i < n; i++) {
      const xv = xFull[i]
      const yv = yFull[i]
      if (xv < minX) minX = xv
      if (xv > maxX) maxX = xv
      if (yv < minY) minY = yv
      if (yv > maxY) maxY = yv
    }
    if (!viewX) {
      xlo = minX
      xhi = maxX
    }
    if (!viewY) {
      ylo = minY
      yhi = maxY
    }
  }

  const inWin: number[] = []
  for (let i = 0; i < n; i++) {
    const xv = xFull[i]
    const yv = yFull[i]
    if (xv >= xlo && xv <= xhi && yv >= ylo && yv <= yhi) inWin.push(i)
  }
  const windowTotal = inWin.length
  const budget = Math.max(1, Math.min(Number.isFinite(target) ? Math.floor(target) : windowTotal, windowTotal))

  // Pass 1: coverage — one representative per occupied grid cell.
  const grid = Math.max(1, Math.floor(Math.sqrt(budget)))
  const dx = xhi - xlo || 1
  const dy = yhi - ylo || 1
  const cellSeen = new Set<number>()
  const picked = new Uint8Array(n)
  const keep: number[] = []
  for (const i of inWin) {
    const cx = Math.min(grid - 1, Math.max(0, Math.floor(((xFull[i] - xlo) / dx) * grid)))
    const cy = Math.min(grid - 1, Math.max(0, Math.floor(((yFull[i] - ylo) / dy) * grid)))
    const key = cx * grid + cy
    if (cellSeen.has(key)) continue
    cellSeen.add(key)
    picked[i] = 1
    keep.push(i)
  }

  // Pass 2: density fill toward the budget from not-yet-picked in-window points.
  if (keep.length < budget) {
    const need = budget - keep.length
    const remaining = windowTotal - keep.length
    const stride = Math.max(1, Math.floor(remaining / need))
    let nonPicked = 0
    let added = 0
    for (const i of inWin) {
      if (picked[i]) continue
      if (nonPicked % stride === 0) {
        picked[i] = 1
        keep.push(i)
        added++
        if (added >= need) break
      }
      nonPicked++
    }
  }

  const x: number[] = []
  const y: number[] = []
  const color: string[] = []
  const periods: number[] = []
  for (const i of keep) {
    x.push(xFull[i])
    y.push(yFull[i])
    if (colorByPeriod && periodFull) {
      // Period colors match the branch palette (the legacy cloud used the
      // heatmap palette, which disagreed with the branch colors).
      color.push(Number(periodFull[i]) >= 1 ? periodColor(periodFull[i]) : CLOUD_GREY)
      periods.push(periodFull[i])
    }
  }
  return { x, y, color, periods, count: x.length, windowTotal }
}

/** Marker object for a cloud sample of the given size. */
export function cloudMarker(src: CloudLODSource, count: number, color: string[], pointSize: number) {
  const size = cloudMarkerSize(count, pointSize)
  return src.colorByPeriod
    ? { color, size, opacity: src.baseOpacity }
    : { color: CLOUD_GREY, size, opacity: src.baseOpacity }
}

/** Extract the full-resolution cloud arrays a session's plot manages under
 * viewport LOD, or null when the plot has no managed cloud. Covers the atlas
 * overlay cloud and the plain brute-force scatter (single default series). */
export function extractCloudSource(
  session: SessionPayload,
  controls: PlotControlsState,
): CloudLODSource | null {
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return null

  if (spec.kind === 'overlay') {
    const overlay = spec as OverlayPlotSpec
    if (!controls.showBruteForce) return null
    const available = plotAvailableProperties(session)
    const xProp = controls.xProperty && available.includes(controls.xProperty) ? controls.xProperty : 'param'
    const yProp = controls.yProperty && available.includes(controls.yProperty) ? controls.yProperty : 'x1'
    const pointData = overlay.bruteForce?.pointData ?? {}
    const xFull = Array.isArray(pointData[xProp])
      ? (pointData[xProp] as number[])
      : (overlay.bruteForce?.x ?? [])
    const yFull = Array.isArray(pointData[yProp])
      ? (pointData[yProp] as number[])
      : (overlay.bruteForce?.y ?? [])
    if (!xFull.length || !yFull.length) return null
    const periodFull = Array.isArray(pointData.period) ? (pointData.period as number[]) : null
    return {
      xFull,
      yFull,
      periodFull,
      colorByPeriod: controls.colorBy === 'period' && !!periodFull,
      baseOpacity: controls.bruteForceOpacity,
      totalCount: Number(overlay.bruteForce?.totalCount) || xFull.length,
      remote: overlay.bruteForce?.lazy === true,
    }
  }

  if (spec.kind === 'scatter' && session.analysisType === 'brute_force') {
    const scatter = spec as ScatterPlotSpec
    const remote = !!scatter.lazyCloud
    // Legacy full-payload property overrides rebuild through the normal path.
    if (!remote && (controls.xProperty || controls.yProperty)) return null
    const series = scatter.series ?? []
    if (series.length !== 1) return null
    const xFull = series[0].x ?? []
    const yFull = series[0].y ?? []
    if (!xFull.length || !yFull.length) return null
    return {
      xFull,
      yFull,
      periodFull: null,
      colorByPeriod: false,
      baseOpacity: controls.bruteForceOpacity,
      totalCount: Number(scatter.totalCount) || xFull.length,
      remote,
    }
  }

  return null
}

export function remoteCloudRequest(
  session: SessionPayload,
  controls: Pick<PlotControlsState, 'xProperty' | 'yProperty'>,
): RemoteCloudRequest | null {
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return null
  const available = plotAvailableProperties(session)
  const x = controls.xProperty && available.includes(controls.xProperty) ? controls.xProperty : 'param'
  const y = controls.yProperty && available.includes(controls.yProperty) ? controls.yProperty : 'x1'
  if (spec.kind === 'overlay') {
    const manifest = (spec as OverlayPlotSpec).bruteForce
    if (manifest?.lazy !== true) return null
    const revision = requiredManifestRevision(manifest)
    if (!revision) return null
    const manifestProperties = Array.isArray(manifest.availableProperties)
      ? (manifest.availableProperties as string[])
      : available
    const remoteX = controls.xProperty && manifestProperties.includes(controls.xProperty)
      ? controls.xProperty
      : 'param'
    const remoteY = controls.yProperty && manifestProperties.includes(controls.yProperty)
      ? controls.yProperty
      : 'x1'
    return {
      x: remoteX,
      y: remoteY,
      revision,
      totalCount: Number(manifest.totalCount) || 0,
    }
  }
  if (spec.kind === 'scatter' && session.analysisType === 'brute_force') {
    const scatter = spec as ScatterPlotSpec
    const manifest = scatter.lazyCloud as Record<string, unknown> | undefined
    if (manifest?.lazy !== true) return null
    const revision = requiredManifestRevision(manifest)
    if (!revision) return null
    return {
      x,
      y,
      revision,
      totalCount: Number(manifest.totalCount) || 0,
    }
  }
  return null
}

export function applyRemoteCloudSample(
  session: SessionPayload,
  sample: CloudSamplePayload | null,
  expected?: Pick<RemoteCloudRequest, 'x' | 'y' | 'revision'> | null,
): SessionPayload {
  if (!sample) return session
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return session
  if (spec.kind === 'overlay') {
    const overlay = spec as OverlayPlotSpec
    const manifest = overlay.bruteForce
    if (!manifest || requiredManifestRevision(manifest) !== sample.revision) return session
    if (expected && (
      expected.revision !== sample.revision ||
      expected.x !== sample.xProperty ||
      expected.y !== sample.yProperty
    )) return session
    return {
      ...session,
      plot: {
        ...overlay,
        bruteForce: {
          ...overlay.bruteForce,
          x: sample.x,
          y: sample.y,
          pointData: {
            ...sample.pointData,
            [sample.xProperty]: sample.x,
            [sample.yProperty]: sample.y,
          },
          sampleCount: sample.sampleCount,
          windowTotal: sample.windowTotal,
          totalCount: sample.totalCount,
        },
      },
    }
  }
  if (spec.kind === 'scatter' && session.analysisType === 'brute_force') {
    const scatter = spec as ScatterPlotSpec
    const manifest = scatter.lazyCloud as Record<string, unknown> | undefined
    if (!manifest || requiredManifestRevision(manifest) !== sample.revision) return session
    if (expected && (
      expected.revision !== sample.revision ||
      expected.x !== sample.xProperty ||
      expected.y !== sample.yProperty
    )) return session
    const first = scatter.series?.[0] ?? { name: 'Brute force', mode: 'markers' }
    return {
      ...session,
      plot: {
        ...scatter,
        series: [{ ...first, x: sample.x, y: sample.y }],
        pointData: {
          ...sample.pointData,
          [sample.xProperty]: sample.x,
          [sample.yProperty]: sample.y,
        },
        sampleCount: sample.sampleCount,
        windowTotal: sample.windowTotal,
        totalCount: sample.totalCount,
      },
    }
  }
  return session
}
