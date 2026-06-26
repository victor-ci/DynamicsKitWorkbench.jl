import { describe, expect, it } from 'vitest';
import { knownSpecialPointTypes, normalizeSpecialPointTypeKey, specialPointStyle } from '../special-points';

describe('specialPointStyle', () => {
  it('maps canonical bifurcation tags to distinct symbols', () => {
    expect(specialPointStyle('hopf')).toMatchObject({ symbol: 'star', label: 'Hopf' });
    expect(specialPointStyle('fold')).toMatchObject({ symbol: 'triangle-up', label: 'Fold' });
    expect(specialPointStyle('bp')).toMatchObject({ symbol: 'diamond', label: 'Branch point' });
    expect(specialPointStyle('pd')).toMatchObject({ symbol: 'square', label: 'Period-doubling' });
    expect(specialPointStyle('ns')).toMatchObject({ symbol: 'x', label: 'Neimark–Sacker' });
  });

  it('is case- and whitespace-insensitive on the tag', () => {
    expect(specialPointStyle(' HOPF ')).toMatchObject({ label: 'Hopf' });
    expect(specialPointStyle('Fold')).toMatchObject({ label: 'Fold' });
  });

  it('normalizes grouping keys the same way styling does', () => {
    expect(normalizeSpecialPointTypeKey(' Hopf ')).toBe('hopf');
    expect(normalizeSpecialPointTypeKey('PD')).toBe('pd');
  });

  it('falls back without dropping unknown tags from the legend', () => {
    const unknown = specialPointStyle('weird');
    expect(unknown.symbol).toBe('circle-open');
    expect(unknown.label).toBe('WEIRD');
  });

  it('uses a neutral fallback for empty/nullish tags', () => {
    expect(specialPointStyle('')).toMatchObject({ symbol: 'circle-open', label: 'Special point' });
    expect(specialPointStyle(null)).toMatchObject({ label: 'Special point' });
    expect(specialPointStyle(undefined)).toMatchObject({ label: 'Special point' });
  });

  it('assigns a distinct symbol to every known type', () => {
    const symbols = knownSpecialPointTypes().map((type) => specialPointStyle(type).symbol);
    expect(new Set(symbols).size).toBe(symbols.length);
  });
});
