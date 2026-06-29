import type { AnalysisOptionDescriptor } from './analysis-option-types';

export const RUN_VALIDATION_OPTIONAL_TYPES = new Set([
  'optional_number',
  'optional_positive_int',
  'optional_nonnegative_int',
  'optional_positive_number',
  'vector',
  'matrix',
  'string',
]);

export const RUN_VALIDATION_OPTIONAL_CSV_KEYS = new Set(['highPeriodSkeletons', 'spectrumParamValues']);
export const RUN_VALIDATION_POSITIVE_CSV_INT_KEYS = new Set(['periods', 'codim2Periods']);

export function parseFiniteList(rawValue: string, separators = /[,;\s]+/): number[] | null {
  const raw = rawValue.trim();
  if (!raw) return [];
  const values = raw.split(separators).map((item) => item.trim()).filter(Boolean).map(Number);
  return values.every(Number.isFinite) ? values : null;
}

export function validateSchemaValue(
  descriptor: AnalysisOptionDescriptor,
  rawValue: string,
  label = descriptor.label || descriptor.key,
  constraints: { min?: string; max?: string; badInput?: boolean } = {},
): string | null {
  const type = descriptor.type || 'string';
  const raw = rawValue.trim();
  if (constraints.badInput) return `${label} must be a finite number.`;
  if (raw !== '') {
    const value = Number(raw);
    const min = constraints.min === undefined || constraints.min === '' ? NaN : Number(constraints.min);
    const max = constraints.max === undefined || constraints.max === '' ? NaN : Number(constraints.max);
    if (Number.isFinite(min) && Number.isFinite(value) && value < min) return `${label} must be at least ${min}.`;
    if (Number.isFinite(max) && Number.isFinite(value) && value > max) return `${label} must be at most ${max}.`;
  }

  if (type === 'bool' || type === 'multi_select' || type === 'string') return null;
  if (type === 'select') return raw ? null : `${label} must be selected.`;
  if (type === 'number' || type === 'int') {
    if (raw === '') return `${label} is required.`;
    const value = Number(raw);
    if (!Number.isFinite(value)) return `${label} must be a finite number.`;
    if (type === 'int' && !Number.isInteger(value)) return `${label} must be an integer.`;
    return null;
  }
  if (type === 'optional_number' || type === 'optional_positive_number') {
    if (raw === '') return null;
    const value = Number(raw);
    if (!Number.isFinite(value)) return `${label} must be a finite number.`;
    if (type === 'optional_positive_number' && value <= 0) return `${label} must be greater than 0.`;
    return null;
  }
  if (type === 'optional_positive_int' || type === 'optional_nonnegative_int') {
    if (raw === '') return null;
    const value = Number(raw);
    if (!Number.isFinite(value) || !Number.isInteger(value)) return `${label} must be an integer.`;
    if (type === 'optional_positive_int' && value < 1) return `${label} must be at least 1.`;
    if (type === 'optional_nonnegative_int' && value < 0) return `${label} must be at least 0.`;
    return null;
  }
  if (type === 'csv_int' || type === 'csv_number') {
    const values = parseFiniteList(raw, /,/);
    const required = !RUN_VALIDATION_OPTIONAL_CSV_KEYS.has(descriptor.key);
    if (values === null) return `${label} must be a comma-separated list of finite numbers.`;
    if (required && values.length === 0) return `${label} must contain at least one value.`;
    if (type === 'csv_int' && !values.every(Number.isInteger)) return `${label} values must be integers.`;
    if (RUN_VALIDATION_POSITIVE_CSV_INT_KEYS.has(descriptor.key) && !values.every((value) => value >= 1)) {
      return `${label} values must be positive integers.`;
    }
    return null;
  }
  if (type === 'vector' || type === 'matrix') {
    if (raw === '') return null;
    const values = parseFiniteList(raw);
    return values === null ? `${label} must contain only finite numeric entries.` : null;
  }
  if (!RUN_VALIDATION_OPTIONAL_TYPES.has(type) && raw === '') return `${label} is required.`;
  return null;
}

export function validateIncreasingPairValues(
  minValue: number | null,
  maxValue: number | null,
  label: string,
  options: { strict?: boolean } = { strict: true },
): string | null {
  if (minValue === null || maxValue === null) return null;
  const valid = options.strict === false ? minValue <= maxValue : minValue < maxValue;
  return valid ? null : `${label} maximum must be greater than minimum.`;
}

export function validateLessThanValues(
  leftValue: number | null,
  rightValue: number | null,
  message: string,
): string | null {
  if (leftValue === null || rightValue === null) return null;
  return leftValue < rightValue ? null : message;
}

export function validateDistinctValues(
  leftValue: unknown,
  rightValue: unknown,
  message: string,
): string | null {
  if (leftValue === undefined || leftValue === null || leftValue === '') return null;
  if (rightValue === undefined || rightValue === null || rightValue === '') return null;
  return leftValue === rightValue ? message : null;
}
