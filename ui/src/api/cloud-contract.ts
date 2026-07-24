export const CLOUD_LOD_DEFAULT_TARGET = 50_000
export const CLOUD_LOD_MIN_TARGET = 1_000
export const CLOUD_LOD_MAX_TARGET = 600_000

export function clampCloudTarget(target: number): number {
  const rounded = Number.isFinite(target) ? Math.round(target) : CLOUD_LOD_DEFAULT_TARGET
  return Math.min(CLOUD_LOD_MAX_TARGET, Math.max(CLOUD_LOD_MIN_TARGET, rounded))
}
