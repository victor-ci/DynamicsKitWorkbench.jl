/** Whether a global shortcut should defer to the focused editable control. */
export function isEditableTarget(target: EventTarget | null): boolean {
  if (!target || typeof target !== 'object') return false
  const tag = (target as { tagName?: unknown }).tagName
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return true
  return (target as { isContentEditable?: unknown }).isContentEditable === true
}
