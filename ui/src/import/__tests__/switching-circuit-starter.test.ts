import { describe, expect, it } from 'vitest'
import {
  STARTER_FILENAME,
  STARTER_MANIFEST_FILENAME,
  STARTER_CONSTRUCTOR_NAME,
  STARTER_LABEL,
  STARTER_DESCRIPTION,
  STARTER_SOURCE,
  buildSwitchingCircuitUploadPayload,
} from '../switching-circuit-starter'

describe('switching-circuit-starter', () => {
  describe('constants', () => {
    it('filename ends with .jl', () => {
      expect(STARTER_FILENAME).toMatch(/\.jl$/)
    })

    it('constructor name is non-empty and identifier-like', () => {
      expect(STARTER_CONSTRUCTOR_NAME.trim()).not.toBe('')
      expect(STARTER_CONSTRUCTOR_NAME).toMatch(/^[A-Za-z_]\w*$/)
    })

    it('label and description are non-empty strings', () => {
      expect(STARTER_LABEL.trim()).not.toBe('')
      expect(STARTER_DESCRIPTION.trim()).not.toBe('')
    })

    it('source defines the expected constructor function', () => {
      expect(STARTER_SOURCE).toContain(`function ${STARTER_CONSTRUCTOR_NAME}(`)
    })
  })

  describe('STARTER_SOURCE — Julia API surface', () => {
    it('declares the required DynamicsKit imports', () => {
      expect(STARTER_SOURCE).toContain('using DynamicsKit')
      expect(STARTER_SOURCE).toContain('StaticArrays')
    })

    it('uses the public AffineModeSpec API', () => {
      expect(STARTER_SOURCE).toContain('AffineModeSpec')
    })

    it('uses the public SwitchingCircuitDescription API', () => {
      expect(STARTER_SOURCE).toContain('SwitchingCircuitDescription')
    })

    it('uses the public switching_map API', () => {
      expect(STARTER_SOURCE).toContain('switching_map')
    })

    it('uses the public SwitchingEvent API', () => {
      expect(STARTER_SOURCE).toContain('SwitchingEvent')
    })

    it('does not reference private DynamicsKit symbols (DynamicsKit._*)', () => {
      // Private symbols follow the DynamicsKit._underscore convention.
      const privateRefs = STARTER_SOURCE.match(/DynamicsKit\._\w+/g)
      expect(privateRefs).toBeNull()
    })

    it('does not contain machine-specific file paths', () => {
      expect(STARTER_SOURCE).not.toMatch(/\/Users\//)
      expect(STARTER_SOURCE).not.toMatch(/\/home\//)
      expect(STARTER_SOURCE).not.toMatch(/C:\\/)
    })

    it('includes at least two AffineModeSpec instantiations (ON and OFF modes)', () => {
      const count = (STARTER_SOURCE.match(/AffineModeSpec/g) ?? []).length
      expect(count).toBeGreaterThanOrEqual(2)
    })

    it('uses the implemented descriptor constructor and parameter metadata', () => {
      expect(STARTER_SOURCE).toContain('(mode_on, mode_off)')
      expect(STARTER_SOURCE).toContain('param_names')
      expect(STARTER_SOURCE).not.toContain('parameter_names')
      expect(STARTER_SOURCE).not.toContain('state_names')
    })

    it('lets switching_map clamp the algebraic mode duration', () => {
      expect(STARTER_SOURCE).toContain('duration = raw_switch_time')
      expect(STARTER_SOURCE).toContain('return switching_map(desc)')
      expect(STARTER_SOURCE).not.toContain('switching_map(desc,')
    })
  })

  describe('buildSwitchingCircuitUploadPayload', () => {
    it('returns the source and companion model manifest', () => {
      const payload = buildSwitchingCircuitUploadPayload()
      expect(payload.files).toHaveLength(2)
      expect(payload.files[0].name).toBe(STARTER_FILENAME)
      expect(payload.files[0].content).toBe(STARTER_SOURCE)
      expect(payload.files[1].name).toBe(STARTER_MANIFEST_FILENAME)
    })

    it('sets constructorName to the starter constant by default', () => {
      const payload = buildSwitchingCircuitUploadPayload()
      expect(payload.constructorName).toBe(STARTER_CONSTRUCTOR_NAME)
    })

    it('omits label and description when blank (not sent as empty strings)', () => {
      const payload = buildSwitchingCircuitUploadPayload({ label: '', description: '' })
      expect(payload.label).toBeUndefined()
      expect(payload.description).toBeUndefined()
    })

    it('includes label and description when provided', () => {
      const payload = buildSwitchingCircuitUploadPayload({
        label: 'My buck',
        description: 'Custom desc',
      })
      expect(payload.label).toBe('My buck')
      expect(payload.description).toBe('Custom desc')
    })

    it('accepts a custom source and overrides the file content', () => {
      const custom = 'function MyCircuit(; T=1e-4)\n  # ...\nend\n'
      const payload = buildSwitchingCircuitUploadPayload({
        source: custom,
        constructorName: 'MyCircuit',
      })
      expect(payload.files[0].content).toBe(custom)
      expect(payload.constructorName).toBe('MyCircuit')
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.analysisDefaults).toBeUndefined()
      expect(manifest.parameterDocs).toBeUndefined()
    })

    it('retains buck defaults when edits keep the starter parameter names', () => {
      const source = `${STARTER_SOURCE}\n# Adjusted circuit constants`
      const payload = buildSwitchingCircuitUploadPayload({ source })
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.analysisDefaults.analysisParams).toEqual({ Iref: 0.8, Ein: 10.0 })
    })

    it('recognizes reordered and multiline starter parameter names', () => {
      const source = STARTER_SOURCE.replace(
        'param_names = [:Iref, :Ein]',
        `param_names = [
            :Ein,
            :Iref,
        ]`,
      )
      const payload = buildSwitchingCircuitUploadPayload({ source })
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.analysisDefaults.analysisParams).toEqual({ Iref: 0.8, Ein: 10.0 })
    })

    it('omits buck defaults when the parameter set changes', () => {
      const source = STARTER_SOURCE.replace(
        'param_names = [:Iref, :Ein]',
        'param_names = [:Iref, :Ein, :Rload]',
      )
      const payload = buildSwitchingCircuitUploadPayload({ source })
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.analysisDefaults).toBeUndefined()
      expect(manifest.parameterDocs).toBeUndefined()
    })

    it('builds physical buck defaults into the companion manifest', () => {
      const payload = buildSwitchingCircuitUploadPayload()
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.sourceFile).toBe(STARTER_FILENAME)
      expect(manifest.constructorName).toBe(STARTER_CONSTRUCTOR_NAME)
      expect(manifest.analysisDefaults.analysisParams).toEqual({ Iref: 0.8, Ein: 10.0 })
      expect(manifest.analysisDefaults.bifurcationParam).toBe('Iref')
      expect(manifest.parameterDocs.Iref).toContain('current')
      expect(manifest.parameterDocs.Ein).toContain('voltage')
    })

    it('keeps edited metadata and constructor kwargs in the manifest', () => {
      const payload = buildSwitchingCircuitUploadPayload({
        constructorName: 'MyCircuit',
        label: 'My circuit',
        description: 'Edited description',
        constructorKwargs: { R: 4.0 },
      })
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.constructorName).toBe('MyCircuit')
      expect(manifest.label).toBe('My circuit')
      expect(manifest.description).toBe('Edited description')
      expect(manifest.constructorKwargs).toEqual({ R: 4.0 })
    })

    it('passes constructorKwargs through unchanged', () => {
      const payload = buildSwitchingCircuitUploadPayload({
        constructorKwargs: { R: 10.0, Vin: 12.0 },
      })
      expect(payload.constructorKwargs).toEqual({ R: 10.0, Vin: 12.0 })
    })

    it('defaults to an empty constructorKwargs object', () => {
      const payload = buildSwitchingCircuitUploadPayload()
      expect(payload.constructorKwargs).toEqual({})
    })

    it('omits constructorName when explicitly set to empty', () => {
      const payload = buildSwitchingCircuitUploadPayload({ constructorName: '' })
      expect(payload.constructorName).toBeUndefined()
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.constructorName).toBeUndefined()
    })

    it('omits blank label and description from the manifest', () => {
      const payload = buildSwitchingCircuitUploadPayload({ label: '  ', description: '' })
      const manifest = JSON.parse(payload.files[1].content)
      expect(manifest.label).toBeUndefined()
      expect(manifest.description).toBeUndefined()
    })
  })
})
