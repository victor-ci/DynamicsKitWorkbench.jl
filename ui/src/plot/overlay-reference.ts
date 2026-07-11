/** Reference-overlay compatibility, ported from the legacy
 * canOverlayArchivedSession: a saved session can render behind the current
 * plot when it shares the system and its branches complement the current
 * analysis. Candidates are branch producers (continuation/atlas) — a
 * brute-force reference has no overlay snapshot to draw. */

export interface OverlayIdentity {
  id?: string
  systemKey?: string
  analysisType?: string
}

export function canOverlayReference(
  current: OverlayIdentity | null | undefined,
  candidate: OverlayIdentity | null | undefined,
): boolean {
  if (!current || !candidate) return false
  if (current.id && candidate.id && current.id === candidate.id) return false
  if (current.systemKey !== candidate.systemKey) return false
  const candidateProducesBranches =
    candidate.analysisType === 'continuation' || candidate.analysisType === 'atlas'
  if (!candidateProducesBranches) return false
  return (
    current.analysisType === 'brute_force' ||
    current.analysisType === 'continuation' ||
    current.analysisType === 'atlas'
  )
}
