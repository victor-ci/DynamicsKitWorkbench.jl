import { describe, expect, it } from 'vitest';
import {
  DEFAULT_MANUAL_ANNOTATION_TEXT,
  manualAnnotationTextFromHtml,
  manualAnnotationTextToHtml,
  normalizeManualPlotAnnotations,
} from '../manual-annotation-utils';

describe('manual-annotation-utils', () => {
  it('normalizes persisted annotations and drops invalid anchors', () => {
    expect(normalizeManualPlotAnnotations([
      {
        id: 'keep',
        text: 'Period-doubling',
        x: '1.2',
        y: 3,
        xref: 'x2',
        yref: 'bad',
        ax: '24',
        ay: '-12',
        showarrow: false,
        fontSize: 99,
        fontColor: '#ffffff',
        bgColor: 'not-a-color',
      },
      { id: 'drop', x: NaN, y: 1 },
    ])).toEqual([
      expect.objectContaining({
        id: 'keep',
        text: 'Period-doubling',
        x: 1.2,
        y: 3,
        xref: 'x2',
        yref: 'y',
        ax: 24,
        ay: -12,
        showarrow: false,
        fontSize: 40,
        fontColor: '#ffffff',
        bgColor: '#0f172a',
      }),
    ]);
  });

  it('round-trips editable annotation text safely', () => {
    const html = manualAnnotationTextToHtml('A < B\n"C"');
    expect(html).toBe('A &lt; B<br>&quot;C&quot;');
    expect(manualAnnotationTextFromHtml(html)).toBe('A < B\n"C"');
    expect(manualAnnotationTextToHtml('')).toBe(DEFAULT_MANUAL_ANNOTATION_TEXT);
  });
});
