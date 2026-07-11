import { create } from 'zustand'

/** Current plot axis window in data coordinates (null axis = autorange).
 * Tracked from Plotly relayout events for every plot kind; consumed by the
 * cloud LOD resampler and by slice staging ("use current zoom"). */

export type AxisRange = [number, number] | null

export interface PlotViewState {
  x: AxisRange
  y: AxisRange
}

interface PlotViewStore extends PlotViewState {
  setView: (view: PlotViewState) => void
  reset: () => void
}

export const usePlotViewStore = create<PlotViewStore>((set) => ({
  x: null,
  y: null,
  setView: ({ x, y }) => set({ x, y }),
  reset: () => set({ x: null, y: null }),
}))
