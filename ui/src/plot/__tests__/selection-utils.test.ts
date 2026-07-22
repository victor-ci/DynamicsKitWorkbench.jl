import { describe, expect, it } from 'vitest';
import { adoptPlotlySelection, clickSelection, extentSelection, numericExtent, rangeSelection } from '../selection-utils';

describe('selection-utils', () => {
  it('computes numeric extents while ignoring invalid values', () => {
    expect(numericExtent([3, '2', NaN, null, undefined, -1])).toEqual({ min: -1, max: 3 });
    expect(numericExtent([null, '', ' ', 5])).toEqual({ min: 5, max: 5 });
    expect(numericExtent([NaN, undefined], 10, 20)).toEqual({ min: 10, max: 20 });
    expect(numericExtent([null, '', ' '], 10, 20)).toEqual({ min: 10, max: 20 });
  });
  it('normalizes rectangular plot selections', () => {
    expect(rangeSelection([5, 2], [9, -1])).toEqual({ xMin: 2, xMax: 5, yMin: -1, yMax: 9 });
    expect(rangeSelection([1, 2], null)).toEqual({ xMin: 1, xMax: 2, yMin: -Infinity, yMax: Infinity });
    expect(rangeSelection([1, 2], ['', null])).toEqual({ xMin: 1, xMax: 2, yMin: -Infinity, yMax: Infinity });
    expect(rangeSelection([1])).toBeNull();
    expect(rangeSelection([null, 2])).toBeNull();
  });

  it('builds extent selections from selected or lasso points', () => {
    expect(extentSelection([4, 1, 2], [10, -2, Number.NaN])).toEqual({ xMin: 1, xMax: 4, yMin: -2, yMax: 10 });
    expect(extentSelection([4, 1, 2])).toEqual({ xMin: 1, xMax: 4, yMin: -Infinity, yMax: Infinity });
  });

  it('builds click selections with finite and non-finite y values', () => {
    expect(clickSelection(10, 5, 0.4)).toEqual({ xMin: 9.8, xMax: 10.2, yMin: 4, yMax: 6 });
    expect(clickSelection(10, Number.NaN, 0.4)).toEqual({ xMin: 9.8, xMax: 10.2, yMin: -Infinity, yMax: Infinity });
    expect(clickSelection(Number.NaN, 5, 0.4)).toBeNull();
    expect(clickSelection('', 5, 0.4)).toBeNull();
    expect(clickSelection('10', '5', '')).toEqual({ xMin: 9.99, xMax: 10.01, yMin: 4, yMax: 6 });
  });

  describe('adoptPlotlySelection (plot-first box selection)', () => {
    it('adopts a full box from a native plotly_selected event with no mode armed', () => {
      expect(adoptPlotlySelection({ range: { x: [1, 3], y: [-2, 4] } }, false)).toEqual({
        xMin: 1,
        xMax: 3,
        yMin: -2,
        yMax: 4,
      });
    });

    it('discards the y bound when the Range mode is armed (x-only stage)', () => {
      expect(adoptPlotlySelection({ range: { x: [1, 3], y: [-2, 4] } }, true)).toEqual({
        xMin: 1,
        xMax: 3,
        yMin: -Infinity,
        yMax: Infinity,
      });
    });

    it('returns null for events without a usable box range (e.g. a lasso selection)', () => {
      expect(adoptPlotlySelection(undefined, false)).toBeNull();
      expect(adoptPlotlySelection({}, false)).toBeNull();
      expect(adoptPlotlySelection({ range: {} }, false)).toBeNull();
      expect(adoptPlotlySelection({ range: { y: [-2, 4] } }, false)).toBeNull();
    });
  });
});
