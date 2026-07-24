import { describe, expect, it } from 'vitest'
import {
  cloudCountNote,
  cloudMarkerSize,
  cloudViewportSample,
  applyRemoteCloudSample,
  remoteCloudRequest,
  CLOUD_LOD_MAX_TARGET,
  CLOUD_LOD_MIN_TARGET,
  DENSE_CLOUD_MARKER_THRESHOLD,
  type CloudLODSource,
} from '../cloud-lod'
import { clampCloudTarget } from '../../api/cloud-contract'

function gridCloud(width: number, height: number): CloudLODSource {
  const xFull: number[] = []
  const yFull: number[] = []
  const periodFull: number[] = []
  for (let i = 0; i < width; i++) {
    for (let j = 0; j < height; j++) {
      xFull.push(i / (width - 1))
      yFull.push(j / (height - 1))
      periodFull.push((i + j) % 3)
    }
  }
  return { xFull, yFull, periodFull, colorByPeriod: true, baseOpacity: 0.35 }
}

describe('cloudViewportSample', () => {
  it('returns every in-window point when the target covers them', () => {
    const src = gridCloud(20, 20)
    const sample = cloudViewportSample(src, null, null, 1000)
    expect(sample.count).toBe(400)
    expect(sample.windowTotal).toBe(400)
    expect(sample.color).toHaveLength(400)
    expect(sample.periods).toHaveLength(400)
  })

  it('respects the detail budget on dense clouds', () => {
    const src = gridCloud(100, 100)
    const sample = cloudViewportSample(src, null, null, 500)
    expect(sample.windowTotal).toBe(10_000)
    expect(sample.count).toBeLessThanOrEqual(500)
    expect(sample.count).toBeGreaterThan(300)
  })

  it('filters to the axis window and regains detail there', () => {
    const src = gridCloud(100, 100)
    const zoomed = cloudViewportSample(src, [0, 0.1], [0, 0.1], 500)
    // ~11×11 points live inside the window; all of them fit the budget.
    expect(zoomed.windowTotal).toBeLessThan(150)
    expect(zoomed.count).toBe(zoomed.windowTotal)
    expect(Math.max(...zoomed.x)).toBeLessThanOrEqual(0.1)
    expect(Math.max(...zoomed.y)).toBeLessThanOrEqual(0.1)
  })

  it('keeps coverage: distant sparse regions survive small budgets', () => {
    // Three clusters (corners + middle), 20 points each. A uniform stride at
    // this budget could drop a whole cluster; the coverage pass cannot.
    const xFull: number[] = []
    const yFull: number[] = []
    for (const center of [0.01, 0.5, 0.99]) {
      for (let i = 0; i < 20; i++) {
        xFull.push(center + i * 1e-4)
        yFull.push(center + i * 1e-4)
      }
    }
    const src: CloudLODSource = { xFull, yFull, periodFull: null, colorByPeriod: false, baseOpacity: 0.35 }
    const sample = cloudViewportSample(src, null, null, 12)
    expect(sample.count).toBeLessThanOrEqual(12)
    const regions = new Set(sample.x.map((v) => Math.round(v * 2) / 2))
    expect(regions.has(0)).toBe(true)
    expect(regions.has(0.5)).toBe(true)
    expect(regions.has(1)).toBe(true)
  })

  it('handles infinite targets by rendering the whole window', () => {
    const src = gridCloud(10, 10)
    const sample = cloudViewportSample(src, null, null, Number.POSITIVE_INFINITY)
    expect(sample.count).toBe(100)
  })
})

describe('cloud marker sizing and notes', () => {
  it('shrinks markers only for dense clouds', () => {
    expect(cloudMarkerSize(DENSE_CLOUD_MARKER_THRESHOLD + 1, 3.2)).toBeCloseTo(1.6)
    expect(cloudMarkerSize(1000, 3.2)).toBeCloseTo(2.2)
    expect(cloudMarkerSize(200_000, 2)).toBe(1)
  })

  it('formats the rendered/total note', () => {
    expect(cloudCountNote(500, 500, 500)).toBe('500 pts')
    expect(cloudCountNote(1000, 20_000, 20_000)).toBe('20,000 pts · 1,000 rendered (LOD)')
    expect(cloudCountNote(800, 900, 20_000)).toBe('20,000 pts · 800 of 900 in view (LOD)')
  })
})

describe('remote cloud payloads', () => {
  const session = {
    id: 'atlas-session',
    analysisType: 'atlas',
    systemKey: 'mock',
    plot: {
      kind: 'overlay',
      bruteForce: {
        lazy: true,
        revision: 'revision-1',
        totalCount: 320_376,
        availableProperties: ['param', 'x1', 'x2', 'pointIndex'],
        x: [],
        y: [],
        pointData: {},
      },
      currentSnapshot: null,
    },
  }

  it('derives selected request properties from the lazy manifest', () => {
    expect(remoteCloudRequest(session, { xProperty: 'x2', yProperty: 'x1' })).toEqual({
      x: 'x2',
      y: 'x1',
      revision: 'revision-1',
      totalCount: 320_376,
    })
  })

  it('rejects lazy manifests without a usable revision', () => {
    const missingRevision = {
      ...session,
      plot: {
        ...session.plot,
        bruteForce: { ...session.plot.bruteForce, revision: '' },
      },
    }
    expect(remoteCloudRequest(missingRevision, { xProperty: 'param', yProperty: 'x1' })).toBeNull()
  })

  it('installs only the bounded sample while retaining full-count metadata', () => {
    const updated = applyRemoteCloudSample(session, {
      revision: 'revision-1',
      xProperty: 'param',
      yProperty: 'x1',
      x: [0.1, 0.2],
      y: [1, 2],
      pointData: { param: [0.1, 0.2], x1: [1, 2], pointIndex: [10, 20] },
      sampleCount: 2,
      windowTotal: 20_000,
      totalCount: 320_376,
    })
    const bruteForce = (updated.plot as { bruteForce: Record<string, unknown> }).bruteForce
    expect(bruteForce.x).toEqual([0.1, 0.2])
    expect(bruteForce.totalCount).toBe(320_376)
    expect((bruteForce.pointData as Record<string, unknown>).pointIndex).toEqual([10, 20])
  })

  it('rejects stale revisions and samples for different requested properties', () => {
    const sample = {
      revision: 'stale-revision',
      xProperty: 'param',
      yProperty: 'x1',
      x: [0.1],
      y: [1],
      pointData: { pointIndex: [10] },
      sampleCount: 1,
      windowTotal: 1,
      totalCount: 320_376,
    }
    expect(applyRemoteCloudSample(session, sample)).toBe(session)
    expect(applyRemoteCloudSample(
      session,
      { ...sample, revision: 'revision-1' },
      { revision: 'revision-1', x: 'x2', y: 'x1' },
    )).toBe(session)
  })

  it('supports standalone brute-force lazy clouds and property selection', () => {
    const bruteForceSession = {
      id: 'brute-session',
      analysisType: 'brute_force',
      systemKey: 'mock',
      plot: {
        kind: 'scatter',
        series: [{ name: 'Brute force', x: [], y: [], mode: 'markers' }],
        availableProperties: ['param', 'x1', 'x2', 'pointIndex'],
        lazyCloud: {
          lazy: true,
          revision: 'brute-revision',
          totalCount: 80_000,
        },
      },
    }
    const request = remoteCloudRequest(
      bruteForceSession,
      { xProperty: 'x2', yProperty: 'param' },
    )
    expect(request).toEqual({
      x: 'x2',
      y: 'param',
      revision: 'brute-revision',
      totalCount: 80_000,
    })
    const updated = applyRemoteCloudSample(
      bruteForceSession,
      {
        revision: 'brute-revision',
        xProperty: 'x2',
        yProperty: 'param',
        x: [2, 3],
        y: [0.2, 0.3],
        pointData: { pointIndex: [20, 30] },
        sampleCount: 2,
        windowTotal: 200,
        totalCount: 80_000,
      },
      request,
    )
    const plot = updated.plot as {
      series: { x: number[]; y: number[] }[]
      pointData: Record<string, unknown>
      windowTotal: number
      totalCount: number
    }
    expect(plot.series[0].x).toEqual([2, 3])
    expect(plot.pointData.x2).toEqual([2, 3])
    expect(plot.windowTotal).toBe(200)
    expect(plot.totalCount).toBe(80_000)
  })

  it('clamps request targets to the shared server contract', () => {
    expect(clampCloudTarget(1)).toBe(CLOUD_LOD_MIN_TARGET)
    expect(clampCloudTarget(900_000)).toBe(CLOUD_LOD_MAX_TARGET)
    expect(clampCloudTarget(Number.NaN)).toBe(50_000)
  })
})
