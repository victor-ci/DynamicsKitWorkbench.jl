import { create } from 'zustand'
import type { AnalysisPreset, SystemSpec } from '../api/types'

/** The run configuration being edited in the Configure panel. The server
 * pre-merges schema defaults into each system's `analysisDefaults`
 * (per system kind), so initialization is a straight copy of those. */

function clone<T>(value: T): T {
  return value === undefined ? value : structuredClone(value)
}

function systemDefaults(system: SystemSpec): Record<string, unknown> {
  return clone((system.analysisDefaults as Record<string, unknown>) ?? {})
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
  initFromSystem: (system: SystemSpec) => void
  setOption: (key: string, value: unknown) => void
  setAnalysisParam: (name: string, value: number) => void
  setSystemOption: (name: string, value: unknown) => void
  applyPreset: (system: SystemSpec, preset: AnalysisPreset) => void
}

export const useConfigStore = create<ConfigState>((set, get) => ({
  systemId: null,
  runConfig: {},
  systemOptions: {},
  initFromSystem: (system) =>
    set({
      systemId: system.id,
      runConfig: systemDefaults(system),
      systemOptions: constructorDefaults(system),
    }),
  setOption: (key, value) =>
    set((s) => ({ runConfig: { ...s.runConfig, [key]: value } })),
  setAnalysisParam: (name, value) => {
    const params = { ...((get().runConfig.analysisParams as Record<string, number>) ?? {}) }
    params[name] = value
    get().setOption('analysisParams', params)
  },
  setSystemOption: (name, value) =>
    set((s) => ({ systemOptions: { ...s.systemOptions, [name]: value } })),
  applyPreset: (system, preset) => {
    const base = systemDefaults(system)
    const overrides = clone((preset.runConfig as Record<string, unknown>) ?? {})
    const merged: Record<string, unknown> = { ...base, ...overrides }
    // analysisParams merge parameter-wise so a preset that pins only some
    // parameters keeps the system defaults for the rest.
    merged.analysisParams = {
      ...((base.analysisParams as Record<string, number>) ?? {}),
      ...((overrides.analysisParams as Record<string, number>) ?? {}),
    }
    set({ systemId: system.id, runConfig: merged })
  },
}))
