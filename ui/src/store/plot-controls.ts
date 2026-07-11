import { create } from 'zustand'

/** View-tab plot controls. Defaults mirror the legacy resetPlotControlState;
 * empty x/y properties mean "the plot kind's payload default" so switching
 * analyses never strands a stale property choice. */

export type HeatmapViewChoice = 'auto' | 'period' | 'lyapunov' | 'lyapunov_zero_contour'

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
  heatmapView: HeatmapViewChoice
  pointSize: number
  lineWidth: number
  bruteForceOpacity: number
  /** Viewport-LOD detail target for dense brute-force clouds. */
  cloudLodTarget: number
}

interface PlotControlsStore extends PlotControlsState {
  set: (patch: Partial<PlotControlsState>) => void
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
  heatmapView: 'auto',
  pointSize: 3.2,
  lineWidth: 2.1,
  bruteForceOpacity: 0.35,
  cloudLodTarget: 50_000,
}

export const usePlotControlsStore = create<PlotControlsStore>((set) => ({
  ...DEFAULTS,
  set: (patch) => set(patch),
  reset: () => set({ ...DEFAULTS }),
}))
