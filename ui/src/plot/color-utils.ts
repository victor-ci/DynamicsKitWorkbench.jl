export const branchColorPalette = [
  '#2563eb', '#dc2626', '#16a34a', '#9333ea', '#ea580c', '#0891b2', '#db2777', '#65a30d',
  '#7c3aed', '#d97706', '#059669', '#e11d48', '#0284c7', '#ca8a04', '#4f46e5', '#be123c',
  '#0d9488', '#a21caf', '#1d4ed8', '#b45309', '#15803d', '#c026d3', '#0369a1', '#b91c1c',
  '#047857', '#6d28d9', '#c2410c', '#0e7490', '#a16207', '#be185d', '#4338ca', '#166534',
];

// Color reserved for period 0 / chaotic / non-converged cells in periodicity
// heatmaps and period-coded scatter clouds.
export const chaoticColor = '#111827';

// Color used when a period exceeds the number of distinct palette entries, so
// high periods read as "off the scale" instead of silently colliding with a
// low period via modular wrap-around. Grey deliberately contrasts the vivid
// period hues below.
export const periodOverflowColor = '#94a3b8';

// 16 perceptually distinct hues for periods 1..16 in periodicity heatmaps.
// Period 0/chaotic uses `chaoticColor`; periods beyond this palette use
// `periodOverflowColor` rather than wrapping (see periodHeatmapColor).
export const periodHeatmapPalette = [
  '#2563eb', '#16a34a', '#f59e0b', '#dc2626', '#7c3aed', '#0891b2',
  '#db2777', '#84cc16', '#f97316', '#14b8a6', '#a855f7', '#ef4444',
  '#22d3ee', '#eab308', '#ec4899', '#10b981',
];

// Map a period value to its heatmap color without modular collisions:
//   p <= 0  → chaotic color
//   1..N    → distinct palette entry (N = periodHeatmapPalette.length)
//   p > N   → overflow grey
export function periodHeatmapColor(period: unknown): string {
  const value = Math.floor(Number(period));
  if (!Number.isFinite(value) || value <= 0) return chaoticColor;
  if (value <= periodHeatmapPalette.length) return periodHeatmapPalette[value - 1];
  return periodOverflowColor;
}

export interface PaletteRegistry {
  values: Record<string, string>;
  __nextIndex: number;
}

export function createPaletteRegistry(): PaletteRegistry {
  return { values: {}, __nextIndex: 0 };
}

export function categoricalColor(value: unknown, paletteValues: PaletteRegistry): string {
  const key = String(value ?? 'none');
  const existing = paletteValues.values[key];
  if (existing) return existing;
  const nextIndex = paletteValues.__nextIndex;
  const color = branchColorPalette[nextIndex % branchColorPalette.length];
  paletteValues.values[key] = color;
  paletteValues.__nextIndex = nextIndex + 1;
  return color;
}

export function periodColor(value: unknown, fallbackIndex = 0): string {
  const period = Math.max(1, Math.floor(Number(value) || Number(fallbackIndex) || 1));
  if (period > branchColorPalette.length) return periodOverflowColor;
  return branchColorPalette[period - 1];
}

export function legendValueLabel(kind: string, value: unknown): string {
  if (kind === 'branchId') return `branch ${String(value || '').slice(0, 8)}`;
  if (kind === 'familyId') return String(value || 'family').replace(/^family-/, 'Family ');
  if (kind === 'basinId') return String(value || 'basin').startsWith('seed:')
    ? String(value).replace(/^seed:/, 'Seed basin ')
    : String(value || 'basin');
  if (kind === 'generation') return `generation ${value ?? 0}`;
  if (kind === 'regime') return `regime ${value ?? 0}`;
  if (kind === 'phase') return `phase ${value ?? 0}`;
  if (kind === 'source') return String(value || 'source');
  if (kind === 'period') return `P${value ?? '?'}`;
  if (kind === 'stability') return String(value || 'stability');
  return String(value ?? 'series');
}
