import type {
  AnalysesResponse,
  ProgressPayload,
  RunRequest,
  RunResponse,
  SystemsResponse,
} from './types'
import { clampCloudTarget } from './cloud-contract'

export class ApiError extends Error {
  constructor(public status: number, message: string) {
    super(message)
    this.name = 'ApiError'
  }
}

/** The server reports failures as `{error: message}` (routes.jl `_api_error`),
 * usually with a 4xx status; surface that message verbatim like the legacy UI. */
async function api<T>(path: string, init?: RequestInit): Promise<T> {
  let res: Response
  try {
    res = await fetch(path, {
      headers: { 'Content-Type': 'application/json' },
      ...init,
    })
  } catch {
    throw new ApiError(0, 'Server unreachable — is the Julia workbench running?')
  }
  const data = (await res.json().catch(() => ({}))) as Record<string, unknown>
  if (!res.ok || data?.error) {
    const message = data?.error
      ? String(data.error)
      : `${init?.method ?? 'GET'} ${path} → ${res.status}`
    throw new ApiError(res.status, message)
  }
  return data as T
}

export const getHealth = () => api<{ ok: boolean }>('/api/health')
export const getAnalyses = () => api<AnalysesResponse>('/api/analyses')
export const getSystems = () => api<SystemsResponse>('/api/systems')

export const postRun = (request: RunRequest) =>
  api<RunResponse>('/api/runs', { method: 'POST', body: JSON.stringify(request) })
export const getActiveProgress = () => api<ProgressPayload>('/api/runs/active-progress')
export const postAbort = () =>
  api<{ requested: boolean }>('/api/runs/abort', { method: 'POST', body: '{}' })

export const postSkeletonParamSuggestion = (request: RunRequest) =>
  api<{ suggestion: import('./types').SkeletonSuggestion }>('/api/suggestions/skeleton-params', {
    method: 'POST',
    body: JSON.stringify(request),
  })

export const postRefinementPreview = (sessionId: string, payload: Record<string, unknown>) =>
  api<import('./types').PreviewResponse>(`/api/runs/${sessionId}/preview`, {
    method: 'POST',
    body: JSON.stringify(payload),
  })
export const postPreviewApply = (sessionId: string) =>
  api<{ session: import('./types').SessionPayload }>(`/api/runs/${sessionId}/preview/apply`, {
    method: 'POST',
  })
export const postPreviewDiscard = (sessionId: string) =>
  api<{ session: import('./types').SessionPayload }>(`/api/runs/${sessionId}/preview/discard`, {
    method: 'POST',
  })
export const postRestoreSnapshot = (sessionId: string, snapshotId: string) =>
  api<{ session: import('./types').SessionPayload }>(`/api/runs/${sessionId}/restore`, {
    method: 'POST',
    body: JSON.stringify({ snapshotId }),
  })

export const postImportSystems = (body: {
  filePath: string
  constructorName?: string
  label?: string
  description?: string
  constructorKwargs?: Record<string, unknown>
}) =>
  api<{
    system?: import('./types').SystemSpec
    systems?: import('./types').SystemSpec[]
    items?: import('./types').SystemSpec[]
    importedCount?: number
    skippedCount?: number
    errors?: { path?: string; error?: string }[]
  }>('/api/systems/import', { method: 'POST', body: JSON.stringify(body) })

export const postImportUpload = (body: {
  files: { name: string; content: string }[]
  constructorName?: string
  label?: string
  description?: string
  constructorKwargs?: Record<string, unknown>
}) =>
  api<{
    system?: import('./types').SystemSpec
    systems?: import('./types').SystemSpec[]
    items?: import('./types').SystemSpec[]
    importedCount?: number
    skippedCount?: number
    errors?: { path?: string; error?: string }[]
  }>('/api/systems/import-upload', { method: 'POST', body: JSON.stringify(body) })

export const getCacheStats = () => api<import('./types').CacheStats>('/api/cache/stats')
export const postCacheClear = (scope: 'matching' | 'all', payload: Record<string, unknown>) =>
  api<import('./types').CacheClearResult>('/api/cache/clear', {
    method: 'POST',
    body: JSON.stringify({ scope, payload }),
  })

export const getRun = (sessionId: string) =>
  api<{ session: import('./types').SessionPayload }>(`/api/runs/${sessionId}`)
export const getRunCacheStatus = (sessionId: string) =>
  api<import('./types').CacheWriteStatusPayload>(
    `/api/runs/${encodeURIComponent(sessionId)}/cache-status`,
  )
export const getRunEnrichmentStatus = (sessionId: string) =>
  api<{ enrichment: import('./types').AtlasEnrichmentPayload }>(
    `/api/runs/${encodeURIComponent(sessionId)}/enrichment-status`,
  )
export const getAdaptiveView = (sessionId: string, boundaryLimit: number) =>
  api<import('./types').AdaptiveViewPayload>(
    `/api/runs/${encodeURIComponent(sessionId)}/adaptive-view?boundaryLimit=${Math.max(1, Math.round(boundaryLimit))}`,
  )
export const getExportPlot = (
  sessionId: string,
  format: 'png' | 'svg' | 'csv',
  width: number,
  height: number,
) =>
  api<import('./types').ExportPlotPayload>(
    `/api/runs/${encodeURIComponent(sessionId)}/export-plot` +
      `?format=${format}&width=${Math.round(width)}&height=${Math.round(height)}`,
  )
export const getRunCloud = (
  sessionId: string,
  query: {
    x: string
    y: string
    target: number
    viewX?: [number, number] | null
    viewY?: [number, number] | null
  },
  signal?: AbortSignal,
) => {
  const params = new URLSearchParams({
    x: query.x,
    y: query.y,
    target: String(clampCloudTarget(query.target)),
  })
  if (query.viewX) {
    params.set('xmin', String(Math.min(...query.viewX)))
    params.set('xmax', String(Math.max(...query.viewX)))
  }
  if (query.viewY) {
    params.set('ymin', String(Math.min(...query.viewY)))
    params.set('ymax', String(Math.max(...query.viewY)))
  }
  return api<{ cloud: import('./types').CloudSamplePayload }>(
    `/api/runs/${encodeURIComponent(sessionId)}/cloud?${params.toString()}`,
    { signal },
  )
}
export const getCertificateEvidence = (
  sessionId: string,
  view: import('./types').CertificateEvidenceView,
) =>
  api<{ session: import('./types').SessionPayload }>(
    `/api/runs/${sessionId}/evidence/${view}`,
  )

/** Lazy regime-boundary margins for a bifurcation_map session. Unset query
 * values are omitted so the server applies its own defaults (no new session,
 * no cache write). */
export const getRegimeBoundary = (
  sessionId: string,
  query: import('./types').RegimeBoundaryQuery,
) => {
  const params = new URLSearchParams()
  if (query.mode !== undefined) params.set('mode', query.mode)
  if (query.edgePolicy !== undefined) params.set('edgePolicy', query.edgePolicy)
  if (query.aperiodicIsRegime !== undefined)
    params.set('aperiodicIsRegime', String(query.aperiodicIsRegime))
  if (query.divergedIsRegime !== undefined)
    params.set('divergedIsRegime', String(query.divergedIsRegime))
  const qs = params.toString()
  return api<import('./types').RegimeBoundaryResponse>(
    `/api/runs/${sessionId}/regime-boundary${qs ? `?${qs}` : ''}`,
  )
}

export const postModeAssimilation = (
  sessionId: string,
  request: import('./types').ModeAssimilationRequest,
) =>
  api<{ view: import('./types').ModeAssimilationView }>(
    `/api/runs/${encodeURIComponent(sessionId)}/mode-assimilation`,
    { method: 'POST', body: JSON.stringify(request) },
  )

export const getSessions = () => api<{ items: import('./types').SessionListItem[] }>('/api/sessions')
export const postSaveSession = (
  sessionId: string,
  body: { name?: string; filePath?: string; uiState?: Record<string, unknown> },
) =>
  api<{ session: import('./types').SessionPayload }>(`/api/runs/${sessionId}/save`, {
    method: 'POST',
    body: JSON.stringify(body),
  })
export const postLoadSession = (filePath: string) =>
  api<{ session: import('./types').SessionPayload }>('/api/sessions/load', {
    method: 'POST',
    body: JSON.stringify({ filePath }),
  })
export const postDeleteSession = (filePath: string) =>
  api<{ deleted: boolean; items: import('./types').SessionListItem[] }>('/api/sessions/delete', {
    method: 'POST',
    body: JSON.stringify({ filePath }),
  })