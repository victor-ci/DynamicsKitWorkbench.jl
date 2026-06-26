import { describe, expect, it } from 'vitest';
import {
  isRefinementPreviewSpecialCaseKey,
  isSchemaRunConfigSpecialCaseKey,
  isSpecialCaseKey,
  SPECIAL_CASE_KEYS,
  SPECIAL_CASE_KEY_GROUPS,
} from '../special-case-keys';

describe('special-case-keys', () => {
  it('documents the exact special-case key set called out by B7.3', () => {
    expect(SPECIAL_CASE_KEY_GROUPS.schemaRunConfig).toEqual([
      'bifurcationParam',
      'linkedBifurcationParams',
      'mapAParam',
      'mapBParam',
      'mapALinkedParams',
      'mapBLinkedParams',
      'mapSeedMode',
    ]);
    expect(SPECIAL_CASE_KEY_GROUPS.refinementPreview).toEqual([
      'discoverMissingPeriods',
      'extendExistingOnly',
    ]);
    expect(SPECIAL_CASE_KEYS).toEqual([
      'bifurcationParam',
      'linkedBifurcationParams',
      'mapAParam',
      'mapBParam',
      'mapALinkedParams',
      'mapBLinkedParams',
      'mapSeedMode',
      'discoverMissingPeriods',
      'extendExistingOnly',
    ]);
  });

  it('exposes helpers for schema-run-config and refinement-preview special cases', () => {
    expect(isSchemaRunConfigSpecialCaseKey('mapSeedMode')).toBe(true);
    expect(isSchemaRunConfigSpecialCaseKey('discoverMissingPeriods')).toBe(false);
    expect(isRefinementPreviewSpecialCaseKey('extendExistingOnly')).toBe(true);
    expect(isRefinementPreviewSpecialCaseKey('mapAParam')).toBe(false);
    expect(isSpecialCaseKey('bifurcationParam')).toBe(true);
    expect(isSpecialCaseKey('not-real')).toBe(false);
  });
});
