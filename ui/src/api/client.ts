import type { AnalysesResponse, SystemsResponse } from './types'

export class ApiError extends Error {
  constructor(public status: number, message: string) {
    super(message)
    this.name = 'ApiError'
  }
}

async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    headers: { 'Content-Type': 'application/json' },
    ...init,
  })
  if (!res.ok) {
    throw new ApiError(res.status, `${init?.method ?? 'GET'} ${path} → ${res.status}`)
  }
  return res.json() as Promise<T>
}

export const getHealth = () => api<{ ok: boolean }>('/api/health')
export const getAnalyses = () => api<AnalysesResponse>('/api/analyses')
export const getSystems = () => api<SystemsResponse>('/api/systems')
