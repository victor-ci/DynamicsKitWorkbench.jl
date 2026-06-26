export interface HeaderContextSpec {
  id?: string | null;
  label?: string | null;
}

export interface HeaderContextChipState {
  text: string;
  visible: boolean;
}

function pickLabel(spec: HeaderContextSpec | null | undefined): string {
  if (!spec) return '';
  const label = typeof spec.label === 'string' ? spec.label.trim() : '';
  if (label) return label;
  const id = typeof spec.id === 'string' ? spec.id.trim() : '';
  return id;
}

export function headerContextChipState(
  spec: HeaderContextSpec | null | undefined,
): HeaderContextChipState {
  const text = pickLabel(spec);
  return { text, visible: text.length > 0 };
}
