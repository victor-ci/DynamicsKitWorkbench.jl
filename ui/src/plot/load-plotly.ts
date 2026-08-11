// Extension names are case-insensitive per spec, but Brave with fingerprint
// protection matches case-sensitively, so regl's lowercased request for
// ANGLE_instanced_arrays misses and Plotly drops every gl trace.
function installWebGLExtensionCaseShim() {
  const prototypes = [
    typeof WebGLRenderingContext === 'undefined' ? null : WebGLRenderingContext.prototype,
    typeof WebGL2RenderingContext === 'undefined' ? null : WebGL2RenderingContext.prototype,
  ]
  for (const proto of prototypes) {
    if (!proto?.getExtension) continue
    const original = proto.getExtension
    proto.getExtension = function shimmedGetExtension(this: WebGLRenderingContext, name: string) {
      const direct = original.call(this, name)
      if (direct) return direct
      const requested = String(name).toLowerCase()
      const canonical = (this.getSupportedExtensions() ?? []).find(
        (supported) => supported.toLowerCase() === requested,
      )
      return canonical && canonical !== name ? original.call(this, canonical) : direct
    } as typeof proto.getExtension
  }
}

type AnyWebGLContext = WebGLRenderingContext | WebGL2RenderingContext

interface WebGLRegistry {
  contexts: WeakMap<HTMLCanvasElement, AnyWebGLContext>
  patched: boolean
}

// Keyed on globalThis so a duplicate module instance (HMR, a second bundle)
// shares these patches and this registry rather than wrapping them again and
// tracking into a map disposePlot cannot see.
const registry = ((globalThis as unknown as Record<symbol, WebGLRegistry>)[
  Symbol.for('dynamicskit.webgl-registry')
] ??= { contexts: new WeakMap(), patched: false })

// Recorded at creation because a canvas cannot be asked whether it already has
// a context — getContext would make one.
function trackWebGLContexts() {
  if (typeof HTMLCanvasElement === 'undefined') return
  const original = HTMLCanvasElement.prototype.getContext
  HTMLCanvasElement.prototype.getContext = function trackedGetContext(
    this: HTMLCanvasElement,
    ...args: [string, unknown?]
  ) {
    const context = (original as (...a: unknown[]) => unknown).apply(this, args)
    // Matches the legacy `experimental-webgl` id that regl and gl-plot3d fall back to.
    if (context && /webgl/i.test(String(args[0]))) {
      registry.contexts.set(this, context as AnyWebGLContext)
    }
    return context
  } as typeof HTMLCanvasElement.prototype.getContext
}

function installWebGLPatches() {
  if (registry.patched) return
  registry.patched = true
  installWebGLExtensionCaseShim()
  trackWebGLContexts()
}

let plotlyPromise: Promise<typeof import('plotly.js-dist-min')['default']> | null = null

export const loadPlotly = () => {
  if (!plotlyPromise) {
    installWebGLPatches()
    plotlyPromise = import('plotly.js-dist-min').then((m) => m.default)
  }
  return plotlyPromise
}

// Plotly.purge detaches the gl canvases but leaves their WebGL contexts alive
// until GC, holding slots against the browser's cap of ~16. Release must precede
// the purge, which removes the canvases this walks.
export async function disposePlot(host: HTMLElement) {
  for (const canvas of host.querySelectorAll<HTMLCanvasElement>('canvas')) {
    registry.contexts.get(canvas)?.getExtension('WEBGL_lose_context')?.loseContext()
    registry.contexts.delete(canvas)
  }
  const Plotly = await loadPlotly()
  Plotly.purge(host)
}

export const __testing = {
  installWebGLExtensionCaseShim,
  trackWebGLContexts,
  installWebGLPatches,
  registry,
}
