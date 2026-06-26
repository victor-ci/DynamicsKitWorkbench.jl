import {
  nonNegativeIntegerInputValue,
  parseOptionalNonNegativeInteger,
  parseOptionalPositiveInteger,
  parseOptionalPositiveNumber,
  positiveIntegerInputValue,
  positiveNumberInputValue,
} from './form-utils';
import type { AnalysisOptionDependency, AnalysisOptionDescriptor } from './analysis-option-types';

export function schemaDefaultValue(
  descriptor: AnalysisOptionDescriptor,
  systemKind?: 'continuous' | 'discrete',
): unknown {
  if (systemKind && descriptor.defaultByKind && descriptor.defaultByKind[systemKind] !== undefined) {
    return descriptor.defaultByKind[systemKind];
  }
  return descriptor.default;
}

export function schemaDefaultRunConfig(
  schema: AnalysisOptionDescriptor[],
  systemKind?: 'continuous' | 'discrete',
): Record<string, unknown> {
  const defaults: Record<string, unknown> = {};
  for (const descriptor of schema || []) {
    defaults[descriptor.key] = schemaDefaultValue(descriptor, systemKind);
  }
  return defaults;
}

function dependencySatisfied(
  dependency: AnalysisOptionDependency | undefined,
  values: Record<string, unknown>,
): boolean {
  if (!dependency?.key) return true;
  const current = values[dependency.key];
  if (dependency.equals !== undefined) {
    return current === dependency.equals;
  }
  if (dependency.in?.length) {
    return dependency.in.includes(current);
  }
  return true;
}

export function optionDescriptorMatchesContext(
  descriptor: AnalysisOptionDescriptor,
  analysisType: string,
  systemKind?: 'continuous' | 'discrete',
): boolean {
  if (descriptor.appliesTo?.length && !descriptor.appliesTo.includes(analysisType)) {
    return false;
  }
  if (descriptor.systemKinds?.length) {
    if (!systemKind) return false;
    if (!descriptor.systemKinds.includes(systemKind)) return false;
  }
  return true;
}

export function optionDescriptorApplies(
  descriptor: AnalysisOptionDescriptor,
  analysisType: string,
  systemKind?: 'continuous' | 'discrete',
  values: Record<string, unknown> = {},
): boolean {
  if (!optionDescriptorMatchesContext(descriptor, analysisType, systemKind)) {
    return false;
  }
  return dependencySatisfied(descriptor.dependsOn, values);
}

export function applicableOptionDescriptors(
  schema: AnalysisOptionDescriptor[],
  analysisType: string,
  systemKind?: 'continuous' | 'discrete',
  values: Record<string, unknown> = {},
): AnalysisOptionDescriptor[] {
  return (schema || []).filter((descriptor) => optionDescriptorApplies(descriptor, analysisType, systemKind, values));
}

export function visibleOptionFieldIds(
  schema: AnalysisOptionDescriptor[],
  analysisType: string,
  systemKind?: 'continuous' | 'discrete',
  values: Record<string, unknown> = {},
): string[] {
  return applicableOptionDescriptors(schema, analysisType, systemKind, values)
    .filter((descriptor) => !!descriptor.fieldId)
    .map((descriptor) => descriptor.fieldId as string);
}

export function visibleOptionGroups(
  schema: AnalysisOptionDescriptor[],
  analysisType: string,
  systemKind?: 'continuous' | 'discrete',
  values: Record<string, unknown> = {},
): string[] {
  return [...new Set(
    applicableOptionDescriptors(schema, analysisType, systemKind, values)
      .filter((descriptor) => !!descriptor.group)
      .map((descriptor) => descriptor.group as string),
  )];
}

export function formatSchemaInputValue(descriptor: AnalysisOptionDescriptor, value: unknown): string {
  switch (descriptor.type) {
    case 'csv_int':
    case 'csv_number':
      return Array.isArray(value) ? value.join(', ') : '';
    case 'vector':
      return Array.isArray(value) ? value.join(', ') : (value === undefined || value === null ? '' : String(value));
    case 'matrix':
      if (Array.isArray(value)) {
        if (value.every((row) => Array.isArray(row))) {
          return value.map((row) => (row as unknown[]).join(', ')).join('; ');
        }
        return value.join(', ');
      }
      return value === undefined || value === null ? '' : String(value);
    case 'optional_positive_int':
      return positiveIntegerInputValue(value);
    case 'optional_nonnegative_int':
      return nonNegativeIntegerInputValue(value);
    case 'optional_positive_number':
      return positiveNumberInputValue(value);
    default:
      return value === undefined || value === null ? '' : String(value);
  }
}

export function parseSchemaInputValue(
  descriptor: AnalysisOptionDescriptor,
  rawValue: string,
  selectedValues: string[] = [],
  checked = false,
): unknown {
  switch (descriptor.type) {
    case 'bool':
      return checked;
    case 'select':
      return rawValue;
    case 'multi_select':
      return selectedValues;
    case 'number':
      return Number(rawValue);
    case 'int':
      return Number(rawValue);
    case 'csv_int':
      return rawValue
        ? rawValue.split(',').map((item) => item.trim()).filter(Boolean).map((item) => Number(item))
        : [];
    case 'csv_number':
      return rawValue
        ? rawValue.split(',').map((item) => item.trim()).filter(Boolean).map((item) => Number(item))
        : [];
    case 'vector':
    case 'matrix': {
      const trimmed = rawValue.trim();
      return trimmed === '' ? undefined : trimmed;
    }
    case 'optional_number':
      return rawValue.trim() === '' ? undefined : Number(rawValue);
    case 'optional_positive_int':
      return parseOptionalPositiveInteger(rawValue);
    case 'optional_nonnegative_int':
      return parseOptionalNonNegativeInteger(rawValue);
    case 'optional_positive_number':
      return parseOptionalPositiveNumber(rawValue);
    default:
      return rawValue;
  }
}
