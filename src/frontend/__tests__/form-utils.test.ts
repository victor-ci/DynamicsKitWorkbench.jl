import { describe, expect, it } from 'vitest';
import {
  nonNegativeIntegerInputValue,
  optionalNumberInputValue,
  parseOptionalNumber,
  parseOptionalNonNegativeInteger,
  parseOptionalPositiveInteger,
  parseOptionalPositiveNumber,
  positiveIntegerInputValue,
  positiveNumberInputValue,
} from '../form-utils';

describe('form-utils', () => {
  it('hydrates positive integer inputs from valid defaults', () => {
    expect(positiveIntegerInputValue(8)).toBe('8');
    expect(positiveIntegerInputValue('16')).toBe('16');
    expect(positiveIntegerInputValue(' 32 ')).toBe('32');
    expect(positiveIntegerInputValue(4.0)).toBe('4');
  });

  it('hydrates invalid or empty positive integer defaults as blank', () => {
    expect(positiveIntegerInputValue(undefined)).toBe('');
    expect(positiveIntegerInputValue(null)).toBe('');
    expect(positiveIntegerInputValue('')).toBe('');
    expect(positiveIntegerInputValue(' ')).toBe('');
    expect(positiveIntegerInputValue('abc')).toBe('');
    expect(positiveIntegerInputValue(Number.NaN)).toBe('');
    expect(positiveIntegerInputValue(Number.POSITIVE_INFINITY)).toBe('');
    expect(positiveIntegerInputValue(0)).toBe('');
    expect(positiveIntegerInputValue(-1)).toBe('');
    expect(positiveIntegerInputValue(2.5)).toBe('');
  });

  it('serializes optional positive integer inputs safely', () => {
    expect(parseOptionalPositiveInteger('')).toBeUndefined();
    expect(parseOptionalPositiveInteger(' ')).toBeUndefined();
    expect(parseOptionalPositiveInteger('abc')).toBeUndefined();
    expect(parseOptionalPositiveInteger('Infinity')).toBeUndefined();
    expect(parseOptionalPositiveInteger(Number.NaN)).toBeUndefined();
    expect(parseOptionalPositiveInteger(0)).toBeUndefined();
    expect(parseOptionalPositiveInteger(-3)).toBeUndefined();
    expect(parseOptionalPositiveInteger('4.5')).toBeUndefined();
    expect(parseOptionalPositiveInteger('10')).toBe(10);
    expect(parseOptionalPositiveInteger(12)).toBe(12);
  });

  it('serializes optional non-negative integer inputs safely', () => {
    expect(parseOptionalNonNegativeInteger('')).toBeUndefined();
    expect(parseOptionalNonNegativeInteger('abc')).toBeUndefined();
    expect(parseOptionalNonNegativeInteger(-1)).toBeUndefined();
    expect(parseOptionalNonNegativeInteger('4.5')).toBeUndefined();
    expect(parseOptionalNonNegativeInteger(0)).toBe(0);
    expect(parseOptionalNonNegativeInteger('7')).toBe(7);
    expect(nonNegativeIntegerInputValue(0)).toBe('0');
    expect(nonNegativeIntegerInputValue(-1)).toBe('');
  });

  it('serializes optional positive floating-point inputs safely', () => {
    expect(parseOptionalPositiveNumber('')).toBeUndefined();
    expect(parseOptionalPositiveNumber('abc')).toBeUndefined();
    expect(parseOptionalPositiveNumber('Infinity')).toBeUndefined();
    expect(parseOptionalPositiveNumber(0)).toBeUndefined();
    expect(parseOptionalPositiveNumber(-3)).toBeUndefined();
    expect(parseOptionalPositiveNumber('4.5')).toBe(4.5);
    expect(parseOptionalPositiveNumber(12)).toBe(12);
    expect(positiveNumberInputValue(' 500.5 ')).toBe('500.5');
    expect(positiveNumberInputValue(-1)).toBe('');
  });

  it('serializes optional signed floating-point inputs safely', () => {
    expect(parseOptionalNumber('')).toBeUndefined();
    expect(parseOptionalNumber('abc')).toBeUndefined();
    expect(parseOptionalNumber('Infinity')).toBeUndefined();
    expect(parseOptionalNumber('-0.6')).toBe(-0.6);
    expect(parseOptionalNumber(' 1.0 ')).toBe(1);
    expect(optionalNumberInputValue(-0.25)).toBe('-0.25');
    expect(optionalNumberInputValue(undefined)).toBe('');
  });
});
