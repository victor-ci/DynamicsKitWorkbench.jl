/** Trim trailing zeros off a fixed-digit rendering (legacy formatCompactNumber),
 * so suggestion values and insight ranges read as 0.35, not 0.3500. */
export function formatCompactNumber(value: unknown, digits = 4): string {
  const numeric = Number(value)
  if (!Number.isFinite(numeric)) return String(value ?? '')
  return numeric
    .toFixed(digits)
    .replace(/\.0+$/, '')
    .replace(/(\.\d*?)0+$/, '$1')
}

export function formatSignificantNumber(value: number, digits = 6): string {
  if (!Number.isFinite(value)) return '—'
  return new Intl.NumberFormat('en-US', {
    maximumSignificantDigits: digits,
    useGrouping: false,
  }).format(value)
}
