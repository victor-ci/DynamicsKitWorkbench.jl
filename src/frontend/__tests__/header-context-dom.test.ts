import { describe, expect, it } from 'vitest';
import { applyHeaderContextChipState, renderHeaderContextChips } from '../header-context-dom';

function createFakeChip(initialClasses: string[] = []) {
  const classes = new Set(initialClasses);
  return {
    textContent: null as string | null,
    hidden: false,
    classList: {
      toggle(token: string, force?: boolean) {
        const shouldAdd = force ?? !classes.has(token);
        if (shouldAdd) {
          classes.add(token);
        } else {
          classes.delete(token);
        }
        return classes.has(token);
      },
      contains(token: string) {
        return classes.has(token);
      },
    },
  };
}

describe('applyHeaderContextChipState', () => {
  it('clears and hides chips when the state is invisible', () => {
    const chip = createFakeChip();
    chip.textContent = 'Existing';
    chip.hidden = false;

    applyHeaderContextChipState(chip, { text: '', visible: false });

    expect(chip.textContent).toBe('');
    expect(chip.hidden).toBe(true);
  });
});

describe('renderHeaderContextChips', () => {
  it('shows both chips and marks the system chip when labels are available', () => {
    const analysisChip = createFakeChip();
    const systemChip = createFakeChip();

    renderHeaderContextChips(
      { analysisChip, systemChip },
      { id: 'atlas', label: 'Atlas' },
      { id: 'henon', label: 'Hénon' },
    );

    expect(analysisChip.textContent).toBe('Atlas');
    expect(analysisChip.hidden).toBe(false);
    expect(systemChip.textContent).toBe('Hénon');
    expect(systemChip.hidden).toBe(false);
    expect(systemChip.classList.contains('system')).toBe(true);
  });

  it('falls back to ids and removes stale system styling when the system chip becomes hidden', () => {
    const analysisChip = createFakeChip();
    const systemChip = createFakeChip(['system']);

    renderHeaderContextChips(
      { analysisChip, systemChip },
      { id: 'continuation', label: '   ' },
      null,
    );

    expect(analysisChip.textContent).toBe('continuation');
    expect(analysisChip.hidden).toBe(false);
    expect(systemChip.textContent).toBe('');
    expect(systemChip.hidden).toBe(true);
    expect(systemChip.classList.contains('system')).toBe(false);
  });
});

