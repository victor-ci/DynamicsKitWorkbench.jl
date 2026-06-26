import {
  headerContextChipState,
  type HeaderContextChipState,
  type HeaderContextSpec,
} from './header-context-utils';

export interface HeaderContextChipElement {
  textContent: string | null;
  hidden: boolean;
  classList: {
    toggle(token: string, force?: boolean): boolean;
  };
}

export interface HeaderContextChipElements {
  analysisChip: HeaderContextChipElement;
  systemChip: HeaderContextChipElement;
}

export function applyHeaderContextChipState(
  element: HeaderContextChipElement,
  state: HeaderContextChipState,
) {
  element.textContent = state.visible ? state.text : '';
  element.hidden = !state.visible;
}

export function renderHeaderContextChips(
  elements: HeaderContextChipElements,
  analysisSpec: HeaderContextSpec | null | undefined,
  systemSpec: HeaderContextSpec | null | undefined,
) {
  const analysisState = headerContextChipState(analysisSpec);
  const systemState = headerContextChipState(systemSpec);
  applyHeaderContextChipState(elements.analysisChip, analysisState);
  applyHeaderContextChipState(elements.systemChip, systemState);
  elements.systemChip.classList.toggle('system', systemState.visible);
}

