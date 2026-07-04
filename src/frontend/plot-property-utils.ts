type Dictionary = Record<string, unknown>;

export function hasOwnMetadataField(value: unknown, field: string): boolean {
  return !!value && typeof value === 'object' && Object.prototype.hasOwnProperty.call(value, field);
}

export function overlayHasFamilies(session: Dictionary | null | undefined): boolean {
  const plot = session?.plot as Dictionary | undefined;
  if (plot?.kind !== 'overlay') return false;
  const current = (plot.currentSnapshot as Dictionary | undefined)?.branches;
  const preview = (plot.previewSnapshot as Dictionary | undefined)?.branches;
  return [...(Array.isArray(current) ? current : []), ...(Array.isArray(preview) ? preview : [])]
    .some((branch) => hasOwnMetadataField(branch, 'familyId'));
}

export function overlayHasBasins(session: Dictionary | null | undefined): boolean {
  const plot = session?.plot as Dictionary | undefined;
  if (plot?.kind !== 'overlay') return false;
  const current = (plot.currentSnapshot as Dictionary | undefined)?.branches;
  const preview = (plot.previewSnapshot as Dictionary | undefined)?.branches;
  return [...(Array.isArray(current) ? current : []), ...(Array.isArray(preview) ? preview : [])]
    .some((branch) => hasOwnMetadataField(branch, 'basinId'));
}

export function availableColorPropertiesForPlot(session: Dictionary | null | undefined, mode = 'bifurcation'): string[] {
  if (mode === 'diagnostics') return ['period', 'source', 'generation', 'warnings'];
  if ((session?.plot as Dictionary | undefined)?.kind === 'scatter') {
    if (session?.analysisType === 'lyapunov_diagram') {
      return ['stability', 'classification', 'estimationStatus', 'pointIndex'];
    }
    return ['stability', 'period', 'pointIndex'];
  }
  if ((session?.plot as Dictionary | undefined)?.kind === 'phase_portrait') {
    return ['pointIndex'];
  }
  if ((session?.plot as Dictionary | undefined)?.kind === 'spectrum') {
    return ['pointIndex'];
  }
  return [
    'period',
    ...(overlayHasBasins(session) ? ['basinId'] : []),
    ...(overlayHasFamilies(session) ? ['familyId'] : []),
    'stability', 'branchId', 'source', 'generation', 'regime', 'phase',
  ];
}
