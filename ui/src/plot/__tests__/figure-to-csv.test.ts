import { describe, expect, it } from 'vitest';
import { exportCloudCap, figureToCsv, serverRenderEligible, SVG_CLOUD_CAP } from '../export-figure';

describe('figureToCsv', () => {
  it('keeps PNG uncapped while bounding SVG vector clouds', () => {
    expect(exportCloudCap('png')).toBe(Number.MAX_SAFE_INTEGER);
    expect(exportCloudCap('svg')).toBe(SVG_CLOUD_CAP);
  });

  it('offers server PNG rendering for adaptive maps but never for SVG', () => {
    const session = { plot: { kind: 'adaptiveHeatmap' } } as never;
    expect(serverRenderEligible(session, 'png')).toBe(true);
    expect(serverRenderEligible(session, 'svg')).toBe(false);
  });

  it('emits per-point property columns when branch traces carry metadata', () => {
    const csv = figureToCsv([
      {
        name: 'P2',
        x: [0.1, NaN, 0.2],
        y: [1, NaN, 2],
        _period: 2,
        _stability: 'stable',
        _branchId: 'b-1',
        _source: 'atlas-initial',
        _generation: 0,
        _layer: 'current',
      },
      // The brute-force cloud has no branch metadata: empty property cells.
      { name: 'Brute force', x: [0.3], y: [3] },
    ]);
    const lines = csv.split('\n');
    expect(lines[0]).toBe('trace,x,y,period,stability,branch,generation,source,layer');
    expect(lines[1]).toBe('P2,0.1,1,2,stable,b-1,0,atlas-initial,current');
    // NaN separator rows are dropped.
    expect(lines).toHaveLength(4);
    expect(lines[3]).toBe('Brute force,0.3,3,,,,,,');
  });

  it('keeps the plain header without branch metadata and the heatmap shape', () => {
    expect(figureToCsv([{ name: 'S', x: [1], y: [2] }]).split('\n')[0]).toBe('trace,x,y');
    const heatmap = figureToCsv([{ type: 'heatmap', x: [0, 1], y: [5], z: [[7, 8]] }]);
    expect(heatmap.split('\n')).toEqual(['x,y,z', '0,5,7', '1,5,8']);
  });
});
