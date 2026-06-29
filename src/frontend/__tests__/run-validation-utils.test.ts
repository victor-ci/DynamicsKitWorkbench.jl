import { describe, expect, it } from 'vitest';
import {
  parseFiniteList,
  validateDistinctValues,
  validateIncreasingPairValues,
  validateLessThanValues,
  validateSchemaValue,
} from '../run-validation-utils';

describe('run-validation-utils', () => {
  it('validates schema scalar and csv controls', () => {
    expect(validateSchemaValue({ key: 'periods', type: 'csv_int', label: 'Periods' }, '1, 2')).toBeNull();
    expect(validateSchemaValue({ key: 'periods', type: 'csv_int', label: 'Periods' }, '1, 0')).toBe('Periods values must be positive integers.');
    expect(validateSchemaValue({ key: 'bfSteps', type: 'int', label: 'Steps' }, '12.5')).toBe('Steps must be an integer.');
    expect(validateSchemaValue({ key: 'atlasMaxPeriod', type: 'optional_positive_int', label: 'Atlas max period' }, '')).toBeNull();
    expect(validateSchemaValue({ key: 'atlasMaxPeriod', type: 'optional_positive_int', label: 'Atlas max period' }, '0')).toBe('Atlas max period must be at least 1.');
  });

  it('validates finite numeric lists', () => {
    expect(parseFiniteList('1, 2; 3')).toEqual([1, 2, 3]);
    expect(parseFiniteList('1, nope')).toBeNull();
  });

  it('validates cross-field relationships', () => {
    expect(validateLessThanValues(10, 20, 'transient < iterations')).toBeNull();
    expect(validateLessThanValues(20, 20, 'transient < iterations')).toBe('transient < iterations');
    expect(validateIncreasingPairValues(0, 1, 'Parameter range')).toBeNull();
    expect(validateIncreasingPairValues(1, 1, 'Parameter range')).toBe('Parameter range maximum must be greater than minimum.');
    expect(validateDistinctValues('a', 'b', 'different')).toBeNull();
    expect(validateDistinctValues('a', 'a', 'different')).toBe('different');
  });
});
