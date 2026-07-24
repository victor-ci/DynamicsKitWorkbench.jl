import { create } from 'zustand'
import type { ToleranceLayerKey } from '../api/types'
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

/** User text for the plot title and axis labels. Overrides carry the session
 * id they were written for and only apply to that session — a stale override
 * can never leak onto another run's plot, and saved sessions restore theirs
 * (the session id survives save/load). Empty fields fall back to defaults. */
export interface PlotLabelOverrides {
  sessionId: string
  title?: string
  xTitle?: string
  yTitle?: string
  /** 3D phase portraits only. */
  zTitle?: string
  /** Spectrum FFT pane (the second axis pair). */
  x2Title?: string
  y2Title?: string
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
  /** Selected layer for the tolerance regime-map heatmap (View-tab layer
   * selector). One of the six switchable views; defaults to nominal probability. */
  toleranceLayer: ToleranceLayerKey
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
  /** Session-keyed plot title / axis-label text (null = no overrides). */
  labelOverrides: PlotLabelOverrides | null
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
  /** Adaptive heatmap view controls. */
  showAdaptiveBoundarySegments: boolean
  /** Max boundary segments to render. Default 20 000; values ≥ originalCount return every segment. */
  adaptiveBoundaryLimit: number
}

interface PlotControlsStore extends PlotControlsState {
  set: (patch: Partial<PlotControlsState>) => void
  setPeriodLabelOffset: (key: string, offset: Partial<PeriodLabelOffset>) => void
  setPeriodLabelAnchor: (key: string, anchor: PeriodLabelAnchor) => void
  /** Empty/undefined text clears the override back to the default "P{n}". */
  setPeriodLabelText: (key: string, text: string | null) => void
  /** Merge a label-override patch for the given session; empty strings clear
   * their field, and the overrides object drops to null once all are empty.
   * A patch for a different session replaces the stale overrides outright. */
  setLabelOverride: (sessionId: string, patch: Partial<Omit<PlotLabelOverrides, 'sessionId'>>) => void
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
  toleranceLayer: 'nominalProbability',
  showSpecialPoints: true,
  showAtlasWindows: true,
  showAtlasGaps: true,
  showAtlasSeedPoints: false,
  showPeriodLabels: false,
  periodLabelOffsets: {},
  periodLabelAnchors: {},
  periodLabelTexts: {},
  periodLabelExtras: [],
  labelOverrides: null,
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
  showAdaptiveBoundarySegments: true,
  adaptiveBoundaryLimit: 20_000,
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
  setLabelOverride: (sessionId, patch) =>
    set((s) => {
      const base = s.labelOverrides?.sessionId === sessionId ? s.labelOverrides : { sessionId }
      const next: PlotLabelOverrides = { ...base, sessionId }
      for (const key of ['title', 'xTitle', 'yTitle', 'zTitle', 'x2Title', 'y2Title'] as const) {
        if (!(key in patch)) continue
        const value = patch[key]?.trim()
        if (value) next[key] = value
        else delete next[key]
      }
      const empty = Object.keys(next).every((key) => key === 'sessionId')
      return { labelOverrides: empty ? null : next }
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
    set({
      ...DEFAULTS,
      periodLabelOffsets: {},
      periodLabelAnchors: {},
      periodLabelTexts: {},
      periodLabelExtras: [],
      labelOverrides: null,
    }),
}))
