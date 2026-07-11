import { create } from 'zustand'
import type { PeriodLabelAnchor, PeriodLabelOffset } from '../plot/period-label-utils'

/** View-tab plot controls. Defaults mirror the legacy resetPlotControlState;
 * empty x/y properties mean "the plot kind's payload default" so switching
 * analyses never strands a stale property choice. */

export type HeatmapViewChoice = 'auto' | 'period' | 'lyapunov' | 'lyapunov_zero_contour'

/** Lyapunov color-range mode: robust percentile clamp (default), the full
 * symmetric ±|λ|max range, or user-entered bounds. */
export type LyapunovRangeMode = 'robust' | 'full' | 'custom'

export interface PlotControlsState {
  xProperty: string
  yProperty: string
  colorBy: string
  showBruteForce: boolean
  showCurrent: boolean
  showPreview: boolean
  showStable: boolean
  showUnstable: boolean
  logX: boolean
  logY: boolean
  showLegend: boolean
  showAtlasWindows: boolean
  showAtlasGaps: boolean
  showAtlasSeedPoints: boolean
  /** P-labels anchored to branches — the legend alternative shown only when
   * the branches are NOT colored by period. */
  showPeriodLabels: boolean
  periodLabelOffsets: Record<string, PeriodLabelOffset>
  periodLabelAnchors: Record<string, PeriodLabelAnchor>
  heatmapView: HeatmapViewChoice
  lyapunovRangeMode: LyapunovRangeMode
  lyapunovColorMin: number | null
  lyapunovColorMax: number | null
  lyapunovMaskXBelow: number | null
  pointSize: number
  lineWidth: number
  bruteForceOpacity: number
  /** Viewport-LOD detail target for dense brute-force clouds. */
  cloudLodTarget: number
}

interface PlotControlsStore extends PlotControlsState {
  set: (patch: Partial<PlotControlsState>) => void
  setPeriodLabelOffset: (key: string, offset: Partial<PeriodLabelOffset>) => void
  setPeriodLabelAnchor: (key: string, anchor: PeriodLabelAnchor) => void
  reset: () => void
}

const DEFAULTS: PlotControlsState = {
  xProperty: '',
  yProperty: '',
  colorBy: 'period',
  showBruteForce: true,
  showCurrent: true,
  showPreview: true,
  showStable: true,
  showUnstable: true,
  logX: false,
  logY: false,
  showLegend: true,
  showAtlasWindows: true,
  showAtlasGaps: true,
  showAtlasSeedPoints: false,
  showPeriodLabels: false,
  periodLabelOffsets: {},
  periodLabelAnchors: {},
  heatmapView: 'auto',
  lyapunovRangeMode: 'robust',
  lyapunovColorMin: null,
  lyapunovColorMax: null,
  lyapunovMaskXBelow: null,
  pointSize: 3.2,
  lineWidth: 2.1,
  bruteForceOpacity: 0.35,
  cloudLodTarget: 50_000,
}

export const usePlotControlsStore = create<PlotControlsStore>((set) => ({
  ...DEFAULTS,
  set: (patch) => set(patch),
  setPeriodLabelOffset: (key, offset) =>
    set((s) => ({
      periodLabelOffsets: {
        ...s.periodLabelOffsets,
        [key]: {
          ax: offset.ax ?? s.periodLabelOffsets[key]?.ax ?? 44,
          ay: offset.ay ?? s.periodLabelOffsets[key]?.ay ?? -26,
        },
      },
    })),
  setPeriodLabelAnchor: (key, anchor) =>
    set((s) => ({ periodLabelAnchors: { ...s.periodLabelAnchors, [key]: anchor } })),
  reset: () => set({ ...DEFAULTS, periodLabelOffsets: {}, periodLabelAnchors: {} }),
}))
