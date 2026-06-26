import { describe, expect, it } from 'vitest';
import { serializeMapSeedRunConfig } from '../map-seed-utils';

describe('map-seed-utils', () => {
  it('omits neighbour-only settings for fixed seed mode', () => {
    expect(serializeMapSeedRunConfig('fixed', '', '2', '3')).toEqual({
      mapSeedMode: 'fixed',
      mapReuseNeighborSeeds: false,
    });
  });

  it('serializes tiled neighbour-full settings without a transient override', () => {
    expect(serializeMapSeedRunConfig('neighbor_full', '', '2', '3')).toEqual({
      mapSeedMode: 'neighbor_full',
      mapReuseNeighborSeeds: true,
      mapNeighborTileSizeA: 2,
      mapNeighborTileSizeB: 3,
    });
  });

  it('rejects accelerated mode when the neighbour transient is blank', () => {
    expect(() => serializeMapSeedRunConfig('neighbor_accelerated', '', '2', '3'))
      .toThrow('Neighbor continuation — accelerated transient requires a non-negative neighbour transient.');
  });

  it('serializes accelerated mode with an explicit non-negative transient', () => {
    expect(serializeMapSeedRunConfig('neighbor_accelerated', '0', '2', '3')).toEqual({
      mapSeedMode: 'neighbor_accelerated',
      mapReuseNeighborSeeds: true,
      mapNeighborTransient: 0,
      mapNeighborTileSizeA: 2,
      mapNeighborTileSizeB: 3,
    });
  });
});

