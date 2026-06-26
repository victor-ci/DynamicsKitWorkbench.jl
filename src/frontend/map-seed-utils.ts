import { parseOptionalNonNegativeInteger } from './form-utils';

export type MapSeedMode = 'fixed' | 'neighbor_full' | 'neighbor_accelerated';

export function isMapSeedMode(value: unknown): value is MapSeedMode {
  return value === 'fixed' || value === 'neighbor_full' || value === 'neighbor_accelerated';
}

export function serializeMapSeedRunConfig(
  mapSeedMode: MapSeedMode,
  rawNeighborTransient: unknown,
  rawTileSizeA: unknown,
  rawTileSizeB: unknown,
): {
  mapSeedMode: MapSeedMode;
  mapReuseNeighborSeeds: boolean;
  mapNeighborTransient?: number;
  mapNeighborTileSizeA?: number;
  mapNeighborTileSizeB?: number;
} {
  const mapUsesNeighborReuse = mapSeedMode !== 'fixed';
  const mapUsesAcceleratedNeighborReuse = mapSeedMode === 'neighbor_accelerated';
  const neighborTransient = mapUsesAcceleratedNeighborReuse
    ? parseOptionalNonNegativeInteger(rawNeighborTransient)
    : undefined;

  if (mapUsesAcceleratedNeighborReuse && neighborTransient === undefined) {
    throw new Error('Neighbor continuation — accelerated transient requires a non-negative neighbour transient.');
  }

  const tileSizeA = mapUsesNeighborReuse ? parseOptionalNonNegativeInteger(rawTileSizeA) : undefined;
  const tileSizeB = mapUsesNeighborReuse ? parseOptionalNonNegativeInteger(rawTileSizeB) : undefined;

  return {
    mapSeedMode,
    mapReuseNeighborSeeds: mapUsesNeighborReuse,
    ...(neighborTransient !== undefined ? { mapNeighborTransient: neighborTransient } : {}),
    ...(tileSizeA !== undefined ? { mapNeighborTileSizeA: tileSizeA } : {}),
    ...(tileSizeB !== undefined ? { mapNeighborTileSizeB: tileSizeB } : {}),
  };
}

