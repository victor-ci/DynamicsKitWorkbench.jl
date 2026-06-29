import { parseOptionalPositiveInteger } from './form-utils';

export interface ManualPlotAnnotation {
  id: string;
  text: string;
  x: number;
  y: number;
  xref: string;
  yref: string;
  ax: number;
  ay: number;
  showarrow: boolean;
  fontSize: number;
  fontColor: string;
  bgColor: string;
  borderColor: string;
  arrowColor: string;
}

export const DEFAULT_MANUAL_ANNOTATION_TEXT = 'Annotation';

export const MANUAL_ANNOTATION_DEFAULTS = {
  ax: 48,
  ay: -36,
  showarrow: true,
  fontSize: 13,
  fontColor: '#e2e8f0',
  bgColor: '#0f172a',
  borderColor: '#60a5fa',
  arrowColor: '#60a5fa',
};

export function normalizeHexColor(value: unknown, fallback: string): string {
  return /^#[0-9a-fA-F]{6}$/.test(String(value)) ? String(value) : fallback;
}

export function normalizeAxisRef(value: unknown, fallback: string): string {
  const ref = String(value || fallback);
  return /^[xy](\d+)?$/.test(ref) ? ref : fallback;
}

export function normalizeManualPlotAnnotations(value: unknown): ManualPlotAnnotation[] {
  if (!Array.isArray(value)) return [];
  return value.map((raw, index): ManualPlotAnnotation | null => {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
    const item = raw as Record<string, unknown>;
    const x = Number(item.x);
    const y = Number(item.y);
    if (!Number.isFinite(x) || !Number.isFinite(y)) return null;
    const fontSize = parseOptionalPositiveInteger(item.fontSize) ?? MANUAL_ANNOTATION_DEFAULTS.fontSize;
    const ax = Number(item.ax);
    const ay = Number(item.ay);
    return {
      id: String(item.id || `annotation-${index + 1}`),
      text: String(item.text || DEFAULT_MANUAL_ANNOTATION_TEXT),
      x,
      y,
      xref: normalizeAxisRef(item.xref, 'x'),
      yref: normalizeAxisRef(item.yref, 'y'),
      ax: Number.isFinite(ax) ? ax : MANUAL_ANNOTATION_DEFAULTS.ax,
      ay: Number.isFinite(ay) ? ay : MANUAL_ANNOTATION_DEFAULTS.ay,
      showarrow: item.showarrow !== false,
      fontSize: Math.min(40, Math.max(8, fontSize)),
      fontColor: normalizeHexColor(item.fontColor, MANUAL_ANNOTATION_DEFAULTS.fontColor),
      bgColor: normalizeHexColor(item.bgColor, MANUAL_ANNOTATION_DEFAULTS.bgColor),
      borderColor: normalizeHexColor(item.borderColor, MANUAL_ANNOTATION_DEFAULTS.borderColor),
      arrowColor: normalizeHexColor(item.arrowColor, MANUAL_ANNOTATION_DEFAULTS.arrowColor),
    };
  }).filter((item): item is ManualPlotAnnotation => item !== null);
}

function escapeHtml(value: string): string {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function manualAnnotationTextToHtml(text: string): string {
  return escapeHtml(text || DEFAULT_MANUAL_ANNOTATION_TEXT).replace(/\n/g, '<br>');
}

export function manualAnnotationTextFromHtml(text: unknown): string {
  return String(text ?? '')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<[^>]*>/g, '')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, '&');
}
