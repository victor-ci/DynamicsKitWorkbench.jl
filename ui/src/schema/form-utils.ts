/** Optional numeric parsing/formatting for schema-driven inputs.
 * Ported unchanged from the legacy frontend's form-utils.ts so committed
 * run-config values stay byte-compatible with what the server expects. */

export function parseOptionalPositiveInteger(value: unknown): number | undefined {
  const numeric =
    typeof value === 'number'
      ? value
      : typeof value === 'string' && value.trim() !== ''
        ? Number(value.trim())
        : undefined

  if (numeric === undefined || !Number.isFinite(numeric) || !Number.isInteger(numeric) || numeric < 1) {
    return undefined
  }
  return numeric
}

export function positiveIntegerInputValue(value: unknown): string {
  const parsed = parseOptionalPositiveInteger(value)
  return parsed === undefined ? '' : String(parsed)
}

export function parseOptionalNonNegativeInteger(value: unknown): number | undefined {
  const numeric =
    typeof value === 'number'
      ? value
      : typeof value === 'string' && value.trim() !== ''
        ? Number(value.trim())
        : undefined

  if (numeric === undefined || !Number.isFinite(numeric) || !Number.isInteger(numeric) || numeric < 0) {
    return undefined
  }
  return numeric
}

export function nonNegativeIntegerInputValue(value: unknown): string {
  const parsed = parseOptionalNonNegativeInteger(value)
  return parsed === undefined ? '' : String(parsed)
}

export function parseOptionalPositiveNumber(value: unknown): number | undefined {
  const numeric =
    typeof value === 'number'
      ? value
      : typeof value === 'string' && value.trim() !== ''
        ? Number(value.trim())
        : undefined

  if (numeric === undefined || !Number.isFinite(numeric) || numeric <= 0) {
    return undefined
  }
  return numeric
}

export function positiveNumberInputValue(value: unknown): string {
  const parsed = parseOptionalPositiveNumber(value)
  return parsed === undefined ? '' : String(parsed)
}

export function parseOptionalNumber(value: unknown): number | undefined {
  const numeric =
    typeof value === 'number'
      ? value
      : typeof value === 'string' && value.trim() !== ''
        ? Number(value.trim())
        : undefined

  if (numeric === undefined || !Number.isFinite(numeric)) {
    return undefined
  }
  return numeric
}

export function optionalNumberInputValue(value: unknown): string {
  const parsed = parseOptionalNumber(value)
  return parsed === undefined ? '' : String(parsed)
}
