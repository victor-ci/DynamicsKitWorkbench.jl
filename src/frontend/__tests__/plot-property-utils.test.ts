import { describe, expect, it } from 'vitest';
import { availableColorPropertiesForPlot } from '../plot-property-utils';

describe('plot-property-utils', () => {
  it('offers attractor family coloring for overlay snapshots with families', () => {
    expect(availableColorPropertiesForPlot({
      plot: {
        kind: 'overlay',
        currentSnapshot: { branches: [{ id: 'a' }] },
        previewSnapshot: { branches: [{ id: 'b', familyId: 'family-1' }] },
      },
    })).toContain('familyId');
  });

  it('offers observed-basin coloring for overlay snapshots with basin metadata', () => {
    expect(availableColorPropertiesForPlot({
      plot: {
        kind: 'overlay',
        currentSnapshot: { branches: [{ id: 'a', basinId: 'seed:0, 1' }] },
      },
    })).toContain('basinId');
  });

  it('omits attractor family coloring when overlay branches have no family', () => {
    expect(availableColorPropertiesForPlot({
      plot: {
        kind: 'overlay',
        currentSnapshot: { branches: [{ id: 'a' }] },
      },
    })).not.toContain('familyId');
  });

  it('does not expose family coloring for non-overlay plots', () => {
    expect(availableColorPropertiesForPlot({
      plot: {
        kind: 'scatter',
        currentSnapshot: { branches: [{ id: 'a', familyId: 'family-1' }] },
      },
    })).not.toContain('familyId');
  });
});
