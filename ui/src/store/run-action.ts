import type { RunRequest } from '../api/types'
import type { SystemKind } from '../schema/types'
import { applicableOptionDescriptors } from '../schema/schema-utils'
import { validateRunConfig } from '../schema/run-validation'
import { useCatalogStore, selectedAnalysis, selectedSystem } from './catalog'
import { useConfigStore } from './config'
import { useRunStore } from './run'
import { useUiStore } from './ui'

/** The current run request, shaped like the legacy gatherPayload: only the
 * options applicable to the selected analysis/system (plus model parameters);
 * the server merges the rest from analysisDefaults. Null when no valid
 * selection exists. Also used by matching-scope cache clearing, which the
 * server keys off the same payload. */
export function buildRunRequest(): RunRequest | null {
  const catalog = useCatalogStore.getState()
  const analysis = selectedAnalysis(catalog)
  const system = selectedSystem(catalog)
  if (!analysis || !system) return null
  const config = useConfigStore.getState()
  if (config.systemId !== system.id) return null

  const systemKind = (system.kind === 'continuous' || system.kind === 'discrete'
    ? system.kind
    : undefined) as SystemKind | undefined
  const applicableKeys = new Set(
    applicableOptionDescriptors(catalog.optionSchema, analysis.id, systemKind, config.runConfig).map(
      (d) => d.key,
    ),
  )
  const runConfig = Object.fromEntries(
    Object.entries(config.runConfig).filter(
      ([key, value]) =>
        (applicableKeys.has(key) || key === 'analysisParams') &&
        // Unset optionals are OMITTED, matching the legacy payload: the server
        // distinguishes a missing key (use its fallback) from a present one —
        // e.g. an explicit atlasTimeBudget: null coerces to a zero-second
        // budget and silently truncates atlas recovery.
        value !== null &&
        value !== undefined,
    ),
  )
  const systemOptions = Object.fromEntries(
    Object.entries(config.systemOptions).filter(
      ([, value]) => value !== undefined && value !== null && value !== '',
    ),
  )
  return {
    analysisType: analysis.id,
    systemKey: system.id,
    systemOptions,
    runConfig,
  }
}

/** Validate the current configuration and start a run. Shared by the Run
 * buttons (top bar, Configure footer) and the command palette. */
export function startAnalysisRun() {
  const catalog = useCatalogStore.getState()
  const ui = useUiStore.getState()
  const runStore = useRunStore.getState()

  if (runStore.phase !== 'idle') return
  if (catalog.status !== 'online') {
    ui.toast('Server offline — cannot run an analysis', 'warn')
    return
  }
  const analysis = selectedAnalysis(catalog)
  const system = selectedSystem(catalog)
  if (!analysis || !system) return

  const config = useConfigStore.getState()
  const systemKind = (system.kind === 'continuous' || system.kind === 'discrete'
    ? system.kind
    : undefined) as SystemKind | undefined

  // Unparseable field text blocks the run outright — otherwise the run would
  // silently use the field's previous (still-committed) value.
  const fieldErrors = Object.values(config.fieldErrors)
  if (fieldErrors.length > 0) {
    runStore.setRunError(fieldErrors)
    ui.toast('Fix the invalid inputs before running', 'warn')
    return
  }

  const errors = validateRunConfig(catalog.optionSchema, analysis.id, systemKind, config.runConfig)
  if (errors.length > 0) {
    runStore.setRunError(errors)
    ui.toast('Fix the configuration issues before running', 'warn')
    return
  }
  runStore.setRunError(null)

  const request = buildRunRequest()
  if (!request) return
  void runStore.run(request)
}
