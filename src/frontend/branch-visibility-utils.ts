export interface BranchLike {
  id?: string;
  parentBranchId?: string | null;
}

export function branchChildMap(branches: BranchLike[] = []): Record<string, string[]> {
  const children: Record<string, string[]> = {};
  branches.forEach((branch) => {
    if (!branch.id || !branch.parentBranchId) return;
    (children[branch.parentBranchId] ||= []).push(branch.id);
  });
  return children;
}

export function branchFamilyIds(branchId: string, branches: BranchLike[] = []): string[] {
  const children = branchChildMap(branches);
  const ids = new Set<string>();
  const visit = (id: string) => {
    if (!id || ids.has(id)) return;
    ids.add(id);
    (children[id] || []).forEach(visit);
  };
  visit(branchId);
  return Array.from(ids);
}

export function pruneBranchVisibilityState<T>(
  hidden: Record<string, T> = {},
  branches: BranchLike[] = [],
): Record<string, T> {
  const validBranchIds = new Set(branches.map((branch) => branch.id).filter(Boolean));
  return Object.fromEntries(Object.entries(hidden).filter(([branchId]) => validBranchIds.has(branchId)));
}
