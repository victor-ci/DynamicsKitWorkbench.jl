import { describe, expect, it } from 'vitest';
import { headerContextChipState } from '../header-context-utils';

describe('headerContextChipState', () => {
  it('uses the spec label when present', () => {
    expect(headerContextChipState({ id: 'henon', label: 'Hénon' })).toEqual({
      text: 'Hénon',
      visible: true,
    });
  });

  it('falls back to the id when label is missing or blank', () => {
    expect(headerContextChipState({ id: 'henon' })).toEqual({
      text: 'henon',
      visible: true,
    });
    expect(headerContextChipState({ id: 'henon', label: '   ' })).toEqual({
      text: 'henon',
      visible: true,
    });
    expect(headerContextChipState({ id: 'henon', label: null })).toEqual({
      text: 'henon',
      visible: true,
    });
  });

  it('reports invisible when there is no spec or no usable identifier', () => {
    expect(headerContextChipState(null)).toEqual({ text: '', visible: false });
    expect(headerContextChipState(undefined)).toEqual({ text: '', visible: false });
    expect(headerContextChipState({})).toEqual({ text: '', visible: false });
    expect(headerContextChipState({ id: '   ', label: '' })).toEqual({
      text: '',
      visible: false,
    });
  });

  it('trims surrounding whitespace from the resolved label', () => {
    expect(headerContextChipState({ id: 'x', label: '  Vilnius  ' })).toEqual({
      text: 'Vilnius',
      visible: true,
    });
  });
});
