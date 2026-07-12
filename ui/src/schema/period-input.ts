/** Range syntax for integer-list inputs: "1-16", "1 - 16", and mixes like
 * "1-4,6,8,10-16" expand to explicit comma-separated lists before the
 * regular csv_int parse. */

/** Widest range a single a-b token may expand to — a typo like "1-1000000"
 * should fail validation instead of materializing a million periods. */
export const MAX_RANGE_SPAN = 512

/** Expand a-b range tokens in a comma-separated integer list. Returns the
 * expanded string, or the input unchanged when no range tokens are present.
 * A malformed or oversized range returns null so the caller can surface a
 * validation error rather than silently guessing. */
export function expandIntRanges(raw: string): string | null {
  if (!raw.includes('-')) return raw
  const parts = raw.split(',').map((part) => part.trim())
  const out: string[] = []
  for (const part of parts) {
    if (part === '') continue
    const range = /^(\d+)\s*-\s*(\d+)$/.exec(part)
    if (!range) {
      // Not a range token: pass through for the regular parser to judge —
      // but a part containing '-' that didn't match is a malformed range.
      if (part.includes('-')) return null
      out.push(part)
      continue
    }
    const first = Number(range[1])
    const second = Number(range[2])
    const lo = Math.min(first, second)
    const hi = Math.max(first, second)
    if (hi - lo > MAX_RANGE_SPAN) return null
    for (let value = lo; value <= hi; value += 1) out.push(String(value))
  }
  return out.join(', ')
}
