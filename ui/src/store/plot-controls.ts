import { create } from 'zustand'
import type { PeriodLabelAnchor, PeriodLabelOffset } from '../plot/period-label-utils'

/** View-tab plot controls. Defaults mirror the legacy resetPlotControlState;
 * empty x/y properties mean "the plot kind's payload default" so switching
 * analyses never strands a stale property choice. */

export type HeatmapViewChoice = 'auto' | 'period' | 'lyapunov' | 'lyapunov_zero_contour'

/** Lyapunov color-range mode: robust percentile clamp (default), the full
 * symmetric ±|λ|max range, or user-entered bounds. */
export type LyapunovRangeMode = 'robust' | 'full' | 'custom'

export type LineStyleChoice = 'solid' | 'dot' | 'dash' | 'longdash' | 'dashdot' | 'longdashdot'

export const DEFAULT_STABLE_LINE_COLOR = '#60a5fa'
export const DEFAULT_UNSTABLE_LINE_COLOR = '#f87171'

/** An extra period label beyond the automatic one-per-period placement —
 * added when coexisting branch groups of the same period each need a label. */
export interface PeriodLabelExtra {
  id: number
  period: number
}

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
  /** Fold / period-doubling / Hopf markers on the current branches (and
   * their legend entries) in continuation and atlas overlays. */
  showSpecialPoints: boolean
  showAtlasWindows: boolean
  showAtlasGaps: boolean
  showAtlasSeedPoints: boolean
  /** P-labels anchored to branches — the legend alternative shown only when
   * the branches are NOT colored by period. */
  showPeriodLabels: boolean
  periodLabelOffsets: Record<string, PeriodLabelOffset>
  periodLabelAnchors: Record<string, PeriodLabelAnchor>
  /** Custom label text keyed like offsets/anchors; absent = default "P{n}". */
  periodLabelTexts: Record<string, string>
  /** Additional same-period labels for coexisting branch groups. */
  periodLabelExtras: PeriodLabelExtra[]
  /** Stability-encoding styling, applied only while colorBy === 'stability'. */
  stableLineColor: string
  unstableLineColor: string
  stableLineStyle: LineStyleChoice
  unstableLineStyle: LineStyleChoice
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
  /** Empty/undefined text clears the override back to the default "P{n}". */
  setPeriodLabelText: (key: string, text: string | null) => void
  addPeriodLabel: (period: number) => void
  /** Removes the most recently added extra label of that period. */
  removePeriodLabel: (period: number) => void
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
  showSpecialPoints: true,
  showAtlasWindows: true,
  showAtlasGaps: true,
  showAtlasSeedPoints: false,
  showPeriodLabels: false,
  periodLabelOffsets: {},
  periodLabelAnchors: {},
  periodLabelTexts: {},
  periodLabelExtras: [],
  stableLineColor: DEFAULT_STABLE_LINE_COLOR,
  unstableLineColor: DEFAULT_UNSTABLE_LINE_COLOR,
  stableLineStyle: 'solid',
  unstableLineStyle: 'longdashdot',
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
  setPeriodLabelText: (key, text) =>
    set((s) => {
      const next = { ...s.periodLabelTexts }
      if (text && text.trim()) next[key] = text.trim()
      else delete next[key]
      return { periodLabelTexts: next }
    }),
  addPeriodLabel: (period) =>
    set((s) => ({
      periodLabelExtras: [
        ...s.periodLabelExtras,
        { id: 1 + s.periodLabelExtras.reduce((max, e) => Math.max(max, e.id), 0), period },
      ],
    })),
  removePeriodLabel: (period) =>
    set((s) => {
      const index = s.periodLabelExtras.map((e) => e.period).lastIndexOf(period)
      if (index < 0) return s
      const removed = s.periodLabelExtras[index]
      const key = `${period}#${removed.id}`
      const offsets = { ...s.periodLabelOffsets }
      const anchors = { ...s.periodLabelAnchors }
      const texts = { ...s.periodLabelTexts }
      delete offsets[key]
      delete anchors[key]
      delete texts[key]
      return {
        periodLabelExtras: s.periodLabelExtras.filter((_, i) => i !== index),
        periodLabelOffsets: offsets,
        periodLabelAnchors: anchors,
        periodLabelTexts: texts,
      }
    }),
  reset: () =>
    set({ ...DEFAULTS, periodLabelOffsets: {}, periodLabelAnchors: {}, periodLabelTexts: {}, periodLabelExtras: [] }),
}))
