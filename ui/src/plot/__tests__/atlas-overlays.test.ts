import { describe, expect, it } from 'vitest';
import {
  MAX_RENDERED_ATLAS_SEEDS,
  atlasOverlayShapes,
  atlasSeedPointTrace,
} from '../atlas-overlays';
import type { AtlasOverlaySpec } from '../types';

const atlas: AtlasOverlaySpec = {
  windows: [
    { period: 1, paramMin: 0.0, paramMax: 0.1, status: 'recovered' },
    { period: 2, paramMin: 0.2, paramMax: 0.3, status: 'partial' },
  ],
  gaps: [{ period: 2, paramMin: 0.12, paramMax: 0.18, reason: 'skeleton-failed' }],
  seedPoints: [
    { x: 0.05, y: 1.2, confidence: 0.9 },
    { x: 0.25, y: -0.4, confidence: 0.4 },
  ],
};

describe('atlasOverlayShapes', () => {
  it('renders window and gap rectangles pinned to the full plot height', () => {
    const shapes = atlasOverlayShapes(atlas, { showAtlasWindows: true, showAtlasGaps: true });
    expect(shapes).toHaveLength(3);
    for (const shape of shapes) {
      expect(shape.type).toBe('rect');
      expect(shape.yref).toBe('paper');
      expect(shape.layer).toBe('below');
    }
    expect(shapes[0].x0).toBe(0.0);
    expect(shapes[0].x1).toBe(0.1);
  });

  it('tints recovered windows green and leaves others blue', () => {
    const shapes = atlasOverlayShapes(atlas, { showAtlasWindows: true, showAtlasGaps: false });
    expect(shapes[0].fillcolor).toContain('34, 197, 94');
    expect(shapes[1].fillcolor).toContain('96, 165, 250');
  });

  it('honors the per-layer toggles independently', () => {
    expect(atlasOverlayShapes(atlas, { showAtlasWindows: false, showAtlasGaps: true })).toHaveLength(1);
    expect(atlasOverlayShapes(atlas, { showAtlasWindows: true, showAtlasGaps: false })).toHaveLength(2);
    expect(atlasOverlayShapes(atlas, { showAtlasWindows: false, showAtlasGaps: false })).toHaveLength(0);
    expect(atlasOverlayShapes(undefined, { showAtlasWindows: true, showAtlasGaps: true })).toHaveLength(0);
  });
});

describe('atlasSeedPointTrace', () => {
  it('marks high-confidence seeds gold and the rest red', () => {
    const trace = atlasSeedPointTrace(atlas, 3.2);
    expect(trace).not.toBeNull();
    const marker = trace!.marker as { color: string[]; symbol: string };
    expect(marker.symbol).toBe('diamond');
    expect(marker.color).toEqual(['#facc15', '#fb7185']);
    expect(trace!.x).toEqual([0.05, 0.25]);
    expect(trace!.y).toEqual([1.2, -0.4]);
    expect(trace!.name).toBe('Atlas seed points');
  });

  it('returns null without seeds and decimates past the cap with a labelled count', () => {
    expect(atlasSeedPointTrace({ seedPoints: [] }, 3.2)).toBeNull();
    expect(atlasSeedPointTrace(undefined, 3.2)).toBeNull();
    const many = {
      seedPoints: Array.from({ length: MAX_RENDERED_ATLAS_SEEDS * 2 }, (_, i) => ({
        x: i,
        y: i,
        confidence: 1,
      })),
    };
    const trace = atlasSeedPointTrace(many, 3.2);
    expect((trace!.x as number[]).length).toBeLessThanOrEqual(MAX_RENDERED_ATLAS_SEEDS + 1);
    expect(trace!.name).toMatch(/^Atlas seed points \(\d+\/5000\)$/);
  });
});
