export const INSPECT_TABS = ['View', 'Branches', 'Refine', 'Slice', 'History'] as const
export type InspectTab = (typeof INSPECT_TABS)[number]

export type CertificateInspectView = 'certificate' | 'lyapunov' | 'atlas' | 'basins'

export interface InspectorCapabilities {
  producesBranches?: boolean
  supportsRefinement?: boolean
  supportsSlice?: boolean
}

export interface InspectTabContext {
  analysisType?: string | null
  capabilities?: InspectorCapabilities
  supportsRefinement?: boolean
  certificateView?: CertificateInspectView | null
}

const BRANCH_RESULT_ANALYSES = new Set([
  'codim2_curves',
  'branch_reachability',
])

/** Resolve tab availability in precedence order: a certificate/evidence view
 * overrides its parent analysis, the certificate report is history-only,
 * read-only evidence exposes only its useful inspection surfaces, and normal
 * sessions then derive Branches/Refine/Slice from analysis capabilities. */
export function resolveInspectTabs({
  analysisType,
  capabilities,
  supportsRefinement = false,
  certificateView = null,
}: InspectTabContext): readonly InspectTab[] {
  if (certificateView === 'certificate') {
    return ['History']
  }
  if (certificateView === 'atlas') {
    return ['View', 'Branches', 'History']
  }
  if (certificateView === 'lyapunov' || certificateView === 'basins') {
    return ['View', 'History']
  }
  if (analysisType === 'robust_chaos') {
    return ['History']
  }

  const tabs: InspectTab[] = ['View']
  if (capabilities?.producesBranches || BRANCH_RESULT_ANALYSES.has(analysisType ?? '')) {
    tabs.push('Branches')
  }
  if (supportsRefinement || capabilities?.supportsRefinement) {
    tabs.push('Refine')
  }
  if (capabilities?.supportsSlice) tabs.push('Slice')
  tabs.push('History')
  return tabs
}

export function fallbackInspectTab(
  current: InspectTab,
  available: readonly InspectTab[],
): InspectTab {
  if (available.includes(current)) return current
  if (available.includes('View')) return 'View'
  return available[0] ?? 'View'
}

/** Resolve the selected tab across an evidence-view transition. Entering a
 * stored evidence view opens View once; subsequent user selection (including
 * History) is preserved while that evidence view remains active. */
export function resolveInspectTabTransition(
  current: InspectTab,
  available: readonly InspectTab[],
  previousCertificateView: CertificateInspectView | null,
  certificateView: CertificateInspectView | null,
): InspectTab {
  const enteredEvidence =
    certificateView !== null &&
    certificateView !== 'certificate' &&
    certificateView !== previousCertificateView
  if (enteredEvidence && available.includes('View')) return 'View'
  return fallbackInspectTab(current, available)
}
