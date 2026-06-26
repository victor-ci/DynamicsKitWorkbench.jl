export interface ResolvedPhasePortraitSkeletonSeed {
  bifurcationParam: string;
  fixedValue: number;
}

export function resolvePhasePortraitSkeletonSeed(
  preferredParam: unknown,
  params: Record<string, unknown>,
): ResolvedPhasePortraitSkeletonSeed | null {
  const preferredKey = String(preferredParam ?? '');
  let fallback: ResolvedPhasePortraitSkeletonSeed | null = null;
  for (const [key, rawValue] of Object.entries(params || {})) {
    const fixedValue = Number(rawValue);
    if (!key || !Number.isFinite(fixedValue)) continue;
    const candidate = { bifurcationParam: key, fixedValue };
    if (key === preferredKey) return candidate;
    if (!fallback) fallback = candidate;
  }
  return fallback;
}
