import { ApiError, getRun } from '../api/client'
import type { CertProvenance } from './cert-helpers'
import { useRunStore } from './run'
import { useUiStore } from './ui'

export { certProvenance } from './cert-helpers'
export type { CertProvenance } from './cert-helpers'

/** Navigate back to the certificate's source session (fetched from the server). */
export async function goBackToCertSource(provenance: CertProvenance): Promise<void> {
  const run = useRunStore.getState()
  try {
    const data = await getRun(provenance.sourceSessionId)
    const { adoptSession } = await import('./session-actions')
    await adoptSession(data.session, provenance.sourceLabel)
  } catch (error) {
    const detail = error instanceof Error ? error.message : String(error)
    run.addLog(`Could not return to ${provenance.sourceLabel}: ${detail}`, 'error')
    const message =
      error instanceof ApiError && error.status === 404
        ? 'Source session is no longer available on the server'
        : `Could not return to the source session: ${detail}`
    useUiStore.getState().toast(message, 'warn')
  }
}
