import { describe, expect, it, beforeEach, afterEach, vi } from 'vitest'
import { __testing, disposePlot } from '../load-plotly'

const plotly = vi.hoisted(() => ({ order: [] as string[], purged: [] as unknown[] }))

vi.mock('plotly.js-dist-min', () => ({
  default: {
    purge: (host: unknown) => {
      plotly.order.push('purge')
      plotly.purged.push(host)
    },
    react: async () => undefined,
    newPlot: async () => undefined,
    restyle: async () => undefined,
    relayout: async () => undefined,
    Plots: { resize: () => undefined },
  },
}))

const INSTANCED = 'ANGLE_instanced_arrays'
const SUPPORTED = [INSTANCED, 'OES_element_index_uint', 'EXT_sRGB']

/**
 * Stand-in for a context whose getExtension matches names case-sensitively —
 * the behavior that hides `scattergl` traces behind Plotly's no-webgl notice.
 */
class CaseSensitiveContext {
  lookups: string[] = []
  getSupportedExtensions() {
    return [...SUPPORTED]
  }
  getExtension(name: string) {
    this.lookups.push(name)
    return SUPPORTED.includes(name) ? { name } : null
  }
}

let originalGetExtension: typeof WebGLRenderingContext.prototype.getExtension

describe('installWebGLExtensionCaseShim', () => {
  beforeEach(() => {
    // The shim patches the real prototype, so stage a fake one to patch.
    ;(globalThis as Record<string, unknown>).WebGLRenderingContext = CaseSensitiveContext
    originalGetExtension = CaseSensitiveContext.prototype.getExtension as never
    __testing.installWebGLExtensionCaseShim()
  })

  afterEach(() => {
    CaseSensitiveContext.prototype.getExtension = originalGetExtension as never
    delete (globalThis as Record<string, unknown>).WebGLRenderingContext
  })

  it('resolves a lowercased name to the canonical extension', () => {
    const gl = new CaseSensitiveContext()
    expect(gl.getExtension('angle_instanced_arrays')).toEqual({ name: INSTANCED })
    // The direct miss is retried against the advertised spelling.
    expect(gl.lookups).toEqual(['angle_instanced_arrays', INSTANCED])
  })

  it('passes an exact name straight through without a retry', () => {
    const gl = new CaseSensitiveContext()
    expect(gl.getExtension(INSTANCED)).toEqual({ name: INSTANCED })
    expect(gl.lookups).toEqual([INSTANCED])
  })

  it('handles canonical spellings with mixed-case suffixes', () => {
    const gl = new CaseSensitiveContext()
    expect(gl.getExtension('ext_srgb')).toEqual({ name: 'EXT_sRGB' })
  })

  it('still reports genuinely unsupported extensions as null', () => {
    const gl = new CaseSensitiveContext()
    expect(gl.getExtension('webgl_draw_buffers')).toBeNull()
  })

  it('tolerates a null supported-extension list from a lost context', () => {
    const gl = new CaseSensitiveContext()
    gl.getSupportedExtensions = () => null as unknown as string[]
    expect(gl.getExtension('angle_instanced_arrays')).toBeNull()
  })
})

class FakeCanvas {
  getContext(type: string) {
    if (!/webgl/i.test(type)) return { fillRect: () => undefined }
    return {
      getExtension: (name: string) =>
        name === 'WEBGL_lose_context'
          ? { loseContext: () => plotly.order.push('lose') }
          : null,
    }
  }
}

const hostWith = (canvases: FakeCanvas[]) =>
  ({ querySelectorAll: () => canvases }) as unknown as HTMLElement

describe('trackWebGLContexts and disposePlot', () => {
  const originalGetContext = FakeCanvas.prototype.getContext

  beforeEach(() => {
    plotly.order.length = 0
    plotly.purged.length = 0
    ;(globalThis as Record<string, unknown>).HTMLCanvasElement = FakeCanvas
    __testing.trackWebGLContexts()
  })

  afterEach(() => {
    FakeCanvas.prototype.getContext = originalGetContext
    delete (globalThis as Record<string, unknown>).HTMLCanvasElement
  })

  it('releases a tracked context before purging, since purge removes the canvases', async () => {
    const canvas = new FakeCanvas()
    canvas.getContext('webgl')
    const host = hostWith([canvas])
    await disposePlot(host)
    expect(plotly.order).toEqual(['lose', 'purge'])
    expect(plotly.purged).toEqual([host])
  })

  it('tracks the legacy experimental-webgl id regl falls back to', async () => {
    const canvas = new FakeCanvas()
    canvas.getContext('experimental-webgl')
    await disposePlot(hostWith([canvas]))
    expect(plotly.order).toEqual(['lose', 'purge'])
  })

  it('leaves non-webgl contexts alone', async () => {
    const canvas = new FakeCanvas()
    canvas.getContext('2d')
    await disposePlot(hostWith([canvas]))
    expect(plotly.order).toEqual(['purge'])
  })

  it('forgets a released canvas so a second disposal cannot re-release it', async () => {
    const canvas = new FakeCanvas()
    canvas.getContext('webgl')
    const host = hostWith([canvas])
    await disposePlot(host)
    await disposePlot(host)
    expect(plotly.order).toEqual(['lose', 'purge', 'purge'])
  })

  it('purges a host that never held a canvas', async () => {
    const host = hostWith([])
    await disposePlot(host)
    expect(plotly.order).toEqual(['purge'])
  })

  it('patches each prototype once across repeated installs', () => {
    __testing.registry.patched = false
    const unpatched = FakeCanvas.prototype.getContext
    __testing.installWebGLPatches()
    const patched = FakeCanvas.prototype.getContext
    __testing.installWebGLPatches()
    expect(patched).not.toBe(unpatched)
    expect(FakeCanvas.prototype.getContext).toBe(patched)
  })
})
