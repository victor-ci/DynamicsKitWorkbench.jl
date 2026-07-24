import { create } from 'zustand'
import type { AnalysisPreset, SystemSpec } from '../api/types'
import type { AnalysisOptionDescriptor, SystemKind } from '../schema/types'
import { schemaDefaultRunConfig } from '../schema/schema-utils'
import { useUiStore } from './ui'

/** The run configuration being edited in the Configure panel. Defaults are
 * the schema's kind-aware defaults with the system's `analysisDefaults`
 * layered on top — the same resolution the legacy app used to populate its
 * inputs (a system overrides only a subset of schema keys). */

function clone<T>(value: T): T {
  return value === undefined ? value : structuredClone(value)
}

function systemKindOf(system: SystemSpec): SystemKind | undefined {
  return system.kind === 'continuous' || system.kind === 'discrete' ? system.kind : undefined
}

function systemDefaults(system: SystemSpec, schema: AnalysisOptionDescriptor[]): Record<string, unknown> {
  return {
    ...schemaDefaultRunConfig(schema, systemKindOf(system)),
    ...clone((system.analysisDefaults as Record<string, unknown>) ?? {}),
    // Machine-level default from Settings → Compute defaults;
    // a preset or loaded session that pins `threaded` still overrides it.
    threaded: useUiStore.getState().threadedDefault,
    // Requests filter this machine-level default through the active option schema.
    computeBackend: useUiStore.getState().gpuDefault ? 'auto' : 'cpu',
  }
}

function constructorDefaults(system: SystemSpec): Record<string, unknown> {
  const values: Record<string, unknown> = {}
  for (const opt of system.constructorOptions ?? []) {
    const name = opt.name
    if (typeof name === 'string') values[name] = clone(opt.default)
  }
  return values
}

interface ConfigState {
  /** System the current config was initialized from. */
  systemId: string | null
  runConfig: Record<string, unknown>
  /** Values for the system's constructorOptions (model options). */
  systemOptions: Record<string, unknown>
  /** Fields whose current input text failed to parse — the message stays
   * until a valid value commits, and any entry makes Run inaccessible. */
  fieldErrors: Record<string, string>
  initFromSystem: (system: SystemSpec, schema: AnalysisOptionDescriptor[]) => void
  setOption: (key: string, value: unknown) => void
  setAnalysisParam: (name: string, value: number) => void
  setSystemOption: (name: string, value: unknown) => void
  adoptSystemOptions: (options: Record<string, unknown>) => void
  setFieldError: (key: string, message: string | null) => void
  applyPreset: (system: SystemSpec, preset: AnalysisPreset, schema: AnalysisOptionDescriptor[]) => void
  /** Initialize from a loaded session's stored run config (defaults + the
   * session's values, parameter-wise analysisParams merge like presets). */
  adoptRunConfig: (
    system: SystemSpec,
    runConfig: Record<string, unknown>,
    schema: AnalysisOptionDescriptor[],
  ) => void
}

export const useConfigStore = create<ConfigState>((set, get) => ({
  systemId: null,
  runConfig: {},
  systemOptions: {},
  fieldErrors: {},
  initFromSystem: (system, schema) =>
    set({
      systemId: system.id,
      runConfig: systemDefaults(system, schema),
      systemOptions: constructorDefaults(system),
      fieldErrors: {},
    }),
  setOption: (key, value) =>
    set((s) => ({ runConfig: { ...s.runConfig, [key]: value } })),
  setFieldError: (key, message) =>
    set((s) => {
      if (!message) {
        if (!(key in s.fieldErrors)) return s
        const next = { ...s.fieldErrors }
        delete next[key]
        return { fieldErrors: next }
      }
      if (s.fieldErrors[key] === message) return s
      return { fieldErrors: { ...s.fieldErrors, [key]: message } }
    }),
  setAnalysisParam: (name, value) => {
    const params = { ...((get().runConfig.analysisParams as Record<string, number>) ?? {}) }
    params[name] = value
    get().setOption('analysisParams', params)
  },
  setSystemOption: (name, value) =>
    set((s) => ({ systemOptions: { ...s.systemOptions, [name]: value } })),
  adoptSystemOptions: (options) =>
    set((s) => ({ systemOptions: { ...s.systemOptions, ...clone(options) } })),
  applyPreset: (system, preset, schema) => {
    const base = systemDefaults(system, schema)
    const overrides = clone((preset.runConfig as Record<string, unknown>) ?? {})
    const merged: Record<string, unknown> = { ...base, ...overrides }
    // analysisParams merge parameter-wise so a preset that pins only some
    // parameters keeps the system defaults for the rest.
    merged.analysisParams = {
      ...((base.analysisParams as Record<string, number>) ?? {}),
      ...((overrides.analysisParams as Record<string, number>) ?? {}),
    }
    set({
      systemId: system.id,
      runConfig: merged,
      systemOptions: {
        ...constructorDefaults(system),
        ...clone((preset.systemOptions as Record<string, unknown> | undefined) ?? {}),
      },
      fieldErrors: {},
    })
  },
  adoptRunConfig: (system, runConfig, schema) => {
    const base = systemDefaults(system, schema)
    const overrides = clone(runConfig ?? {})
    const merged: Record<string, unknown> = { ...base, ...overrides }
    merged.analysisParams = {
      ...((base.analysisParams as Record<string, number>) ?? {}),
      ...((overrides.analysisParams as Record<string, number>) ?? {}),
    }
    set({
      systemId: system.id,
      runConfig: merged,
      systemOptions: constructorDefaults(system),
      fieldErrors: {},
    })
  },
}))
