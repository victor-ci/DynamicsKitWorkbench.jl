// Shared workbench frontend TypeScript declarations.
// Rebuild the browser asset with: npm run build:ui

type Dictionary<T = unknown> = Record<string, T>;

interface AnalysisSpec {
  id: string;
  label: string;
  description?: string;
  supportsRefinement?: boolean;
  capabilities?: AnalysisCapabilities;
}

interface AnalysisCapabilities {
  plotKind?: string;
  producesBranches?: boolean;
  supportsRefinement?: boolean;
  supportsSlice?: boolean;
  viewToggles?: string[];
}

type AnalysisOptionDependency = import('./analysis-option-types').AnalysisOptionDependency;
type AnalysisOptionDescriptor = import('./analysis-option-types').AnalysisOptionDescriptor;

interface SystemOptionSpec {
  name: string;
  label: string;
  type?: string;
  default?: number | string;
  min?: number;
  max?: number;
  step?: number | string;
  description?: string;
}

interface AnalysisPresetSpec {
  id: string;
  label: string;
  description?: string;
  analysisType?: string;
  systemOptions?: Dictionary;
  runConfig?: Dictionary;
}

interface SystemSpec {
  id: string;
  label: string;
  kind?: 'continuous' | 'discrete';
  description?: string;
  supportedAnalyses?: string[];
  constructorOptions?: SystemOptionSpec[];
  analysisPresets?: AnalysisPresetSpec[];
  parameterDocs?: Record<string, string>;
  analysisDefaults?: Dictionary;
}

interface SelectionBounds {
  xMin: number;
  xMax: number;
  yMin: number;
  yMax: number;
}

interface AnalysisTimerState {
  active: boolean;
  startedAtMs: number | null;
  intervalId: number | null;
  baseDurationMs: number;
  activityLabel?: string;
  lastDurationMs: number | null;
}

interface SuggestionMatch {
  period: number;
}

interface SuggestionResult {
  values: number[];
  matches?: SuggestionMatch[];
  source?: string;
}

interface RefinementSummaryItem {
  period: number;
  factor: number;
  paramName?: string;
  fromParam: number;
  toParam: number;
  originalPoints: number;
  refinedPoints: number;
}

interface BranchDiagnosticInterval {
  from: number;
  to: number;
  gap: number;
}

interface BranchDiagnostics {
  warnings?: string[];
  intervals?: BranchDiagnosticInterval[];
  maxGap?: number;
  span?: number;
  pointCount?: number;
}

interface BranchSummary {
  id?: string;
  period: number;
  source: string;
  pointCount: number;
  generation: number;
  paramMin: number;
  paramMax: number;
  xMin: number;
  xMax: number;
  parentBranchId?: string | null;
  familyId?: string | null;
  familyIndex?: number | null;
  familyLabel?: string | null;
  familyConfidence?: number | null;
  basinId?: string | null;
  basinIndex?: number | null;
  basinLabel?: string | null;
  basinObserved?: boolean | null;
  basinConfidence?: number | null;
  diagnostics?: BranchDiagnostics;
}

interface HistorySnapshotSummary {
  id: string;
  label: string;
  createdAt: string;
  branchCount: number;
}

interface OverlayTrace {
  period: number;
  stability: 'stable' | 'unstable';
  regime: number;
  branchId: string;
  phase?: number;
  source?: string;
  familyId?: string | null;
  familyIndex?: number | null;
  familyLabel?: string | null;
  familyConfidence?: number | null;
  basinId?: string | null;
  basinIndex?: number | null;
  basinLabel?: string | null;
  basinObserved?: boolean | null;
  basinConfidence?: number | null;
  x?: number[];
  y?: number[];
  properties?: Dictionary;
  columnRef?: string;
  columnIndices?: number[];
  availableProperties?: string[];
  diagnostics?: Dictionary;
  decimated?: boolean;
  pointCount?: number;
  originalPointCount?: number;
}

interface OverlayTraceColumns {
  [key: string]: Dictionary;
}

interface PlotLayoutSpec {
  xTitle: string;
  yTitle: string;
  title: string;
}

interface SpecialPointSpec {
  type: string;
  param: number;
  period?: number;
  branchId?: string;
  pointIndex?: number;
  [stateLabel: string]: unknown;
}

interface OverlayPlotSnapshot {
  id?: string;
  label: string;
  branches?: BranchSummary[];
  traces?: OverlayTrace[];
  traceColumns?: OverlayTraceColumns;
  specialPoints?: SpecialPointSpec[];
  refinementSummary?: RefinementSummaryItem[];
  availableProperties?: string[];
  stateLabels?: string[];
  createdAt?: string;
  omitted?: boolean;
}

interface AtlasWindowSpec {
  id: string;
  period: number;
  paramMin: number;
  paramMax: number;
  confidence: number;
  status: string;
  support: number;
  classification?: string;
  priorityScore?: number;
  diagnostics?: Dictionary;
}

interface AtlasGapSpec {
  id: string;
  period: number;
  paramMin: number;
  paramMax: number;
  confidence: number;
  reason: string;
  retryable: boolean;
  depth: number;
  diagnostics?: Dictionary;
}

interface AtlasSeedPointSpec {
  id: string;
  period: number;
  x: number;
  y: number;
  param: number;
  source: string;
  confidence: number;
}

interface AtlasCoverageSummary {
  covered?: number;
  partial?: number;
  unresolved?: number;
  nonperiodic?: number;
  windowCount?: number;
  branchCount?: number;
  byPeriod?: Record<string, Dictionary>;
  coverageByWindow?: Record<string, number>;
}

interface OverlayPlotSpec {
  kind: 'overlay';
  layout?: PlotLayoutSpec;
  bruteForce: { x: number[]; y: number[]; pointData?: Dictionary; availableProperties?: string[]; stateLabels?: string[] };
  currentSnapshot?: OverlayPlotSnapshot | null;
  previewSnapshot?: OverlayPlotSnapshot | null;
  atlas?: {
    windows?: AtlasWindowSpec[];
    gaps?: AtlasGapSpec[];
    seedPoints?: AtlasSeedPointSpec[];
    coverageSummary?: AtlasCoverageSummary;
    diagnostics?: Dictionary;
  };
}

interface ScatterSeries {
  mode?: string;
  name: string;
  x: number[];
  y: number[];
  markerColor?: string;
}

interface ScatterPlotSpec {
  kind: 'scatter';
  layout?: PlotLayoutSpec;
  series?: ScatterSeries[];
  pointData?: Dictionary;
  availableProperties?: string[];
}

interface HeatmapPlotSpec {
  kind: 'heatmap';
  layout?: PlotLayoutSpec;
  x: number[];
  y: number[];
  z: number[][];
  colorbarTitle?: string;
  maxPeriod?: number;
  zeroLabel?: string;
  lyapunovLayer?: {
    z: number[][];
    neutralTolerance?: number;
    colorbarTitle?: string;
    zeroContourLabel?: string;
  };
  curveOverlays?: Array<{
    name: string;
    x: number[];
    y: number[];
    period?: number;
    bifurcationKind?: string;
    engine?: string;
    lineColor?: string;
    lineDash?: string;
  }>;
  adaptiveRefinement?: {
    enabled?: boolean;
    maxDepth?: number;
    budget?: number;
    requestedBudget?: number | null;
    automaticBudget?: boolean;
    baseCellCount?: number;
    flaggedBaseCells?: number;
    refinedCellCount?: number;
    sampleCount?: number;
    budgetExhausted?: boolean;
    points?: Dictionary[];
    cells?: Dictionary[];
  };
}

interface SpectrumPlotRunSpec {
  name: string;
  paramName?: string;
  paramValue?: number | null;
  stateIndex: number;
  t: number[];
  signal: number[];
  frequency: number[];
  power: number[];
}

interface SpectrumPlotSpec {
  kind: 'spectrum';
  layout?: PlotLayoutSpec;
  timeTitle?: string;
  signalTitle?: string;
  spectrumTitle?: string;
  powerTitle?: string;
  runs: SpectrumPlotRunSpec[];
}

interface PhasePortraitPlotSpec {
  kind: 'phase_portrait';
  layout?: PlotLayoutSpec;
  trajectory: { x: number[]; y: number[]; z?: number[]; t?: number[] };
  poincare?: { x: number[]; y: number[]; z?: number[] };
  stateLabels?: string[];
  pointData?: Dictionary;
  availableProperties?: string[];
}

type PlotSpec = OverlayPlotSpec | ScatterPlotSpec | HeatmapPlotSpec | PhasePortraitPlotSpec | SpectrumPlotSpec;

interface SnapshotSummary {
  label: string;
  branches?: BranchSummary[];
  refinementSummary?: RefinementSummaryItem[];
}

interface SessionPayload {
  id: string;
  analysisType: string;
  systemKey?: string;
  systemLabel: string;
  parameterDocs?: Record<string, string>;
  history?: HistorySnapshotSummary[];
  historyLength?: number;
  currentSnapshot?: SnapshotSummary | null;
  previewSnapshot?: SnapshotSummary | null;
  savedFile?: string | null;
  logFile?: string | null;
  resultFile?: string | null;
  cacheKey?: string | null;
  cacheHit?: boolean;
  analysisRuntimeMs?: number;
  runConfig?: Dictionary;
  diagnostics?: Dictionary;
  periods?: number[];
  supportsRefinement?: boolean;
  hasPriorDiscovery?: boolean;
  plot?: PlotSpec;
  uiState?: Dictionary;
  atlasCoverageSummary?: AtlasCoverageSummary;
  atlasGapCount?: number | null;
  atlasWindowCount?: number | null;
}

interface PlotlyPoint {
  x: number;
  y: number;
}

interface PlotlySelectionEvent {
  points?: PlotlyPoint[];
  range?: { x?: [number, number]; y?: [number, number] };
  lassoPoints?: { x?: number[]; y?: number[] };
}

interface PlotSurfaceElement extends HTMLDivElement {
  on?: (eventName: string, handler: (event: PlotlySelectionEvent) => void) => void;
  removeAllListeners?: (eventName: string) => void;
}

interface PlotlyLike {
  newPlot: (element: HTMLElement, traces: unknown[], layout: Dictionary, config: Dictionary) => unknown;
  react: (element: HTMLElement, traces: unknown[], layout: Dictionary, config: Dictionary) => unknown;
  restyle: (element: HTMLElement, update: Dictionary, traceIndices?: number[] | number) => unknown;
  relayout: (element: HTMLElement, update: Dictionary) => unknown;
  toImage?: (element: HTMLElement, options?: Dictionary) => Promise<string>;
  Plots?: {
    resize?: (element: HTMLElement) => unknown;
  };
}

declare const Plotly: PlotlyLike;

function requiredElement<T extends HTMLElement>(id: string): T {
  const element = document.getElementById(id);
  if (!element) {
    throw new Error(`Missing required workbench element: #${id}`);
  }
  return element as T;
}
