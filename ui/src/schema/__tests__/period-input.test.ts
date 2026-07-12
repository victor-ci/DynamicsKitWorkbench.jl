import { describe, expect, it } from 'vitest';
import { expandIntRanges, MAX_RANGE_SPAN } from '../period-input';

describe('expandIntRanges', () => {
  it('passes plain lists through untouched', () => {
    expect(expandIntRanges('1, 2, 3')).toBe('1, 2, 3');
    expect(expandIntRanges('')).toBe('');
  });

  it('expands simple and spaced ranges', () => {
    expect(expandIntRanges('1-4')).toBe('1, 2, 3, 4');
    expect(expandIntRanges('1 - 4')).toBe('1, 2, 3, 4');
    expect(expandIntRanges('1-16')!.split(', ')).toHaveLength(16);
  });

  it('mixes ranges with plain values', () => {
    expect(expandIntRanges('1-4,6,8,10-12')).toBe('1, 2, 3, 4, 6, 8, 10, 11, 12');
  });

  it('normalizes descending ranges', () => {
    expect(expandIntRanges('4-1')).toBe('1, 2, 3, 4');
  });

  it('rejects malformed and oversized ranges', () => {
    expect(expandIntRanges('1-')).toBeNull();
    expect(expandIntRanges('-4')).toBeNull();
    expect(expandIntRanges('1-4-8')).toBeNull();
    expect(expandIntRanges('1.5-3')).toBeNull();
    expect(expandIntRanges(`1-${MAX_RANGE_SPAN + 10}`)).toBeNull();
  });

  it('leaves non-range garbage for the downstream parser', () => {
    // "9.10" carries no hyphen: the input passes through untouched so
    // csv_int validation flags it.
    expect(expandIntRanges('1,2,9.10,11')).toBe('1,2,9.10,11');
    // With a range present, non-range parts ride along for the parser.
    expect(expandIntRanges('1-3,9.10')).toBe('1, 2, 3, 9.10');
  });
});
