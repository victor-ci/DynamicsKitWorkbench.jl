export type PlotExportFormat = 'png' | 'svg' | 'pdf';
export type PlotExportTheme = 'auto' | 'light' | 'dark';
export type ResolvedPlotTheme = 'light' | 'dark';
export type PlotStylePreset = 'screen' | 'paper_color' | 'paper_grayscale' | 'paper_filled';
export type ExponentFormat = 'auto' | 'none' | 'e' | 'E' | 'power' | 'SI' | 'B';
export type ShowExponentMode = 'auto' | 'all' | 'first' | 'last' | 'none';
export type PlotLegendLayer = 'current' | 'preview' | 'reference';

export interface PlotLabelDefaults {
  title: string;
  x: string;
  y: string;
  z?: string;
  colorbar?: string;
}

export interface PlotLabelOverrides {
  showTitle: boolean;
  titleOverride?: string;
  xOverride?: string;
  yOverride?: string;
  zOverride?: string;
  colorbarOverride?: string;
}

export interface ResolvedPlotLabels {
  title: string;
  x: string;
  y: string;
  z: string;
  colorbar: string;
}

export interface PlotExportSettingsInput {
  format?: string;
  theme?: string;
  width?: unknown;
  height?: unknown;
  scale?: unknown;
}

export interface PlotExportSettings {
  format: PlotExportFormat;
  theme: ResolvedPlotTheme;
  width: number;
  height: number;
  scale: number;
}

export interface PlotPresentationSettingsInput {
  fontFamily?: unknown;
  titleFontSize?: unknown;
  axisTitleFontSize?: unknown;
  tickFontSize?: unknown;
  legendFontSize?: unknown;
  colorbarFontSize?: unknown;
  xTickFormat?: unknown;
  yTickFormat?: unknown;
  zTickFormat?: unknown;
  colorbarTickFormat?: unknown;
  exponentFormat?: unknown;
  showExponent?: unknown;
  showLegend?: unknown;
  legendTitle?: unknown;
  legendLabelOverrides?: unknown;
  stylePreset?: unknown;
}

export interface PlotPresentationSettings {
  fontFamily: string;
  titleFontSize: number;
  axisTitleFontSize: number;
  tickFontSize: number;
  legendFontSize: number;
  colorbarFontSize: number;
  xTickFormat: string;
  yTickFormat: string;
  zTickFormat: string;
  colorbarTickFormat: string;
  exponentFormat: ExponentFormat;
  showExponent: ShowExponentMode;
  showLegend: boolean;
  legendTitle: string;
  legendLabelOverrides: Record<string, string>;
  stylePreset: PlotStylePreset;
}

export interface BranchLegendLabelOptions {
  layer: PlotLegendLayer;
  period: number;
  stability: string;
  colorBy?: string;
  colorLabel?: string;
  stabilityOnly?: boolean;
}

type Dictionary = Record<string, unknown>;

const DEFAULT_FONT_FAMILY = 'Inter, ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
const PAPER_COLOR_PALETTE = ['#0072B2', '#D55E00', '#009E73', '#CC79A7', '#E69F00', '#56B4E9', '#000000', '#F0E442'];
const PAPER_GRAYSCALE_PALETTE = ['#111827', '#374151', '#6b7280', '#9ca3af', '#d1d5db'];
const PAPER_GRAYSCALE_DASHES = ['solid', 'dash', 'dot', 'longdash', 'dashdot'];
const PAPER_GRAYSCALE_SYMBOLS = ['circle', 'square', 'diamond', 'triangle-up', 'cross', 'x'];
const PAPER_INK_COLOR = '#111827';
const PAPER_FILLED_CATEGORICAL_PALETTE = [
  '#fff3b0', '#b7e4c7', '#9ad1d4', '#a9def9', '#d0bdf4', '#f7b267',
  '#f79d84', '#f4845f', '#f25c54', '#84a59d', '#90be6d', '#6d597a',
];
const PAPER_FILLED_OVERFLOW_COLOR = '#6b7280';
const PAPER_FILLED_COLORBAR_OUTLINE_WIDTH = 1;
const PAPER_FILLED_COLORBAR_TICK_LENGTH = 4;
const PAPER_FILLED_BOUNDARY_WIDTH = 1.15;
const PAPER_FILLED_ZERO_CONTOUR_WIDTH = 2.4;
const PAPER_FILLED_LYAPUNOV_COLORSCALE = [
  [0.0, '#12355b'],
  [0.16, '#2f6690'],
  [0.32, '#6fa3c8'],
  [0.48, '#d9e7f5'],
  [0.5, '#ffffff'],
  [0.52, '#fff3e6'],
  [0.68, '#f7b267'],
  [0.84, '#f4845f'],
  [1.0, '#d1495b'],
];
const GRAYSCALE_COLORSCALE = [
  [0, '#111827'],
  [0.2, '#374151'],
  [0.4, '#6b7280'],
  [0.7, '#9ca3af'],
  [1, '#f3f4f6'],
];

type PaperFilledRole = 'period' | 'categorical' | 'lyapunov' | 'period-boundaries' | 'zero-contour' | '';

function trimOverride(value: unknown): string {
  return String(value ?? '').trim();
}

export function defaultBruteForceLegendLabel(): string {
  return 'Brute-force sweep';
}

export function defaultBranchLegendLabel(options: BranchLegendLabelOptions): string {
  const period = Number.isFinite(options.period) ? Math.max(1, Math.round(options.period)) : 1;
  const stability = trimOverride(options.stability || 'stable').toLowerCase() || 'stable';
  if (options.stabilityOnly) {
    return stability === 'unstable' ? 'Unstable branches' : 'Stable branches';
  }
  const layerPrefix = options.layer === 'preview'
    ? 'Preview '
    : options.layer === 'reference'
      ? 'Reference '
      : '';
  const base = `${layerPrefix}P${period} ${stability}`;
  const colorBy = trimOverride(options.colorBy).toLowerCase();
  const colorLabel = trimOverride(options.colorLabel);
  if (!colorLabel || colorBy === 'period' || colorBy === 'stability') return base;
  return `${base} · ${colorLabel}`;
}

function positiveFiniteNumber(value: unknown, fallback: number, minimum: number, maximum: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(maximum, Math.max(minimum, parsed));
}

function positiveFiniteInteger(value: unknown, fallback: number, minimum: number, maximum: number): number {
  return Math.round(positiveFiniteNumber(value, fallback, minimum, maximum));
}

function clonePlotValueFallback(value: unknown, seen: WeakMap<object, unknown>): unknown {
  if (Array.isArray(value)) {
    if (seen.has(value)) return seen.get(value);
    const cloned: unknown[] = [];
    seen.set(value, cloned);
    value.forEach((entry) => {
      cloned.push(clonePlotValueFallback(entry, seen));
    });
    return cloned;
  }
  if (!value || typeof value !== 'object') return value;
  if (value instanceof Date) return new Date(value.getTime());
  if (value instanceof RegExp) return new RegExp(value);
  if (seen.has(value)) return seen.get(value);
  const cloned: Dictionary = {};
  seen.set(value, cloned);
  Object.keys(value).forEach((key) => {
    cloned[key] = clonePlotValueFallback((value as Dictionary)[key], seen);
  });
  return cloned;
}

export function clonePlotValue<T>(value: T): T {
  if (typeof globalThis.structuredClone === 'function') {
    return globalThis.structuredClone(value);
  }
  return clonePlotValueFallback(value, new WeakMap<object, unknown>()) as T;
}

function clonePlain<T>(value: T): T {
  return clonePlotValue(value);
}

function cloneObjectShallow(value: unknown): Dictionary | null {
  const dict = asDict(value);
  return dict ? { ...dict } : null;
}

function clonePresentationValue<T>(value: T): T {
  return clonePlotValue(value);
}

export function cloneTraceShell(traceValue: unknown): Dictionary | null {
  const trace = cloneObjectShallow(traceValue);
  if (!trace) return null;
  const line = cloneObjectShallow(trace.line);
  if (line) trace.line = line;
  const marker = cloneObjectShallow(trace.marker);
  if (marker) {
    const markerLine = cloneObjectShallow(marker.line);
    if (markerLine) marker.line = markerLine;
    const markerColorbar = cloneObjectShallow(marker.colorbar);
    if (markerColorbar) marker.colorbar = markerColorbar;
    if (Array.isArray(marker.colorscale)) marker.colorscale = clonePresentationValue(marker.colorscale);
    const markerHoverlabel = cloneObjectShallow(marker.hoverlabel);
    if (markerHoverlabel) marker.hoverlabel = markerHoverlabel;
    trace.marker = marker;
  }
  if (Array.isArray(trace.colorscale)) trace.colorscale = clonePresentationValue(trace.colorscale);
  const colorbar = cloneObjectShallow(trace.colorbar);
  if (colorbar) trace.colorbar = colorbar;
  const contours = cloneObjectShallow(trace.contours);
  if (contours) trace.contours = contours;
  const hoverlabel = cloneObjectShallow(trace.hoverlabel);
  if (hoverlabel) trace.hoverlabel = hoverlabel;
  if (Array.isArray(trace.transforms)) trace.transforms = clonePresentationValue(trace.transforms);
  if (trace.meta && typeof trace.meta === 'object') trace.meta = clonePresentationValue(trace.meta);
  return trace;
}

function cloneTraceForPresentation(traceValue: unknown): Dictionary | null {
  return cloneTraceShell(traceValue);
}

function cloneAxisForPresentation(axisValue: unknown): Dictionary | null {
  const axis = cloneObjectShallow(axisValue);
  if (!axis) return null;
  const title = cloneObjectShallow(axis.title);
  if (title) axis.title = title;
  const titleFont = title ? cloneObjectShallow(title.font) : null;
  if (titleFont && title) title.font = titleFont;
  const tickfont = cloneObjectShallow(axis.tickfont);
  if (tickfont) axis.tickfont = tickfont;
  return axis;
}

function cloneLayoutForPresentation(layoutInput: Dictionary): Dictionary {
  const layout = { ...layoutInput };
  const font = cloneObjectShallow(layout.font);
  if (font) layout.font = font;
  const title = cloneObjectShallow(layout.title);
  if (title) layout.title = title;
  const legend = cloneObjectShallow(layout.legend);
  if (legend) {
    const legendFont = cloneObjectShallow(legend.font);
    if (legendFont) legend.font = legendFont;
    const legendTitle = cloneObjectShallow(legend.title);
    if (legendTitle) legend.title = legendTitle;
    layout.legend = legend;
  }
  Object.keys(layout)
    .filter((key) => /^xaxis\d*$/.test(key) || /^yaxis\d*$/.test(key))
    .forEach((key) => {
      const axis = cloneAxisForPresentation(layout[key]);
      if (axis) layout[key] = axis;
    });
  const scene = cloneObjectShallow(layout.scene);
  if (scene) {
    const xaxis = cloneAxisForPresentation(scene.xaxis);
    if (xaxis) scene.xaxis = xaxis;
    const yaxis = cloneAxisForPresentation(scene.yaxis);
    if (yaxis) scene.yaxis = yaxis;
    const zaxis = cloneAxisForPresentation(scene.zaxis);
    if (zaxis) scene.zaxis = zaxis;
    layout.scene = scene;
  }
  return layout;
}

function asDict(value: unknown): Dictionary | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  return value as Dictionary;
}

function coerceTitleObject(title: unknown, fallbackText = ''): Dictionary {
  if (typeof title === 'string') return { text: title };
  const dict = asDict(title);
  if (dict) return { ...dict, text: String(dict.text ?? fallbackText) };
  return { text: fallbackText };
}

function themedPlotColors(theme: ResolvedPlotTheme) {
  return theme === 'light'
    ? {
      paper: '#ffffff',
      plot: '#ffffff',
      font: '#0f172a',
      grid: 'rgba(15, 23, 42, 0.12)',
      gridStrong: 'rgba(15, 23, 42, 0.2)',
      spike: 'rgba(15, 23, 42, 0.5)',
      legendBg: 'rgba(255, 255, 255, 0.96)',
      legendBorder: 'rgba(15, 23, 42, 0.18)',
    }
    : {
      paper: '#020617',
      plot: '#020617',
      font: '#e2e8f0',
      grid: 'rgba(148, 163, 184, 0.10)',
      gridStrong: 'rgba(148, 163, 184, 0.18)',
      spike: 'rgba(148, 163, 184, 0.7)',
      legendBg: 'rgba(15, 23, 42, 0.92)',
      legendBorder: 'rgba(148, 163, 184, 0.28)',
    };
}

function applyAxisTheme(axis: unknown, colors: ReturnType<typeof themedPlotColors>): void {
  const axisDict = asDict(axis);
  if (!axisDict) return;
  axisDict.gridcolor = colors.grid;
  if ('spikecolor' in axisDict || axisDict.showspikes) axisDict.spikecolor = colors.spike;
}

function styleIndexForTrace(trace: Dictionary, index: number, seen: Map<string, number>) {
  const key = String(trace.legendgroup ?? trace.name ?? `trace-${index}`);
  if (!seen.has(key)) seen.set(key, seen.size);
  return seen.get(key) ?? 0;
}

function replaceTraceName(name: unknown, overrides: Record<string, string>): string {
  const text = String(name ?? '');
  return overrides[text] ?? text;
}

function applyTraceColor(target: Dictionary | null, color: string): void {
  if (!target) return;
  if (Array.isArray(target.color)) {
    target.color = (target.color as unknown[]).map(() => color);
    return;
  }
  if (typeof target.color === 'string' || target.color === undefined) {
    target.color = color;
  }
}

function paperFilledRoleFromTrace(trace: Dictionary): PaperFilledRole {
  const meta = asDict(trace.meta);
  const raw = String(meta?.paperFilledRole ?? trace._paperFilledRole ?? '');
  if ('_paperFilledRole' in trace) delete trace._paperFilledRole;
  if (['period', 'categorical', 'lyapunov', 'period-boundaries', 'zero-contour'].includes(raw)) {
    return raw as PaperFilledRole;
  }
  return '';
}

function buildFilledCategoricalColorscale(maxCategory: number): [number, string][] {
  const upperCategory = Math.max(0, Math.floor(Number(maxCategory) || 0));
  const visibleCategories = Math.min(upperCategory, PAPER_FILLED_CATEGORICAL_PALETTE.length);
  const stops: [number, string][] = [];
  for (let value = 0; value <= visibleCategories; value += 1) {
    const color = value === 0
      ? '#ffffff'
      : PAPER_FILLED_CATEGORICAL_PALETTE[value - 1];
    const lower = value / (upperCategory + 1 || 1);
    const upper = (value + 1) / (upperCategory + 1 || 1);
    stops.push([lower, color], [upper, color]);
  }
  if (upperCategory > visibleCategories) {
    const lower = (visibleCategories + 1) / (upperCategory + 1);
    stops.push([lower, PAPER_FILLED_OVERFLOW_COLOR], [1, PAPER_FILLED_OVERFLOW_COLOR]);
  }
  return stops;
}

function applyPaperFilledColorbar(colorbar: Dictionary | null, role: PaperFilledRole): void {
  if (!colorbar) return;
  colorbar.outlinewidth = PAPER_FILLED_COLORBAR_OUTLINE_WIDTH;
  colorbar.outlinecolor = PAPER_INK_COLOR;
  colorbar.tickcolor = PAPER_INK_COLOR;
  colorbar.ticks = 'outside';
  colorbar.ticklen = PAPER_FILLED_COLORBAR_TICK_LENGTH;
  if (role !== 'period' || !Array.isArray(colorbar.ticktext)) return;
  colorbar.ticktext = (colorbar.ticktext as unknown[]).map((value, index) => {
    if (index === 0) return value;
    const period = Number(value);
    return Number.isFinite(period) && period > 0 ? `P${Math.round(period)}` : value;
  });
}

function applyColorscale(target: Dictionary | null, preset: PlotStylePreset, role: PaperFilledRole): void {
  if (!target) return;
  if (preset === 'paper_grayscale') {
    target.colorscale = GRAYSCALE_COLORSCALE;
  } else if (preset === 'paper_filled') {
    if (role === 'lyapunov') {
      target.colorscale = PAPER_FILLED_LYAPUNOV_COLORSCALE;
      return;
    }
    if (role === 'period' || role === 'categorical') {
      const maxCategory = Math.max(0, Math.floor(Number(target.zmax ?? target.cmax ?? 0.5) - 0.5));
      target.colorscale = buildFilledCategoricalColorscale(maxCategory);
    }
  } else if (preset === 'paper_color' && target.colorscale) {
    target.colorscale = 'Cividis';
  }
}

function applyStylePresetToTrace(trace: Dictionary, stylePreset: PlotStylePreset, styleIndex: number): void {
  if (stylePreset === 'screen') return;
  const line = asDict(trace.line);
  const marker = asDict(trace.marker);
  const colorbar = asDict(trace.colorbar);
  const markerLine = marker ? asDict(marker.line) : null;
  const paperFilledRole = paperFilledRoleFromTrace(trace);

  if (typeof trace.colorscale !== 'undefined') applyColorscale(trace, stylePreset, paperFilledRole);
  if (colorbar && typeof colorbar.title !== 'undefined') colorbar.title = coerceTitleObject(colorbar.title);
  if (stylePreset === 'paper_filled') applyPaperFilledColorbar(colorbar, paperFilledRole);

  if (paperFilledRole === 'period-boundaries' && line) {
    line.color = PAPER_INK_COLOR;
    line.width = Math.max(PAPER_FILLED_BOUNDARY_WIDTH, Number(line.width) || 0);
  }
  if (paperFilledRole === 'zero-contour' && line) {
    line.color = PAPER_INK_COLOR;
    line.width = Math.max(PAPER_FILLED_ZERO_CONTOUR_WIDTH, Number(line.width) || 0);
  }

  if (paperFilledRole === 'period-boundaries' || paperFilledRole === 'zero-contour') return;

  const paletteColor = stylePreset === 'paper_color' || stylePreset === 'paper_filled'
    ? PAPER_COLOR_PALETTE[styleIndex % PAPER_COLOR_PALETTE.length]
    : PAPER_GRAYSCALE_PALETTE[styleIndex % PAPER_GRAYSCALE_PALETTE.length];

  if (line) {
    if (typeof line.color === 'string' || line.color === undefined) line.color = paletteColor;
    if (stylePreset === 'paper_grayscale' && (!line.dash || line.dash === 'solid')) {
      line.dash = PAPER_GRAYSCALE_DASHES[styleIndex % PAPER_GRAYSCALE_DASHES.length];
    }
  }
  if (marker) {
    if (typeof marker.colorscale !== 'undefined') {
      applyColorscale(marker, stylePreset, paperFilledRole);
    } else {
      applyTraceColor(marker, paletteColor);
    }
    if (markerLine && (typeof markerLine.color === 'string' || markerLine.color === undefined)) {
      markerLine.color = stylePreset === 'paper_grayscale' ? PAPER_INK_COLOR : paletteColor;
    }
    if (stylePreset === 'paper_grayscale' && (!marker.symbol || marker.symbol === 'circle')) {
      marker.symbol = PAPER_GRAYSCALE_SYMBOLS[styleIndex % PAPER_GRAYSCALE_SYMBOLS.length];
    }
  }
}

function applyAxisTypography(axis: unknown, titleFontSize: number, tickFontSize: number, fontFamily: string, tickFormat: string, exponentFormat: ExponentFormat, showExponent: ShowExponentMode): void {
  const axisDict = asDict(axis);
  if (!axisDict) return;
  const title = coerceTitleObject(axisDict.title);
  const titleFont = asDict(title.font) || {};
  axisDict.title = {
    ...title,
    font: {
      ...titleFont,
      family: fontFamily,
      size: titleFontSize,
    },
  };
  axisDict.tickfont = {
    ...(asDict(axisDict.tickfont) || {}),
    family: fontFamily,
    size: tickFontSize,
  };
  if (tickFormat) axisDict.tickformat = tickFormat;
  if (exponentFormat !== 'auto') axisDict.exponentformat = exponentFormat;
  if (showExponent !== 'auto') axisDict.showexponent = showExponent;
}

function applyColorbarTypography(colorbarLike: unknown, settings: PlotPresentationSettings): void {
  const colorbar = asDict(colorbarLike);
  if (!colorbar) return;
  const title = coerceTitleObject(colorbar.title);
  const titleFont = asDict(title.font) || {};
  colorbar.title = {
    ...title,
    font: {
      ...titleFont,
      family: settings.fontFamily,
      size: settings.colorbarFontSize,
    },
  };
  colorbar.tickfont = {
    ...(asDict(colorbar.tickfont) || {}),
    family: settings.fontFamily,
    size: settings.colorbarFontSize,
  };
  if (settings.colorbarTickFormat) colorbar.tickformat = settings.colorbarTickFormat;
  if (settings.exponentFormat !== 'auto') colorbar.exponentformat = settings.exponentFormat;
  if (settings.showExponent !== 'auto') colorbar.showexponent = settings.showExponent;
}

export function parseLegendLabelOverrides(value: unknown): Record<string, string> {
  const lines = String(value ?? '').split(/\r?\n/);
  const overrides: Record<string, string> = {};
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const separatorIndex = line.indexOf('=>');
    if (separatorIndex < 0) continue;
    const from = line.slice(0, separatorIndex).trim();
    const to = line.slice(separatorIndex + 2).trim();
    if (!from || !to) continue;
    overrides[from] = to;
  }
  return overrides;
}

export function resolvePlotLabels(defaults: PlotLabelDefaults, overrides: PlotLabelOverrides): ResolvedPlotLabels {
  const titleOverride = trimOverride(overrides.titleOverride);
  const xOverride = trimOverride(overrides.xOverride);
  const yOverride = trimOverride(overrides.yOverride);
  const zOverride = trimOverride(overrides.zOverride);
  const colorbarOverride = trimOverride(overrides.colorbarOverride);
  return {
    title: overrides.showTitle ? (titleOverride || defaults.title || '') : '',
    x: xOverride || defaults.x || '',
    y: yOverride || defaults.y || '',
    z: zOverride || defaults.z || '',
    colorbar: colorbarOverride || defaults.colorbar || '',
  };
}

export function normalizePlotExportSettings(raw: PlotExportSettingsInput, prefersLightTheme: boolean): PlotExportSettings {
  const format: PlotExportFormat = raw.format === 'svg' || raw.format === 'pdf' ? raw.format : 'png';
  const themePreference: PlotExportTheme = raw.theme === 'light' || raw.theme === 'dark' ? raw.theme : 'auto';
  return {
    format,
    theme: themePreference === 'auto' ? (prefersLightTheme ? 'light' : 'dark') : themePreference,
    width: positiveFiniteInteger(raw.width, 1800, 400, 8000),
    height: positiveFiniteInteger(raw.height, 1000, 300, 8000),
    scale: positiveFiniteNumber(raw.scale, 2, 1, 6),
  };
}

export function normalizePlotPresentationSettings(raw: PlotPresentationSettingsInput): PlotPresentationSettings {
  const exponentFormat: ExponentFormat = ['none', 'e', 'E', 'power', 'SI', 'B'].includes(String(raw.exponentFormat))
    ? String(raw.exponentFormat) as ExponentFormat
    : 'auto';
  const showExponent: ShowExponentMode = ['all', 'first', 'last', 'none'].includes(String(raw.showExponent))
    ? String(raw.showExponent) as ShowExponentMode
    : 'auto';
  const stylePreset: PlotStylePreset = ['paper_color', 'paper_grayscale', 'paper_filled'].includes(String(raw.stylePreset))
    ? String(raw.stylePreset) as PlotStylePreset
    : 'screen';
  return {
    fontFamily: trimOverride(raw.fontFamily) || DEFAULT_FONT_FAMILY,
    titleFontSize: positiveFiniteInteger(raw.titleFontSize, 18, 8, 72),
    axisTitleFontSize: positiveFiniteInteger(raw.axisTitleFontSize, 16, 8, 72),
    tickFontSize: positiveFiniteInteger(raw.tickFontSize, 12, 6, 48),
    legendFontSize: positiveFiniteInteger(raw.legendFontSize, 12, 6, 48),
    colorbarFontSize: positiveFiniteInteger(raw.colorbarFontSize, 12, 6, 48),
    xTickFormat: trimOverride(raw.xTickFormat),
    yTickFormat: trimOverride(raw.yTickFormat),
    zTickFormat: trimOverride(raw.zTickFormat),
    colorbarTickFormat: trimOverride(raw.colorbarTickFormat),
    exponentFormat,
    showExponent,
    showLegend: raw.showLegend !== false,
    legendTitle: trimOverride(raw.legendTitle),
    legendLabelOverrides: parseLegendLabelOverrides(raw.legendLabelOverrides),
    stylePreset,
  };
}

export function applyThemeToPlotLayout(layout: Dictionary, theme: ResolvedPlotTheme): Dictionary {
  const next = clonePlain(layout);
  const colors = themedPlotColors(theme);
  next.paper_bgcolor = colors.paper;
  next.plot_bgcolor = colors.plot;
  next.font = {
    ...((next.font as Dictionary | undefined) || {}),
    color: colors.font,
  };
  if (next.legend && typeof next.legend === 'object') {
    next.legend = {
      ...(next.legend as Dictionary),
      bgcolor: colors.legendBg,
      bordercolor: colors.legendBorder,
      font: {
        ...((((next.legend as Dictionary).font as Dictionary | undefined) || {})),
        color: colors.font,
      },
    };
  }
  Object.keys(next)
    .filter((key) => /^xaxis\d*$/.test(key) || /^yaxis\d*$/.test(key))
    .forEach((key) => applyAxisTheme(next[key], colors));
  if (next.scene && typeof next.scene === 'object') {
    const scene = next.scene as Dictionary;
    applyAxisTheme(scene.xaxis, colors);
    applyAxisTheme(scene.yaxis, colors);
    applyAxisTheme(scene.zaxis, colors);
  }
  return next;
}

export function applyPresentationToPlot(tracesInput: unknown[], layoutInput: Dictionary, settings: PlotPresentationSettings): { traces: unknown[]; layout: Dictionary } {
  const traces = tracesInput.map((traceValue) => cloneTraceForPresentation(traceValue) ?? traceValue);
  const layout = cloneLayoutForPresentation(layoutInput);
  const styleIndices = new Map<string, number>();

  traces.forEach((traceValue, index) => {
    const trace = asDict(traceValue);
    if (!trace) return;
    trace.name = replaceTraceName(trace.name, settings.legendLabelOverrides);
    trace.showlegend = settings.showLegend ? trace.showlegend !== false : false;
    applyStylePresetToTrace(trace, settings.stylePreset, styleIndexForTrace(trace, index, styleIndices));
    applyColorbarTypography(trace.colorbar, settings);
    const marker = asDict(trace.marker);
    if (marker) applyColorbarTypography(marker.colorbar, settings);
  });

  layout.font = {
    ...(asDict(layout.font) || {}),
    family: settings.fontFamily,
    size: settings.tickFontSize,
  };
  layout.title = {
    ...coerceTitleObject(layout.title),
    font: {
      ...(asDict(coerceTitleObject(layout.title).font) || {}),
      family: settings.fontFamily,
      size: settings.titleFontSize,
    },
  };
  if (layout.legend || settings.legendTitle || settings.showLegend) {
    const legend = asDict(layout.legend) || {};
    layout.legend = {
      ...legend,
      font: {
        ...(asDict(legend.font) || {}),
        family: settings.fontFamily,
        size: settings.legendFontSize,
      },
      title: settings.legendTitle
        ? {
          ...coerceTitleObject(legend.title, settings.legendTitle),
          text: settings.legendTitle,
          font: {
            ...(asDict(coerceTitleObject(legend.title).font) || {}),
            family: settings.fontFamily,
            size: settings.legendFontSize,
          },
        }
        : legend.title,
    };
  }

  Object.keys(layout)
    .filter((key) => /^xaxis\d*$/.test(key))
    .forEach((key) => applyAxisTypography(layout[key], settings.axisTitleFontSize, settings.tickFontSize, settings.fontFamily, settings.xTickFormat, settings.exponentFormat, settings.showExponent));
  Object.keys(layout)
    .filter((key) => /^yaxis\d*$/.test(key))
    .forEach((key) => applyAxisTypography(layout[key], settings.axisTitleFontSize, settings.tickFontSize, settings.fontFamily, settings.yTickFormat, settings.exponentFormat, settings.showExponent));
  if (layout.scene && typeof layout.scene === 'object') {
    const scene = layout.scene as Dictionary;
    applyAxisTypography(scene.xaxis, settings.axisTitleFontSize, settings.tickFontSize, settings.fontFamily, settings.xTickFormat, settings.exponentFormat, settings.showExponent);
    applyAxisTypography(scene.yaxis, settings.axisTitleFontSize, settings.tickFontSize, settings.fontFamily, settings.yTickFormat, settings.exponentFormat, settings.showExponent);
    applyAxisTypography(scene.zaxis, settings.axisTitleFontSize, settings.tickFontSize, settings.fontFamily, settings.zTickFormat, settings.exponentFormat, settings.showExponent);
  }

  return { traces, layout };
}
