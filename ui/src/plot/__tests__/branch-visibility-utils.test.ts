import { describe, expect, it } from 'vitest';
import { branchChildMap, branchFamilyIds, pruneBranchVisibilityState } from '../branch-visibility-utils';

describe('branch-visibility-utils', () => {
  const branches = [
    { id: 'root' },
    { id: 'child-a', parentBranchId: 'root' },
    { id: 'child-b', parentBranchId: 'root' },
    { id: 'grandchild', parentBranchId: 'child-a' },
    { id: 'other' },
  ];

  it('builds child maps and recursively collects branch families', () => {
    expect(branchChildMap(branches)).toEqual({
      root: ['child-a', 'child-b'],
      'child-a': ['grandchild'],
    });
    expect(branchFamilyIds('root', branches)).toEqual(['root', 'child-a', 'grandchild', 'child-b']);
    expect(branchFamilyIds('other', branches)).toEqual(['other']);
  });

  it('prunes stale hidden branch state', () => {
    expect(pruneBranchVisibilityState({ root: true, stale: true }, branches)).toEqual({ root: true });
  });
});
