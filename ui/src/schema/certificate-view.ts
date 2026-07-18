import type { CertificateItem } from '../api/types'

export interface CertificateAuditRow {
  layer: string
  verdict: string
  detail: string
}

export function formatFiniteNumber(value: unknown, digits: number): string {
  return typeof value === 'number' && Number.isFinite(value) ? value.toFixed(digits) : '—'
}

export function formatFinitePercent(value: unknown, spaced = false): string {
  const formatted =
    typeof value === 'number' && Number.isFinite(value)
      ? (value * 100).toFixed(1)
      : '—'
  return formatted === '—' ? formatted : `${formatted}${spaced ? ' ' : ''}%`
}

function labelForKey(key: string): string {
  return key
    .replaceAll('_', ' ')
    .replace(/\b\w/g, (letter) => letter.toUpperCase())
}

function formatValue(value: unknown): string {
  if (typeof value === 'number') {
    if (!Number.isFinite(value)) return '—'
    return Number.isInteger(value) ? String(value) : value.toFixed(4)
  }
  if (typeof value === 'boolean') return value ? 'yes' : 'no'
  if (Array.isArray(value)) return value.map(formatValue).join(', ')
  if (value != null && typeof value === 'object') return JSON.stringify(value)
  return value == null ? '—' : String(value)
}

export function certificateAuditRows(items: CertificateItem[]): CertificateAuditRow[] {
  return items.map((item) => {
    const details = Object.entries(item)
      .filter(([key]) => key !== 'layer' && key !== 'verdict')
      .map(([key, value]) => `${labelForKey(key)}: ${formatValue(value)}`)
    return {
      layer: typeof item.layer === 'string' ? item.layer : 'unknown',
      verdict: typeof item.verdict === 'string' ? item.verdict : 'inconclusive',
      detail: details.join(' · '),
    }
  })
}
