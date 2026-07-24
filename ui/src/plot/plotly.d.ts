declare module 'plotly.js-dist-min' {
  const Plotly: {
    react: (el: HTMLElement, traces: unknown[], layout: unknown, config?: unknown) => Promise<unknown>
    newPlot: (el: HTMLElement, traces: unknown[], layout: unknown, config?: unknown) => Promise<unknown>
    restyle: (el: HTMLElement, update: Record<string, unknown>, traces?: number[]) => Promise<unknown>
    relayout: (el: HTMLElement, update: Record<string, unknown>) => Promise<unknown>
    purge: (el: HTMLElement) => void
    Plots: { resize: (el: HTMLElement) => void }
  }
  export default Plotly
}
