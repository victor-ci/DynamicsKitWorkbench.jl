type Dictionary = Record<string, unknown>;

/** Human-readable label for a plot point property (legacy plotPropertyLabel). */
export function plotPropertyLabel(name: string): string {
  const labels: Record<string, string> = {
    param: 'Bifurcation parameter',
    pointIndex: 'Point index',
    period: 'Period',
    phase: 'Phase',
    regime: 'Regime index',
    stabilityCode: 'Stability code',
    paramMin: 'Parameter min',
    paramMax: 'Parameter max',
    paramMid: 'Parameter midpoint',
    pointCount: 'Point count',
    familyId: 'Attractor family',
    familyIndex: 'Attractor family index',
    familyLabel: 'Attractor family',
    familyConfidence: 'Family confidence',
    basinId: 'Observed attractor basin',
    basinIndex: 'Observed basin index',
    basinLabel: 'Observed attractor basin',
    basinObserved: 'Observed by seed',
    basinConfidence: 'Basin match confidence',
    stableCount: 'Stable point count',
    unstableCount: 'Unstable point count',
    generation: 'Generation',
    exponent: 'Largest Lyapunov exponent',
    t: 'Time',
    xMin: 'x min',
    xMax: 'x max',
    maxGap: 'Max parameter gap',
    span: 'Parameter span',
  };
  if (labels[name]) return labels[name];
  if (/^x\d+$/.test(name)) return `State ${name}`;
  return name;
}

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
