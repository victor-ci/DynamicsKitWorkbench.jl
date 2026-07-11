import { describe, expect, it } from 'vitest';
import { resolvePhasePortraitSkeletonSeed } from '../derived-analysis-utils';

describe('resolvePhasePortraitSkeletonSeed', () => {
  it('keeps the preferred bifurcation parameter when it is present and finite', () => {
    expect(resolvePhasePortraitSkeletonSeed('beta', { beta: 120, V1: 0.75 })).toEqual({
      bifurcationParam: 'beta',
      fixedValue: 120,
    });
  });

  it('falls back to the first finite parameter when the preferred one is missing', () => {
    expect(resolvePhasePortraitSkeletonSeed('missing', { V1: 0.75, beta: 120 })).toEqual({
      bifurcationParam: 'V1',
      fixedValue: 0.75,
    });
  });

  it('returns null when no finite parameter values are available', () => {
    expect(resolvePhasePortraitSkeletonSeed('beta', { beta: NaN, V1: undefined })).toBeNull();
  });
});
