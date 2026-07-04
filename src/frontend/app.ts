// Main workbench frontend orchestration.

import { traceNumericArray } from './trace-data';
import {
  heatmapZoomAssignments,
  interpretHeatmapZoomRelayout,
  resolveHeatmapView,
  sampleHeatmapGridForContours,
  type HeatmapZoom,
} from './heatmap-utils';
import { categoricalColor, createPaletteRegistry, legendValueLabel, periodColor, periodHeatmapColor } from './color-utils';
import { clickSelection, extentSelection, rangeSelection } from './selection-utils';
import {
  optionalNumberInputValue,
  parseOptionalNumber,
  parseOptionalPositiveInteger,
  parseOptionalPositiveNumber,
  positiveIntegerInputValue,
  positiveNumberInputValue,
} from './form-utils';
import { isMapSeedMode, serializeMapSeedRunConfig, type MapSeedMode } from './map-seed-utils';
import {
  applicableOptionDescriptors,
  formatSchemaInputValue,
  optionDescriptorApplies,
  optionDescriptorMatchesContext,
  parseSchemaInputValue,
  schemaDefaultRunConfig,
  visibleOptionFieldIds,
  visibleOptionGroups,
} from './schema-utils';
import { isSchemaRunConfigSpecialCaseKey, SPECIAL_CASE_KEY_GROUPS } from './special-case-keys';
import {
  applyPresentationToPlot,
  applyThemeToPlotLayout,
  cloneTraceShell,
  clonePlotValue,
  defaultBranchLegendLabel,
  defaultBruteForceLegendLabel,
  normalizePlotExportSettings,
  normalizePlotPresentationSettings,
  resolvePlotLabels,
} from './plot-presentation-utils';
import {
  buildPeriodLabelPlacements,
  defaultPeriodLabelOffset,
  normalizePeriodLabelMode,
  normalizePeriodLabelOffsets,
  type PeriodLabelMode,
  type PeriodLabelCandidate,
} from './period-label-utils';
import { jsPDF } from 'jspdf';
import 'svg2pdf.js';
import { renderHeaderContextChips } from './header-context-dom';
import { normalizeSpecialPointTypeKey, specialPointStyle } from './special-points';
import { MAX_RENDERED_MARKER_POINTS, decimateIndexedValues, decimatePointRows, forEachSampledIndex } from './decimation';
import { resolvePhasePortraitSkeletonSeed } from './derived-analysis-utils';
import {
  buildSliceRunConfig,
  buildSliceSpec,
  extractSlicePeriods,
  fixedParamRange,
  fixedValueFromClick,
  isFixedValueExtrapolated,
  mapSliceContext,
  sliceTargetLabel,
  sliceTargetsForSystem,
  type MapSliceContext,
  type SliceOrientation,
  type SlicePeriodInfo,
  type SliceTarget,
} from './slice-utils';
import {
  DEFAULT_MANUAL_ANNOTATION_TEXT,
  MANUAL_ANNOTATION_DEFAULTS,
  manualAnnotationTextFromHtml,
  manualAnnotationTextToHtml,
  normalizeAxisRef,
  normalizeHexColor,
  normalizeManualPlotAnnotations,
  type ManualPlotAnnotation,
} from './manual-annotation-utils';
import { branchChildMap as buildBranchChildMap, branchFamilyIds as collectBranchFamilyIds, pruneBranchVisibilityState } from './branch-visibility-utils';
import {
  validateDistinctValues,
  validateIncreasingPairValues,
  validateLessThanValues,
  validateSchemaValue,
} from './run-validation-utils';
import { availableColorPropertiesForPlot, hasOwnMetadataField } from './plot-property-utils';

type SweptRange = { min: number; max: number };

// In-progress 2D-map → 1D slice selection (P2.15). `sweptRange` is snapshotted
// at selection time so it persists when the user later zooms out.
interface SliceState {
  orientation: SliceOrientation;
  fixedValue: number | null;
  clickX: number | null;
  clickY: number | null;
  sweptRange: SweptRange | null;
}

type AnnotationPlacementMode = 'idle' | 'add' | 'retarget';

const state: {
  analyses: AnalysisSpec[];
  analysisOptionSchema: AnalysisOptionDescriptor[];
  analysisOptionSchemaByKey: Record<string, AnalysisOptionDescriptor>;
  systems: SystemSpec[];
  session: SessionPayload | null;
  sessionArchive: Record<string, SessionPayload>;
  selection: SelectionBounds | null;
  busy: boolean;
  analysisTimer: AnalysisTimerState;
  plotControls: {
    mode: string;
    xProperty: string;
    yProperty: string;
    colorBy: string;
    legendPosition: string;
    showBruteForce: boolean;
    showCurrent: boolean;
    showPreview: boolean;
    showReference: boolean;
    showStable: boolean;
    showUnstable: boolean;
    smallMultiples: boolean;
    showAtlasWindows: boolean;
    showAtlasGaps: boolean;
    showAtlasSeedPoints: boolean;
    periodLabelMode: PeriodLabelMode;
    heatmapView: string;
    lyapunovColorMin: number | null;
    lyapunovColorMax: number | null;
    lyapunovMaskXBelow: number | null;
    logX: boolean;
    logY: boolean;
    showTitle: boolean;
    titleOverride: string;
    xLabel: string;
    yLabel: string;
    zLabel: string;
    colorbarLabel: string;
    showLegend: boolean;
    legendTitle: string;
    legendLabelOverrides: string;
    fontFamily: string;
    titleFontSize: number;
    axisTitleFontSize: number;
    tickFontSize: number;
    legendFontSize: number;
    colorbarFontSize: number;
    xTickFormat: string;
    yTickFormat: string;
    zTickFormat: string;
    colorbarTickFormat: string;
    exponentFormat: string;
    showExponent: string;
    stylePreset: string;
    bruteForceOpacity: number;
    pointSize: number;
    lineWidth: number;
    cloudLodTarget: number;
    exportFormat: string;
    exportTheme: string;
    exportEngine: string;
    exportWidth: number;
    exportHeight: number;
    exportScale: number;
    hiddenBranchIds: Record<string, boolean>;
    hiddenSources: Record<string, boolean>;
    hiddenGenerations: Record<string, boolean>;
    isolatedBranchId: string | null;
    hoveredBranchId: string | null;
    branchStabilityStyling: boolean;
    stableLineColor: string;
    unstableLineColor: string;
    stableLineDash: string;
    unstableLineDash: string;
    periodLabelOffsets: Record<string, { ax: number; ay: number }>;
    manualAnnotations: ManualPlotAnnotation[];
    activeManualAnnotationId: string | null;
  };
  lastRenderedPlot: {
    traces: unknown[];
    rows: Dictionary[];
    layout: Dictionary;
    // Optional lazy builder set by the overlay render path to defer the
    // expensive per-point row construction until CSV export is actually
    // requested. When present, exportCurrentPlotCsv calls it instead of
    // reading `rows` directly. Other plot kinds (brute-force, skeleton,
    // heatmap, diagnostics) still populate `rows` eagerly because their
    // volumes are bounded by decimation.
    rowBuilder?: (() => Dictionary[]) | null;
  };
  formDirty: boolean;
  formDirtySuppressed: boolean;
  lastAppliedPresetId: string | null;
  progressPollIntervalId: number | null;
  heatmapZoom: HeatmapZoom | null;
  // 2D-map → 1D slice drill-down. `slice` holds the in-progress slice
  // locus while a map is plotted; `sliceReturnKey` is the archive key of the
  // map a 1D result was sliced from (drives the "back to map" chip).
  slice: SliceState | null;
  sliceSessionId: string | null;
  sliceReturnKey: string | null;
  sliceForwardKey: string | null;
  pendingDerivedFrom: Dictionary | null;
  // Remembered cartesian/heatmap zoom-pan per session id, so re-renders (e.g.
  // clicking a slice) and switching between archived views don't snap back to
  // autorange. Cleared per axis on double-click / autorange.
  plotViews: Record<string, { x?: [number, number]; y?: [number, number] }>;
  advancedRenderContextKey: string | null;
  exportPreviewActive: boolean;
  annotationPlacementMode: AnnotationPlacementMode;
} = {
  analyses: [],
  analysisOptionSchema: [],
  analysisOptionSchemaByKey: {},
  systems: [],
  session: null,
  sessionArchive: {},
  selection: null,
  busy: false,
  analysisTimer: {
    active: false,
    startedAtMs: null,
    intervalId: null,
    baseDurationMs: 0,
    activityLabel: 'Running',
    lastDurationMs: null,
  },
  plotControls: {
    mode: 'bifurcation',
    xProperty: 'param',
    yProperty: 'x1',
    colorBy: 'period',
    legendPosition: 'right',
    showBruteForce: true,
    showCurrent: true,
    showPreview: true,
    showReference: true,
    showStable: true,
    showUnstable: true,
    smallMultiples: false,
    showAtlasWindows: true,
    showAtlasGaps: true,
    showAtlasSeedPoints: false,
    periodLabelMode: 'legend',
    heatmapView: 'period',
    lyapunovColorMin: null,
    lyapunovColorMax: null,
    lyapunovMaskXBelow: null,
    logX: false,
    logY: false,
    showTitle: true,
    titleOverride: '',
    xLabel: '',
    yLabel: '',
    zLabel: '',
    colorbarLabel: '',
    showLegend: true,
    legendTitle: '',
    legendLabelOverrides: '',
    fontFamily: 'Inter, ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif',
    titleFontSize: 18,
    axisTitleFontSize: 16,
    tickFontSize: 12,
    legendFontSize: 12,
    colorbarFontSize: 12,
    xTickFormat: '',
    yTickFormat: '',
    zTickFormat: '',
    colorbarTickFormat: '',
    exponentFormat: 'auto',
    showExponent: 'auto',
    stylePreset: 'screen',
    bruteForceOpacity: 0.35,
    pointSize: 3.2,
    lineWidth: 2.1,
    cloudLodTarget: 50000, // CLOUD_LOD_DEFAULT_TARGET (const declared later; literal avoids TDZ)
    exportFormat: 'png',
    exportTheme: 'auto',
    exportEngine: 'browser',
    exportWidth: 1800,
    exportHeight: 1000,
    exportScale: 2,
    hiddenBranchIds: {},
    hiddenSources: {},
    hiddenGenerations: {},
    isolatedBranchId: null,
    hoveredBranchId: null,
    branchStabilityStyling: false,
    stableLineColor: '#60a5fa',
    unstableLineColor: '#f87171',
    stableLineDash: 'solid',
    unstableLineDash: 'longdashdot',
    periodLabelOffsets: {},
    manualAnnotations: [],
    activeManualAnnotationId: null,
  },
  lastRenderedPlot: {
    traces: [],
    rows: [],
    layout: {},
  },
  formDirty: false,
  formDirtySuppressed: false,
  lastAppliedPresetId: null,
  progressPollIntervalId: null,
  heatmapZoom: null,
  slice: null,
  sliceSessionId: null,
  sliceReturnKey: null,
  sliceForwardKey: null,
  pendingDerivedFrom: null,
  plotViews: {},
  advancedRenderContextKey: null,
  exportPreviewActive: false,
  annotationPlacementMode: 'idle',
};

// Dense brute-force bifurcation clouds carry their structure in their point
// density, so the conservative marker cap above hollows them out (fine inner
// period-doubling bands vanish while only the outer envelope survives). WebGL
// `scattergl` comfortably renders hundreds of thousands of points, so the cloud
// gets a much higher cap — high enough that typical sweeps render in full.
const MAX_RENDERED_BRUTE_FORCE_POINTS = 600000;
// Vector exports (SVG/PDF) build one DOM/vector node per point, so dense clouds
// are stride-capped to keep the file openable. Raster export keeps every point.
const MAX_EXPORT_VECTOR_CLOUD_POINTS = 80000;
const MAX_RENDERED_ATLAS_SEEDS = 2500;
const MAX_SPECTRUM_VISIBLE_ROWS = 6000;
const PLOT_SELECT_BRANCH_TRACE_CAP = 400;
let pendingPlotResizeFrameId: number | null = null;
let pendingPlotResizeTimeoutIds: number[] = [];
let plotResizeObserver: ResizeObserver | null = null;
const STATIC_FIELD_DOC_ICON_EXCLUSIONS = new Set([
  'systemSelect',
  'applyAnalysisPresetBtn',
  'saveSessionBtn',
  'loadSessionBtn',
  'clearMatchingCacheBtn',
  'clearAllCacheBtn',
  'clearSessionBtn',
  'importLabel',
  'importDescription',
  'paramMin',
  'paramMax',
  'suggestSkeletonParamsBtn',
  'newtonTol',
  'newtonMaxIter',
  'tol',
  'maxIter',
  'gridXMin',
  'gridXMax',
  'gridXSteps',
  'gridYMin',
  'gridYMax',
  'gridYSteps',
  'mapAMin',
  'mapAMax',
  'mapASteps',
  'mapBMin',
  'mapBMax',
  'mapBSteps',
  'phaseTimeStart',
  'phaseTimeStop',
  'plotLegendPosition',
  'plotShowTitle',
  'plotTitleOverride',
  'plotXLabel',
  'plotYLabel',
  'plotZLabel',
  'plotColorbarLabel',
  'plotShowLegend',
  'plotLegendTitle',
  'plotFontFamily',
  'plotTitleFontSize',
  'plotAxisTitleFontSize',
  'plotTickFontSize',
  'plotLegendFontSize',
  'plotColorbarFontSize',
  'plotBruteForceOpacity',
  'plotPointSize',
  'plotLineWidth',
  'exportPlotFormat',
  'exportPlotTheme',
  'exportPlotEngine',
  'exportPlotWidth',
  'exportPlotHeight',
  'exportPlotScale',
  'toggleExportPreviewBtn',
  'togglePlotFullscreenBtn',
  'resetPlotControlsBtn',
  'exportPlotPngBtn',
  'exportPlotCsvBtn',
  'clickSelectionWidth',
  'manualXMin',
  'manualXMax',
  'manualYMin',
  'manualYMax',
  'applyManualSelectionBtn',
  'clearSelectionBtn',
  'previewRefineBtn',
  'applyPreviewBtn',
  'discardPreviewBtn',
]);
const NON_RUN_AFFECTING_FIELD_IDS = new Set([
  'analysisPresetSelect',
  'sessionFilePath',
  'importFilePath',
  'importConstructorName',
  'importLabel',
  'importDescription',
  'importKwargsJson',
  'plotAnnotationSelect',
  'plotAnnotationArrow',
  'plotAnnotationText',
  'plotAnnotationFontSize',
  'plotAnnotationOffsetX',
  'plotAnnotationOffsetY',
  'plotAnnotationFontColor',
  'plotAnnotationBgColor',
  'plotAnnotationBorderColor',
  'plotAnnotationArrowColor',
]);

function plotSelectModeActive() {
  return els.selectionMode?.value === 'plot';
}

function thinForPlotSelect(xs: number[], ys: number[]) {
  const count = Math.min(xs.length, ys.length);
  const cap = PLOT_SELECT_BRANCH_TRACE_CAP;
  if (count <= cap) return { x: xs, y: ys };
  const stride = Math.ceil(count / cap);
  const x: number[] = [];
  const y: number[] = [];
  for (let i = 0; i < count; i += stride) {
    x.push(xs[i]);
    y.push(ys[i]);
  }
  if (x[x.length - 1] !== xs[count - 1]) {
    x.push(xs[count - 1]);
    y.push(ys[count - 1]);
  }
  return { x, y };
}

function requiredElement<T extends HTMLElement>(elementId: string): T {
  const element = document.getElementById(elementId);
  if (!element) {
    throw new Error(`Missing required workbench element: #${elementId}`);
  }
  return element as T;
}

const els = {
  analysisType: requiredElement<HTMLSelectElement>('analysisType'),
  systemSelect: requiredElement<HTMLSelectElement>('systemSelect'),
  analysisPresetSelect: requiredElement<HTMLSelectElement>('analysisPresetSelect'),
  applyAnalysisPresetBtn: requiredElement<HTMLButtonElement>('applyAnalysisPresetBtn'),
  customizeSettingsDetails: requiredElement<HTMLDetailsElement>('customizeSettingsDetails'),
  plotControlsSection: requiredElement<HTMLElement>('plotControlsSection'),
  plotControlsEmpty: requiredElement<HTMLElement>('plotControlsEmpty'),
  sessionFilePath: requiredElement<HTMLInputElement>('sessionFilePath'),
  saveSessionBtn: requiredElement<HTMLButtonElement>('saveSessionBtn'),
  loadSessionBtn: requiredElement<HTMLButtonElement>('loadSessionBtn'),
  clearMatchingCacheBtn: requiredElement<HTMLButtonElement>('clearMatchingCacheBtn'),
  clearAllCacheBtn: requiredElement<HTMLButtonElement>('clearAllCacheBtn'),
  cacheStatus: requiredElement<HTMLSpanElement>('cacheStatus'),
  importFilePath: requiredElement<HTMLInputElement>('importFilePath'),
  importConstructorName: requiredElement<HTMLInputElement>('importConstructorName'),
  importLabel: requiredElement<HTMLInputElement>('importLabel'),
  importDescription: requiredElement<HTMLInputElement>('importDescription'),
  importKwargsJson: requiredElement<HTMLTextAreaElement>('importKwargsJson'),
  importSystemBtn: requiredElement<HTMLButtonElement>('importSystemBtn'),
  systemOptionsGrid: requiredElement<HTMLDivElement>('systemOptionsGrid'),
  analysisParametersHeading: requiredElement<HTMLElement>('analysisParametersHeading'),
  analysisParamsGrid: requiredElement<HTMLDivElement>('analysisParamsGrid'),
  bifurcationParamField: requiredElement<HTMLElement>('bifurcationParamField'),
  bifurcationParam: requiredElement<HTMLSelectElement>('bifurcationParam'),
  linkedBifurcationParams: requiredElement<HTMLSelectElement>('linkedBifurcationParams'),
  paramMin: requiredElement<HTMLInputElement>('paramMin'),
  paramMax: requiredElement<HTMLInputElement>('paramMax'),
  periodsInput: requiredElement<HTMLInputElement>('periodsInput'),
  skeletonParamsInput: requiredElement<HTMLInputElement>('skeletonParamsInput'),
  highPeriodSplitAt: requiredElement<HTMLInputElement>('highPeriodSplitAt'),
  highPeriodSkeletons: requiredElement<HTMLInputElement>('highPeriodSkeletons'),
  suggestSkeletonParamsBtn: requiredElement<HTMLButtonElement>('suggestSkeletonParamsBtn'),
  skeletonSuggestionStatus: requiredElement<HTMLSpanElement>('skeletonSuggestionStatus'),
  skeletonParamInput: requiredElement<HTMLInputElement>('skeletonParamInput'),
  bfSteps: requiredElement<HTMLInputElement>('bfSteps'),
  bfIterations: requiredElement<HTMLInputElement>('bfIterations'),
  bfTransient: requiredElement<HTMLInputElement>('bfTransient'),
  bruteForceGridCache: requiredElement<HTMLInputElement>('bruteForceGridCache'),
  lyapunovSteps: requiredElement<HTMLInputElement>('lyapunovSteps'),
  lyapunovIterations: requiredElement<HTMLInputElement>('lyapunovIterations'),
  lyapunovTransient: requiredElement<HTMLInputElement>('lyapunovTransient'),
  spectrumTimeStart: requiredElement<HTMLInputElement>('spectrumTimeStart'),
  spectrumTimeStop: requiredElement<HTMLInputElement>('spectrumTimeStop'),
  spectrumDt: requiredElement<HTMLInputElement>('spectrumDt'),
  solverSelect: requiredElement<HTMLSelectElement>('solverSelect'),
  nInitial: requiredElement<HTMLInputElement>('nInitial'),
  maxBranchesPerPeriod: requiredElement<HTMLInputElement>('maxBranchesPerPeriod'),
  ds: requiredElement<HTMLInputElement>('ds'),
  dsmax: requiredElement<HTMLInputElement>('dsmax'),
  dsmin: requiredElement<HTMLInputElement>('dsmin'),
  maxSteps: requiredElement<HTMLInputElement>('maxSteps'),
  palcAggressiveness: requiredElement<HTMLInputElement>('palcAggressiveness'),
  reseedEnabled: requiredElement<HTMLInputElement>('reseedEnabled'),
  reseedMaxAttempts: requiredElement<HTMLInputElement>('reseedMaxAttempts'),
  reseedSkeletonInitial: requiredElement<HTMLInputElement>('reseedSkeletonInitial'),
  newtonTol: requiredElement<HTMLInputElement>('newtonTol'),
  newtonMaxIter: requiredElement<HTMLInputElement>('newtonMaxIter'),
  tol: requiredElement<HTMLInputElement>('tol'),
  maxIter: requiredElement<HTMLInputElement>('maxIter'),
  fdStep: requiredElement<HTMLInputElement>('fdStep'),
  signatureParamTol: requiredElement<HTMLInputElement>('signatureParamTol'),
  signatureStateTol: requiredElement<HTMLInputElement>('signatureStateTol'),
  atlasMaxPeriod: requiredElement<HTMLInputElement>('atlasMaxPeriod'),
  atlasReconSteps: requiredElement<HTMLInputElement>('atlasReconSteps'),
  atlasReconPrecision: requiredElement<HTMLInputElement>('atlasReconPrecision'),
  atlasWindowMinSupport: requiredElement<HTMLInputElement>('atlasWindowMinSupport'),
  atlasWindowMergeGap: requiredElement<HTMLInputElement>('atlasWindowMergeGap'),
  atlasSeedPointsPerWindow: requiredElement<HTMLInputElement>('atlasSeedPointsPerWindow'),
  atlasSeedBoxPadding: requiredElement<HTMLInputElement>('atlasSeedBoxPadding'),
  atlasSkeletonRetryBudget: requiredElement<HTMLInputElement>('atlasSkeletonRetryBudget'),
  atlasContinuationRetryBudget: requiredElement<HTMLInputElement>('atlasContinuationRetryBudget'),
  atlasMaxRefinementDepth: requiredElement<HTMLInputElement>('atlasMaxRefinementDepth'),
  atlasCoverageThreshold: requiredElement<HTMLInputElement>('atlasCoverageThreshold'),
  atlasBranchSwitching: requiredElement<HTMLInputElement>('atlasBranchSwitching'),
  atlasTimeBudget: requiredElement<HTMLInputElement>('atlasTimeBudget'),
  threadedToggle: requiredElement<HTMLInputElement>('threadedToggle'),
  reuseNeighborSeeds: requiredElement<HTMLInputElement>('reuseNeighborSeeds'),
  trimToMinimalPeriod: requiredElement<HTMLInputElement>('trimToMinimalPeriod'),
  gridMapSectionHeading: requiredElement<HTMLElement>('gridMapSectionHeading'),
  basinsParameterGroup: requiredElement<HTMLDivElement>('basinsParameterGroup'),
  basinsBifParamField: requiredElement<HTMLElement>('basinsBifParamField'),
  basinsBifParam: requiredElement<HTMLInputElement>('basinsBifParam'),
  gridXMin: requiredElement<HTMLInputElement>('gridXMin'),
  gridXMax: requiredElement<HTMLInputElement>('gridXMax'),
  gridXSteps: requiredElement<HTMLInputElement>('gridXSteps'),
  gridYMin: requiredElement<HTMLInputElement>('gridYMin'),
  gridYMax: requiredElement<HTMLInputElement>('gridYMax'),
  gridYSteps: requiredElement<HTMLInputElement>('gridYSteps'),
  basinsMaxPeriod: requiredElement<HTMLInputElement>('basinsMaxPeriod'),
  basinsPrecision: requiredElement<HTMLInputElement>('basinsPrecision'),
  basinsGridCache: requiredElement<HTMLInputElement>('basinsGridCache'),
  mapAParam: requiredElement<HTMLSelectElement>('mapAParam'),
  mapBParam: requiredElement<HTMLSelectElement>('mapBParam'),
  mapALinkedParams: requiredElement<HTMLSelectElement>('mapALinkedParams'),
  mapBLinkedParams: requiredElement<HTMLSelectElement>('mapBLinkedParams'),
  mapAMin: requiredElement<HTMLInputElement>('mapAMin'),
  mapAMax: requiredElement<HTMLInputElement>('mapAMax'),
  mapASteps: requiredElement<HTMLInputElement>('mapASteps'),
  mapBMin: requiredElement<HTMLInputElement>('mapBMin'),
  mapBMax: requiredElement<HTMLInputElement>('mapBMax'),
  mapBSteps: requiredElement<HTMLInputElement>('mapBSteps'),
  mapMaxPeriod: requiredElement<HTMLInputElement>('mapMaxPeriod'),
  mapAmplitudeCutoff: requiredElement<HTMLInputElement>('mapAmplitudeCutoff'),
  mapDivergenceBailout: requiredElement<HTMLInputElement>('mapDivergenceBailout'),
  mapGridCache: requiredElement<HTMLInputElement>('mapGridCache'),
  mapAdaptiveRefinement: requiredElement<HTMLInputElement>('mapAdaptiveRefinement'),
  mapAdaptiveBudget: requiredElement<HTMLInputElement>('mapAdaptiveBudget'),
  mapAdaptiveMaxDepth: requiredElement<HTMLInputElement>('mapAdaptiveMaxDepth'),
  mapAdaptiveMinConfidence: requiredElement<HTMLInputElement>('mapAdaptiveMinConfidence'),
  mapAdaptiveConfidenceDelta: requiredElement<HTMLInputElement>('mapAdaptiveConfidenceDelta'),
  mapSeedMode: requiredElement<HTMLSelectElement>('mapSeedMode'),
  mapNeighborTransient: requiredElement<HTMLInputElement>('mapNeighborTransient'),
  mapNeighborTileSizeA: requiredElement<HTMLInputElement>('mapNeighborTileSizeA'),
  mapNeighborTileSizeB: requiredElement<HTMLInputElement>('mapNeighborTileSizeB'),
  phaseTimeStart: requiredElement<HTMLInputElement>('phaseTimeStart'),
  phaseTimeStop: requiredElement<HTMLInputElement>('phaseTimeStop'),
  phaseTailFraction: requiredElement<HTMLInputElement>('phaseTailFraction'),
  phasePoincareCrossings: requiredElement<HTMLInputElement>('phasePoincareCrossings'),
  phaseMaxSavedPoints: requiredElement<HTMLInputElement>('phaseMaxSavedPoints'),
  runBtn: requiredElement<HTMLButtonElement>('runBtn'),
  stopRunBtn: requiredElement<HTMLButtonElement>('stopRunBtn'),
  refreshSessionBtn: requiredElement<HTMLButtonElement>('refreshSessionBtn'),
  plotPanel: requiredElement<HTMLElement>('plotPanel'),
  plot: requiredElement<PlotSurfaceElement>('plot'),
  plotTitle: requiredElement<HTMLElement>('plotTitle'),
  plotSubtitle: requiredElement<HTMLElement>('plotSubtitle'),
  comparePreviewToggle: requiredElement<HTMLInputElement>('comparePreviewToggle'),
  overlayReferenceToggle: requiredElement<HTMLInputElement>('overlayReferenceToggle'),
  overlayReferenceSelect: requiredElement<HTMLSelectElement>('overlayReferenceSelect'),
  togglePlotFullscreenBtn: requiredElement<HTMLButtonElement>('togglePlotFullscreenBtn'),
  plotModeSelect: requiredElement<HTMLSelectElement>('plotModeSelect'),
  plotXProperty: requiredElement<HTMLSelectElement>('plotXProperty'),
  plotYProperty: requiredElement<HTMLSelectElement>('plotYProperty'),
  plotColorBy: requiredElement<HTMLSelectElement>('plotColorBy'),
  plotLegendPosition: requiredElement<HTMLSelectElement>('plotLegendPosition'),
  plotShowTitle: requiredElement<HTMLInputElement>('plotShowTitle'),
  plotTitleOverride: requiredElement<HTMLInputElement>('plotTitleOverride'),
  plotXLabel: requiredElement<HTMLInputElement>('plotXLabel'),
  plotYLabel: requiredElement<HTMLInputElement>('plotYLabel'),
  plotZLabel: requiredElement<HTMLInputElement>('plotZLabel'),
  plotColorbarLabel: requiredElement<HTMLInputElement>('plotColorbarLabel'),
  plotShowLegend: requiredElement<HTMLInputElement>('plotShowLegend'),
  plotLegendTitle: requiredElement<HTMLInputElement>('plotLegendTitle'),
  plotLegendLabels: requiredElement<HTMLTextAreaElement>('plotLegendLabels'),
  plotStylePreset: requiredElement<HTMLSelectElement>('plotStylePreset'),
  plotFontFamily: requiredElement<HTMLInputElement>('plotFontFamily'),
  plotTitleFontSize: requiredElement<HTMLInputElement>('plotTitleFontSize'),
  plotAxisTitleFontSize: requiredElement<HTMLInputElement>('plotAxisTitleFontSize'),
  plotTickFontSize: requiredElement<HTMLInputElement>('plotTickFontSize'),
  plotLegendFontSize: requiredElement<HTMLInputElement>('plotLegendFontSize'),
  plotColorbarFontSize: requiredElement<HTMLInputElement>('plotColorbarFontSize'),
  plotXTickFormat: requiredElement<HTMLInputElement>('plotXTickFormat'),
  plotYTickFormat: requiredElement<HTMLInputElement>('plotYTickFormat'),
  plotZTickFormat: requiredElement<HTMLInputElement>('plotZTickFormat'),
  plotColorbarTickFormat: requiredElement<HTMLInputElement>('plotColorbarTickFormat'),
  plotExponentFormat: requiredElement<HTMLSelectElement>('plotExponentFormat'),
  plotShowExponent: requiredElement<HTMLSelectElement>('plotShowExponent'),
  plotShowBruteForce: requiredElement<HTMLInputElement>('plotShowBruteForce'),
  plotShowCurrent: requiredElement<HTMLInputElement>('plotShowCurrent'),
  plotShowPreview: requiredElement<HTMLInputElement>('plotShowPreview'),
  plotShowReference: requiredElement<HTMLInputElement>('plotShowReference'),
  plotShowStable: requiredElement<HTMLInputElement>('plotShowStable'),
  plotShowUnstable: requiredElement<HTMLInputElement>('plotShowUnstable'),
  plotSmallMultiples: requiredElement<HTMLInputElement>('plotSmallMultiples'),
  plotShowAtlasWindows: requiredElement<HTMLInputElement>('plotShowAtlasWindows'),
  plotShowAtlasGaps: requiredElement<HTMLInputElement>('plotShowAtlasGaps'),
  plotShowAtlasSeedPoints: requiredElement<HTMLInputElement>('plotShowAtlasSeedPoints'),
  plotPeriodLabelMode: requiredElement<HTMLSelectElement>('plotPeriodLabelMode'),
  plotBranchMetadataActions: requiredElement<HTMLElement>('plotBranchMetadataActions'),
  resolveBranchMetadataBtn: requiredElement<HTMLButtonElement>('resolveBranchMetadataBtn'),
  clearBranchMetadataBtn: requiredElement<HTMLButtonElement>('clearBranchMetadataBtn'),
  plotBranchMetadataStatus: requiredElement<HTMLElement>('plotBranchMetadataStatus'),
  plotAnnotationControls: requiredElement<HTMLDetailsElement>('plotAnnotationControls'),
  plotAnnotationPlacementNote: requiredElement<HTMLElement>('plotAnnotationPlacementNote'),
  plotAddAnnotationBtn: requiredElement<HTMLButtonElement>('plotAddAnnotationBtn'),
  plotRetargetAnnotationBtn: requiredElement<HTMLButtonElement>('plotRetargetAnnotationBtn'),
  plotDeleteAnnotationBtn: requiredElement<HTMLButtonElement>('plotDeleteAnnotationBtn'),
  plotClearAnnotationsBtn: requiredElement<HTMLButtonElement>('plotClearAnnotationsBtn'),
  plotAnnotationSelect: requiredElement<HTMLSelectElement>('plotAnnotationSelect'),
  plotAnnotationArrow: requiredElement<HTMLInputElement>('plotAnnotationArrow'),
  plotAnnotationText: requiredElement<HTMLTextAreaElement>('plotAnnotationText'),
  plotAnnotationFontSize: requiredElement<HTMLInputElement>('plotAnnotationFontSize'),
  plotAnnotationOffsetX: requiredElement<HTMLInputElement>('plotAnnotationOffsetX'),
  plotAnnotationOffsetY: requiredElement<HTMLInputElement>('plotAnnotationOffsetY'),
  plotAnnotationFontColor: requiredElement<HTMLInputElement>('plotAnnotationFontColor'),
  plotAnnotationBgColor: requiredElement<HTMLInputElement>('plotAnnotationBgColor'),
  plotAnnotationBorderColor: requiredElement<HTMLInputElement>('plotAnnotationBorderColor'),
  plotAnnotationArrowColor: requiredElement<HTMLInputElement>('plotAnnotationArrowColor'),
  plotHeatmapView: requiredElement<HTMLSelectElement>('plotHeatmapView'),
  plotLyapunovColorMin: requiredElement<HTMLInputElement>('plotLyapunovColorMin'),
  plotLyapunovColorMax: requiredElement<HTMLInputElement>('plotLyapunovColorMax'),
  plotLyapunovMaskXBelow: requiredElement<HTMLInputElement>('plotLyapunovMaskXBelow'),
  plotLogX: requiredElement<HTMLInputElement>('plotLogX'),
  plotLogY: requiredElement<HTMLInputElement>('plotLogY'),
  plotBruteForceOpacity: requiredElement<HTMLInputElement>('plotBruteForceOpacity'),
  plotPointSize: requiredElement<HTMLInputElement>('plotPointSize'),
  plotCloudLodTarget: requiredElement<HTMLInputElement>('plotCloudLodTarget'),
  plotLineWidth: requiredElement<HTMLInputElement>('plotLineWidth'),
  plotBranchStabilityStyling: requiredElement<HTMLInputElement>('plotBranchStabilityStyling'),
  plotStableColor: requiredElement<HTMLInputElement>('plotStableColor'),
  plotUnstableColor: requiredElement<HTMLInputElement>('plotUnstableColor'),
  plotStableDash: requiredElement<HTMLSelectElement>('plotStableDash'),
  plotUnstableDash: requiredElement<HTMLSelectElement>('plotUnstableDash'),
  plotExportControls: requiredElement<HTMLDetailsElement>('plotExportControls'),
  exportPlotFormat: requiredElement<HTMLSelectElement>('exportPlotFormat'),
  exportPlotTheme: requiredElement<HTMLSelectElement>('exportPlotTheme'),
  exportPlotEngine: requiredElement<HTMLSelectElement>('exportPlotEngine'),
  exportPlotWidth: requiredElement<HTMLInputElement>('exportPlotWidth'),
  exportPlotHeight: requiredElement<HTMLInputElement>('exportPlotHeight'),
  exportPlotScale: requiredElement<HTMLInputElement>('exportPlotScale'),
  toggleExportPreviewBtn: requiredElement<HTMLButtonElement>('toggleExportPreviewBtn'),
  resetPlotControlsBtn: requiredElement<HTMLButtonElement>('resetPlotControlsBtn'),
  exportPlotPngBtn: requiredElement<HTMLButtonElement>('exportPlotPngBtn'),
  exportPlotCsvBtn: requiredElement<HTMLButtonElement>('exportPlotCsvBtn'),
  heatmapZoomRerunBtn: requiredElement<HTMLButtonElement>('heatmapZoomRerunBtn'),
  promoteToAtlasBtn: requiredElement<HTMLButtonElement>('promoteToAtlasBtn'),
  skeletonFromPhaseBtn: requiredElement<HTMLButtonElement>('skeletonFromPhaseBtn'),
  sliceBackToMapChip: requiredElement<HTMLButtonElement>('sliceBackToMapChip'),
  sliceForwardChip: requiredElement<HTMLButtonElement>('sliceForwardChip'),
  sliceSection: requiredElement<HTMLElement>('sliceSection'),
  sliceOrientation: requiredElement<HTMLSelectElement>('sliceOrientation'),
  sliceFixedLabel: requiredElement<HTMLSpanElement>('sliceFixedLabel'),
  sliceFixedValue: requiredElement<HTMLInputElement>('sliceFixedValue'),
  sliceTarget: requiredElement<HTMLSelectElement>('sliceTarget'),
  sliceUseZoomField: requiredElement<HTMLElement>('sliceUseZoomField'),
  sliceUseZoom: requiredElement<HTMLInputElement>('sliceUseZoom'),
  sliceRangeSummary: requiredElement<HTMLDivElement>('sliceRangeSummary'),
  sliceExtrapolationNote: requiredElement<HTMLDivElement>('sliceExtrapolationNote'),
  sliceStageBtn: requiredElement<HTMLButtonElement>('sliceStageBtn'),
  sliceQuickRunBtn: requiredElement<HTMLButtonElement>('sliceQuickRunBtn'),
  selectionMode: requiredElement<HTMLSelectElement>('selectionMode'),
  clickSelectionWidth: requiredElement<HTMLInputElement>('clickSelectionWidth'),
  selectionSummary: requiredElement<HTMLElement>('selectionSummary'),
  manualXMin: requiredElement<HTMLInputElement>('manualXMin'),
  manualXMax: requiredElement<HTMLInputElement>('manualXMax'),
  manualYMin: requiredElement<HTMLInputElement>('manualYMin'),
  manualYMax: requiredElement<HTMLInputElement>('manualYMax'),
  applyManualSelectionBtn: requiredElement<HTMLButtonElement>('applyManualSelectionBtn'),
  periodFilterContainer: requiredElement<HTMLDivElement>('periodFilterContainer'),
  discoverMissingPeriods: requiredElement<HTMLInputElement>('discoverMissingPeriods'),
  extendExistingOnly: requiredElement<HTMLInputElement>('extendExistingOnly'),
  refineFactor: requiredElement<HTMLInputElement>('refineFactor'),
  autoFactor: requiredElement<HTMLInputElement>('autoFactor'),
  previewNewtonTol: requiredElement<HTMLInputElement>('previewNewtonTol'),
  previewNewtonMaxIter: requiredElement<HTMLInputElement>('previewNewtonMaxIter'),
  clearSelectionBtn: requiredElement<HTMLButtonElement>('clearSelectionBtn'),
  previewRefineBtn: requiredElement<HTMLButtonElement>('previewRefineBtn'),
  applyPreviewBtn: requiredElement<HTMLButtonElement>('applyPreviewBtn'),
  discardPreviewBtn: requiredElement<HTMLButtonElement>('discardPreviewBtn'),
  snapshotMeta: requiredElement<HTMLDivElement>('snapshotMeta'),
  refinementSummary: requiredElement<HTMLDivElement>('refinementSummary'),
  showAllBranchesBtn: requiredElement<HTMLButtonElement>('showAllBranchesBtn'),
  hideAllBranchesBtn: requiredElement<HTMLButtonElement>('hideAllBranchesBtn'),
  releaseBranchIsolationBtn: requiredElement<HTMLButtonElement>('releaseBranchIsolationBtn'),
  branchTable: requiredElement<HTMLDivElement>('branchTable'),
  atlasCoverageSummary: requiredElement<HTMLDivElement>('atlasCoverageSummary'),
  atlasWindowsTable: requiredElement<HTMLDivElement>('atlasWindowsTable'),
  atlasGapsTable: requiredElement<HTMLDivElement>('atlasGapsTable'),
  historyList: requiredElement<HTMLDivElement>('historyList'),
  activityLog: requiredElement<HTMLDivElement>('activityLog'),
  statusBadge: requiredElement<HTMLSpanElement>('statusBadge'),
  executionTimeBadge: requiredElement<HTMLSpanElement>('executionTimeBadge'),
  clearSessionBtn: requiredElement<HTMLButtonElement>('clearSessionBtn'),
  tooltipPortal: requiredElement<HTMLDivElement>('tooltipPortal'),
  tooltipTitle: requiredElement<HTMLDivElement>('tooltipTitle'),
  tooltipBody: requiredElement<HTMLDivElement>('tooltipBody'),
  plotSourceFilterContainer: requiredElement<HTMLDivElement>('plotSourceFilterContainer'),
  plotGenerationFilterContainer: requiredElement<HTMLDivElement>('plotGenerationFilterContainer'),
  plotFilterToolbar: requiredElement<HTMLDivElement>('plotFilterToolbar'),
  currentAnalysisChip: requiredElement<HTMLSpanElement>('currentAnalysisChip'),
  currentSystemChip: requiredElement<HTMLSpanElement>('currentSystemChip'),
  runError: requiredElement<HTMLDivElement>('runError'),
  formDirtyBanner: requiredElement<HTMLDivElement>('formDirtyBanner'),
};

const basinsBifurcationParamHome = {
  parent: requiredElement<HTMLElement>('analysisParametersSection'),
  nextSibling: requiredElement<HTMLElement>('linkedBifurcationParamsField'),
};

const palette = {
  // Stable branches: cool-to-mixed hues (solid lines). Unstable branches:
  // distinct warm/saturated hues (dashed lines) — chosen so multiple unstable
  // branches are separable rather than a wall of near-identical reds.
  stable: ['#60a5fa', '#34d399', '#c084fc', '#f59e0b', '#22d3ee', '#f472b6'],
  unstable: ['#ef4444', '#f97316', '#eab308', '#a855f7', '#ec4899', '#f43f5e'],
  previewStable: ['#fde047', '#facc15', '#f59e0b'],
  previewUnstable: ['#fda4af', '#fb7185', '#f43f5e'],
};

function setFieldLabelText(field: HTMLElement, label: string) {
  const span = field.querySelector('span');
  if (span) {
    span.textContent = label;
  }
}

function restoreBasinsParameterSelectorHome() {
  if (els.bifurcationParamField.parentElement === basinsBifurcationParamHome.parent) {
    return;
  }
  if (basinsBifurcationParamHome.nextSibling.parentElement === basinsBifurcationParamHome.parent) {
    basinsBifurcationParamHome.parent.insertBefore(els.bifurcationParamField, basinsBifurcationParamHome.nextSibling);
    return;
  }
  basinsBifurcationParamHome.parent.appendChild(els.bifurcationParamField);
}

function syncBasinsLayout(basinsSelected: boolean) {
  if (basinsSelected) {
    if (els.bifurcationParamField.parentElement !== els.basinsParameterGroup) {
      els.basinsParameterGroup.insertBefore(els.bifurcationParamField, els.basinsBifParamField);
    }
    els.analysisParametersHeading.textContent = 'Model parameters';
    els.gridMapSectionHeading.textContent = 'Basins grid controls';
    setFieldLabelText(els.bifurcationParamField, 'Fixed parameter');
    setFieldLabelText(els.basinsBifParamField, 'Fixed value');
    return;
  }
  restoreBasinsParameterSelectorHome();
  els.analysisParametersHeading.textContent = 'Analysis parameters';
  els.gridMapSectionHeading.textContent = 'Grid / map controls';
  setFieldLabelText(els.bifurcationParamField, 'Bifurcation parameter');
  setFieldLabelText(els.basinsBifParamField, 'Basins parameter');
}

function periodHeatmapColorscale(maxPeriod) {
  const upperPeriod = Math.max(1, Math.floor(Number(maxPeriod) || 1));
  const stops = [] as [number, string][];
  for (let period = 0; period <= upperPeriod; period += 1) {
    const color = periodHeatmapColor(period);
    const lower = period / (upperPeriod + 1);
    const upper = (period + 1) / (upperPeriod + 1);
    stops.push([lower, color], [upper, color]);
  }
  return stops;
}

function periodHeatmapTicks(maxPeriod, zeroLabel = '0 / chaotic') {
  const upperPeriod = Math.max(1, Math.floor(Number(maxPeriod) || 1));
  const values = Array.from({ length: upperPeriod + 1 }, (_, period) => period);
  return {
    tickvals: values,
    ticktext: values.map((period) => (period === 0 ? zeroLabel : String(period))),
  };
}

const staticFieldDocs = {
  analysisType: 'Chooses which numerical workflow to run. Overlay combines a brute-force sweep with continuation and refinement; continuation runs the branch tracing separately; the other modes render standalone analyses.',
  systemSelect: 'Selects the built-in or imported dynamical system whose defaults populate the rest of the form.',
  analysisPresetSelect: 'Lists system-specific presets for the currently selected analysis. Colpitts presets mirror article configurations such as β sweeps and C1/C2 bifurcation maps.',
  applyAnalysisPresetBtn: 'Reset the form to the selected preset, including parameter values, sweep ranges, solver choices, and map controls.',
  sessionFilePath: 'Path on the Julia host machine where a workbench session is saved to, or loaded from, a JLD2 file.',
  clearMatchingCacheBtn: 'Delete cached workbench artifacts whose system, parameter ranges, skeleton settings, and numerics match the current form values.',
  clearAllCacheBtn: 'Delete every workbench result cache and periodic-skeleton cache file from disk so the next runs recompute from scratch.',
  clearSessionBtn: 'Clear the active session from the plot area and side panels without changing the current form settings, so you can start a fresh run visually.',
  importFilePath: 'Absolute path to either a Julia source file, a custom model manifest JSON file, or a catalog directory containing one or more model.json files.',
  importConstructorName: 'Function name inside the imported Julia file. This is required for direct .jl imports and ignored when a model.json manifest or catalog directory already defines it.',
  importLabel: 'Friendly display name shown in the system picker after the import succeeds. This applies only to direct .jl imports; manifest-backed imports should define labels in model.json.',
  importDescription: 'Short summary shown in the UI so you can tell imported systems apart later. This applies only to direct .jl imports; manifest-backed imports should define descriptions in model.json.',
  importKwargsJson: 'JSON object of numeric keyword arguments passed into the imported constructor for direct .jl imports. Manifest-backed imports should define constructorKwargs inside model.json.',
  bifurcationParam: 'Model parameter swept along the horizontal axis for 1D analyses and used as the continuation parameter in overlay runs.',
  linkedBifurcationParams: 'Additional parameters that should be swept together with the primary bifurcation parameter over the same value range. Use this for linked sweeps such as V1=V2 or C1=C2. Hold Command/Ctrl to select multiple linked sweep parameters.',
  paramMin: 'Lower bound of the selected bifurcation-parameter interval.',
  paramMax: 'Upper bound of the selected bifurcation-parameter interval.',
  periodsInput: 'Comma-separated list of orbit periods to seed and continue. Overlay and skeleton runs attempt each listed period.',
  skeletonParamsInput: 'Comma-separated parameter values where periodic skeleton seeds are searched before continuation starts.',
  highPeriodSplitAt: 'Periods above this threshold can be processed in a separate batch with stricter limits to keep high-period searches manageable.',
  highPeriodSkeletons: 'Optional skeleton-parameter values used only for periods above the split threshold.',
  suggestSkeletonParamsBtn: 'Run a coarse period scan over the current parameter interval and populate the skeleton-parameter field with representative seed locations for the requested periods.',
  skeletonParamInput: 'Single parameter value used for the standalone skeleton analysis.',
  bfSteps: 'Number of parameter samples used in the one-dimensional brute-force sweep.',
  bfIterations: 'Number of post-transient iterations or section crossings recorded per parameter sample.',
  bfTransient: 'Initial iterations or crossings discarded before measurements are recorded.',
  bruteForceGridCache: 'Reuse exact previously computed one-dimensional brute-force parameter-sample blocks when every classification-affecting setting matches. No interpolation or orbit resampling is used.',
  codim2PeriodsInput: 'Comma-separated orbit periods whose codimension-2 curves should be traced and overlaid on the current 2D parameter-plane heatmap.',
  codim2Kind: 'Select which bifurcation family to trace across the secondary-parameter sweep.',
  codim2EndpointMargin: 'Ignore slice candidates that lie too close to the primary continuation endpoints, which often removes edge artefacts from the stitched curve.',
  spectrumParamValues: 'Optional comma-separated values of the selected bifurcation parameter. Leave blank to analyze only the current fixed parameter point from Analysis parameters.',
  spectrumTimeStart: 'Integration start time for the uniformly sampled power-spectrum solve.',
  spectrumTimeStop: 'Integration stop time for the uniformly sampled power-spectrum solve.',
  spectrumDt: 'Uniform sample interval used before the FFT is computed.',
  spectrumTailFraction: 'Fraction of the saved signal retained from the tail before detrending, windowing, and FFT estimation.',
  spectrumStateIndex: 'State coordinate whose retained time tail and power spectrum are plotted.',
  spectrumWindow: 'Spectral window applied before the FFT. Hann reduces leakage; None keeps the raw detrended tail.',
  solverSelect: 'ODE integrator used for continuous systems. Auto switches to a stiff-aware choice when the ε parameter is small.',
  nInitial: 'Number of initial guesses used when searching for periodic-orbit seeds with Newton iteration.',
  maxBranchesPerPeriod: 'Upper limit on how many distinct continuation branches are kept for each requested period.',
  ds: 'Initial pseudo-arclength continuation step size.',
  dsmax: 'Largest continuation step size allowed once the branch is progressing smoothly.',
  dsmin: 'Smallest continuation step size permitted before continuation gives up.',
  maxSteps: 'Maximum number of continuation predictor-corrector steps per branch.',
  palcAggressiveness: 'PALC step-adaptation aggressiveness factor (BifurcationKit default 0.5). Higher values (e.g. 1.5–2.0) let PALC grow the step faster on flat branch regions, reducing total step count when accuracy allows.',
  reseedEnabled: 'When a continuation direction dies in the parameter interior (not at a fold PALC already traversed), extrapolate the trailing trajectory and resume from a fresh skeleton seed.',
  reseedMaxAttempts: 'Maximum re-seed attempts per continuation direction before giving up.',
  reseedSkeletonInitial: 'Initial conditions handed to the targeted skeleton search for each re-seed attempt. Higher values raise the chance of finding the continuing orbit but increase cost per attempt.',
  newtonTol: 'Newton correction tolerance used by continuation.',
  newtonMaxIter: 'Maximum Newton iterations allowed for each continuation step.',
  tol: 'Newton tolerance used while locating periodic skeleton seeds.',
  maxIter: 'Maximum Newton iterations allowed when solving for skeleton seeds.',
  fdStep: 'Finite-difference step size used when estimating Jacobians for continuous-system skeleton searches.',
  signatureParamTol: 'Tolerance used when deciding whether two branches overlap in parameter space.',
  signatureStateTol: 'Tolerance used when deciding whether two branches represent the same state-space solution family.',
  atlasMaxPeriod: 'Largest period that atlas reconnaissance should consider when the explicit period list is empty or broader coverage is desired.',
  atlasReconSteps: 'Number of coarse reconnaissance samples taken across the current parameter interval before local recovery begins.',
  atlasReconPrecision: 'Tolerance used while classifying local orbit closure errors during atlas reconnaissance.',
  atlasWindowMinSupport: 'Minimum number of reconnaissance hits required before a candidate periodic window is kept for recovery.',
  atlasWindowMergeGap: 'How many uncertain samples atlas may bridge when merging nearby windows with the same detected period.',
  atlasSeedPointsPerWindow: 'Maximum number of brute-force-derived seed points retained for each candidate window.',
  atlasSeedBoxPadding: 'Padding applied around local orbit clouds when constructing search boxes for skeleton recovery.',
  atlasSkeletonRetryBudget: 'How many representative reconnaissance samples atlas may retry per candidate window when skeleton recovery is difficult.',
  atlasContinuationRetryBudget: 'How many localized continuation retries atlas may attempt for each recovered seed.',
  atlasMaxRefinementDepth: 'Maximum recursion depth for unresolved atlas gaps. Higher values increase adaptivity and cost.',
  atlasCoverageThreshold: 'Minimum fraction of a detected window that must be covered before atlas marks it as recovered.',
  atlasBranchSwitching: 'Enable limited branch-switching / child-period probe heuristics when the atlas backend supports them.',
  atlasTimeBudget: 'Optional wall-clock budget in seconds for the atlas backend. Leave empty for no explicit time cap.',
  threadedToggle: 'When enabled, the workbench asks the Julia backend to use threaded implementations where available. This only speeds things up when the workbench server itself was launched with more than one Julia thread.',
  reuseNeighborSeeds: 'For continuous systems, reuse converged seeds from nearby parameter values to accelerate further branch discovery.',
  trimToMinimalPeriod: 'Trim each period-N continuation branch to the points whose minimal period is exactly N, dropping lower-period alias segments (a whole branch may disappear if it is entirely a lower-period alias). Off by default so the full continued curve is shown.',
  basinsBifParam: 'Fixed bifurcation-parameter value used while computing a basins-of-attraction grid.',
  gridXMin: 'Lower x bound of the initial-condition grid used for basins analyses.',
  gridXMax: 'Upper x bound of the initial-condition grid used for basins analyses.',
  gridXSteps: 'Number of x samples in the initial-condition grid.',
  gridYMin: 'Lower y bound of the initial-condition grid used for basins analyses.',
  gridYMax: 'Upper y bound of the initial-condition grid used for basins analyses.',
  gridYSteps: 'Number of y samples in the initial-condition grid.',
  basinsMaxPeriod: 'Largest period that the basins detector will attempt to classify.',
  basinsPrecision: 'Orbit-matching tolerance used when detecting the final attractor period in a basins computation.',
  basinsGridCache: 'Reuse exact previously computed basins grid cells when every classification-affecting setting matches. No interpolation is used.',
  mapAParam: 'First parameter axis used for the 2D bifurcation map.',
  mapBParam: 'Second parameter axis used for the 2D bifurcation map.',
  mapALinkedParams: 'Additional parameters set to the Map A value at every grid point. Use this for grouped axes such as C1=C2 against β. Hold Command/Ctrl to select multiple linked parameters.',
  mapBLinkedParams: 'Additional parameters set to the Map B value at every grid point. Hold Command/Ctrl to select multiple linked parameters.',
  mapAMin: 'Lower bound of parameter A in the 2D bifurcation map.',
  mapAMax: 'Upper bound of parameter A in the 2D bifurcation map.',
  mapASteps: 'Number of samples taken along parameter A.',
  mapBMin: 'Lower bound of parameter B in the 2D bifurcation map.',
  mapBMax: 'Upper bound of parameter B in the 2D bifurcation map.',
  mapBSteps: 'Number of samples taken along parameter B.',
  mapMaxPeriod: 'Largest period that the 2D bifurcation-map detector will attempt to classify at each parameter-grid point.',
  mapAmplitudeCutoff: 'Strictly positive state-amplitude cutoff used when divergent-cell bailout is enabled. Invalid or empty values fall back to 500.',
  mapDivergenceBailout: 'When enabled, stop classifying a 2D map grid cell as soon as its state exceeds the positive amplitude cutoff. This improves speed in divergent regions but should be chosen for the system scale.',
  mapGridCache: 'Reuse exact previously computed 2D map grid cells when every classification-affecting setting matches. No interpolation is used, and the option is disabled automatically whenever traversal-dependent neighbour continuation is enabled.',
  mapAdaptiveRefinement: 'When enabled for fixed-seed 2D maps, detect cells whose corner period/status/confidence differs and compute extra sparse samples near those boundaries. The dense grid is preserved; refined samples are drawn as an overlay and exported as a point cloud.',
  mapAdaptiveBudget: 'Maximum number of extra adaptive 2D map samples. Set 0 to use a conservative automatic budget based on the coarse grid size.',
  mapAdaptiveMaxDepth: 'Maximum recursive subdivision depth for adaptive 2D map boundary refinement.',
  mapAdaptiveMinConfidence: 'Optional confidence floor for adaptive 2D map refinement. Cells with any corner below this closure confidence are refined; 0 disables this trigger.',
  mapAdaptiveConfidenceDelta: 'Optional confidence-range trigger for adaptive 2D map refinement. Cells whose corner confidence range exceeds this value are refined; 0 disables this trigger.',
  mapSeedMode: 'Choose whether each 2D map cell starts from the fixed initial condition, follows neighbouring cells with the full transient budget, or uses accelerated neighbour continuation with a reduced transient. Both neighbour modes can optionally run in deterministic serpentine tiles; the neighbour modes are traversal-dependent and can differ from fixed-seed classifications in multistable regions. Full-transient neighbour continuation is primarily a branch-following / hysteresis mode and can be slower than fixed-seed maps on the same grid because the traversal is path-dependent.',
  mapNeighborTransient: 'Reduced transient crossings/iterations used after the first neighbour-seeded cell in accelerated neighbour continuation. This value is required when accelerated mode is selected; use the full-transient neighbour mode instead if you want no reduction. Smaller values speed up smooth branch-following previews but can miss period changes or diverge from fixed-seed classifications.',
  mapNeighborTileSizeA: 'Optional tile height in parameter-A rows for deterministic tiled neighbour continuation in either neighbour mode. Leave blank or set 0 to keep one global serpentine sweep.',
  mapNeighborTileSizeB: 'Optional tile width in parameter-B columns for deterministic tiled neighbour continuation in either neighbour mode. Leave blank or set 0 to keep one global serpentine sweep.',
  phaseTimeStart: 'Start time for the fixed-parameter phase-portrait integration.',
  phaseTimeStop: 'Stop time for the fixed-parameter phase-portrait integration.',
  phaseTailFraction: 'Fraction of the final trajectory retained in the rendered phase portrait after transients.',
  phasePoincareCrossings: 'Maximum number of Poincaré section crossings highlighted on the phase portrait.',
  phaseMaxSavedPoints: 'Maximum number of trajectory samples retained from the ODE solve; set to 0 to keep every saved solver step.',
  overlayReferenceToggle: 'When enabled, draw a previously run compatible brute-force or continuation result on top of the current plot so you can compare analyses after switching modes.',
  overlayReferenceSelect: 'Choose which earlier session for the same system should be overlaid. Brute-force sessions can receive continuation branches, and continuation sessions can receive brute-force point clouds.',
  plotModeSelect: 'Switch between the classic bifurcation view, a state-space / Poincaré projection view, and a branch-diagnostics summary view without rerunning the analysis.',
  plotXProperty: 'Property shown on the horizontal axis for the current plot mode. Available choices depend on the result data returned by the active session.',
  plotYProperty: 'Property shown on the vertical axis for the current plot mode. Choose state coordinates, continuation metrics, or derived branch diagnostics after the run completes.',
  plotColorBy: 'Controls how traces and branch points are color-grouped, for example by period, stability, branch id, source, or generation.',
  plotLegendPosition: 'Dock the trace legend outside the plotting area. Right keeps a vertical legend beside the chart, while bottom places it underneath without covering data.',
  plotShowTitle: 'Show or hide the Plotly figure title. Scientific articles often prefer the title off and rely on the caption instead.',
  plotTitleOverride: 'Optional figure-title override. Leave blank to keep the default analysis title.',
  plotXLabel: 'Optional horizontal-axis label override applied to the live plot and image exports.',
  plotYLabel: 'Optional vertical-axis label override applied to the live plot and image exports.',
  plotZLabel: 'Optional depth-axis label override for 3D phase portraits.',
  plotColorbarLabel: 'Optional colorbar label override for heatmaps and time-colored phase portraits.',
  plotShowLegend: 'Show or hide the legend in both the live workbench plot and exported figures.',
  plotLegendTitle: 'Optional legend title for publication figures.',
  plotLegendLabels: 'Optional legend label replacements. Enter one rule per line as “Current label => Replacement label”.',
  plotStylePreset: 'Screen keeps the current interactive styling. Paper color uses a restrained publication palette. Paper grayscale uses monochrome colors, line dashes, and marker shapes for print-safe figures. Paper filled applies publication-style filled heatmap regions and a paper-friendly Lyapunov field treatment where supported.',
  plotFontFamily: 'CSS font-family stack applied to titles, axes, ticks, legends, and colorbars. Use a journal-approved family such as Times New Roman, STIX, or Latin Modern if available on your machine.',
  plotTitleFontSize: 'Font size for the figure title.',
  plotAxisTitleFontSize: 'Font size for x/y/z axis titles.',
  plotTickFontSize: 'Font size for axis tick labels and the base plot font.',
  plotLegendFontSize: 'Font size for legend labels and legend title.',
  plotColorbarFontSize: 'Font size for colorbar titles and tick labels.',
  plotXTickFormat: 'Optional Plotly tick-format string for the x axis, for example .3e, .2f, or ~s.',
  plotYTickFormat: 'Optional Plotly tick-format string for the y axis.',
  plotZTickFormat: 'Optional Plotly tick-format string for the z axis in 3D phase portraits.',
  plotColorbarTickFormat: 'Optional Plotly tick-format string for heatmap and trajectory colorbars.',
  plotExponentFormat: 'Choose how scientific-notation exponents are rendered on axes and colorbars.',
  plotShowExponent: 'Choose whether exponents appear on all ticks, just the first/last tick, or are hidden.',
  plotShowBruteForce: 'Toggle the brute-force point cloud on and off without rerunning the analysis.',
  plotShowCurrent: 'Toggle the current snapshot branches on and off.',
  plotShowPreview: 'Toggle preview branches on and off when a refinement preview exists.',
  plotShowReference: 'Toggle the saved/reference overlay source independently from the main session layers.',
  plotShowStable: 'Show or hide stable branches and points.',
  plotShowUnstable: 'Show or hide unstable branches and points.',
  plotSmallMultiples: 'Split visible periods into vertically stacked subplots for easier comparison.',
  plotShowAtlasWindows: 'Draw translucent atlas window bands on top of the bifurcation view.',
  plotShowAtlasGaps: 'Draw unresolved atlas gap bands on top of the bifurcation view.',
  plotShowAtlasSeedPoints: 'Draw optional atlas seed markers extracted from recovered branches.',
  plotPeriodLabelMode: 'Choose how continuation/atlas branch periods are labeled: in the trace legend, as draggable plot annotations, or hidden. Legend and annotation period labels are mutually exclusive.',
  resolveBranchMetadataBtn: 'Compute optional attractor-family and observed-seed-basin metadata from existing branch data. This can take a few seconds on large atlas sessions but does not rerun the analysis.',
  clearBranchMetadataBtn: 'Remove resolved attractor grouping metadata from this session view.',
  plotAnnotationControls: 'Create publication annotations that persist with the session UI state and export with the figure.',
  plotAnnotationSelect: 'Choose an existing manual annotation to edit.',
  plotAnnotationArrow: 'Draw an arrow from the annotation text box to its target point.',
  plotAnnotationText: 'Annotation text. Line breaks are preserved.',
  plotAnnotationFontSize: 'Manual annotation text size.',
  plotAnnotationOffsetX: 'Horizontal text-box offset, in screen pixels, from the arrow target.',
  plotAnnotationOffsetY: 'Vertical text-box offset, in screen pixels, from the arrow target.',
  plotAnnotationFontColor: 'Manual annotation text colour.',
  plotAnnotationBgColor: 'Manual annotation background colour.',
  plotAnnotationBorderColor: 'Manual annotation border colour.',
  plotAnnotationArrowColor: 'Manual annotation arrow colour.',
  plotHeatmapView: 'For Lyapunov-enabled 2D maps or direct Lyapunov-field analyses, switch the displayed heatmap view without rerunning.',
  plotBruteForceOpacity: 'Opacity of the brute-force cloud layer in overlay plots.',
  plotPointSize: 'Marker size used for branch points and scatter views.',
  plotCloudLodTarget: 'Maximum points drawn for the brute-force / atlas cloud. Higher shows more detail but interacts less smoothly; the plot keeps full coverage of every region and resamples as you zoom. Capped at the points actually available, and exports always use the full cloud.',
  plotLineWidth: 'Line width used for continuation traces.',
  plotBranchStabilityStyling: 'Colour and dash every stable branch one way and every unstable branch another, overriding the colour-by mode for continuation/atlas branch lines. Applies to both the on-screen plot and exports.',
  plotStableColor: 'Line and marker colour for all stable branches when "Style branches by stability" is on.',
  plotUnstableColor: 'Line and marker colour for all unstable branches when "Style branches by stability" is on.',
  plotStableDash: 'Line dash pattern for stable branches when "Style branches by stability" is on.',
  plotUnstableDash: 'Line dash pattern for unstable branches when "Style branches by stability" is on.',
  exportPlotFormat: 'Choose between raster PNG export and vector SVG or PDF export for publication workflows.',
  exportPlotTheme: 'Select whether image exports should follow the browser theme or force a light or dark figure style.',
  exportPlotEngine: 'For heatmap-style plots, choose between the in-browser Plotly export and a backend PNG export that reuses the stored workbench session/result, keeps the UI responsive, and supports stop requests.',
  exportPlotWidth: 'Export image width in pixels before any additional scaling is applied.',
  exportPlotHeight: 'Export image height in pixels before any additional scaling is applied.',
  exportPlotScale: 'Additional Plotly image scale factor. Higher values increase raster detail for PNG exports; vector SVG/PDF exports ignore this value.',
  toggleExportPreviewBtn: 'Preview the selected export theme directly on the main plot, then return to the normal interactive styling once you are happy with the export look.',
  togglePlotFullscreenBtn: 'Expand the center plot panel into browser fullscreen mode for focused inspection, then press Escape or click again to return to the workbench layout.',
  resetPlotControlsBtn: 'Restore the plot styling, view toggles, and export options to their default interactive configuration.',
  exportPlotPngBtn: 'Export the current rendered plot using the selected image format and export settings.',
  exportPlotCsvBtn: 'Export the currently visible plotted data as CSV.',
  selectionMode: 'How the refinement region is chosen: drag on the plot, click near a branch, or type the interval manually.',
  clickSelectionWidth: 'Width of the parameter window synthesized around a clicked point when click-selection mode is active.',
  manualXMin: 'Manual lower x boundary for overlay refinement.',
  manualXMax: 'Manual upper x boundary for overlay refinement.',
  manualYMin: 'Optional manual lower y boundary used to restrict refinement to a vertical slice of the plot.',
  manualYMax: 'Optional manual upper y boundary used to restrict refinement to a vertical slice of the plot.',
  discoverMissingPeriods: 'When enabled, the preview also tries to recover selected periods that do not currently intersect the chosen region.',
  extendExistingOnly: 'Only extend intersecting branches into uncovered parts of the selected interval; leave already covered portions unchanged instead of regenerating them at smaller step sizes.',
  refineFactor: 'How much to shrink the continuation step size during preview refinement. Larger values produce denser refined branches.',
  previewNewtonTol: 'Optional Newton tolerance override applied only during preview refinement.',
  previewNewtonMaxIter: 'Optional Newton-iteration cap applied only during preview refinement.',
  autoFactor: 'Let the workbench estimate a refinement factor automatically from the local branch spacing.',
  comparePreviewToggle: 'When enabled, draw the preview branches on top of the current snapshot for before/after comparison.',
};

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function formatElapsedClock(ms) {
  const safeMs = Math.max(0, Number.isFinite(ms) ? ms : 0);
  const totalTenths = Math.floor(safeMs / 100);
  const tenths = totalTenths % 10;
  const totalSeconds = Math.floor(totalTenths / 10);
  const seconds = totalSeconds % 60;
  const minutes = Math.floor(totalSeconds / 60) % 60;
  const hours = Math.floor(totalSeconds / 3600);
  if (hours > 0) {
    return `${hours}:${String(minutes).padStart(2, '0')}:${String(seconds).padStart(2, '0')}.${tenths}`;
  }
  return `${String(minutes).padStart(2, '0')}:${String(seconds).padStart(2, '0')}.${tenths}`;
}

function formatDurationSummary(ms) {
  const safeMs = Math.max(0, Number.isFinite(ms) ? ms : 0);
  if (safeMs < 1000) return `${Math.round(safeMs)} ms`;
  const seconds = safeMs / 1000;
  return `${seconds.toFixed(seconds >= 10 ? 1 : 2)} s`;
}

function formatCompactNumber(value, digits = 4) {
  const numeric = Number(value);
  if (!Number.isFinite(numeric)) return String(value ?? '');
  return numeric.toFixed(digits).replace(/\.0+$/, '').replace(/(\.\d*?)0+$/, '$1');
}

function formatSelectionBound(value, digits = 4) {
  const numeric = Number(value);
  if (numeric === Infinity) return 'Infinity';
  if (numeric === -Infinity) return '-Infinity';
  if (!Number.isFinite(numeric)) return String(value ?? '');
  return numeric.toFixed(digits);
}

function activeRefinementParamLabel(session = state.session) {
  return String(
    session?.previewSnapshot?.refinementSummary?.[0]?.paramName
    || session?.currentSnapshot?.refinementSummary?.[0]?.paramName
    || session?.runConfig?.bifurcationParam
    || session?.plot?.layout?.xTitle
    || 'param',
  );
}

function describePeriodSubset(periods = []) {
  if (!periods.length) return 'all selected periods';
  return periods.map((period) => `P${period}`).join(', ');
}

function describeSelection(selection, paramLabel = activeRefinementParamLabel()) {
  if (!selection) return 'no active interval';
  return `${paramLabel} ∈ [${formatSelectionBound(selection.xMin)}, ${formatSelectionBound(selection.xMax)}], y ∈ [${formatSelectionBound(selection.yMin, 3)}, ${formatSelectionBound(selection.yMax, 3)}]`;
}

function selectionPlaceholderText() {
  if (!state.session?.supportsRefinement) {
    return 'Overlay and atlas sessions support plot, click, and manual interval selection.';
  }
  return 'No region selected yet. Drag/lasso the plot, click a branch, or enter a manual interval. Press Escape or use Clear selection to remove it.';
}

function refreshSelectionSummary() {
  els.selectionSummary.textContent = state.selection
    ? `${describeSelection(state.selection)}. Press Escape, deselect the plot, or use Clear selection to remove it.`
    : selectionPlaceholderText();
}

function syncManualInputsFromSelection(selection) {
  if (!selection) return;
  els.manualXMin.value = Number.isFinite(selection.xMin) ? String(selection.xMin) : '';
  els.manualXMax.value = Number.isFinite(selection.xMax) ? String(selection.xMax) : '';
  els.manualYMin.value = Number.isFinite(selection.yMin) ? String(selection.yMin) : '';
  els.manualYMax.value = Number.isFinite(selection.yMax) ? String(selection.yMax) : '';
}

function setExecutionBadge(label, tone = 'idle', title = '') {
  if (!els.executionTimeBadge) return;
  els.executionTimeBadge.textContent = label;
  els.executionTimeBadge.className = `timing-badge ${tone}`;
  els.executionTimeBadge.title = title || label;
}

function setSkeletonSuggestionStatus(message = '', tone = 'muted') {
  if (!els.skeletonSuggestionStatus) return;
  els.skeletonSuggestionStatus.textContent = message;
  els.skeletonSuggestionStatus.className = tone === 'error' ? 'status-text error' : 'muted status-text';
}

function clearAnalysisTimer() {
  if (state.analysisTimer.intervalId) {
    clearInterval(state.analysisTimer.intervalId);
  }
  state.analysisTimer.active = false;
  state.analysisTimer.startedAtMs = null;
  state.analysisTimer.intervalId = null;
  state.analysisTimer.baseDurationMs = 0;
  state.analysisTimer.activityLabel = 'Running';
}

function startAnalysisTimer(baseDurationMs = 0, activityLabel = 'Running') {
  clearAnalysisTimer();
  state.analysisTimer.active = true;
  state.analysisTimer.startedAtMs = performance.now();
  state.analysisTimer.baseDurationMs = Math.max(0, Number.isFinite(baseDurationMs) ? baseDurationMs : 0);
  state.analysisTimer.activityLabel = activityLabel;
  const tick = () => {
    const elapsedMs = state.analysisTimer.baseDurationMs + (performance.now() - state.analysisTimer.startedAtMs);
    state.analysisTimer.lastDurationMs = elapsedMs;
    setExecutionBadge(
      `${state.analysisTimer.activityLabel} · ${formatElapsedClock(elapsedMs)}`,
      'running',
      `Current ${String(state.analysisTimer.activityLabel || 'analysis').toLowerCase()} elapsed time: ${formatDurationSummary(elapsedMs)}`,
    );
  };
  tick();
  state.analysisTimer.intervalId = window.setInterval(tick, 100);
}

function rememberCompletedAnalysis(durationMs, tone = 'complete', { cacheHit = false } = {}) {
  clearAnalysisTimer();
  state.analysisTimer.lastDurationMs = Math.max(0, Number.isFinite(durationMs) ? durationMs : 0);
  if (tone === 'error') {
    setExecutionBadge(
      `Failed · ${formatElapsedClock(state.analysisTimer.lastDurationMs)}`,
      'error',
      `Latest analysis failed after ${formatDurationSummary(state.analysisTimer.lastDurationMs)}`,
    );
    return;
  }
  if (tone === 'aborted') {
    setExecutionBadge(
      `Stopped · ${formatElapsedClock(state.analysisTimer.lastDurationMs)}`,
      'idle',
      `Analysis stopped by user after ${formatDurationSummary(state.analysisTimer.lastDurationMs)}`,
    );
    return;
  }
  const suffix = cacheHit ? ' (cached)' : '';
  setExecutionBadge(
    `Last analysis · ${formatElapsedClock(state.analysisTimer.lastDurationMs)}${suffix}`,
    'complete',
    cacheHit
      ? `Latest analysis served from cache · ${formatDurationSummary(state.analysisTimer.lastDurationMs)}`
      : `Latest completed analysis runtime: ${formatDurationSummary(state.analysisTimer.lastDurationMs)}`,
  );
}

function syncExecutionBadgeFromSession(session) {
  if (state.analysisTimer.active) return;
  if (session && Number.isFinite(session.analysisRuntimeMs) && session.analysisRuntimeMs > 0) {
    rememberCompletedAnalysis(session.analysisRuntimeMs, 'complete', { cacheHit: !!session.cacheHit });
    return;
  }
  if (!session && !Number.isFinite(state.analysisTimer.lastDurationMs)) {
    setExecutionBadge('No analysis run yet', 'idle', 'Execution time for the latest completed analysis appears here.');
  }
}

let activeTooltipTriggerElement: HTMLElement | null = null;

function createTooltipTriggerElement() {
  const trigger = document.createElement('button');
  trigger.type = 'button';
  trigger.className = 'tooltip-icon tooltip-trigger';
  trigger.textContent = 'ⓘ';
  trigger.setAttribute('aria-haspopup', 'true');
  trigger.setAttribute('aria-expanded', 'false');
  return trigger;
}

function ensureTooltipIcon(span) {
  if (!span) return null;
  let icon = span.querySelector('.tooltip-trigger');
  if (!(icon instanceof HTMLElement)) {
    icon = createTooltipTriggerElement();
    span.appendChild(icon);
  }
  return icon;
}

function tooltipTitleForElement(element) {
  return element?.dataset?.tooltipTitle || '';
}

function tooltipBodyForElement(element) {
  return element?.dataset?.tooltipBody || '';
}

function extractLabelText(span) {
  if (!span) return '';
  return Array.from(span.childNodes as NodeListOf<ChildNode>)
    .filter((node) => !(node.nodeType === Node.ELEMENT_NODE && (node as Element).classList?.contains('tooltip-icon')))
    .map((node) => node.textContent || '')
    .join('')
    .trim();
}

function setTooltipData(element, title, body) {
  if (!element) return;
  if (!body) {
    delete element.dataset.tooltipTitle;
    delete element.dataset.tooltipBody;
    element.removeAttribute('data-has-tooltip');
    element.removeAttribute('aria-description');
    return;
  }
  element.dataset.tooltipTitle = title || '';
  element.dataset.tooltipBody = body;
  element.dataset.hasTooltip = 'true';
  element.setAttribute('aria-description', body);
}

function activeTooltipTarget() {
  return activeTooltipTriggerElement;
}

function positionTooltip(target) {
  if (!els.tooltipPortal || !target || els.tooltipPortal.hidden) return;
  const padding = 12;
  const gap = 10;
  const targetRect = target.getBoundingClientRect();
  const tooltipRect = els.tooltipPortal.getBoundingClientRect();
  let left = targetRect.left + (targetRect.width / 2) - (tooltipRect.width / 2);
  left = Math.min(window.innerWidth - tooltipRect.width - padding, Math.max(padding, left));

  let top = targetRect.top - tooltipRect.height - gap;
  if (top < padding) {
    top = targetRect.bottom + gap;
  }
  top = Math.min(window.innerHeight - tooltipRect.height - padding, Math.max(padding, top));

  els.tooltipPortal.style.left = `${left}px`;
  els.tooltipPortal.style.top = `${top}px`;
}

function hideTooltip() {
  if (!els.tooltipPortal) return;
  if (activeTooltipTriggerElement) {
    activeTooltipTriggerElement.setAttribute('aria-expanded', 'false');
  }
  activeTooltipTriggerElement = null;
  els.tooltipPortal.classList.remove('visible');
  els.tooltipPortal.setAttribute('aria-hidden', 'true');
  els.tooltipPortal.hidden = true;
}

function showTooltip(target) {
  if (!els.tooltipPortal || !target) return;
  const title = tooltipTitleForElement(target);
  const body = tooltipBodyForElement(target);
  if (!body) {
    hideTooltip();
    return;
  }

  els.tooltipTitle.textContent = title;
  els.tooltipTitle.hidden = !title;
  els.tooltipBody.textContent = body;
  if (activeTooltipTriggerElement && activeTooltipTriggerElement !== target) {
    activeTooltipTriggerElement.setAttribute('aria-expanded', 'false');
  }
  activeTooltipTriggerElement = target;
  activeTooltipTriggerElement.setAttribute('aria-expanded', 'true');
  els.tooltipPortal.hidden = false;
  els.tooltipPortal.setAttribute('aria-hidden', 'false');
  positionTooltip(target);
  requestAnimationFrame(() => {
    positionTooltip(target);
    els.tooltipPortal.classList.add('visible');
  });
}

function resolveTooltipTarget(eventTarget) {
  return eventTarget?.closest?.('.tooltip-trigger[data-has-tooltip="true"]') || null;
}

function initializeTooltips() {
  document.addEventListener('click', (event) => {
    const target = resolveTooltipTarget(event.target);
    if (target) {
      event.preventDefault();
      event.stopPropagation();
      if (activeTooltipTarget() === target && !els.tooltipPortal.hidden) {
        hideTooltip();
      } else {
        showTooltip(target);
      }
      return;
    }
    if (!els.tooltipPortal.hidden && !els.tooltipPortal.contains(event.target as Node)) {
      hideTooltip();
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') {
      hideTooltip();
      return;
    }
    const target = resolveTooltipTarget(event.target);
    if (!target) return;
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      if (activeTooltipTarget() === target && !els.tooltipPortal.hidden) {
        hideTooltip();
      } else {
        showTooltip(target);
      }
    }
  });

  document.addEventListener('mouseout', (event) => {
    const activeTarget = activeTooltipTarget();
    if (!activeTarget || activeTarget !== resolveTooltipTarget(event.target)) return;
    const relatedTarget = event.relatedTarget as Node | null;
    if (relatedTarget && (activeTarget.contains(relatedTarget) || els.tooltipPortal.contains(relatedTarget))) return;
    hideTooltip();
  });

  els.tooltipPortal.addEventListener('mouseleave', (event) => {
    const relatedTarget = event.relatedTarget as Node | null;
    const activeTarget = activeTooltipTarget();
    if (relatedTarget && ((activeTarget && activeTarget.contains(relatedTarget)) || els.tooltipPortal.contains(relatedTarget))) return;
    hideTooltip();
  });

  window.addEventListener('scroll', () => {
    const target = activeTooltipTarget();
    if (target) positionTooltip(target);
  }, true);

  window.addEventListener('resize', () => {
    const target = activeTooltipTarget();
    if (target) positionTooltip(target);
  });
}

function decorateFieldLabel(span, description) {
  if (!span) return;
  const labelText = extractLabelText(span);
  if (!description) {
    span.querySelector('.tooltip-trigger')?.remove();
    return;
  }
  span.classList.add('field-label');
  const icon = ensureTooltipIcon(span);
  setTooltipData(icon, labelText, description);
  if (labelText && icon) {
    icon.setAttribute('aria-label', `${labelText}: more information`);
  }
}

function shouldShowStaticFieldDocIcon(controlId: string): boolean {
  return !!controlId && !STATIC_FIELD_DOC_ICON_EXCLUSIONS.has(controlId);
}

function ensureStandaloneTooltipTrigger(control, title, description) {
  if (!control?.parentElement) return;
  let trigger = Array.from(control.parentElement.children).find((child) => (
    child instanceof HTMLElement
    && child.classList.contains('tooltip-trigger')
    && child.dataset.tooltipOwner === control.id
  )) as HTMLElement | undefined;
  if (!description) {
    if (trigger instanceof HTMLElement) trigger.remove();
    return;
  }
  if (!(trigger instanceof HTMLElement)) {
    trigger = createTooltipTriggerElement();
    trigger.classList.add('tooltip-trigger-standalone');
    trigger.dataset.tooltipOwner = control.id;
    control.insertAdjacentElement('afterend', trigger);
  }
  setTooltipData(trigger, title, description);
  trigger.setAttribute('aria-label', `${title}: more information`);
}

function applyFieldDocToControl(control, description, { showIcon = true } = {}) {
  if (!control) return;
  const label = control.closest('label');
  const span = label?.querySelector('span');
  if (span) {
    decorateFieldLabel(span, showIcon ? description : '');
    setTooltipData(control, '', '');
    return;
  }
  const title = (control.textContent || control.getAttribute('aria-label') || control.id || '').trim();
  ensureStandaloneTooltipTrigger(control, title, showIcon ? description : '');
}

function applyStaticFieldDocs() {
  Object.entries(staticFieldDocs).forEach(([id, description]) => {
    applyFieldDocToControl(document.getElementById(id), description, { showIcon: shouldShowStaticFieldDocIcon(id) });
  });
}

function applySchemaFieldDocs() {
  state.analysisOptionSchema.forEach((descriptor) => {
    if (descriptor.compatOnly === true) return;
    const control = optionDescriptorControl(descriptor);
    if (!control) return;
    applyFieldDocToControl(control, descriptor.doc || '');
  });
}

// Give every panel section an accessible name from its heading, so each becomes
// a navigable region landmark for screen readers (a `<section>` without a label
// is not exposed as a landmark). Runs once at startup; covers current and any
// future sections without per-section HTML edits.
function applySectionLabels() {
  let counter = 0;
  document.querySelectorAll('.app-main section').forEach((section) => {
    const heading = section.querySelector('h2, h3');
    if (!heading) return;
    if (!heading.id) {
      counter += 1;
      heading.id = `section-heading-${counter}`;
    }
    section.setAttribute('aria-labelledby', heading.id);
  });
}

function setVisibility(elementId, visible) {
  const element = document.getElementById(elementId);
  if (!element) return;
  if (!visible) {
    const activeTarget = activeTooltipTarget();
    if (activeTarget && element.contains(activeTarget)) {
      hideTooltip();
    }
  }
  element.hidden = !visible;
}

function updateAnalysisVisibility() {
  const analysis = els.analysisType.value;
  const spec = currentSystemSpec();
  syncAdvancedOptionsForContext(spec);
  const isContinuous = spec?.kind === 'continuous';
  const visibilityContext = currentOptionVisibilityContext();
  const visibleFields = new Set(visibleOptionFieldIds(
    state.analysisOptionSchema,
    analysis,
    spec?.kind,
    visibilityContext,
  ));
  const visibleGroups = new Set(visibleOptionGroups(
    state.analysisOptionSchema,
    analysis,
    spec?.kind,
    visibilityContext,
  ));
  const basinsSelected = visibleGroups.has('basins');
  const showSystemOptions = visibleConstructorOptions(spec).length > 0;
  const showParamRange = visibleFields.has('paramMinField') || visibleFields.has('paramMaxField');
  const showSkeletonSuggestActions = visibleFields.has('skeletonParamsField') || visibleFields.has('skeletonParamField');
  const showHighPeriodGroup = visibleFields.has('highPeriodSplitAtField') || visibleFields.has('highPeriodSkeletonsField');
  const showAnalysisBifurcationParam = visibleFields.has('bifurcationParamField') && !basinsSelected;
  const showAnalysisParameters = els.analysisParamsGrid.childElementCount > 0
    || showAnalysisBifurcationParam
    || visibleFields.has('linkedBifurcationParamsField')
    || showParamRange;
  const showBasinsParameterGroup = basinsSelected
    && (visibleFields.has('bifurcationParamField') || visibleFields.has('basinsBifParamField'));
  const showSkeletonSetup = visibleFields.has('periodsField')
    || showSkeletonSuggestActions
    || showHighPeriodGroup;
  const capabilities = analysisCapabilitiesForType(analysis);
  const viewToggles = new Set(capabilities.viewToggles || []);

  syncBasinsLayout(basinsSelected);

  setVisibility('modelOptionsSection', showSystemOptions);
  setVisibility('analysisParametersSection', showAnalysisParameters);
  setVisibility('paramRangeGroup', showParamRange);
  setVisibility('skeletonSetupSection', showSkeletonSetup);
  state.analysisOptionSchema.forEach((descriptor) => {
    if (descriptor.fieldId) {
      setVisibility(descriptor.fieldId, visibleFields.has(descriptor.fieldId));
    }
  });
  Object.entries(advancedOptionGroupContainers).forEach(([group, container]) => {
    const descriptors = renderableAdvancedDescriptors(group, analysis, spec?.kind);
    const anyVisible = descriptors.some((descriptor) => !descriptor.fieldId || visibleFields.has(descriptor.fieldId));
    setVisibility(container.detailsId, anyVisible);
  });
  setVisibility('skeletonSuggestActions', showSkeletonSuggestActions);
  setVisibility('highPeriodGroup', showHighPeriodGroup);

  setVisibility('bruteForceSection', visibleGroups.has('brute_force'));
  setVisibility('lyapunovSection', visibleGroups.has('lyapunov'));
  setVisibility('codim2Section', visibleGroups.has('codim2'));
  setVisibility('spectrumSection', visibleGroups.has('spectrum'));

  setVisibility('solverSection', visibleGroups.has('solver'));
  setVisibility('palcNumericsSection', visibleGroups.has('continuation'));
  setVisibility('atlasSection', visibleGroups.has('atlas'));
  setVisibility('plotShowAtlasWindowsField', viewToggles.has('atlasWindows'));
  setVisibility('plotShowAtlasGapsField', viewToggles.has('atlasGaps'));
  setVisibility('plotShowAtlasSeedPointsField', viewToggles.has('atlasSeedPoints'));

  setVisibility('gridMapSection', visibleGroups.has('basins') || visibleGroups.has('map'));
  setVisibility('basinsParameterGroup', showBasinsParameterGroup);
  setVisibility('gridXGroup', visibleFields.has('gridXMinField') || visibleFields.has('gridXMaxField') || visibleFields.has('gridXStepsField'));
  setVisibility('gridYGroup', visibleFields.has('gridYMinField') || visibleFields.has('gridYMaxField') || visibleFields.has('gridYStepsField'));
  setVisibility('basinsPeriodicityGroup', visibleFields.has('basinsMaxPeriodField') || visibleFields.has('basinsPrecisionField'));
  setVisibility('mapParamGroup', visibleFields.has('mapAParamField') || visibleFields.has('mapBParamField'));
  setVisibility('mapARangeGroup', visibleFields.has('mapAMinField') || visibleFields.has('mapAMaxField') || visibleFields.has('mapAStepsField'));
  setVisibility('mapBRangeGroup', visibleFields.has('mapBMinField') || visibleFields.has('mapBMaxField') || visibleFields.has('mapBStepsField'));
  setVisibility('mapPeriodicityGroup', visibleFields.has('mapMaxPeriodField') || visibleFields.has('mapAmplitudeCutoffField'));
  setVisibility('mapPerformanceGroup', visibleFields.has('mapDivergenceBailoutField') || visibleFields.has('mapGridCacheField'));
  setVisibility('mapAdaptiveRefinementGroup', visibleFields.has('mapAdaptiveRefinementField') || visibleFields.has('mapAdaptiveBudgetField') || visibleFields.has('mapAdaptiveMaxDepthField') || visibleFields.has('mapAdaptiveMinConfidenceField') || visibleFields.has('mapAdaptiveConfidenceDeltaField'));
  setVisibility('phasePortraitSection', visibleGroups.has('phase') && isContinuous);
  setVisibility('branchResultsSection', capabilities.producesBranches === true);
  syncGridCacheControls();
  syncMapDivergenceControls();
  syncMapAdaptiveControls();
  syncSweptParameterInputs();
  updateHeaderContextChips();
  syncRunValidation();
}

function updateHeaderContextChips() {
  renderHeaderContextChips(
    {
      analysisChip: els.currentAnalysisChip,
      systemChip: els.currentSystemChip,
    },
    currentAnalysisSpec(),
    currentSystemSpec(),
  );
}

function updateSessionActionVisibility(session = state.session) {
  const analysis = session?.analysisType || els.analysisType.value;
  const capabilities = analysisCapabilitiesForType(analysis);
  // Refinement affordances stay hidden until an analysis has actually run, so the
  // right panel is quiet pre-run instead of showing controls with nothing to act on.
  const supportsRefinement = !!session && (session.supportsRefinement === true || capabilities.supportsRefinement === true);
  const supportsOverlayReference = ['atlas', 'continuation', 'brute_force'].includes(analysis);

  setVisibility('comparePreviewField', supportsRefinement);
  setVisibility('overlayReferenceToggleField', supportsOverlayReference);
  setVisibility('overlayReferenceSelectField', supportsOverlayReference && els.overlayReferenceToggle.checked);
  setVisibility('refinementSection', supportsRefinement);

  // Contextual cross-analysis shortcuts, keyed to the plotted session.
  setVisibility('promoteToAtlasBtn', session?.analysisType === 'continuation');
  setVisibility('skeletonFromPhaseBtn', session?.analysisType === 'phase_portrait');
}

function sessionArchiveKey(session) {
  return `${session.systemKey}:${session.analysisType}`;
}

function rehydrateOmittedCurrentSnapshot(incoming, cached) {
  const incomingPlot = incoming?.plot;
  const omitted = incomingPlot?.currentSnapshot?.omitted;
  if (!omitted) return;
  const cachedSnapshot = cached?.plot?.currentSnapshot;
  if (cachedSnapshot && cachedSnapshot.id === incomingPlot.currentSnapshot.id) {
    incomingPlot.currentSnapshot = cachedSnapshot;
  }
}

function canOverlayArchivedSession(current, candidate) {
  if (!current || !candidate || current.id === candidate.id) return false;
  if (current.systemKey !== candidate.systemKey) return false;
  if (current.analysisType === 'brute_force') {
    return candidate.analysisType === 'continuation' || candidate.analysisType === 'atlas';
  }
  if (current.analysisType === 'continuation') {
    return candidate.analysisType === 'brute_force' || candidate.analysisType === 'atlas';
  }
  if (current.analysisType === 'atlas') {
    return candidate.analysisType === 'brute_force' || candidate.analysisType === 'continuation' || candidate.analysisType === 'atlas';
  }
  return false;
}

function currentOverlayReferenceSession() {
  if (!state.session || !els.overlayReferenceToggle.checked) return null;
  return state.sessionArchive[els.overlayReferenceSelect.value] || null;
}

function updateOverlayReferenceOptions() {
  const current = state.session;
  const candidates = current ? Object.values(state.sessionArchive).filter((candidate) => canOverlayArchivedSession(current, candidate)) : [];
  els.overlayReferenceSelect.innerHTML = ['<option value="">No overlay</option>']
    .concat(candidates.map((candidate) => `<option value="${escapeHtml(sessionArchiveKey(candidate))}">${escapeHtml(`${candidate.analysisType} · ${candidate.systemLabel}`)}</option>`))
    .join('');
  const active = currentOverlayReferenceSession();
  if (!active) {
    els.overlayReferenceSelect.value = '';
  }
  const enabled = candidates.length > 0 && (current?.analysisType === 'brute_force' || current?.analysisType === 'continuation');
  els.overlayReferenceToggle.disabled = !enabled;
  els.overlayReferenceSelect.disabled = !enabled || !els.overlayReferenceToggle.checked;
  if (!enabled) {
    els.overlayReferenceToggle.checked = false;
    els.overlayReferenceSelect.value = '';
  }
}

function updateAnalysisTooltip() {
  const analysis = currentAnalysisSpec();
  const description = analysis?.description || staticFieldDocs.analysisType;
  applyFieldDocToControl(els.analysisType, description, { showIcon: shouldShowStaticFieldDocIcon(els.analysisType.id) });
  setTooltipData(els.analysisType, analysis?.label || 'Analysis', description);
}

function updateSystemTooltip() {
  const spec = currentSystemSpec();
  const description = spec?.description || staticFieldDocs.systemSelect;
  applyFieldDocToControl(els.systemSelect, description, { showIcon: shouldShowStaticFieldDocIcon(els.systemSelect.id) });
  setTooltipData(els.systemSelect, spec?.label || 'System', description);
}

function updateParameterSelectorTooltips(spec) {
  const docs = parameterDocs(spec);
  const linkedSelections = selectedSelectValues(els.linkedBifurcationParams);
  const mapALinkedSelections = selectedSelectValues(els.mapALinkedParams);
  const mapBLinkedSelections = selectedSelectValues(els.mapBLinkedParams);
  const bifurcationDoc = [schemaDocForKey('bifurcationParam', staticFieldDocs.bifurcationParam), docs[els.bifurcationParam.value] ? `Current selection ${els.bifurcationParam.value}: ${docs[els.bifurcationParam.value]}` : '']
    .filter(Boolean)
    .join(' ');
  const linkedDoc = [
    schemaDocForKey('linkedBifurcationParams', staticFieldDocs.linkedBifurcationParams),
    linkedSelections.length
      ? `Current selection ${linkedSelections.join(', ')}: ${linkedSelections.map((name) => docs[name]).filter(Boolean).join(' ')}`
      : 'No linked sweep parameters selected.',
  ]
    .filter(Boolean)
    .join(' ');
  const mapADoc = [schemaDocForKey('mapAParam', staticFieldDocs.mapAParam), docs[els.mapAParam.value] ? `Current selection ${els.mapAParam.value}: ${docs[els.mapAParam.value]}` : '']
    .filter(Boolean)
    .join(' ');
  const mapBDoc = [schemaDocForKey('mapBParam', staticFieldDocs.mapBParam), docs[els.mapBParam.value] ? `Current selection ${els.mapBParam.value}: ${docs[els.mapBParam.value]}` : '']
    .filter(Boolean)
    .join(' ');
  const mapALinkedDoc = [
    schemaDocForKey('mapALinkedParams', staticFieldDocs.mapALinkedParams),
    mapALinkedSelections.length
      ? `Linked to A: ${mapALinkedSelections.join(', ')}. ${mapALinkedSelections.map((name) => docs[name]).filter(Boolean).join(' ')}`
      : 'No parameters linked to Map A.',
  ].filter(Boolean).join(' ');
  const mapBLinkedDoc = [
    schemaDocForKey('mapBLinkedParams', staticFieldDocs.mapBLinkedParams),
    mapBLinkedSelections.length
      ? `Linked to B: ${mapBLinkedSelections.join(', ')}. ${mapBLinkedSelections.map((name) => docs[name]).filter(Boolean).join(' ')}`
      : 'No parameters linked to Map B.',
  ].filter(Boolean).join(' ');
  applyFieldDocToControl(els.bifurcationParam, bifurcationDoc);
  applyFieldDocToControl(els.linkedBifurcationParams, linkedDoc);
  applyFieldDocToControl(els.mapAParam, mapADoc);
  applyFieldDocToControl(els.mapBParam, mapBDoc);
  applyFieldDocToControl(els.mapALinkedParams, mapALinkedDoc);
  applyFieldDocToControl(els.mapBLinkedParams, mapBLinkedDoc);
}

function plotPropertyLabel(name) {
  const labels = {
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
    xMin: 'x min',
    xMax: 'x max',
    maxGap: 'Max parameter gap',
    span: 'Parameter span',
  };
  if (labels[name]) return labels[name];
  if (/^x\d+$/.test(name)) return `State ${name}`;
  return name;
}

function resetPlotControlState() {
  state.plotControls = {
    mode: 'bifurcation',
    xProperty: 'param',
    yProperty: 'x1',
    colorBy: 'period',
    legendPosition: 'right',
    showBruteForce: true,
    showCurrent: true,
    showPreview: true,
    showReference: true,
    showStable: true,
    showUnstable: true,
    smallMultiples: false,
    showAtlasWindows: true,
    showAtlasGaps: true,
    showAtlasSeedPoints: false,
    periodLabelMode: 'legend',
    heatmapView: 'period',
    lyapunovColorMin: null,
    lyapunovColorMax: null,
    lyapunovMaskXBelow: null,
    logX: false,
    logY: false,
    showTitle: true,
    titleOverride: '',
    xLabel: '',
    yLabel: '',
    zLabel: '',
    colorbarLabel: '',
    showLegend: true,
    legendTitle: '',
    legendLabelOverrides: '',
    fontFamily: 'Inter, ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif',
    titleFontSize: 18,
    axisTitleFontSize: 16,
    tickFontSize: 12,
    legendFontSize: 12,
    colorbarFontSize: 12,
    xTickFormat: '',
    yTickFormat: '',
    zTickFormat: '',
    colorbarTickFormat: '',
    exponentFormat: 'auto',
    showExponent: 'auto',
    stylePreset: 'screen',
    bruteForceOpacity: 0.35,
    pointSize: 3.2,
    lineWidth: 2.1,
    cloudLodTarget: 50000, // CLOUD_LOD_DEFAULT_TARGET (const declared later; literal avoids TDZ)
    exportFormat: 'png',
    exportTheme: 'auto',
    exportEngine: 'browser',
    exportWidth: 1800,
    exportHeight: 1000,
    exportScale: 2,
    hiddenBranchIds: {},
    hiddenSources: {},
    hiddenGenerations: {},
    isolatedBranchId: null,
    hoveredBranchId: null,
    branchStabilityStyling: false,
    stableLineColor: '#60a5fa',
    unstableLineColor: '#f87171',
    stableLineDash: 'solid',
    unstableLineDash: 'longdashdot',
    periodLabelOffsets: {},
    manualAnnotations: [],
    activeManualAnnotationId: null,
  };
  state.exportPreviewActive = false;
  state.annotationPlacementMode = 'idle';
}

function normalizedPlotControlState(raw = {}) {
  const base = { ...state.plotControls, ...raw };
  const lyapunovColorMin = parseOptionalNumber(base.lyapunovColorMin);
  const lyapunovColorMax = parseOptionalNumber(base.lyapunovColorMax);
  return {
    ...base,
    legendPosition: ['right', 'bottom'].includes(String(base.legendPosition)) ? String(base.legendPosition) : 'right',
    showBruteForce: !!base.showBruteForce,
    showCurrent: !!base.showCurrent,
    showPreview: !!base.showPreview,
    showReference: !!base.showReference,
    showStable: !!base.showStable,
    showUnstable: !!base.showUnstable,
    smallMultiples: !!base.smallMultiples,
    showAtlasWindows: !!base.showAtlasWindows,
    showAtlasGaps: !!base.showAtlasGaps,
    showAtlasSeedPoints: !!base.showAtlasSeedPoints,
    periodLabelMode: normalizePeriodLabelMode(base.periodLabelMode),
    heatmapView: ['period', 'lyapunov', 'lyapunov_zero_contour'].includes(String(base.heatmapView)) ? String(base.heatmapView) : 'period',
    lyapunovColorMin: lyapunovColorMin ?? null,
    lyapunovColorMax: lyapunovColorMin !== undefined && lyapunovColorMax !== undefined && !(lyapunovColorMin < lyapunovColorMax)
      ? null
      : (lyapunovColorMax ?? null),
    lyapunovMaskXBelow: parseOptionalNumber(base.lyapunovMaskXBelow) ?? null,
    logX: !!base.logX,
    logY: !!base.logY,
    showTitle: base.showTitle !== false,
    titleOverride: String(base.titleOverride ?? ''),
    xLabel: String(base.xLabel ?? ''),
    yLabel: String(base.yLabel ?? ''),
    zLabel: String(base.zLabel ?? ''),
    colorbarLabel: String(base.colorbarLabel ?? ''),
    showLegend: base.showLegend !== false,
    legendTitle: String(base.legendTitle ?? ''),
    legendLabelOverrides: String(base.legendLabelOverrides ?? ''),
    fontFamily: String(base.fontFamily ?? 'Inter, ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif'),
    titleFontSize: parseOptionalPositiveInteger(base.titleFontSize) ?? 18,
    axisTitleFontSize: parseOptionalPositiveInteger(base.axisTitleFontSize) ?? 16,
    tickFontSize: parseOptionalPositiveInteger(base.tickFontSize) ?? 12,
    legendFontSize: parseOptionalPositiveInteger(base.legendFontSize) ?? 12,
    colorbarFontSize: parseOptionalPositiveInteger(base.colorbarFontSize) ?? 12,
    xTickFormat: String(base.xTickFormat ?? ''),
    yTickFormat: String(base.yTickFormat ?? ''),
    zTickFormat: String(base.zTickFormat ?? ''),
    colorbarTickFormat: String(base.colorbarTickFormat ?? ''),
    exponentFormat: ['auto', 'none', 'e', 'E', 'power', 'SI', 'B'].includes(String(base.exponentFormat)) ? String(base.exponentFormat) : 'auto',
    showExponent: ['auto', 'all', 'first', 'last', 'none'].includes(String(base.showExponent)) ? String(base.showExponent) : 'auto',
    stylePreset: ['screen', 'paper_color', 'paper_grayscale', 'paper_filled'].includes(String(base.stylePreset)) ? String(base.stylePreset) : 'screen',
    bruteForceOpacity: Number.isFinite(Number(base.bruteForceOpacity)) ? Number(base.bruteForceOpacity) : 0.35,
    pointSize: Number.isFinite(Number(base.pointSize)) ? Number(base.pointSize) : 3.2,
    cloudLodTarget: Number.isFinite(Number(base.cloudLodTarget)) ? Number(base.cloudLodTarget) : 50000,
    lineWidth: Number.isFinite(Number(base.lineWidth)) ? Number(base.lineWidth) : 2.1,
    exportFormat: ['png', 'svg', 'pdf'].includes(String(base.exportFormat)) ? String(base.exportFormat) : 'png',
    exportTheme: ['auto', 'light', 'dark'].includes(String(base.exportTheme)) ? String(base.exportTheme) : 'auto',
    exportEngine: ['browser', 'backend'].includes(String(base.exportEngine)) ? String(base.exportEngine) : 'browser',
    exportWidth: parseOptionalPositiveInteger(base.exportWidth) ?? 1800,
    exportHeight: parseOptionalPositiveInteger(base.exportHeight) ?? 1000,
    exportScale: parseOptionalPositiveNumber(base.exportScale) ?? 2,
    hiddenBranchIds: { ...(base.hiddenBranchIds || {}) },
    hiddenSources: { ...(base.hiddenSources || {}) },
    hiddenGenerations: { ...(base.hiddenGenerations || {}) },
    isolatedBranchId: base.isolatedBranchId || null,
    hoveredBranchId: null,
    branchStabilityStyling: !!base.branchStabilityStyling,
    stableLineColor: normalizeHexColor(base.stableLineColor, '#60a5fa'),
    unstableLineColor: normalizeHexColor(base.unstableLineColor, '#f87171'),
    stableLineDash: PLOTLY_LINE_DASHES.includes(String(base.stableLineDash)) ? String(base.stableLineDash) : 'solid',
    unstableLineDash: PLOTLY_LINE_DASHES.includes(String(base.unstableLineDash)) ? String(base.unstableLineDash) : 'longdashdot',
    periodLabelOffsets: normalizePeriodLabelOffsets(base.periodLabelOffsets),
    manualAnnotations: normalizeManualPlotAnnotations(base.manualAnnotations),
    activeManualAnnotationId: String(base.activeManualAnnotationId || '') || null,
  };
}

const PLOTLY_LINE_DASHES = ['solid', 'dot', 'dash', 'longdash', 'dashdot', 'longdashdot'];

function currentUiStatePayload() {
  const payload: Dictionary = {
    plotControls: {
      ...state.plotControls,
      hoveredBranchId: null,
    },
    selectedPeriods: selectedPeriods(),
  };
  // Preserve 2D-map slice provenance across save/load so the "back to 2D map"
  // chip survives a round-trip through the backend (which echoes uiState back).
  const derivedFrom = state.session?.uiState?.derivedFrom;
  if (derivedFrom) payload.derivedFrom = derivedFrom;
  return payload;
}

function applyPlotControlStateToInputs() {
  els.plotModeSelect.value = state.plotControls.mode;
  els.plotLegendPosition.value = state.plotControls.legendPosition;
  els.plotShowTitle.checked = state.plotControls.showTitle;
  els.plotTitleOverride.value = state.plotControls.titleOverride;
  els.plotXLabel.value = state.plotControls.xLabel;
  els.plotYLabel.value = state.plotControls.yLabel;
  els.plotZLabel.value = state.plotControls.zLabel;
  els.plotColorbarLabel.value = state.plotControls.colorbarLabel;
  els.plotShowLegend.checked = state.plotControls.showLegend;
  els.plotLegendTitle.value = state.plotControls.legendTitle;
  els.plotLegendLabels.value = state.plotControls.legendLabelOverrides;
  els.plotStylePreset.value = state.plotControls.stylePreset;
  els.plotFontFamily.value = state.plotControls.fontFamily;
  els.plotTitleFontSize.value = positiveIntegerInputValue(state.plotControls.titleFontSize);
  els.plotAxisTitleFontSize.value = positiveIntegerInputValue(state.plotControls.axisTitleFontSize);
  els.plotTickFontSize.value = positiveIntegerInputValue(state.plotControls.tickFontSize);
  els.plotLegendFontSize.value = positiveIntegerInputValue(state.plotControls.legendFontSize);
  els.plotColorbarFontSize.value = positiveIntegerInputValue(state.plotControls.colorbarFontSize);
  els.plotXTickFormat.value = state.plotControls.xTickFormat;
  els.plotYTickFormat.value = state.plotControls.yTickFormat;
  els.plotZTickFormat.value = state.plotControls.zTickFormat;
  els.plotColorbarTickFormat.value = state.plotControls.colorbarTickFormat;
  els.plotExponentFormat.value = state.plotControls.exponentFormat;
  els.plotShowExponent.value = state.plotControls.showExponent;
  els.plotShowBruteForce.checked = state.plotControls.showBruteForce;
  els.plotShowCurrent.checked = state.plotControls.showCurrent;
  els.plotShowPreview.checked = state.plotControls.showPreview;
  els.plotShowReference.checked = state.plotControls.showReference;
  els.plotShowStable.checked = state.plotControls.showStable;
  els.plotShowUnstable.checked = state.plotControls.showUnstable;
  els.plotSmallMultiples.checked = state.plotControls.smallMultiples;
  els.plotShowAtlasWindows.checked = state.plotControls.showAtlasWindows;
  els.plotShowAtlasGaps.checked = state.plotControls.showAtlasGaps;
  els.plotShowAtlasSeedPoints.checked = state.plotControls.showAtlasSeedPoints;
  els.plotPeriodLabelMode.value = state.plotControls.periodLabelMode;
  els.plotHeatmapView.value = state.plotControls.heatmapView;
  els.plotLyapunovColorMin.value = optionalNumberInputValue(state.plotControls.lyapunovColorMin);
  els.plotLyapunovColorMax.value = optionalNumberInputValue(state.plotControls.lyapunovColorMax);
  els.plotLyapunovMaskXBelow.value = optionalNumberInputValue(state.plotControls.lyapunovMaskXBelow);
  els.plotLogX.checked = state.plotControls.logX;
  els.plotLogY.checked = state.plotControls.logY;
  els.plotBruteForceOpacity.value = String(state.plotControls.bruteForceOpacity);
  els.plotPointSize.value = String(state.plotControls.pointSize);
  els.plotCloudLodTarget.value = String(state.plotControls.cloudLodTarget);
  els.plotLineWidth.value = String(state.plotControls.lineWidth);
  els.plotBranchStabilityStyling.checked = state.plotControls.branchStabilityStyling;
  els.plotStableColor.value = state.plotControls.stableLineColor;
  els.plotUnstableColor.value = state.plotControls.unstableLineColor;
  els.plotStableDash.value = state.plotControls.stableLineDash;
  els.plotUnstableDash.value = state.plotControls.unstableLineDash;
  els.exportPlotFormat.value = state.plotControls.exportFormat;
  els.exportPlotTheme.value = state.plotControls.exportTheme;
  els.exportPlotEngine.value = state.plotControls.exportEngine;
  els.exportPlotWidth.value = positiveIntegerInputValue(state.plotControls.exportWidth);
  els.exportPlotHeight.value = positiveIntegerInputValue(state.plotControls.exportHeight);
  els.exportPlotScale.value = positiveNumberInputValue(state.plotControls.exportScale);
  renderManualAnnotationControls();
}

function normalizePlotModeForSession(session = state.session) {
  const plotKind = session?.plot?.kind;
  const allowedModes = plotKind === 'overlay'
    ? ['bifurcation', 'phase', 'diagnostics']
    : plotKind === 'phase_portrait'
      ? ['phase']
      : ['bifurcation'];

  if (!allowedModes.includes(state.plotControls.mode)) {
    state.plotControls.mode = allowedModes[0];
  }
}

function updatePlotControlVisibility(session = state.session) {
  normalizePlotModeForSession(session);

  // Quiet the right panel until a result exists: hide the styling/export controls
  // and show a short placeholder instead of controls with nothing to act on.
  const hasSession = !!session;
  els.plotControlsSection.classList.toggle('is-empty', !hasSession);
  els.plotControlsEmpty.hidden = hasSession;

  const plotKind = session?.plot?.kind;
  const isOverlayPlot = plotKind === 'overlay';
  const isScatterPlot = plotKind === 'scatter';
  const isPhasePlot = plotKind === 'phase_portrait';
  const isHeatmapPlot = plotKind === 'heatmap';
  const isSpectrumPlot = plotKind === 'spectrum';
  const hasLyapunovHeatmapLayer = isHeatmapPlot && !!(session?.plot?.kind === 'heatmap' ? session.plot.lyapunovLayer : null);
  const hasCurveOverlays = isHeatmapPlot && (session?.plot?.kind === 'heatmap' ? (session.plot.curveOverlays?.length || 0) > 0 : false);
  const isThreeDimensionalPhasePlot = isPhasePlot && ((session?.plot?.kind === 'phase_portrait' ? session.plot.stateLabels?.length : 0) || 0) >= 3;
  const isAtlasOverlay = isOverlayPlot && session?.analysisType === 'atlas';
  const isBruteForceScatter = isScatterPlot && session?.analysisType === 'brute_force';
  const showBranchStabilityStyling = isOverlayPlot && state.plotControls.mode !== 'diagnostics';
  const showLegend = !isHeatmapPlot || isSpectrumPlot || hasCurveOverlays;
  syncHeatmapViewOptions(session, hasLyapunovHeatmapLayer);

  setVisibility('plotModeField', isOverlayPlot);
  setVisibility('plotColorByField', isOverlayPlot || isScatterPlot || isSpectrumPlot);
  setVisibility('plotLegendPositionField', showLegend);
  setVisibility('plotShowTitleField', !!plotKind);
  setVisibility('plotTitleOverrideField', !!plotKind);
  setVisibility('plotXLabelField', !!plotKind);
  setVisibility('plotYLabelField', !!plotKind);
  setVisibility('plotZLabelField', isThreeDimensionalPhasePlot);
  setVisibility('plotColorbarLabelField', isHeatmapPlot || isPhasePlot);
  setVisibility('plotShowLegendField', showLegend);
  setVisibility('plotLegendTitleField', showLegend);
  setVisibility('plotLegendLabelsField', showLegend);
  setVisibility('plotStylePresetField', !!plotKind);
  setVisibility('plotFontFamilyField', !!plotKind);
  setVisibility('plotTitleFontSizeField', !!plotKind);
  setVisibility('plotAxisTitleFontSizeField', !!plotKind);
  setVisibility('plotTickFontSizeField', !!plotKind);
  setVisibility('plotLegendFontSizeField', showLegend);
  setVisibility('plotColorbarFontSizeField', isHeatmapPlot || isPhasePlot);
  setVisibility('plotXTickFormatField', !!plotKind);
  setVisibility('plotYTickFormatField', !!plotKind);
  setVisibility('plotZTickFormatField', isThreeDimensionalPhasePlot);
  setVisibility('plotColorbarTickFormatField', isHeatmapPlot || isPhasePlot);
  setVisibility('plotExponentFormatField', !!plotKind);
  setVisibility('plotShowExponentField', !!plotKind);
  setVisibility('plotXPropertyField', isOverlayPlot || isScatterPlot || isPhasePlot);
  setVisibility('plotYPropertyField', isOverlayPlot || isScatterPlot || isPhasePlot);

  setVisibility('plotShowBruteForceField', isOverlayPlot);
  setVisibility('plotShowCurrentField', isOverlayPlot);
  setVisibility('plotShowPreviewField', isOverlayPlot && !!session?.supportsRefinement);
  setVisibility('plotShowReferenceField', isOverlayPlot || isBruteForceScatter);
  setVisibility('plotShowStableField', isOverlayPlot || isScatterPlot);
  setVisibility('plotShowUnstableField', isOverlayPlot || isScatterPlot);
  setVisibility('plotSmallMultiplesField', isOverlayPlot);
  setVisibility('plotShowAtlasWindowsField', isAtlasOverlay);
  setVisibility('plotShowAtlasGapsField', isAtlasOverlay);
  setVisibility('plotShowAtlasSeedPointsField', isAtlasOverlay);
  setVisibility('plotPeriodLabelModeField', isOverlayPlot && state.plotControls.mode === 'bifurcation');
  setVisibility('plotBranchMetadataActions', isOverlayPlot);
  setVisibility('plotHeatmapViewField', hasLyapunovHeatmapLayer);
  setVisibility('plotLyapunovDisplayGrid', hasLyapunovHeatmapLayer);
  setVisibility('plotLyapunovDisplayNote', hasLyapunovHeatmapLayer);
  setVisibility('plotBranchStabilityStylingField', showBranchStabilityStyling);

  setVisibility('plotBruteForceOpacityField', isOverlayPlot);
  setVisibility('plotPointSizeField', !isHeatmapPlot);
  // Cloud detail target applies only where a viewport-LOD cloud exists.
  setVisibility('plotCloudLodTargetField', isOverlayPlot || isBruteForceScatter);
  setVisibility('plotLineWidthField', isOverlayPlot || isPhasePlot || isSpectrumPlot || hasCurveOverlays);
  setVisibility('plotAnnotationControls', manualAnnotationsSupported(session?.plot));
  // Log axes only make sense for cartesian plots; heatmap axes are grid indices.
  setVisibility('plotLogAxesField', !isHeatmapPlot && !!plotKind && !isSpectrumPlot);
  setVisibility('plotExportControls', !!plotKind);
  setVisibility('exportPlotEngineField', isHeatmapPlot && state.plotControls.exportFormat === 'png');

  applyPlotControlStateToInputs();
  updatePlotLabelInputPlaceholders(session);
  syncPlotControlGroups();
  syncBranchMetadataControls(session);
  renderExportPreview();
}

function syncHeatmapViewOptions(session = state.session, hasLyapunovHeatmapLayer?: boolean) {
  const directLyapunovField = session?.analysisType === 'lyapunov_field';
  const hasLayer = hasLyapunovHeatmapLayer ?? !!(session?.plot?.kind === 'heatmap' ? session.plot.lyapunovLayer : null);
  const options = directLyapunovField
    ? [
      { value: 'lyapunov', label: 'Lyapunov field' },
      { value: 'lyapunov_zero_contour', label: 'Lyapunov + zero contour' },
    ]
    : [
      { value: 'period', label: 'Period heatmap' },
      { value: 'lyapunov', label: 'Lyapunov field' },
      { value: 'lyapunov_zero_contour', label: 'Lyapunov + zero contour' },
    ];
  els.plotHeatmapView.innerHTML = options
    .map((option) => `<option value="${escapeHtml(option.value)}">${escapeHtml(option.label)}</option>`)
    .join('');
  const allowedValues = new Set(options.map((option) => option.value));
  const fallbackValue = directLyapunovField ? 'lyapunov' : 'period';
  if (!hasLayer) {
    state.plotControls.heatmapView = fallbackValue;
  } else if (!allowedValues.has(state.plotControls.heatmapView)) {
    state.plotControls.heatmapView = fallbackValue;
  }
  els.plotHeatmapView.value = state.plotControls.heatmapView;
}

function availableNumericPlotProperties(session, mode = state.plotControls.mode) {
  if (!session?.plot) return [];
  if (mode === 'diagnostics') {
    return ['paramMid', 'paramMin', 'paramMax', 'pointCount', 'stableCount', 'unstableCount', 'generation', 'familyIndex', 'familyConfidence', 'xMin', 'xMax', 'maxGap', 'span'];
  }
  const properties = new Set<string>();
  if (session.plot.kind === 'overlay') {
    (session.plot.bruteForce?.availableProperties || []).forEach((name) => properties.add(String(name)));
    (session.plot.currentSnapshot?.availableProperties || []).forEach((name) => properties.add(String(name)));
    (session.plot.previewSnapshot?.availableProperties || []).forEach((name) => properties.add(String(name)));
  } else if (session.plot.kind === 'scatter') {
    (session.plot.availableProperties || []).forEach((name) => properties.add(String(name)));
  } else if (session.plot.kind === 'phase_portrait') {
    (session.plot.availableProperties || []).forEach((name) => properties.add(String(name)));
  }
  return Array.from(properties).filter((name) => !['familyId', 'familyLabel', 'basinId', 'basinLabel'].includes(name));
}

function availableColorProperties(session, mode = state.plotControls.mode) {
  return availableColorPropertiesForPlot(session, mode);
}

function ensureSelectOptions(select, values, currentValue, fallbackValue) {
  select.innerHTML = values.map((value) => `<option value="${escapeHtml(value)}">${escapeHtml(plotPropertyLabel(value))}</option>`).join('');
  const target = values.includes(currentValue) ? currentValue : (values.includes(fallbackValue) ? fallbackValue : values[0] || '');
  select.value = target;
  return target;
}

function configurePlotPropertySelectors(session) {
  normalizePlotModeForSession(session);
  const numericProperties = availableNumericPlotProperties(session, state.plotControls.mode);
  const colorProperties = availableColorProperties(session, state.plotControls.mode);
  const phaseLabels = session?.plot?.kind === 'phase_portrait' ? (session.plot.stateLabels || []) : [];
  const defaultX = state.plotControls.mode === 'phase'
    ? (phaseLabels[0] || (numericProperties.includes('x1') ? 'x1' : numericProperties[0] || 'param'))
    : state.plotControls.mode === 'diagnostics'
      ? (numericProperties.includes('paramMid') ? 'paramMid' : numericProperties[0] || 'pointCount')
      : (numericProperties.includes('param') ? 'param' : numericProperties[0] || 'pointIndex');
  const defaultY = state.plotControls.mode === 'phase'
    ? (phaseLabels[1] || (numericProperties.includes('x2') ? 'x2' : numericProperties.find((name) => name !== defaultX) || numericProperties[0] || 'x1'))
    : state.plotControls.mode === 'diagnostics'
      ? (numericProperties.includes('pointCount') ? 'pointCount' : numericProperties[1] || numericProperties[0] || 'pointCount')
      : (numericProperties.includes('x1') ? 'x1' : numericProperties.find((name) => name !== defaultX) || numericProperties[0] || 'pointIndex');

  state.plotControls.xProperty = ensureSelectOptions(els.plotXProperty, numericProperties, state.plotControls.xProperty, defaultX);
  state.plotControls.yProperty = ensureSelectOptions(els.plotYProperty, numericProperties, state.plotControls.yProperty, defaultY);
  state.plotControls.colorBy = ensureSelectOptions(els.plotColorBy, colorProperties, state.plotControls.colorBy, 'period');
  updatePlotLabelInputPlaceholders(session);
}

function syncStabilityStyleControlsEnabled() {
  const enabled = els.plotBranchStabilityStyling.checked;
  [els.plotStableColor, els.plotUnstableColor, els.plotStableDash, els.plotUnstableDash].forEach((el) => {
    el.disabled = !enabled;
  });
  const branchStyleField = document.getElementById('plotBranchStabilityStylingField');
  const branchStyleApplicable = !!branchStyleField && !branchStyleField.hidden;
  setVisibility('plotStabilityStyleGrid', branchStyleApplicable && enabled);
}

function syncPlotControlsFromInputs() {
  state.plotControls.mode = els.plotModeSelect.value;
  state.plotControls.legendPosition = els.plotLegendPosition.value || 'right';
  state.plotControls.xProperty = els.plotXProperty.value;
  state.plotControls.yProperty = els.plotYProperty.value;
  state.plotControls.colorBy = els.plotColorBy.value;
  state.plotControls.showTitle = els.plotShowTitle.checked;
  state.plotControls.titleOverride = els.plotTitleOverride.value;
  state.plotControls.xLabel = els.plotXLabel.value;
  state.plotControls.yLabel = els.plotYLabel.value;
  state.plotControls.zLabel = els.plotZLabel.value;
  state.plotControls.colorbarLabel = els.plotColorbarLabel.value;
  state.plotControls.showLegend = els.plotShowLegend.checked;
  state.plotControls.legendTitle = els.plotLegendTitle.value;
  state.plotControls.legendLabelOverrides = els.plotLegendLabels.value;
  state.plotControls.stylePreset = els.plotStylePreset.value;
  state.plotControls.fontFamily = els.plotFontFamily.value;
  state.plotControls.titleFontSize = parseOptionalPositiveInteger(els.plotTitleFontSize.value) ?? 18;
  state.plotControls.axisTitleFontSize = parseOptionalPositiveInteger(els.plotAxisTitleFontSize.value) ?? 16;
  state.plotControls.tickFontSize = parseOptionalPositiveInteger(els.plotTickFontSize.value) ?? 12;
  state.plotControls.legendFontSize = parseOptionalPositiveInteger(els.plotLegendFontSize.value) ?? 12;
  state.plotControls.colorbarFontSize = parseOptionalPositiveInteger(els.plotColorbarFontSize.value) ?? 12;
  state.plotControls.xTickFormat = els.plotXTickFormat.value;
  state.plotControls.yTickFormat = els.plotYTickFormat.value;
  state.plotControls.zTickFormat = els.plotZTickFormat.value;
  state.plotControls.colorbarTickFormat = els.plotColorbarTickFormat.value;
  state.plotControls.exponentFormat = els.plotExponentFormat.value;
  state.plotControls.showExponent = els.plotShowExponent.value;
  state.plotControls.showBruteForce = els.plotShowBruteForce.checked;
  state.plotControls.showCurrent = els.plotShowCurrent.checked;
  state.plotControls.showPreview = els.plotShowPreview.checked;
  state.plotControls.showReference = els.plotShowReference.checked;
  state.plotControls.showStable = els.plotShowStable.checked;
  state.plotControls.showUnstable = els.plotShowUnstable.checked;
  state.plotControls.smallMultiples = els.plotSmallMultiples.checked;
  state.plotControls.showAtlasWindows = els.plotShowAtlasWindows.checked;
  state.plotControls.showAtlasGaps = els.plotShowAtlasGaps.checked;
  state.plotControls.showAtlasSeedPoints = els.plotShowAtlasSeedPoints.checked;
  state.plotControls.periodLabelMode = normalizePeriodLabelMode(els.plotPeriodLabelMode.value);
  state.plotControls.heatmapView = els.plotHeatmapView.value || 'period';
  state.plotControls.lyapunovColorMin = parseOptionalNumber(els.plotLyapunovColorMin.value) ?? null;
  state.plotControls.lyapunovColorMax = parseOptionalNumber(els.plotLyapunovColorMax.value) ?? null;
  state.plotControls.lyapunovMaskXBelow = parseOptionalNumber(els.plotLyapunovMaskXBelow.value) ?? null;
  state.plotControls.logX = els.plotLogX.checked;
  state.plotControls.logY = els.plotLogY.checked;
  state.plotControls.bruteForceOpacity = Number(els.plotBruteForceOpacity.value || 0.35);
  state.plotControls.pointSize = Number(els.plotPointSize.value || 3.2);
  state.plotControls.cloudLodTarget = Math.max(
    CLOUD_LOD_MIN_TARGET,
    Math.round(Number(els.plotCloudLodTarget.value) || CLOUD_LOD_DEFAULT_TARGET),
  );
  state.plotControls.lineWidth = Number(els.plotLineWidth.value || 2.1);
  state.plotControls.branchStabilityStyling = els.plotBranchStabilityStyling.checked;
  state.plotControls.stableLineColor = normalizeHexColor(els.plotStableColor.value, '#60a5fa');
  state.plotControls.unstableLineColor = normalizeHexColor(els.plotUnstableColor.value, '#f87171');
  state.plotControls.stableLineDash = PLOTLY_LINE_DASHES.includes(els.plotStableDash.value) ? els.plotStableDash.value : 'solid';
  state.plotControls.unstableLineDash = PLOTLY_LINE_DASHES.includes(els.plotUnstableDash.value) ? els.plotUnstableDash.value : 'longdashdot';
  syncStabilityStyleControlsEnabled();
  state.plotControls.exportFormat = ['png', 'svg', 'pdf'].includes(els.exportPlotFormat.value)
    ? els.exportPlotFormat.value
    : 'png';
  state.plotControls.exportTheme = ['auto', 'light', 'dark'].includes(els.exportPlotTheme.value) ? els.exportPlotTheme.value : 'auto';
  state.plotControls.exportEngine = ['browser', 'backend'].includes(els.exportPlotEngine.value) ? els.exportPlotEngine.value : 'browser';
  state.plotControls.exportWidth = parseOptionalPositiveInteger(els.exportPlotWidth.value) ?? 1800;
  state.plotControls.exportHeight = parseOptionalPositiveInteger(els.exportPlotHeight.value) ?? 1000;
  state.plotControls.exportScale = parseOptionalPositiveNumber(els.exportPlotScale.value) ?? 2;
}

function currentPlotLabelDefaults(session = state.session) {
  const plot = session?.plot;
  const fallbackLayout = plot?.layout || { title: session?.systemLabel || 'Plot', xTitle: 'x', yTitle: 'y' };
  if (!plot) {
    return { title: '', x: '', y: '', z: '', colorbar: '' };
  }
  if (state.plotControls.mode === 'diagnostics') {
    return {
      title: fallbackLayout.title,
      x: plotPropertyLabel(state.plotControls.xProperty),
      y: plotPropertyLabel(state.plotControls.yProperty),
      z: '',
      colorbar: '',
    };
  }
  if (plot.kind === 'heatmap') {
    const colorbar = state.plotControls.heatmapView !== 'period' && plot.lyapunovLayer
      ? (plot.lyapunovLayer.colorbarTitle || 'Largest Lyapunov exponent')
      : (plot.colorbarTitle || '');
    return {
      title: fallbackLayout.title,
      x: fallbackLayout.xTitle,
      y: fallbackLayout.yTitle,
      z: '',
      colorbar,
    };
  }
  if (plot.kind === 'phase_portrait') {
    const stateLabels = plot.stateLabels || [];
    if (stateLabels.length >= 3) {
      return {
        title: fallbackLayout.title,
        x: plotPropertyLabel(stateLabels[0] || 'x1'),
        y: plotPropertyLabel(stateLabels[1] || 'x2'),
        z: plotPropertyLabel(stateLabels[2] || 'x3'),
        colorbar: 'Time',
      };
    }
    const xKey = state.plotControls.xProperty || stateLabels[0] || 'x1';
    const yKey = state.plotControls.yProperty || stateLabels[1] || 'x2';
    return {
      title: fallbackLayout.title,
      x: plotPropertyLabel(xKey),
      y: plotPropertyLabel(yKey),
      z: '',
      colorbar: 'Time',
    };
  }
  return {
    title: fallbackLayout.title,
    x: plotPropertyLabel(state.plotControls.xProperty || fallbackLayout.xTitle),
    y: plotPropertyLabel(state.plotControls.yProperty || fallbackLayout.yTitle),
    z: '',
    colorbar: '',
  };
}

function currentPlotLabelOverrideState() {
  return {
    showTitle: state.plotControls.showTitle,
    titleOverride: state.plotControls.titleOverride,
    xOverride: state.plotControls.xLabel,
    yOverride: state.plotControls.yLabel,
    zOverride: state.plotControls.zLabel,
    colorbarOverride: state.plotControls.colorbarLabel,
  };
}

function currentPlotPresentationState() {
  return normalizePlotPresentationSettings({
    fontFamily: state.plotControls.fontFamily,
    titleFontSize: state.plotControls.titleFontSize,
    axisTitleFontSize: state.plotControls.axisTitleFontSize,
    tickFontSize: state.plotControls.tickFontSize,
    legendFontSize: state.plotControls.legendFontSize,
    colorbarFontSize: state.plotControls.colorbarFontSize,
    xTickFormat: state.plotControls.xTickFormat,
    yTickFormat: state.plotControls.yTickFormat,
    zTickFormat: state.plotControls.zTickFormat,
    colorbarTickFormat: state.plotControls.colorbarTickFormat,
    exponentFormat: state.plotControls.exponentFormat,
    showExponent: state.plotControls.showExponent,
    showLegend: state.plotControls.showLegend,
    legendTitle: state.plotControls.legendTitle,
    legendLabelOverrides: state.plotControls.legendLabelOverrides,
    stylePreset: state.plotControls.stylePreset,
  });
}

function activePlotThemePreference(): 'light' | 'dark' {
  return state.exportPreviewActive
    ? currentPlotExportSettings().theme
    : (prefersLightTheme() ? 'light' : 'dark');
}

function applyLivePlotTheme(layout: Dictionary) {
  return applyThemeToPlotLayout(layout || {}, activePlotThemePreference());
}

function currentPlotExportSettings() {
  return normalizePlotExportSettings({
    format: state.plotControls.exportFormat,
    theme: state.plotControls.exportTheme,
    width: state.plotControls.exportWidth,
    height: state.plotControls.exportHeight,
    scale: state.plotControls.exportScale,
  }, prefersLightTheme());
}

function formatPlotExportLabel(format: string) {
  if (format === 'pdf') return 'PDF vector';
  if (format === 'svg') return 'SVG vector';
  return 'PNG raster';
}

function formatPlotExportThemeLabel(theme: string) {
  if (theme === 'light') return 'Light / paper theme';
  if (theme === 'dark') return 'Dark theme';
  return 'Browser theme';
}

function supportsBackendHeatmapExport(session = state.session): boolean {
  return !!session && session.plot?.kind === 'heatmap';
}

function backendPlotExportSelected(session = state.session): boolean {
  return supportsBackendHeatmapExport(session)
    && state.plotControls.exportFormat === 'png'
    && state.plotControls.exportEngine === 'backend';
}

function triggerBlobDownload(fileName: string, blob: Blob): void {
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function contentDispositionFileName(headerValue: string | null): string | null {
  const raw = String(headerValue || '');
  const utf8Match = raw.match(/filename\*=UTF-8''([^;]+)/i);
  if (utf8Match?.[1]) {
    try {
      return decodeURIComponent(utf8Match[1]);
    } catch {
      return utf8Match[1];
    }
  }
  const plainMatch = raw.match(/filename="?([^";]+)"?/i);
  return plainMatch?.[1] || null;
}

function buildBackendPlotExportPayload() {
  const exportSettings = currentPlotExportSettings();
  const labels = resolvePlotLabels(currentPlotLabelDefaults(), currentPlotLabelOverrideState());
  return {
    format: exportSettings.format,
    theme: exportSettings.theme,
    width: exportSettings.width,
    height: exportSettings.height,
    scale: exportSettings.scale,
    stylePreset: state.plotControls.stylePreset,
    heatmapView: state.plotControls.heatmapView,
    labels,
    fontFamily: state.plotControls.fontFamily,
    titleFontSize: state.plotControls.titleFontSize,
    axisTitleFontSize: state.plotControls.axisTitleFontSize,
    tickFontSize: state.plotControls.tickFontSize,
    colorbarFontSize: state.plotControls.colorbarFontSize,
    lineWidth: state.plotControls.lineWidth,
    showLegend: state.plotControls.showLegend,
    logX: state.plotControls.logX,
    logY: state.plotControls.logY,
    xTickFormat: state.plotControls.xTickFormat,
    yTickFormat: state.plotControls.yTickFormat,
    colorbarTickFormat: state.plotControls.colorbarTickFormat,
    lyapunovColorMin: state.plotControls.lyapunovColorMin,
    lyapunovColorMax: state.plotControls.lyapunovColorMax,
    lyapunovMaskXBelow: state.plotControls.lyapunovMaskXBelow,
  };
}

async function exportCurrentPlotImageBackend(): Promise<boolean> {
  if (!state.session) {
    addLog('Run an analysis before exporting a plot.', 'error');
    return false;
  }
  if (!supportsBackendHeatmapExport(state.session)) {
    throw new Error('Backend export is currently available only for heatmap-style plots.');
  }
  if (currentPlotExportSettings().format !== 'png') {
    throw new Error('Backend export currently supports PNG only.');
  }
  const stopPendingLog = beginPendingActivity(
    `Started backend PNG export for ${state.session.systemLabel}.`,
    'Backend export still running',
  );
  try {
    setBusy(true, 'Exporting figure…');
    showStopRun(true, 'Stop export');
    startAnalysisTimer(0, 'Exporting');
    startProgressPolling();
    addLog('Starting backend PNG export from the stored session data…');
    const response = await fetch(`/api/runs/${state.session.id}/export`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(buildBackendPlotExportPayload()),
    });
    const contentType = response.headers.get('Content-Type') || '';
    if (contentType.includes('application/json')) {
      const data = await response.json().catch(() => ({}));
      if (!response.ok || data.error) {
        throw new Error(data.error || `Export failed with ${response.status}`);
      }
      if (data.aborted) {
        addLog('Export stopped before completion.', 'muted');
        return false;
      }
      throw new Error('Backend export did not return an image.');
    }
    if (!response.ok) {
      throw new Error(`Export failed with ${response.status}`);
    }
    const blob = await response.blob();
    const fileName = contentDispositionFileName(response.headers.get('Content-Disposition'))
      || `${state.session.systemLabel.replace(/\s+/g, '_').toLowerCase()}_${state.plotControls.mode}.png`;
    triggerBlobDownload(fileName, blob);
    return true;
  } finally {
    stopPendingLog();
    clearProgressPolling();
    clearAnalysisTimer();
    syncExecutionBadgeFromSession(state.session);
    showStopRun(false);
    if (state.busy) setBusy(false);
  }
}

function exportRenderableTraces(vector: boolean) {
  return state.lastRenderedPlot.traces.map((traceValue: unknown) => {
    const trace: any = cloneTraceShell(traceValue) ?? traceValue;
    if (trace?._fullContourX && trace?._fullContourY && trace?._fullContourZ) {
      trace.x = trace._fullContourX;
      trace.y = trace._fullContourY;
      trace.z = trace._fullContourZ;
      delete trace._fullContourX;
      delete trace._fullContourY;
      delete trace._fullContourZ;
    }
    if (trace?.type !== 'scattergl') return trace;

    // Viewport-LOD cloud: the on-screen trace holds only the windowed subset.
    // Rebuild from the FULL source so exports are never limited by the current
    // zoom. Raster keeps every point (WebGL handles it); vector grid-bins to a
    // sane cap (every region still represented) so the file stays openable.
    if (trace._bruteForceCloud && cloudLODSource) {
      const src = cloudLODSource;
      if (vector) {
        const capped = cloudViewportSample(src, null, null, MAX_EXPORT_VECTOR_CLOUD_POINTS);
        trace.x = capped.x;
        trace.y = capped.y;
        if (trace.marker) trace.marker.size = bruteForceCloudMarkerSize(capped.count);
        if (src.colorByPeriod) {
          trace.marker = { ...trace.marker, color: capped.color };
          trace.customdata = capped.periods;
        }
        return { ...trace, type: 'scatter' };
      }
      // Raster: every point, full resolution.
      trace.x = src.xFull;
      trace.y = src.yFull;
      if (trace.marker) trace.marker.size = bruteForceCloudMarkerSize(src.xFull.length);
      if (src.colorByPeriod && src.periodFull) {
        trace.marker = { ...trace.marker, color: src.periodFull.map((p) => periodHeatmapColor(p)) };
        trace.customdata = src.periodFull;
      }
      return trace;
    }

    // Raster export (png/jpeg/webp): keep WebGL so dense clouds export complete
    // and fast. Converting them to SVG 'scatter' would emit one node per point.
    if (!vector) return trace;

    // Vector export (svg/pdf): must be SVG 'scatter'. Stride-cap dense clouds so
    // the file stays openable; sparse traces pass through unchanged.
    const scatterTrace: any = { ...trace, type: 'scatter' };
    if (trace._bruteForceCloud && Array.isArray(trace.x) && trace.x.length > MAX_EXPORT_VECTOR_CLOUD_POINTS) {
      const stride = Math.ceil(trace.x.length / MAX_EXPORT_VECTOR_CLOUD_POINTS);
      const x: number[] = [];
      const y: number[] = [];
      const srcColor = Array.isArray(trace.marker?.color) ? trace.marker.color as any[] : null;
      const color: any[] = [];
      for (let i = 0; i < trace.x.length; i += stride) {
        x.push(trace.x[i]);
        y.push(trace.y[i]);
        if (srcColor) color.push(srcColor[i]);
      }
      scatterTrace.x = x;
      scatterTrace.y = y;
      if (srcColor) scatterTrace.marker = { ...scatterTrace.marker, color };
    }
    return scatterTrace;
  });
}

// Resample the managed cloud to the CURRENT axis window at the current target
// and restyle just that trace. Reads ranges from Plotly's full layout so
// autorange (reset) maps to the full data extent. Used by both the relayout
// handler and the detail-target control.
function resampleCloudToView() {
  const src = cloudLODSource;
  if (!src) return;
  const gd = els.plot as any;
  const data = gd.data || [];
  const idx = data.findIndex((t: any) => t && t._bruteForceCloud);
  if (idx < 0) return;
  const ax = gd._fullLayout?.xaxis?.range;
  const ay = gd._fullLayout?.yaxis?.range;
  const viewX: [number, number] | null = Array.isArray(ax) ? [Number(ax[0]), Number(ax[1])] : null;
  const viewY: [number, number] | null = Array.isArray(ay) ? [Number(ay[0]), Number(ay[1])] : null;
  const lod = cloudViewportSample(src, viewX, viewY, effectiveCloudTarget());
  const size = bruteForceCloudMarkerSize(lod.count);
  // Array-wrap every value so Plotly.restyle unambiguously targets the single
  // trace at [idx] (scalar forms are interpreted inconsistently across paths).
  const update: any = { x: [lod.x], y: [lod.y], 'marker.size': [size] };
  if (src.colorByPeriod) {
    update['marker.color'] = [lod.color];
    update.customdata = [lod.periods];
  }
  try {
    Plotly.restyle(gd, update, [idx]);
  } catch (_error) {
    // Ignore transient restyle failures while Plotly is mid-render.
  }
  // Keep lastRenderedPlot in sync so the export preview / re-renders match.
  const lrt = state.lastRenderedPlot.traces[idx] as any;
  if (lrt) {
    lrt.x = lod.x;
    lrt.y = lod.y;
    if (lrt.marker) lrt.marker.size = size;
    if (src.colorByPeriod && lrt.marker) { lrt.marker.color = lod.color; lrt.customdata = lod.periods; }
  }
  // Reflect the new rendered count in the subtitle so the detail/zoom change is
  // visible (otherwise the "X of Y cloud points" note looks like a no-op).
  applyCloudSubtitle(lod.count, src.xFull.length);
}

// Debounced viewport-LOD updater: on zoom/pan of a plot that owns a managed
// brute-force cloud, resample to the new axis window.
let cloudLODTimer: number | null = null;
function scheduleCloudResample() {
  if (cloudLODTimer !== null) window.clearTimeout(cloudLODTimer);
  cloudLODTimer = window.setTimeout(() => {
    cloudLODTimer = null;
    resampleCloudToView();
  }, 120);
}
function applyCloudLOD(event: any) {
  if (!cloudLODSource || !event) return;
  // Drag-zoom emits `xaxis.range[0]`/`[1]`; programmatic relayout and some
  // Plotly paths emit the `xaxis.range` array; double-click reset emits
  // `xaxis.autorange`. Catch all so LOD tracks every range change.
  const touchesAxes = 'xaxis.range[0]' in event || 'yaxis.range[0]' in event
    || 'xaxis.range' in event || 'yaxis.range' in event
    || 'xaxis.autorange' in event || 'yaxis.autorange' in event;
  if (!touchesAxes) return;
  scheduleCloudResample();
}

// Reflect the active cloud's available point count onto the detail-target
// control: cap the input's max at what exists, and clamp the stored target so
// it can never request more than the available points. Called after each render.
function syncCloudLodControl() {
  const available = cloudLODSource ? cloudLODSource.xFull.length : null;
  if (available === null) {
    els.plotCloudLodTarget.removeAttribute('max');
  } else {
    els.plotCloudLodTarget.max = String(available);
    if (state.plotControls.cloudLodTarget > available) {
      state.plotControls.cloudLodTarget = available;
    }
  }
  els.plotCloudLodTarget.value = String(state.plotControls.cloudLodTarget);
}

function syncExportPreviewButton() {
  const enabled = !!state.session && state.lastRenderedPlot.traces.length > 0;
  els.toggleExportPreviewBtn.disabled = !enabled;
  els.toggleExportPreviewBtn.textContent = state.exportPreviewActive
    ? 'Return to interactive styling'
    : 'Preview export theme on plot';
  els.toggleExportPreviewBtn.setAttribute('aria-pressed', state.exportPreviewActive ? 'true' : 'false');
  els.toggleExportPreviewBtn.classList.toggle('success', state.exportPreviewActive);
  els.toggleExportPreviewBtn.classList.toggle('ghost', !state.exportPreviewActive);
}

function syncExportPreviewSummary() {
  if (!state.session || !state.lastRenderedPlot.traces.length || els.plotExportControls.hidden) {
    const shouldResetPreview = state.exportPreviewActive;
    state.exportPreviewActive = false;
    syncExportPreviewButton();
    if (shouldResetPreview && state.session) {
      renderPlot();
    }
    return;
  }

  syncExportPreviewButton();
}

function setExportPreviewActive(active: boolean) {
  if (state.exportPreviewActive === active) {
    syncExportPreviewSummary();
    return;
  }
  state.exportPreviewActive = active;
  syncExportPreviewSummary();
  if (state.session) {
    renderPlot();
  }
}

function toggleExportPreview() {
  if (!state.session || !state.lastRenderedPlot.traces.length) return;
  setExportPreviewActive(!state.exportPreviewActive);
}

function renderExportPreview() {
  syncExportPreviewSummary();
}

function hasVisibleChildren(element: Element | null) {
  if (!element || element.hasAttribute('hidden')) return false;
  const html = element as HTMLElement;
  const style = window.getComputedStyle(html);
  if (style.display === 'none' || style.visibility === 'hidden') return false;
  const children = Array.from(element.children);
  if (!children.length) {
    // Logical visibility only — must NOT depend on layout. A collapsed
    // <details> body reports 0 client rects even though its fields are
    // present, so a getClientRects()-based check would latch the group hidden
    // and it could never be reopened. Count form controls (which have no text)
    // and any element carrying trimmed text as visible content.
    if (html.matches('input, select, textarea, button')) return true;
    return !!(html.textContent || '').trim();
  }
  return children.some((child) => hasVisibleChildren(child));
}

function syncPlotControlGroups() {
  document.querySelectorAll('.plot-controls-group').forEach((details) => {
    const body = details.querySelector('.plot-controls-group-body');
    const visible = hasVisibleChildren(body);
    const panel = details as HTMLDetailsElement;
    panel.hidden = !visible;
    if (!visible) panel.open = false;
  });
}

function updatePlotLabelInputPlaceholders(session = state.session) {
  const defaults = currentPlotLabelDefaults(session);
  els.plotTitleOverride.placeholder = defaults.title || 'Use analysis title';
  els.plotXLabel.placeholder = defaults.x || 'Auto x-axis label';
  els.plotYLabel.placeholder = defaults.y || 'Auto y-axis label';
  els.plotZLabel.placeholder = defaults.z || 'Auto z-axis label';
  els.plotColorbarLabel.placeholder = defaults.colorbar || 'Auto colorbar label';
}

function branchMetadataResolved(session = state.session): boolean {
  if (session?.plot?.kind !== 'overlay') return false;
  const branches = [
    ...(session.plot.currentSnapshot?.branches || []),
    ...(session.plot.previewSnapshot?.branches || []),
  ];
  return branches.some((branch) => hasOwnMetadataField(branch, 'familyId') || hasOwnMetadataField(branch, 'basinId'));
}

function syncBranchMetadataControls(session = state.session) {
  const resolved = branchMetadataResolved(session);
  els.resolveBranchMetadataBtn.textContent = resolved ? 'Recompute attractor groups' : 'Resolve attractor groups';
  els.clearBranchMetadataBtn.disabled = !resolved || state.busy;
  els.resolveBranchMetadataBtn.disabled = !session || session.plot?.kind !== 'overlay' || state.busy;
  els.plotBranchMetadataStatus.textContent = resolved
    ? 'Attractor grouping metadata is available for this session.'
    : 'Optional: computes branch families and observed seed basins from existing branch data.';
}

function manualAnnotationsSupported(plotSpec = state.session?.plot) {
  return !!plotSpec?.kind && plotSpec.kind !== 'phase_portrait';
}

function activeManualAnnotation(): ManualPlotAnnotation | null {
  const annotations = state.plotControls.manualAnnotations;
  if (!annotations.length) {
    state.plotControls.activeManualAnnotationId = null;
    return null;
  }
  const active = annotations.find((item) => item.id === state.plotControls.activeManualAnnotationId) || annotations[0];
  state.plotControls.activeManualAnnotationId = active.id;
  return active;
}

function manualAnnotationLabel(annotation: ManualPlotAnnotation, index: number): string {
  const text = annotation.text.trim().replace(/\s+/g, ' ');
  return text ? `${index + 1}. ${text.slice(0, 42)}${text.length > 42 ? '…' : ''}` : `${index + 1}. Annotation`;
}

function renderManualAnnotationControls() {
  const supported = manualAnnotationsSupported();
  const annotations = state.plotControls.manualAnnotations;
  const active = activeManualAnnotation();
  els.plotAnnotationSelect.innerHTML = annotations.length
    ? annotations.map((annotation, index) => `<option value="${escapeHtml(annotation.id)}">${escapeHtml(manualAnnotationLabel(annotation, index))}</option>`).join('')
    : '<option value="">No annotations</option>';
  els.plotAnnotationSelect.value = active?.id || '';

  const placementText = state.annotationPlacementMode === 'add'
    ? 'Click anywhere inside the plot area to anchor the new annotation arrow.'
    : state.annotationPlacementMode === 'retarget'
      ? 'Click anywhere inside the plot area to move the selected annotation arrow target.'
      : supported
        ? 'Add a note, click anywhere in the plot to anchor its arrow, then drag or edit the text box.'
        : 'Manual annotations are available for 2D plots.';
  els.plotAnnotationPlacementNote.textContent = placementText;

  els.plotAddAnnotationBtn.textContent = state.annotationPlacementMode === 'add' ? 'Cancel add' : 'Add annotation';
  els.plotRetargetAnnotationBtn.textContent = state.annotationPlacementMode === 'retarget' ? 'Cancel move' : 'Move arrow target';
  els.plotAddAnnotationBtn.disabled = !supported;
  els.plotRetargetAnnotationBtn.disabled = !supported || !active;
  els.plotDeleteAnnotationBtn.disabled = !active;
  els.plotClearAnnotationsBtn.disabled = annotations.length === 0;
  els.plotAnnotationSelect.disabled = annotations.length === 0;

  const editingDisabled = !active;
  [
    els.plotAnnotationArrow,
    els.plotAnnotationText,
    els.plotAnnotationFontSize,
    els.plotAnnotationOffsetX,
    els.plotAnnotationOffsetY,
    els.plotAnnotationFontColor,
    els.plotAnnotationBgColor,
    els.plotAnnotationBorderColor,
    els.plotAnnotationArrowColor,
  ].forEach((control) => { control.disabled = editingDisabled; });

  if (!active) {
    els.plotAnnotationArrow.checked = true;
    els.plotAnnotationText.value = '';
    els.plotAnnotationFontSize.value = String(MANUAL_ANNOTATION_DEFAULTS.fontSize);
    els.plotAnnotationOffsetX.value = String(MANUAL_ANNOTATION_DEFAULTS.ax);
    els.plotAnnotationOffsetY.value = String(MANUAL_ANNOTATION_DEFAULTS.ay);
    els.plotAnnotationFontColor.value = MANUAL_ANNOTATION_DEFAULTS.fontColor;
    els.plotAnnotationBgColor.value = MANUAL_ANNOTATION_DEFAULTS.bgColor;
    els.plotAnnotationBorderColor.value = MANUAL_ANNOTATION_DEFAULTS.borderColor;
    els.plotAnnotationArrowColor.value = MANUAL_ANNOTATION_DEFAULTS.arrowColor;
    return;
  }

  els.plotAnnotationArrow.checked = active.showarrow;
  els.plotAnnotationText.value = active.text;
  els.plotAnnotationFontSize.value = positiveIntegerInputValue(active.fontSize);
  els.plotAnnotationOffsetX.value = String(active.ax);
  els.plotAnnotationOffsetY.value = String(active.ay);
  els.plotAnnotationFontColor.value = active.fontColor;
  els.plotAnnotationBgColor.value = active.bgColor;
  els.plotAnnotationBorderColor.value = active.borderColor;
  els.plotAnnotationArrowColor.value = active.arrowColor;
}

function syncActiveManualAnnotationFromInputs() {
  const active = activeManualAnnotation();
  if (!active) return false;
  active.text = els.plotAnnotationText.value || DEFAULT_MANUAL_ANNOTATION_TEXT;
  active.showarrow = els.plotAnnotationArrow.checked;
  active.fontSize = Math.min(40, Math.max(8, parseOptionalPositiveInteger(els.plotAnnotationFontSize.value) ?? MANUAL_ANNOTATION_DEFAULTS.fontSize));
  active.ax = Number.isFinite(Number(els.plotAnnotationOffsetX.value)) ? Number(els.plotAnnotationOffsetX.value) : MANUAL_ANNOTATION_DEFAULTS.ax;
  active.ay = Number.isFinite(Number(els.plotAnnotationOffsetY.value)) ? Number(els.plotAnnotationOffsetY.value) : MANUAL_ANNOTATION_DEFAULTS.ay;
  active.fontColor = normalizeHexColor(els.plotAnnotationFontColor.value, MANUAL_ANNOTATION_DEFAULTS.fontColor);
  active.bgColor = normalizeHexColor(els.plotAnnotationBgColor.value, MANUAL_ANNOTATION_DEFAULTS.bgColor);
  active.borderColor = normalizeHexColor(els.plotAnnotationBorderColor.value, MANUAL_ANNOTATION_DEFAULTS.borderColor);
  active.arrowColor = normalizeHexColor(els.plotAnnotationArrowColor.value, MANUAL_ANNOTATION_DEFAULTS.arrowColor);
  return true;
}

function manualPlotAnnotations(plotSpec = state.session?.plot): Dictionary[] {
  if (!manualAnnotationsSupported(plotSpec)) return [];
  return state.plotControls.manualAnnotations.map((annotation) => {
    const active = annotation.id === state.plotControls.activeManualAnnotationId;
    return {
      _manualAnnotationId: annotation.id,
      x: annotation.x,
      y: annotation.y,
      xref: annotation.xref,
      yref: annotation.yref,
      text: manualAnnotationTextToHtml(annotation.text),
      showarrow: annotation.showarrow,
      ax: annotation.ax,
      ay: annotation.ay,
      axref: 'pixel',
      ayref: 'pixel',
      arrowhead: 2,
      arrowsize: 1,
      arrowwidth: active ? 2.2 : 1.5,
      arrowcolor: annotation.arrowColor,
      bgcolor: annotation.bgColor,
      bordercolor: active ? annotation.arrowColor : annotation.borderColor,
      borderwidth: active ? 2 : 1,
      borderpad: 5,
      captureevents: true,
      font: {
        color: annotation.fontColor,
        size: annotation.fontSize,
        family: state.plotControls.fontFamily,
      },
    };
  });
}

function createManualAnnotationId(): string {
  return `annotation-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
}

function startManualAnnotationPlacement(mode: AnnotationPlacementMode) {
  if (!manualAnnotationsSupported()) return;
  if (mode === 'retarget' && !activeManualAnnotation()) return;
  state.annotationPlacementMode = mode;
  renderManualAnnotationControls();
}

function clearManualAnnotationPlacement() {
  state.annotationPlacementMode = 'idle';
  renderManualAnnotationControls();
}

function deleteActiveManualAnnotation() {
  const active = activeManualAnnotation();
  if (!active) return;
  state.plotControls.manualAnnotations = state.plotControls.manualAnnotations.filter((item) => item.id !== active.id);
  state.plotControls.activeManualAnnotationId = state.plotControls.manualAnnotations[0]?.id || null;
  state.annotationPlacementMode = 'idle';
  renderManualAnnotationControls();
  renderPlot();
}

function clearManualAnnotations() {
  if (!state.plotControls.manualAnnotations.length) return;
  if (!window.confirm('Clear all manual plot annotations?')) return;
  state.plotControls.manualAnnotations = [];
  state.plotControls.activeManualAnnotationId = null;
  state.annotationPlacementMode = 'idle';
  renderManualAnnotationControls();
  renderPlot();
}

function updateManualAnnotationAtTarget(target: { x: number; y: number; xref: string; yref: string }) {
  if (state.annotationPlacementMode === 'retarget') {
    const active = activeManualAnnotation();
    if (!active) return;
    active.x = target.x;
    active.y = target.y;
    active.xref = target.xref;
    active.yref = target.yref;
  } else {
    const annotation: ManualPlotAnnotation = {
      id: createManualAnnotationId(),
      text: DEFAULT_MANUAL_ANNOTATION_TEXT,
      x: target.x,
      y: target.y,
      xref: target.xref,
      yref: target.yref,
      ...MANUAL_ANNOTATION_DEFAULTS,
    };
    state.plotControls.manualAnnotations.push(annotation);
    state.plotControls.activeManualAnnotationId = annotation.id;
  }
  state.annotationPlacementMode = 'idle';
  renderManualAnnotationControls();
  renderPlot();
}

function syncBranchVisibilityState(session) {
  const branchIds = new Set([
    ...(session?.currentSnapshot?.branches || []).map((branch) => branch.id),
    ...(session?.previewSnapshot?.branches || []).map((branch) => branch.id),
  ]);
  const sources = new Set([
    ...(session?.currentSnapshot?.branches || []).map((branch) => branch.source),
    ...(session?.previewSnapshot?.branches || []).map((branch) => branch.source),
  ].filter(Boolean));
  const generations = new Set([
    ...(session?.currentSnapshot?.branches || []).map((branch) => String(branch.generation ?? 0)),
    ...(session?.previewSnapshot?.branches || []).map((branch) => String(branch.generation ?? 0)),
  ]);
  state.plotControls.hiddenBranchIds = pruneBranchVisibilityState(state.plotControls.hiddenBranchIds || {}, Array.from(branchIds).map((id) => ({ id })));
  state.plotControls.hiddenSources = Object.fromEntries(Object.entries(state.plotControls.hiddenSources || {}).filter(([source]) => sources.has(source)));
  state.plotControls.hiddenGenerations = Object.fromEntries(Object.entries(state.plotControls.hiddenGenerations || {}).filter(([generation]) => generations.has(generation)));
  if (state.plotControls.isolatedBranchId && !branchIds.has(state.plotControls.isolatedBranchId)) {
    state.plotControls.isolatedBranchId = null;
  }
  if (state.plotControls.hoveredBranchId && !branchIds.has(state.plotControls.hoveredBranchId)) {
    state.plotControls.hoveredBranchId = null;
  }
}

function activeBranchSnapshot() {
  return state.session?.previewSnapshot || state.session?.currentSnapshot || null;
}

function branchFamilyIds(branchId: string, snapshot = activeBranchSnapshot()): string[] {
  return collectBranchFamilyIds(branchId, snapshot?.branches || []);
}

function setBranchesHidden(branchIds: string[], hidden: boolean) {
  branchIds.forEach((branchId) => {
    if (!branchId) return;
    if (hidden) state.plotControls.hiddenBranchIds[branchId] = true;
    else delete state.plotControls.hiddenBranchIds[branchId];
    if (hidden && state.plotControls.isolatedBranchId === branchId) {
      state.plotControls.isolatedBranchId = null;
    }
  });
}

function setAllBranchesHidden(hidden: boolean) {
  const snapshot = activeBranchSnapshot();
  const branchIds = (snapshot?.branches || []).map((branch) => branch.id).filter(Boolean);
  setBranchesHidden(branchIds, hidden);
  if (hidden) state.plotControls.isolatedBranchId = null;
  renderBranchTable(snapshot);
  renderPlot();
}

function releaseBranchIsolation() {
  if (!state.plotControls.isolatedBranchId) return;
  state.plotControls.isolatedBranchId = null;
  renderBranchTable(activeBranchSnapshot());
  renderPlot();
}

function renderPlotFilterChips(session) {
  const sourceValues = [...new Set([
    ...(session?.currentSnapshot?.branches || []).map((branch) => branch.source),
    ...(session?.previewSnapshot?.branches || []).map((branch) => branch.source),
  ].filter(Boolean))].sort();
  const generationValues = [...new Set([
    ...(session?.currentSnapshot?.branches || []).map((branch) => String(branch.generation ?? 0)),
    ...(session?.previewSnapshot?.branches || []).map((branch) => String(branch.generation ?? 0)),
  ])].sort((a, b) => Number(a) - Number(b));

  els.plotFilterToolbar.hidden = !session || (sourceValues.length === 0 && generationValues.length === 0);

  const renderChips = (container, values, hiddenMap, kind) => {
    container.innerHTML = values.length ? values.map((value) => {
      const hidden = !!hiddenMap[value];
      return `<button class="ghost filter-chip${hidden ? ' filter-chip-off' : ''}" type="button" data-filter-kind="${kind}" data-filter-value="${escapeHtml(value)}">${escapeHtml(value)}</button>`;
    }).join('') : '<span class="muted">No filters for this session.</span>';

    Array.from(container.querySelectorAll('.filter-chip')).forEach((button) => {
      const chip = button as HTMLButtonElement;
      chip.addEventListener('click', () => {
        const value = chip.dataset.filterValue || '';
        if (!value) return;
        if (kind === 'source') {
          state.plotControls.hiddenSources[value] = !state.plotControls.hiddenSources[value];
          if (!state.plotControls.hiddenSources[value]) delete state.plotControls.hiddenSources[value];
        } else {
          state.plotControls.hiddenGenerations[value] = !state.plotControls.hiddenGenerations[value];
          if (!state.plotControls.hiddenGenerations[value]) delete state.plotControls.hiddenGenerations[value];
        }
        renderPlotFilterChips(state.session);
        renderPlot();
      });
    });
  };

  renderChips(els.plotSourceFilterContainer, sourceValues, state.plotControls.hiddenSources || {}, 'source');
  renderChips(els.plotGenerationFilterContainer, generationValues, state.plotControls.hiddenGenerations || {}, 'generation');
}

function visiblePeriodsFilter() {
  const selected = selectedPeriods();
  return selected.length ? new Set(selected) : null;
}


function traceFirstNumericValue(snapshot, trace, property) {
  const values = traceNumericArray(snapshot, trace, property);
  return values.length ? values[0] : undefined;
}

function pointDataRows(pointData = {}, extra = {}) {
  const keys = Object.keys(pointData || {});
  const length = keys.length ? Math.max(...keys.map((key) => Array.isArray(pointData[key]) ? pointData[key].length : 0)) : 0;
  return Array.from({ length }, (_, index) => {
    const row = { ...extra };
    keys.forEach((key) => {
      row[key] = Array.isArray(pointData[key]) ? pointData[key][index] : pointData[key];
    });
    return row;
  });
}

function appendAll<T>(target: T[], items: T[]) {
  items.forEach((item) => target.push(item));
  return target;
}

// ── Brute-force cloud level-of-detail (LOD) ────────────────────────────────
// Dense clouds (a fine bifurcation diagram is 100k–400k+ points) are too heavy
// to pan/zoom smoothly even as WebGL. Rather than blanket-decimate (which loses
// detail) or render everything (which is choppy), we keep the FULL cloud in
// memory and render only a viewport-resampled subset bounded by a cap.
//
// The subset is chosen by 2D GRID BINNING, not a uniform stride: the visible
// window is divided into a grid and one representative point is kept per
// occupied cell. A stride aliases periodic structure — an alternating period-2
// orbit stored as [p1, p2, p1, p2, …] sampled at an even stride keeps only one
// branch, so a whole regime can vanish from the zoomed-out view — and can drop
// sparse regimes entirely. Grid binning instead guarantees every occupied
// region of the plane is represented. Zooming shrinks the window so each cell
// covers less area, so finer detail emerges as you zoom. Exports rebuild from
// the full source so saved figures are never decimated by interaction.
// Default target point count for the LOD cloud; user-adjustable via the plot
// control (state.plotControls.cloudLodTarget).
const CLOUD_LOD_DEFAULT_TARGET = 50000;
const CLOUD_LOD_MIN_TARGET = 1000;

interface CloudLODSource {
  xFull: number[];
  yFull: number[];
  periodFull: number[] | null;
  colorByPeriod: boolean;
  baseOpacity: number;
}
// The cloud currently under LOD management (single managed trace), or null when
// the active plot has no such cloud. Module-scoped so the relayout handler and
// the exporter can reach it without threading it through state.
let cloudLODSource: CloudLODSource | null = null;
// Plot subtitle text WITHOUT the cloud-count note, so the note can be recomputed
// on every viewport/detail resample (renderPlot sets this; null = no managed
// cloud, leave the subtitle untouched).
let cloudLODSubtitleBase: string | null = null;

// The live "showing X of Y cloud points" note for the current managed cloud.
function cloudCountNote(rendered: number, total: number): string {
  const fmt = (n: number) => n.toLocaleString();
  return rendered < total
    ? `showing ${fmt(rendered)} of ${fmt(total)} cloud points`
    : `${fmt(total)} cloud points`;
}

// Recompose the plot subtitle with the current cloud-count note appended to the
// stored base. No-op when no managed cloud owns the subtitle.
function applyCloudSubtitle(rendered: number, total: number) {
  if (cloudLODSubtitleBase === null) return;
  const note = cloudCountNote(rendered, total);
  els.plotSubtitle.textContent = cloudLODSubtitleBase ? `${cloudLODSubtitleBase} · ${note}` : note;
}

// Effective render target: the user's requested point count, floored at a sane
// minimum and — critically — never more than the points actually available in
// the current cloud (so the control can't ask for more than exist).
function effectiveCloudTarget(): number {
  const requested = Number(state.plotControls.cloudLodTarget) || CLOUD_LOD_DEFAULT_TARGET;
  const available = cloudLODSource ? cloudLODSource.xFull.length : requested;
  // Floor at CLOUD_LOD_MIN_TARGET (centralized invariant, defends against
  // persisted/programmatic state below the minimum), capped at the points that
  // actually exist. cloudViewportSample further caps to the in-window total.
  return Math.max(CLOUD_LOD_MIN_TARGET, Math.min(Math.floor(requested), available));
}

// Sample the full cloud within the given axis window (null = full data extent)
// to ~`target` points, in two passes:
//   1. Coverage — grid-bin and keep one representative per occupied cell, so
//      every populated region of the plane survives (no regime can vanish, and
//      periodic structure can't alias away like a uniform stride would).
//   2. Density fill — if coverage used fewer than the target, top up with a
//      stride over the remaining in-window points until the target is reached.
// The target is clamped to the in-window total, so the result never exceeds the
// points actually available. Returns trace-ready arrays plus windowed period
// values (for hover/colour) and the in-window point total.
function cloudViewportSample(
  src: CloudLODSource,
  viewX: [number, number] | null,
  viewY: [number, number] | null,
  target: number,
) {
  const { xFull, yFull, periodFull, colorByPeriod } = src;
  const n = Math.min(xFull.length, yFull.length);

  // Grid binning needs finite bounds; fall back to the full data extent.
  let xlo = viewX ? Math.min(viewX[0], viewX[1]) : NaN;
  let xhi = viewX ? Math.max(viewX[0], viewX[1]) : NaN;
  let ylo = viewY ? Math.min(viewY[0], viewY[1]) : NaN;
  let yhi = viewY ? Math.max(viewY[0], viewY[1]) : NaN;
  if (!viewX || !viewY) {
    let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
    for (let i = 0; i < n; i++) {
      const xv = xFull[i], yv = yFull[i];
      if (xv < minX) minX = xv;
      if (xv > maxX) maxX = xv;
      if (yv < minY) minY = yv;
      if (yv > maxY) maxY = yv;
    }
    if (!viewX) { xlo = minX; xhi = maxX; }
    if (!viewY) { ylo = minY; yhi = maxY; }
  }

  // In-window indices.
  const inWin: number[] = [];
  for (let i = 0; i < n; i++) {
    const xv = xFull[i];
    const yv = yFull[i];
    if (xv >= xlo && xv <= xhi && yv >= ylo && yv <= yhi) inWin.push(i);
  }
  const windowTotal = inWin.length;
  const budget = Math.max(1, Math.min(Math.floor(target), windowTotal));

  // Pass 1: coverage — one representative per occupied grid cell.
  const grid = Math.max(1, Math.floor(Math.sqrt(budget)));
  const dx = (xhi - xlo) || 1;
  const dy = (yhi - ylo) || 1;
  const cellSeen = new Set<number>();
  const picked = new Uint8Array(n);
  const keep: number[] = [];
  for (const i of inWin) {
    const cx = Math.min(grid - 1, Math.max(0, Math.floor(((xFull[i] - xlo) / dx) * grid)));
    const cy = Math.min(grid - 1, Math.max(0, Math.floor(((yFull[i] - ylo) / dy) * grid)));
    const key = cx * grid + cy;
    if (cellSeen.has(key)) continue;
    cellSeen.add(key);
    picked[i] = 1;
    keep.push(i);
  }

  // Pass 2: density fill toward the budget from not-yet-picked in-window points.
  if (keep.length < budget) {
    const need = budget - keep.length;
    const remaining = windowTotal - keep.length;
    const stride = Math.max(1, Math.floor(remaining / need));
    let nonPicked = 0;
    let added = 0;
    for (const i of inWin) {
      if (picked[i]) continue;
      if (nonPicked % stride === 0) {
        picked[i] = 1;
        keep.push(i);
        added++;
        if (added >= need) break;
      }
      nonPicked++;
    }
  }

  const x: number[] = [];
  const y: number[] = [];
  const color: string[] = [];
  const periods: number[] = [];
  for (const i of keep) {
    x.push(xFull[i]);
    y.push(yFull[i]);
    if (colorByPeriod && periodFull) {
      color.push(periodHeatmapColor(periodFull[i]));
      periods.push(periodFull[i]);
    }
  }
  return { x, y, color, periods, count: x.length, windowTotal };
}

// Build the cloud trace's marker object for a LOD sample of the given size.
function cloudLODMarker(src: CloudLODSource, count: number, color: string[]) {
  const size = bruteForceCloudMarkerSize(count);
  return src.colorByPeriod
    ? { color, size, opacity: src.baseOpacity }
    : { color: `rgba(148, 163, 184, ${src.baseOpacity})`, size };
}

// Marker size for a brute-force / reconnaissance point cloud, adaptive to its
// rendered density. Dense clouds (hundreds of thousands of points, e.g. a fine
// standalone bifurcation diagram) need fine markers so overplotting reveals
// branch structure instead of a solid blob; sparse clouds (e.g. an atlas
// reconnaissance sweep of a few thousand points) need the normal marker size or
// they vanish under the branch overlays. Still scales with the user control.
const DENSE_CLOUD_MARKER_THRESHOLD = 60000;
function bruteForceCloudMarkerSize(pointCount: number): number {
  return pointCount > DENSE_CLOUD_MARKER_THRESHOLD
    ? Math.max(1, state.plotControls.pointSize - 1.6)
    : state.plotControls.pointSize;
}

function numericArrayOrFallback(primary: unknown, fallback: unknown): number[] {
  if (Array.isArray(primary)) return primary as number[];
  if (Array.isArray(fallback)) return fallback as number[];
  return [];
}

function branchSummaryLookup(snapshot) {
  return Object.fromEntries((snapshot?.branches || []).map((branch) => [branch.id, branch]));
}

// Build one Plotly marker trace per bifurcation special-point type (Hopf, fold,
// period-doubling, …) present in the snapshot. Each marker sits on the branch
// at the special point's parameter (backend anchors it there), positioned via
// the currently selected x/y properties.
function specialPointTraces(snapshot, xKey, yKey) {
  const points = snapshot?.specialPoints || [];
  if (!points.length) return [] as Dictionary[];
  const groups = new Map<string, { x: number[]; y: number[]; periods: number[]; style: ReturnType<typeof specialPointStyle> }>();
  for (const sp of points) {
    const x = Number((sp as Dictionary)[xKey]);
    const y = Number((sp as Dictionary)[yKey]);
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
    const type = String((sp as Dictionary).type || '');
    const typeKey = normalizeSpecialPointTypeKey(type);
    let group = groups.get(typeKey);
    if (!group) {
      group = { x: [], y: [], periods: [], style: specialPointStyle(type) };
      groups.set(typeKey, group);
    }
    group.x.push(x);
    group.y.push(y);
    group.periods.push(Number((sp as Dictionary).period) || 0);
  }
  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'markers',
    x: group.x,
    y: group.y,
    _period: null,
    name: group.style.label,
    customdata: group.periods,
    marker: {
      symbol: group.style.symbol,
      color: group.style.color,
      size: Math.max(9, state.plotControls.pointSize + 5),
      line: { color: '#0b1220', width: 1 },
    },
    hovertemplate: `${group.style.label}<br>P%{customdata} · %{x:.5f}, %{y:.5f}<extra></extra>`,
    showlegend: true,
  }));
}

// Build the per-point overlay rows lazily, only when the user requests CSV
// export. During interactive rendering we record cheap handles (snapshot +
// trace + layer + generation) and pay the per-point allocation cost here
// rather than on every renderPlot. Atlas-seed rows are built eagerly during
// render (they're bounded by MAX_RENDERED_ATLAS_SEEDS) and are passed in here
// so the final exported CSV merges both.
function buildOverlayExportRows(
  handles: Array<{ snapshot: any; trace: any; layer: string; generation: number }>,
  inlineRows: Dictionary[],
) {
  const rows: Dictionary[] = [];
  for (const handle of handles) {
    const traceRows = overlayTraceRows(handle.snapshot, handle.trace, handle.layer, {});
    for (const row of traceRows) {
      row.generation = handle.generation;
      rows.push(row);
    }
  }
  for (const row of inlineRows) rows.push(row);
  return rows;
}

function buildSpectrumRows(plotSpec: SpectrumPlotSpec, maxRows = Infinity) {
  const runs = Array.isArray(plotSpec.runs) ? plotSpec.runs : [];
  const limited = Number.isFinite(maxRows);
  const perSeriesBudget = limited
    ? Math.max(32, Math.floor(maxRows / Math.max(1, runs.length * 2)))
    : Number.POSITIVE_INFINITY;
  const rows: Dictionary[] = [];
  let originalCount = 0;
  runs.forEach((run, runIndex) => {
    const label = run.name || `Run ${runIndex + 1}`;
    const timeCount = Math.min(run.t?.length || 0, run.signal?.length || 0);
    const spectrumCount = Math.min(run.frequency?.length || 0, run.power?.length || 0);
    originalCount += timeCount + spectrumCount;
    forEachSampledIndex(timeCount, perSeriesBudget, (pointIndex) => {
      rows.push({
        run: label,
        domain: 'time',
        pointIndex: pointIndex + 1,
        paramName: run.paramName || null,
        paramValue: run.paramValue ?? null,
        time: run.t[pointIndex],
        signal: run.signal[pointIndex],
      });
    });
    forEachSampledIndex(spectrumCount, perSeriesBudget, (pointIndex) => {
      rows.push({
        run: label,
        domain: 'spectrum',
        pointIndex: pointIndex + 1,
        paramName: run.paramName || null,
        paramValue: run.paramValue ?? null,
        frequency: run.frequency[pointIndex],
        power: run.power[pointIndex],
      });
    });
  });
  return { rows, decimated: rows.length < originalCount, originalCount };
}

function overlayTraceRows(snapshot, trace, layer, branchLookup) {
  const xValues = traceNumericArray(snapshot, trace, state.plotControls.xProperty);
  const yValues = traceNumericArray(snapshot, trace, state.plotControls.yProperty);
  const branch = branchLookup?.[trace.branchId] || {};
  const propertyArrays = Object.fromEntries((trace.availableProperties || []).map((key) => [key, traceNumericArray(snapshot, trace, key)]));
  return xValues.map((xValue, index) => ({
    layer,
    branchId: trace.branchId,
    familyId: trace.familyId ?? branch.familyId ?? null,
    familyIndex: trace.familyIndex ?? branch.familyIndex ?? null,
    familyLabel: trace.familyLabel ?? branch.familyLabel ?? null,
    familyConfidence: trace.familyConfidence ?? branch.familyConfidence ?? null,
    basinId: trace.basinId ?? branch.basinId ?? null,
    basinIndex: trace.basinIndex ?? branch.basinIndex ?? null,
    basinLabel: trace.basinLabel ?? branch.basinLabel ?? null,
    basinObserved: trace.basinObserved ?? branch.basinObserved ?? null,
    basinConfidence: trace.basinConfidence ?? branch.basinConfidence ?? null,
    period: trace.period,
    phase: trace.phase,
    regime: trace.regime,
    stability: trace.stability,
    source: trace.source,
    generation: branch.generation ?? 0,
    x: xValue,
    y: yValues[index],
    ...Object.fromEntries(Object.entries(propertyArrays).map(([key, values]) => [key, Array.isArray(values) ? values[index] : values])),
  }));
}

function branchDiagnosticRows(snapshot, layer) {
  return (snapshot?.branches || []).map((branch) => ({
    ...branch,
    layer,
    maxGap: branch.diagnostics?.maxGap ?? NaN,
    span: branch.diagnostics?.span ?? NaN,
    warnings: (branch.diagnostics?.warnings || []).filter((warning) => warning !== 'well resolved').join('; '),
  }));
}

function branchIsVisible(branchId, source = null, generation = null) {
  if (!branchId) return true;
  if (source && state.plotControls.hiddenSources?.[source]) return false;
  if (generation !== null && generation !== undefined && state.plotControls.hiddenGenerations?.[String(generation)]) return false;
  if (state.plotControls.isolatedBranchId) return branchId === state.plotControls.isolatedBranchId;
  return !state.plotControls.hiddenBranchIds?.[branchId];
}

function buildPeriodAxisLayout(periods, baseLayout, xTitle, yTitle) {
  if (!periods.length || !state.plotControls.smallMultiples) return { layout: {}, axisForPeriod: () => ({ xaxis: 'x', yaxis: 'y' }) };
  const additions = {};
  const count = periods.length;
  periods.forEach((period, idx) => {
    const suffix = idx === 0 ? '' : String(idx + 1);
    const y0 = 1 - (idx + 1) / count + 0.02;
    const y1 = 1 - idx / count - 0.02;
    additions[`xaxis${suffix}`] = {
      title: idx === count - 1 ? xTitle : '',
      domain: [0, 1],
      anchor: `y${suffix || ''}`,
      matches: idx === 0 ? undefined : 'x',
      gridcolor: 'rgba(148, 163, 184, 0.10)',
    };
    additions[`yaxis${suffix}`] = {
      title: `P${period} · ${yTitle}`,
      domain: [y0, y1],
      anchor: `x${suffix || ''}`,
      gridcolor: 'rgba(148, 163, 184, 0.10)',
    };
  });
  return {
    layout: additions,
    axisForPeriod(period) {
      const idx = periods.indexOf(period);
      const suffix = idx <= 0 ? '' : String(idx + 1);
      return { xaxis: `x${suffix}`, yaxis: `y${suffix}` };
    },
  };
}


function styleOpacityForBranch(branchId, baseOpacity = 1) {
  if (state.plotControls.isolatedBranchId) return branchId === state.plotControls.isolatedBranchId ? baseOpacity : 0.08;
  if (state.plotControls.hoveredBranchId) return branchId === state.plotControls.hoveredBranchId ? baseOpacity : baseOpacity * 0.22;
  return baseOpacity;
}

function triggerDownload(fileName, content, mimeType = 'text/plain;charset=utf-8') {
  const blob = new Blob([content], { type: mimeType });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
  URL.revokeObjectURL(url);
}

function triggerDataUrlDownload(fileName, dataUrl) {
  const link = document.createElement('a');
  link.href = dataUrl;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
}

async function exportCurrentPlotImage(): Promise<boolean> {
  syncPlotControlsFromInputs();
  if (!state.session) {
    addLog('Run an analysis before exporting a plot.', 'error');
    return false;
  }
  if (backendPlotExportSelected(state.session)) return exportCurrentPlotImageBackend();
  if (!Plotly.toImage) {
    addLog('The current Plotly build does not support image export.', 'error');
    return false;
  }
  if (!state.lastRenderedPlot.traces.length) {
    addLog('There is no visible rendered plot to export.', 'error');
    return false;
  }
  const exportSettings = currentPlotExportSettings();
  const exportHost = document.createElement('div');
  exportHost.style.position = 'fixed';
  exportHost.style.left = '-20000px';
  exportHost.style.top = '0';
  exportHost.style.width = `${exportSettings.width}px`;
  exportHost.style.height = `${exportSettings.height}px`;
  exportHost.style.opacity = '0';
  exportHost.style.pointerEvents = 'none';
  document.body.appendChild(exportHost);
  try {
    const exportLayout = applyThemeToPlotLayout(state.lastRenderedPlot.layout || {}, exportSettings.theme);
    exportLayout.width = exportSettings.width;
    exportLayout.height = exportSettings.height;
    exportLayout.autosize = false;
    await Promise.resolve(Plotly.newPlot(
      exportHost,
      exportRenderableTraces(exportSettings.format === 'pdf' || exportSettings.format === 'svg'),
      exportLayout,
      { responsive: false, displaylogo: false, staticPlot: true, scrollZoom: false },
    ));
    const fileStem = `${state.session.systemLabel.replace(/\s+/g, '_').toLowerCase()}_${state.plotControls.mode}`;
    if (exportSettings.format === 'pdf') {
      const svgElement = exportHost.querySelector('svg');
      if (!svgElement) throw new Error('Could not prepare the rendered SVG for PDF export.');
      const pdf = new jsPDF({
        orientation: exportSettings.width >= exportSettings.height ? 'landscape' : 'portrait',
        unit: 'px',
        format: [exportSettings.width, exportSettings.height],
        compress: true,
      });
      await pdf.svg(svgElement, {
        x: 0,
        y: 0,
        width: exportSettings.width,
        height: exportSettings.height,
      });
      pdf.save(`${fileStem}.pdf`);
      return true;
    }
    const dataUrl = await Plotly.toImage(exportHost, {
      format: exportSettings.format,
      width: exportSettings.width,
      height: exportSettings.height,
      scale: exportSettings.scale,
    });
    triggerDataUrlDownload(`${fileStem}.${exportSettings.format}`, dataUrl);
    return true;
  } finally {
    exportHost.remove();
  }
}

function exportCurrentPlotCsv() {
  // Build rows lazily for the overlay path; other plot kinds populate
  // `rows` eagerly during render because their volume is bounded.
  const rows = state.lastRenderedPlot.rowBuilder
    ? state.lastRenderedPlot.rowBuilder()
    : state.lastRenderedPlot.rows;
  if (!rows.length) {
    addLog('There is no visible plotted data to export.', 'error');
    return;
  }
  const keys = Array.from(new Set(rows.flatMap((row) => Object.keys(row))));
  const csv = [keys.join(',')]
    .concat(rows.map((row) => keys.map((key) => {
      const value = row[key];
      if (value === null || value === undefined) return '';
      const text = String(value);
      return /[",\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
    }).join(',')))
    .join('\n');
  triggerDownload(`workbench_plot_${state.plotControls.mode}.csv`, csv, 'text/csv;charset=utf-8');
}

function fullscreenDocument() {
  return document as Document & {
    webkitFullscreenElement?: Element | null;
    webkitExitFullscreen?: () => Promise<void> | void;
    webkitFullscreenEnabled?: boolean;
  };
}

function fullscreenTargetElement() {
  return els.plotPanel as HTMLElement & {
    webkitRequestFullscreen?: () => Promise<void> | void;
  };
}

function fullscreenSupported() {
  const doc = fullscreenDocument();
  const target = fullscreenTargetElement();
  return !!(document.fullscreenEnabled || doc.webkitFullscreenEnabled || target.requestFullscreen || target.webkitRequestFullscreen);
}

function currentFullscreenElement() {
  const doc = fullscreenDocument();
  return document.fullscreenElement || doc.webkitFullscreenElement || null;
}

function isPlotFullscreen() {
  return currentFullscreenElement() === els.plotPanel;
}

function plotToolbarElement() {
  return els.plotPanel.querySelector('.plot-toolbar') as HTMLElement | null;
}

function fullscreenPlotHeight() {
  if (!isPlotFullscreen()) return null;
  const panelRect = els.plotPanel.getBoundingClientRect();
  if (!panelRect.height) return null;
  const panelStyle = window.getComputedStyle(els.plotPanel);
  const paddingTop = Number.parseFloat(panelStyle.paddingTop || '0') || 0;
  const paddingBottom = Number.parseFloat(panelStyle.paddingBottom || '0') || 0;
  const gap = Number.parseFloat(panelStyle.rowGap || panelStyle.gap || '0') || 0;
  const toolbarHeight = plotToolbarElement()?.getBoundingClientRect().height || 0;
  const filterVisible = !els.plotFilterToolbar.hidden;
  const filterHeight = filterVisible ? (els.plotFilterToolbar.getBoundingClientRect().height || 0) : 0;
  const gapCount = filterVisible ? 2 : 1;
  const available = panelRect.height - paddingTop - paddingBottom - toolbarHeight - filterHeight - gap * gapCount;
  return Math.max(320, Math.floor(available));
}

function syncPlotSurfaceHeight() {
  const fullscreenHeight = fullscreenPlotHeight();
  if (fullscreenHeight) {
    els.plot.style.height = `${fullscreenHeight}px`;
    return;
  }
  els.plot.style.removeProperty('height');
}

function cancelScheduledPlotResize() {
  if (pendingPlotResizeFrameId !== null) {
    window.cancelAnimationFrame(pendingPlotResizeFrameId);
    pendingPlotResizeFrameId = null;
  }
  pendingPlotResizeTimeoutIds.forEach((timeoutId) => {
    window.clearTimeout(timeoutId);
  });
  pendingPlotResizeTimeoutIds = [];
}

function schedulePlotResize() {
  if (!Plotly?.Plots?.resize) return;
  cancelScheduledPlotResize();
  const resize = () => {
    syncPlotSurfaceHeight();
    try {
      Plotly.Plots.resize(els.plot);
    } catch (_error) {
      // Ignore transient resize failures while Plotly is rerendering.
    }
  };
  pendingPlotResizeFrameId = window.requestAnimationFrame(() => {
    pendingPlotResizeFrameId = null;
    resize();
  });
  pendingPlotResizeTimeoutIds = [0, 80, 220, 420].map((delay) => (
    window.setTimeout(() => {
      resize();
    }, delay)
  ));
}

function syncPlotFullscreenButton() {
  const enabled = fullscreenSupported();
  const active = enabled && isPlotFullscreen();
  els.togglePlotFullscreenBtn.disabled = !enabled;
  els.togglePlotFullscreenBtn.textContent = active ? 'Exit fullscreen' : 'Fullscreen plot';
  els.togglePlotFullscreenBtn.setAttribute('aria-pressed', active ? 'true' : 'false');
  els.togglePlotFullscreenBtn.classList.toggle('success', active);
  els.togglePlotFullscreenBtn.classList.toggle('ghost', !active);
}

async function togglePlotFullscreen() {
  if (!fullscreenSupported()) {
    addLog('Fullscreen mode is not available in this browser.', 'error');
    syncPlotFullscreenButton();
    return;
  }

  const doc = fullscreenDocument();
  const target = fullscreenTargetElement();
  try {
    if (isPlotFullscreen()) {
      if (document.exitFullscreen) {
        await document.exitFullscreen();
      } else if (doc.webkitExitFullscreen) {
        await doc.webkitExitFullscreen.call(document);
      }
      addLog('Exited fullscreen plot mode.');
    } else {
      if (target.requestFullscreen) {
        await target.requestFullscreen();
      } else if (target.webkitRequestFullscreen) {
        await target.webkitRequestFullscreen();
      }
      addLog('Entered fullscreen plot mode.', 'success');
    }
  } catch (error) {
    addLog(`Fullscreen toggle failed: ${error.message || error}`, 'error');
  } finally {
    syncPlotFullscreenButton();
    schedulePlotResize();
  }
}

function addLog(message, tone = 'info') {
  const entry = document.createElement('div');
  entry.className = 'log-entry';
  entry.textContent = `[${new Date().toLocaleTimeString()}] ${message}`;
  if (tone === 'error') {
    entry.style.borderLeftColor = 'rgba(248, 113, 113, 0.55)';
  } else if (tone === 'success') {
    entry.style.borderLeftColor = 'rgba(74, 222, 128, 0.55)';
  }
  els.activityLog.prepend(entry);
}

function beginPendingActivity(startMessage, pendingLabel) {
  addLog(startMessage);
  const startedAt = performance.now();
  let intervalId = 0;
  const timeoutId = window.setTimeout(() => {
    const emitHeartbeat = () => {
      addLog(`${pendingLabel} (${formatDurationSummary(performance.now() - startedAt)} elapsed).`);
    };
    emitHeartbeat();
    intervalId = window.setInterval(emitHeartbeat, 15000);
  }, 10000);
  return () => {
    window.clearTimeout(timeoutId);
    if (intervalId) window.clearInterval(intervalId);
  };
}

function setRunError(message) {
  if (!els.runError) return;
  const text = typeof message === 'string' ? message.trim() : '';
  els.runError.textContent = text;
  els.runError.hidden = !text;
}

function clearRunError() {
  setRunError('');
}

interface RunValidationIssue {
  control: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement;
  message: string;
}

function labelTextForControl(control: HTMLElement): string {
  const label = control.closest('label');
  return (label?.querySelector('span')?.textContent || control.getAttribute('aria-label') || control.id || 'Field').trim();
}

function controlIsVisible(control: HTMLElement | null): boolean {
  if (!control || control.hidden) return false;
  const field = control.closest('label, section, details') as HTMLElement | null;
  if (field?.hidden) return false;
  let current: HTMLElement | null = control;
  while (current && current !== document.body) {
    if (current.hidden) return false;
    const style = window.getComputedStyle(current);
    if (style.display === 'none' || style.visibility === 'hidden') return false;
    current = current.parentElement;
  }
  return true;
}

function clearRunValidationMarks() {
  document.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>('[data-run-validation-field="true"]').forEach((control) => {
    control.setCustomValidity('');
    control.classList.remove('input-invalid');
    control.removeAttribute('aria-invalid');
    if (control.dataset.validationTitle === 'true') {
      control.removeAttribute('title');
      delete control.dataset.validationTitle;
    }
    delete control.dataset.runValidationField;
  });
}

function setRunValidationMark(issue: RunValidationIssue) {
  const { control, message } = issue;
  control.dataset.runValidationField = 'true';
  control.setCustomValidity(message);
  control.classList.add('input-invalid');
  control.setAttribute('aria-invalid', 'true');
  control.title = message;
  control.dataset.validationTitle = 'true';
}

function addRunValidationIssue(issues: RunValidationIssue[], control: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement | null, message: string) {
  if (!control || control.disabled || !controlIsVisible(control)) return;
  issues.push({ control, message });
}

function validateSchemaControl(descriptor: AnalysisOptionDescriptor, control: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement): string | null {
  const label = descriptor.label || labelTextForControl(control);
  return validateSchemaValue(descriptor, control.value, label, {
    min: control instanceof HTMLInputElement ? control.min : undefined,
    max: control instanceof HTMLInputElement ? control.max : undefined,
    badInput: control instanceof HTMLInputElement ? control.validity.badInput : false,
  });
}

function currentApplicableRunControls(): Array<{ descriptor: AnalysisOptionDescriptor; control: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement }> {
  const spec = currentSystemSpec();
  const visibilityContext = currentOptionVisibilityContext();
  return applicableOptionDescriptors(state.analysisOptionSchema, els.analysisType.value, spec?.kind, visibilityContext)
    .filter((descriptor) => descriptor.compatOnly !== true)
    .map((descriptor) => ({ descriptor, control: optionDescriptorControl(descriptor) as HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement | null }))
    .filter((entry): entry is { descriptor: AnalysisOptionDescriptor; control: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement } => (
      !!entry.control && !entry.control.disabled && controlIsVisible(entry.control)
    ));
}

function validateAnalysisParameterInputs(issues: RunValidationIssue[]) {
  els.analysisParamsGrid.querySelectorAll<HTMLInputElement>('input[id^="analysis_"]').forEach((input) => {
    if (input.disabled || !controlIsVisible(input)) return;
    const value = Number(input.value);
    if (input.value.trim() === '' || !Number.isFinite(value)) {
      addRunValidationIssue(issues, input, `${labelTextForControl(input)} must be a finite number.`);
    }
  });
}

function validateConstructorOptionInputs(issues: RunValidationIssue[]) {
  els.systemOptionsGrid.querySelectorAll<HTMLInputElement>('input[id^="constructor_"]').forEach((input) => {
    if (input.disabled || !controlIsVisible(input) || input.value.trim() === '') return;
    const value = Number(input.value);
    if (!Number.isFinite(value)) {
      addRunValidationIssue(issues, input, `${labelTextForControl(input)} must be a finite number.`);
    }
  });
}

function visibleFiniteValue(input: HTMLInputElement): number | null {
  if (!input || input.disabled || !controlIsVisible(input) || input.value.trim() === '') return null;
  const value = Number(input.value);
  return Number.isFinite(value) ? value : null;
}

function validateIncreasingPair(
  issues: RunValidationIssue[],
  minInput: HTMLInputElement,
  maxInput: HTMLInputElement,
  label: string,
  options: { strict?: boolean } = { strict: true },
) {
  const minValue = visibleFiniteValue(minInput);
  const maxValue = visibleFiniteValue(maxInput);
  const message = validateIncreasingPairValues(minValue, maxValue, label, options);
  if (message) addRunValidationIssue(issues, maxInput, message);
}

function validateLessThan(issues: RunValidationIssue[], leftInput: HTMLInputElement, rightInput: HTMLInputElement, message: string) {
  const left = visibleFiniteValue(leftInput);
  const right = visibleFiniteValue(rightInput);
  const validationMessage = validateLessThanValues(left, right, message);
  if (validationMessage) addRunValidationIssue(issues, leftInput, validationMessage);
}

function validateRunCrossFieldRules(issues: RunValidationIssue[]) {
  const analysis = els.analysisType.value;
  if (['atlas', 'continuation', 'brute_force', 'lyapunov_diagram', 'skeleton'].includes(analysis)) {
    validateIncreasingPair(issues, els.paramMin, els.paramMax, 'Parameter range');
  }
  if (['atlas', 'brute_force'].includes(analysis)) {
    validateLessThan(
      issues,
      els.bfTransient,
      els.bfIterations,
      `Brute-force transient must be less than iterations; otherwise no points are recorded${analysis === 'atlas' ? ' and the atlas cloud is empty' : ''}.`,
    );
  }
  if (analysis === 'lyapunov_diagram') {
    validateLessThan(issues, els.lyapunovTransient, els.lyapunovIterations, 'Lyapunov transient must be less than Lyapunov iterations.');
  }
  if (['bifurcation_map', 'lyapunov_field', 'codim2_curves'].includes(analysis)) {
    validateIncreasingPair(issues, els.mapAMin, els.mapAMax, 'Map A range');
    validateIncreasingPair(issues, els.mapBMin, els.mapBMax, 'Map B range');
    const message = validateDistinctValues(els.mapAParam.value, els.mapBParam.value, 'Map A and Map B must sweep different primary parameters.');
    if (message) addRunValidationIssue(issues, els.mapBParam, message);
  }
  if (analysis === 'bifurcation_map' && currentMapSeedMode() === 'neighbor_accelerated') {
    const mapIterations = document.getElementById('mapIterations') as HTMLInputElement | null;
    if (mapIterations) {
      validateLessThan(issues, els.mapNeighborTransient, mapIterations, 'Neighbour transient must be less than map iterations.');
    }
  }
  const mapLyapunovIterations = document.getElementById('mapLyapunovIterations') as HTMLInputElement | null;
  const mapLyapunovTransient = document.getElementById('mapLyapunovTransient') as HTMLInputElement | null;
  if (mapLyapunovIterations && mapLyapunovTransient) {
    validateLessThan(issues, mapLyapunovTransient, mapLyapunovIterations, 'Lyapunov transient must be less than Lyapunov iterations.');
  }
  if (analysis === 'basins') {
    validateIncreasingPair(issues, els.gridXMin, els.gridXMax, 'Grid X range');
    validateIncreasingPair(issues, els.gridYMin, els.gridYMax, 'Grid Y range');
    const xIndex = document.getElementById('basinsXIndex') as HTMLInputElement | null;
    const yIndex = document.getElementById('basinsYIndex') as HTMLInputElement | null;
    if (xIndex && yIndex) {
      const message = validateDistinctValues(visibleFiniteValue(xIndex), visibleFiniteValue(yIndex), 'Basins X and Y state indices must be different.');
      if (message) addRunValidationIssue(issues, yIndex, message);
    }
  }
  if (analysis === 'phase_portrait') {
    validateIncreasingPair(issues, els.phaseTimeStart, els.phaseTimeStop, 'Phase time range');
  }
  if (analysis === 'power_spectrum') {
    validateIncreasingPair(issues, els.spectrumTimeStart, els.spectrumTimeStop, 'Spectrum time range');
    const start = visibleFiniteValue(els.spectrumTimeStart);
    const stop = visibleFiniteValue(els.spectrumTimeStop);
    const dt = visibleFiniteValue(els.spectrumDt);
    if (start !== null && stop !== null && dt !== null && dt >= stop - start) {
      addRunValidationIssue(issues, els.spectrumDt, 'Spectrum sample dt must be smaller than the time span.');
    }
  }
  if (['atlas', 'continuation', 'codim2_curves'].includes(analysis)) {
    const ds = visibleFiniteValue(els.ds);
    const dsmin = visibleFiniteValue(els.dsmin);
    const dsmax = visibleFiniteValue(els.dsmax);
    if (ds !== null && ds <= 0) addRunValidationIssue(issues, els.ds, 'Initial continuation step ds must be greater than 0.');
    if (dsmin !== null && dsmin <= 0) addRunValidationIssue(issues, els.dsmin, 'Minimum continuation step dsmin must be greater than 0.');
    if (dsmax !== null && dsmax <= 0) addRunValidationIssue(issues, els.dsmax, 'Maximum continuation step dsmax must be greater than 0.');
    if (dsmin !== null && dsmax !== null && dsmin > dsmax) addRunValidationIssue(issues, els.dsmax, 'dsmax must be greater than or equal to dsmin.');
    if (ds !== null && dsmax !== null && ds > dsmax) addRunValidationIssue(issues, els.ds, 'Initial ds must be less than or equal to dsmax.');
  }
}

function collectRunValidationIssues(): RunValidationIssue[] {
  const issues: RunValidationIssue[] = [];
  currentApplicableRunControls().forEach(({ descriptor, control }) => {
    const message = validateSchemaControl(descriptor, control);
    if (message) addRunValidationIssue(issues, control, message);
  });
  validateAnalysisParameterInputs(issues);
  validateConstructorOptionInputs(issues);
  validateRunCrossFieldRules(issues);
  return issues;
}

function syncRunValidation(): RunValidationIssue[] {
  clearRunValidationMarks();
  const issues = collectRunValidationIssues();
  issues.forEach(setRunValidationMark);
  const firstError = issues[0]?.message || '';
  if (firstError) {
    els.runBtn.dataset.validationLocked = 'true';
    els.runBtn.disabled = true;
    els.runBtn.title = firstError;
    els.runError.dataset.validationBanner = 'true';
    setRunError(firstError);
  } else {
    delete els.runBtn.dataset.validationLocked;
    els.runBtn.removeAttribute('title');
    els.runBtn.disabled = state.busy || els.runBtn.dataset.locked === 'true';
    if (els.runError.dataset.validationBanner === 'true') {
      clearRunError();
      delete els.runError.dataset.validationBanner;
    }
  }
  return issues;
}

function setFormDirty(dirty) {
  state.formDirty = !!dirty;
  if (els.formDirtyBanner) {
    els.formDirtyBanner.hidden = !state.formDirty || !state.session;
  }
  updatePresetDriftMarker();
}

function markFormPristine() {
  setFormDirty(false);
}

function updatePresetDriftMarker() {
  const select = els.analysisPresetSelect;
  if (!select) return;
  const current = select.value;
  if (!current || current !== state.lastAppliedPresetId) {
    select.removeAttribute('data-modified');
  } else {
    select.toggleAttribute('data-modified', state.formDirty);
  }
}

function notePresetApplied(presetId) {
  state.lastAppliedPresetId = presetId || null;
  markFormPristine();
}

function runProgrammaticFormUpdate(action) {
  const previous = state.formDirtySuppressed;
  state.formDirtySuppressed = true;
  try {
    action();
  } finally {
    state.formDirtySuppressed = previous;
  }
}

function handleFormFieldChange() {
  if (state.formDirtySuppressed) return;
  setFormDirty(true);
}

function clearProgressPolling() {
  if (state.progressPollIntervalId !== null) {
    clearInterval(state.progressPollIntervalId);
    state.progressPollIntervalId = null;
  }
}

async function fetchActiveProgress() {
  try {
    const response = await fetch('/api/runs/active-progress', { headers: { 'Content-Type': 'application/json' } });
    if (!response.ok) return null;
    const data = await response.json();
    return data && typeof data === 'object' ? data : null;
  } catch {
    return null;
  }
}

function deriveProgressLabel(payload) {
  if (!payload) return null;
  const phase = typeof payload.phase === 'string' ? payload.phase.trim() : '';
  if (phase) return phase;
  const lines = Array.isArray(payload.tail) ? payload.tail : [];
  for (let idx = lines.length - 1; idx >= 0; idx -= 1) {
    const line = typeof lines[idx] === 'string' ? lines[idx].trim() : '';
    if (line) return line.slice(0, 64);
  }
  return null;
}

function startProgressPolling() {
  clearProgressPolling();
  let inFlight = false;
  const tick = async () => {
    if (inFlight) return;
    if (!state.busy) {
      clearProgressPolling();
      return;
    }
    inFlight = true;
    try {
      const payload = await fetchActiveProgress();
      const label = deriveProgressLabel(payload);
      if (label && state.analysisTimer.active) {
        state.analysisTimer.activityLabel = label;
      }
    } finally {
      inFlight = false;
    }
  };
  state.progressPollIntervalId = window.setInterval(() => {
    void tick();
  }, 5000);
  void tick();
}

function setStatus(label, tone = 'idle') {
  els.statusBadge.textContent = label;
  els.statusBadge.className = `status-badge ${tone}`;
}

function setBusy(busy, label = 'Working…') {
  state.busy = busy;
  setStatus(busy ? label : state.session ? 'Ready' : 'Idle', busy ? 'busy' : state.session ? 'ready' : 'idle');
  document.body.classList.toggle('busy', !!busy);
  if (!busy) clearProgressPolling();
  [
    els.runBtn,
    els.suggestSkeletonParamsBtn,
    els.refreshSessionBtn,
    els.saveSessionBtn,
    els.loadSessionBtn,
    els.clearMatchingCacheBtn,
    els.clearAllCacheBtn,
    els.importSystemBtn,
    els.toggleExportPreviewBtn,
    els.resetPlotControlsBtn,
    els.exportPlotPngBtn,
    els.exportPlotCsvBtn,
    els.resolveBranchMetadataBtn,
    els.clearBranchMetadataBtn,
    els.previewRefineBtn,
    els.applyPreviewBtn,
    els.discardPreviewBtn,
    els.applyManualSelectionBtn,
    els.sliceStageBtn,
    els.sliceQuickRunBtn,
  ].forEach((button) => {
    if (!button) return;
    // `locked` is the general latch; `validationLocked` is set independently by
    // form validation. Either keeps the button disabled regardless of `busy`.
    button.disabled = busy || button.dataset.locked === 'true' || button.dataset.validationLocked === 'true';
  });
  syncBranchMetadataControls(state.session);
}

class ServerUnreachableError extends Error {
  constructor(message = 'Cannot reach the Julia server — is it still running?') {
    super(message);
    this.name = 'ServerUnreachableError';
  }
}

function isLikelyNetworkFailure(error) {
  if (!error) return false;
  if (error instanceof TypeError) return true;
  const message = String(error.message || error || '').toLowerCase();
  return message.includes('failed to fetch')
    || message.includes('network')
    || message.includes('load failed')
    || message.includes('networkerror');
}

async function api(path, options = {}) {
  let response;
  try {
    response = await fetch(path, {
      headers: { 'Content-Type': 'application/json' },
      ...options,
    });
  } catch (error) {
    if (isLikelyNetworkFailure(error)) {
      throw new ServerUnreachableError();
    }
    throw error;
  }
  const data = await response.json().catch(() => ({}));
  if (!response.ok || data.error) {
    throw new Error(data.error || `Request failed with ${response.status}`);
  }
  return data;
}

function setCacheStatus(message, tone = 'muted') {
  els.cacheStatus.textContent = message;
  els.cacheStatus.className = tone === 'error' ? 'status-text error' : `status-text ${tone}`;
}

async function clearCache(scope) {
  const label = scope === 'all' ? 'Clearing all cache…' : 'Clearing matching cache…';
  try {
    setBusy(true, label);
    setCacheStatus(scope === 'all'
      ? 'Deleting all cached workbench result and skeleton files…'
      : 'Deleting cache entries that match the current form values…');
    const data = await api('/api/cache/clear', {
      method: 'POST',
      body: JSON.stringify({ scope, payload: gatherPayload() }),
    });
    const cleared = data.cleared || {};
    const resultCount = Number(cleared.removedResultCount || 0);
    const skeletonCount = Number(cleared.removedSkeletonCount || 0);
    const gridCount = Number(cleared.removedGridCount || 0);
    const summary = `Removed ${resultCount} result cache file${resultCount === 1 ? '' : 's'}, ${skeletonCount} skeleton cache file${skeletonCount === 1 ? '' : 's'}, and ${gridCount} grid cache file${gridCount === 1 ? '' : 's'}.`;
    setCacheStatus(summary);
    addLog(`${scope === 'all' ? 'All' : 'Matching'} cache cleared. ${summary}`, 'success');
  } catch (error) {
    setStatus('Error', 'error');
    setCacheStatus(error.message || 'Failed to clear cache.', 'error');
    addLog(`Cache clear failed: ${error.message || error}`, 'error');
  } finally {
    setBusy(false);
  }
}

function currentAnalysisSpec() {
  return state.analyses.find((item) => item.id === els.analysisType.value) || null;
}

function analysisSpecForType(analysisType) {
  return state.analyses.find((item) => item.id === analysisType) || null;
}

function analysisCapabilitiesForType(analysisType) {
  return analysisSpecForType(analysisType)?.capabilities || {};
}

function currentOptionVisibilityContext() {
  const checkboxValue = (id) => (document.getElementById(id) as HTMLInputElement | null)?.checked === true;
  const analysisType = els.analysisType.value;
  return {
    mapSeedMode: currentMapSeedMode(),
    mapDivergenceBailout: els.mapDivergenceBailout.checked,
    mapAdaptiveRefinement: els.mapAdaptiveRefinement.checked,
    mapLyapunovEnabled: analysisType === 'lyapunov_field' || checkboxValue('mapLyapunovEnabled'),
    atlasAdaptiveRecon: checkboxValue('atlasAdaptiveRecon'),
    atlasBranchSwitching: els.atlasBranchSwitching.checked,
  };
}

function optionDescriptorByKey(key) {
  return state.analysisOptionSchemaByKey[key] || null;
}

function schemaDocForKey(key, fallback = '') {
  return optionDescriptorByKey(key)?.doc || fallback;
}

function currentOptionKeyApplies(key, values = currentOptionVisibilityContext()) {
  const descriptor = optionDescriptorByKey(key);
  if (!descriptor) return false;
  return optionDescriptorApplies(descriptor, els.analysisType.value, currentSystemSpec()?.kind, values);
}

const advancedOptionGroupContainers = {
  analysis: { detailsId: 'analysisAdvancedDetails', gridId: 'analysisAdvancedGrid' },
  skeleton: { detailsId: 'skeletonAdvancedDetails', gridId: 'skeletonAdvancedGrid' },
  brute_force: { detailsId: 'bruteForceAdvancedDetails', gridId: 'bruteForceAdvancedGrid' },
  lyapunov: { detailsId: 'lyapunovAdvancedDetails', gridId: 'lyapunovAdvancedGrid' },
  codim2: { detailsId: 'codim2AdvancedDetails', gridId: 'codim2AdvancedGrid' },
  spectrum: { detailsId: 'spectrumAdvancedDetails', gridId: 'spectrumAdvancedGrid' },
  solver: { detailsId: 'solverAdvancedDetails', gridId: 'solverAdvancedGrid' },
  continuation: { detailsId: 'continuationAdvancedDetails', gridId: 'continuationAdvancedGrid' },
  atlas: { detailsId: 'atlasAdvancedDetails', gridId: 'atlasAdvancedGrid' },
  basins: { detailsId: 'basinsAdvancedDetails', gridId: 'basinsAdvancedGrid' },
  map: { detailsId: 'mapAdvancedDetails', gridId: 'mapAdvancedGrid' },
  phase: { detailsId: 'phaseAdvancedDetails', gridId: 'phaseAdvancedGrid' },
} as const;

const [discoverMissingPeriodsKey, extendExistingOnlyKey] = SPECIAL_CASE_KEY_GROUPS.refinementPreview;
const visibilityRefreshFieldIds = new Set([
  'mapSeedMode',
  'mapDivergenceBailout',
  'mapAdaptiveRefinement',
  'mapLyapunovEnabled',
  'atlasAdaptiveRecon',
  'atlasBranchSwitching',
]);

function renderableAdvancedDescriptors(group, analysisType, systemKind) {
  return state.analysisOptionSchema.filter((descriptor) => (
    descriptor.advanced === true
    && descriptor.compatOnly !== true
    && descriptor.group === group
    && optionDescriptorMatchesContext(descriptor, analysisType, systemKind)
  ));
}

function advancedRenderContextKey(spec) {
  return `${els.analysisType.value}::${spec?.id || ''}::${spec?.kind || ''}`;
}

function createSchemaOptionControl(descriptor) {
  switch (descriptor.type) {
    case 'select': {
      const select = document.createElement('select');
      select.id = descriptor.inputId;
      (descriptor.options || []).forEach((option) => {
        const element = document.createElement('option');
        element.value = option.value;
        element.textContent = option.label || option.value;
        select.appendChild(element);
      });
      return select;
    }
    case 'multi_select': {
      const select = document.createElement('select');
      select.id = descriptor.inputId;
      select.multiple = true;
      select.size = 4;
      (descriptor.options || []).forEach((option) => {
        const element = document.createElement('option');
        element.value = option.value;
        element.textContent = option.label || option.value;
        select.appendChild(element);
      });
      return select;
    }
    case 'matrix': {
      const textarea = document.createElement('textarea');
      textarea.id = descriptor.inputId;
      textarea.rows = 3;
      textarea.placeholder = '1, 2; 3, 4';
      return textarea;
    }
    case 'bool': {
      const input = document.createElement('input');
      input.id = descriptor.inputId;
      input.type = 'checkbox';
      return input;
    }
    case 'vector':
    case 'csv_int':
    case 'csv_number':
    case 'string': {
      const input = document.createElement('input');
      input.id = descriptor.inputId;
      input.type = 'text';
      if (descriptor.type === 'vector') input.placeholder = '1, 2, 3';
      if (descriptor.type === 'csv_int' || descriptor.type === 'csv_number') input.placeholder = '1, 2, 3';
      return input;
    }
    case 'number':
    case 'int':
    case 'optional_number':
    case 'optional_positive_int':
    case 'optional_nonnegative_int':
    case 'optional_positive_number': {
      const input = document.createElement('input');
      input.id = descriptor.inputId;
      input.type = 'number';
      input.step = ['int', 'optional_positive_int', 'optional_nonnegative_int'].includes(descriptor.type || '') ? '1' : 'any';
      if (descriptor.type === 'optional_positive_int') input.min = '1';
      if (descriptor.type === 'optional_nonnegative_int') input.min = '0';
      if (descriptor.type === 'optional_positive_number') input.min = '0.0000001';
      return input;
    }
    default:
      throw new Error(`Unsupported schema control type for dynamic advanced option: ${descriptor.type || '(missing)'}`);
  }
}

function createAdvancedOptionField(descriptor) {
  const field = document.createElement('label');
  field.id = descriptor.fieldId;
  field.dataset.schemaKey = descriptor.key;
  if (descriptor.type === 'bool') {
    field.className = 'toggle-row';
    const input = createSchemaOptionControl(descriptor);
    const text = document.createElement('span');
    text.textContent = descriptor.label || descriptor.key;
    field.append(input, text);
    applyFieldDocToControl(input, descriptor.doc || '');
    return field;
  }

  const label = document.createElement('span');
  label.textContent = descriptor.label || descriptor.key;
  const control = createSchemaOptionControl(descriptor);
  field.append(label, control);
  applyFieldDocToControl(control, descriptor.doc || '');
  return field;
}

function renderAdvancedOptions(spec) {
  const systemKind = spec?.kind;
  const analysisType = els.analysisType.value;
  Object.entries(advancedOptionGroupContainers).forEach(([group, container]) => {
    const details = document.getElementById(container.detailsId) as HTMLDetailsElement | null;
    const grid = document.getElementById(container.gridId);
    if (!details || !grid) return;
    const wasOpen = details.open;
    const descriptors = renderableAdvancedDescriptors(group, analysisType, systemKind);
    grid.innerHTML = '';
    descriptors.forEach((descriptor) => {
      grid.appendChild(createAdvancedOptionField(descriptor));
    });
    details.hidden = descriptors.length === 0;
    details.open = wasOpen && descriptors.length > 0;
  });
  state.advancedRenderContextKey = advancedRenderContextKey(spec);
}

function syncAdvancedOptionsForContext(spec) {
  if (state.advancedRenderContextKey === advancedRenderContextKey(spec)) return;
  renderAdvancedOptions(spec);
}

function optionDescriptorControl(descriptor) {
  const controlId = descriptor?.inputId || descriptor?.key;
  return controlId ? document.getElementById(controlId) : null;
}

function availableSystemsForAnalysis() {
  const analysis = els.analysisType.value;
  return state.systems.filter((spec) => (spec.supportedAnalyses || []).includes(analysis));
}

function currentSystemSpec() {
  return state.systems.find((item) => item.id === els.systemSelect.value) || null;
}

function mergeRunConfig(defaults = {}, overrides = {}) {
  const base = defaults || {};
  const extra = overrides || {};
  return {
    ...base,
    ...extra,
    analysisParams: {
      ...((base as any).analysisParams || {}),
      ...((extra as any).analysisParams || {}),
    },
  };
}

function availableAnalysisPresets(spec, analysisType = els.analysisType.value) {
  return (spec?.analysisPresets || []).filter((preset) => !preset.analysisType || preset.analysisType === analysisType);
}

function currentAnalysisPreset() {
  const spec = currentSystemSpec();
  return availableAnalysisPresets(spec).find((preset) => preset.id === els.analysisPresetSelect.value) || null;
}

function labelMarkup(label, description = '') {
  const safeLabel = escapeHtml(label);
  const safeDescription = description ? escapeHtml(description) : '';
  const iconMarkup = safeDescription
    ? `<button type="button" class="tooltip-icon tooltip-trigger" aria-label="${escapeHtml(`${label}: more information`)}" aria-description="${safeDescription}" aria-haspopup="true" aria-expanded="false" data-tooltip-title="${safeLabel}" data-tooltip-body="${safeDescription}" data-has-tooltip="true">ⓘ</button>`
    : '';
  return `<span class="field-label">${safeLabel}${iconMarkup}</span>`;
}

function parameterDocs(spec) {
  return spec?.parameterDocs || {};
}

function analysisParamNames(spec, defaults = spec?.analysisDefaults || {}) {
  return new Set(Object.keys(defaults.analysisParams || {}));
}

function visibleConstructorOptions(spec, defaults = spec?.analysisDefaults || {}) {
  const paramNames = analysisParamNames(spec, defaults);
  return (spec?.constructorOptions || []).filter((option) => !paramNames.has(String(option.name || '')));
}

function renderSystemOptions(spec, values = {}) {
  els.systemOptionsGrid.innerHTML = '';
  visibleConstructorOptions(spec).forEach((option) => {
    const label = document.createElement('label');
    const value = values[option.name] ?? option.default ?? '';
    label.innerHTML = `${labelMarkup(option.label, option.description)}<input type="number" step="${option.step ?? 'any'}" id="constructor_${option.name}" value="${value}" />`;
    els.systemOptionsGrid.appendChild(label);
  });
}

function renderAnalysisParams(spec, defaults = spec.analysisDefaults || {}) {
  els.analysisParamsGrid.innerHTML = '';
  const docs = parameterDocs(spec);
  Object.entries(defaults.analysisParams || {}).forEach(([name, value]) => {
    const label = document.createElement('label');
    label.dataset.paramName = name;
    label.classList.add('analysis-param-field');
    label.innerHTML = `${labelMarkup(name, docs[name])}<input type="number" step="any" id="analysis_${name}" value="${value}" />`;
    els.analysisParamsGrid.appendChild(label);
  });
}

function renderParamSelectors(spec, defaults = spec.analysisDefaults || {}) {
  const docs = parameterDocs(spec);
  const names = Object.keys(defaults.analysisParams || {});
  const optionMarkup = names.map((name) => `<option value="${escapeHtml(name)}" title="${escapeHtml(docs[name] || '')}">${escapeHtml(name)}</option>`).join('');
  els.bifurcationParam.innerHTML = optionMarkup;
  els.mapAParam.innerHTML = optionMarkup;
  els.mapBParam.innerHTML = optionMarkup;
  syncLinkedBifurcationOptions(defaults.linkedBifurcationParams || []);
  syncMapLinkedOptions(defaults.mapALinkedParams || [], defaults.mapBLinkedParams || []);
  updateParameterSelectorTooltips(spec);
}

function renderAnalysisPresets(spec, selectedPresetId = '') {
  const presets = availableAnalysisPresets(spec);
  els.analysisPresetSelect.innerHTML = [`<option value="">Workbench defaults</option>`]
    .concat(presets.map((preset) => `<option value="${escapeHtml(preset.id)}" title="${escapeHtml(preset.description || '')}">${escapeHtml(preset.label)}</option>`))
    .join('');
  els.analysisPresetSelect.value = presets.some((preset) => preset.id === selectedPresetId) ? selectedPresetId : '';
  els.applyAnalysisPresetBtn.disabled = !presets.length;
  applyFieldDocToControl(
    els.analysisPresetSelect,
    currentAnalysisPreset()?.description || staticFieldDocs.analysisPresetSelect,
    { showIcon: shouldShowStaticFieldDocIcon(els.analysisPresetSelect.id) },
  );
}

function setInputValue(input, value, fallback = '') {
  if (!input) return;
  input.value = value ?? fallback;
}

function selectedSelectValues(select) {
  return Array.from(select?.selectedOptions || []).map((option) => (option as HTMLOptionElement).value).filter(Boolean);
}

function setMultiSelectValues(select, values = []) {
  const wanted = new Set((values || []).map((value) => String(value)));
  Array.from(select?.options || []).forEach((option) => {
    const typedOption = option as HTMLOptionElement;
    typedOption.selected = wanted.has(typedOption.value);
  });
}

function syncLinkedBifurcationOptions(selectedValues = selectedSelectValues(els.linkedBifurcationParams)) {
  const spec = currentSystemSpec();
  const docs = parameterDocs(spec);
  const names = Object.keys(spec?.analysisDefaults?.analysisParams || {});
  const primary = els.bifurcationParam.value;
  const valid = new Set(names.filter((name) => name !== primary));
  const preserved = (selectedValues || []).map((value) => String(value)).filter((value) => valid.has(value));
  els.linkedBifurcationParams.innerHTML = names
    .filter((name) => name !== primary)
    .map((name) => `<option value="${escapeHtml(name)}" title="${escapeHtml(docs[name] || '')}">${escapeHtml(name)}</option>`)
    .join('');
  setMultiSelectValues(els.linkedBifurcationParams, preserved);
}

function renderMapLinkedSelect(select, names, docs, primary, otherAxis, selectedValues = []) {
  const valid = new Set(names.filter((name) => name !== primary && name !== otherAxis));
  const preserved = (selectedValues || []).map((value) => String(value)).filter((value) => valid.has(value));
  select.innerHTML = names
    .filter((name) => name !== primary && name !== otherAxis)
    .map((name) => `<option value="${escapeHtml(name)}" title="${escapeHtml(docs[name] || '')}">${escapeHtml(name)}</option>`)
    .join('');
  setMultiSelectValues(select, preserved);
}

function syncMapLinkedOptions(
  selectedAValues = selectedSelectValues(els.mapALinkedParams),
  selectedBValues = selectedSelectValues(els.mapBLinkedParams),
) {
  const spec = currentSystemSpec();
  const docs = parameterDocs(spec);
  const names = Object.keys(spec?.analysisDefaults?.analysisParams || {});
  renderMapLinkedSelect(els.mapALinkedParams, names, docs, els.mapAParam.value, els.mapBParam.value, selectedAValues);
  renderMapLinkedSelect(els.mapBLinkedParams, names, docs, els.mapBParam.value, els.mapAParam.value, selectedBValues);
}

function activeSweptParameterNames() {
  const analysis = els.analysisType.value;
  if (analysis === 'bifurcation_map' || analysis === 'codim2_curves') {
    return [...new Set([
      els.mapAParam.value,
      els.mapBParam.value,
      ...selectedSelectValues(els.mapALinkedParams),
      ...selectedSelectValues(els.mapBLinkedParams),
    ].filter(Boolean))];
  }
  if (analysis === 'lyapunov_field') {
    return [...new Set([
      els.mapAParam.value,
      els.mapBParam.value,
      ...selectedSelectValues(els.mapALinkedParams),
      ...selectedSelectValues(els.mapBLinkedParams),
    ].filter(Boolean))];
  }
  if (analysis === 'power_spectrum') {
    const values = (document.getElementById('spectrumParamValues') as HTMLInputElement | null)?.value.trim() || '';
    if (!values) return [];
    return [...new Set([els.bifurcationParam.value, ...selectedSelectValues(els.linkedBifurcationParams)].filter(Boolean))];
  }
  if (['atlas', 'continuation', 'brute_force', 'lyapunov_diagram', 'skeleton', 'basins'].includes(analysis)) {
    return [...new Set([els.bifurcationParam.value, ...selectedSelectValues(els.linkedBifurcationParams)].filter(Boolean))];
  }
  return [];
}

function syncSweptParameterInputs() {
  const swept = new Set(activeSweptParameterNames());
  Array.from(els.analysisParamsGrid.querySelectorAll('label[data-param-name]')).forEach((field) => {
    const label = field as HTMLLabelElement;
    const name = label.dataset.paramName || '';
    const input = label.querySelector('input');
    if (!input || !name) return;
    const locked = swept.has(name);
    input.disabled = locked;
    input.classList.toggle('input-locked', locked);
    label.classList.toggle('field-locked', locked);
  });
}

function resolveMapSeedMode(defaults: Record<string, unknown>): MapSeedMode {
  const explicitMode = defaults.mapSeedMode;
  if (isMapSeedMode(explicitMode)) {
    return explicitMode;
  }
  if (defaults.mapReuseNeighborSeeds === true) {
    return defaults.mapNeighborTransient === undefined || defaults.mapNeighborTransient === null
      ? 'neighbor_full'
      : 'neighbor_accelerated';
  }
  return 'fixed';
}

function currentMapSeedMode(): MapSeedMode {
  return isMapSeedMode(els.mapSeedMode.value) ? els.mapSeedMode.value : 'fixed';
}

function syncGridCacheControls() {
  const mapGridCacheField = document.getElementById('mapGridCacheField') as HTMLLabelElement | null;
  const mapSeedModeField = document.getElementById('mapSeedModeField') as HTMLLabelElement | null;
  const mapNeighborTransientField = document.getElementById('mapNeighborTransientField') as HTMLLabelElement | null;
  const mapNeighborTileSizeAField = document.getElementById('mapNeighborTileSizeAField') as HTMLLabelElement | null;
  const mapNeighborTileSizeBField = document.getElementById('mapNeighborTileSizeBField') as HTMLLabelElement | null;
  const visibilityContext = currentOptionVisibilityContext();
  const mapSeedModeVisible = currentOptionKeyApplies('mapSeedMode', visibilityContext);
  const seedMode = currentMapSeedMode();
  const disabledByNeighborReuse = mapSeedModeVisible && seedMode !== 'fixed';
  const showAcceleratedControls = currentOptionKeyApplies('mapNeighborTransient', visibilityContext);
  const showNeighborTileControls = currentOptionKeyApplies('mapNeighborTileSizeA', visibilityContext) || currentOptionKeyApplies('mapNeighborTileSizeB', visibilityContext);
  if (disabledByNeighborReuse) {
    els.mapGridCache.dataset.previousChecked = els.mapGridCache.checked ? 'true' : 'false';
    els.mapGridCache.checked = false;
  } else if (mapSeedModeVisible && els.mapGridCache.dataset.previousChecked === 'true') {
    els.mapGridCache.checked = true;
  }

  els.mapGridCache.disabled = !currentOptionKeyApplies('mapGridCache', visibilityContext) || disabledByNeighborReuse;
  if (mapGridCacheField) {
    mapGridCacheField.classList.toggle('field-locked', disabledByNeighborReuse);
  }
  if (mapSeedModeField) {
    mapSeedModeField.classList.toggle('field-locked', false);
  }

  if (!disabledByNeighborReuse) {
    delete els.mapGridCache.dataset.previousChecked;
  }

  els.mapNeighborTransient.disabled = !showAcceleratedControls;
  els.mapNeighborTransient.required = showAcceleratedControls;
  els.mapNeighborTileSizeA.disabled = !showNeighborTileControls;
  els.mapNeighborTileSizeB.disabled = !showNeighborTileControls;
  if (mapNeighborTransientField) {
    mapNeighborTransientField.hidden = !showAcceleratedControls;
    mapNeighborTransientField.classList.toggle('field-locked', !showAcceleratedControls);
  }
  if (mapNeighborTileSizeAField) {
    mapNeighborTileSizeAField.hidden = !showNeighborTileControls;
    mapNeighborTileSizeAField.classList.toggle('field-locked', !showNeighborTileControls);
  }
  if (mapNeighborTileSizeBField) {
    mapNeighborTileSizeBField.hidden = !showNeighborTileControls;
    mapNeighborTileSizeBField.classList.toggle('field-locked', !showNeighborTileControls);
  }

}

function syncMapDivergenceControls() {
  const mapAmplitudeCutoffField = document.getElementById('mapAmplitudeCutoffField') as HTMLLabelElement | null;
  const visibilityContext = currentOptionVisibilityContext();
  const bailoutToggleVisible = currentOptionKeyApplies('mapDivergenceBailout', visibilityContext);
  const bailoutEnabled = currentOptionKeyApplies('mapAmplitudeCutoff', visibilityContext);

  els.mapAmplitudeCutoff.disabled = !bailoutEnabled;
  if (mapAmplitudeCutoffField) {
    mapAmplitudeCutoffField.classList.toggle('field-locked', bailoutToggleVisible && !bailoutEnabled);
  }

}

function syncMapAdaptiveControls() {
  const mapAdaptiveRefinementField = document.getElementById('mapAdaptiveRefinementField') as HTMLLabelElement | null;
  const visibilityContext = currentOptionVisibilityContext();
  const adaptiveToggleVisible = currentOptionKeyApplies('mapAdaptiveRefinement', visibilityContext);
  const blockedBySeedMode = adaptiveToggleVisible && currentMapSeedMode() !== 'fixed';
  if (blockedBySeedMode) {
    els.mapAdaptiveRefinement.dataset.previousChecked = els.mapAdaptiveRefinement.checked ? 'true' : 'false';
    els.mapAdaptiveRefinement.checked = false;
  } else if (adaptiveToggleVisible && els.mapAdaptiveRefinement.dataset.previousChecked === 'true') {
    els.mapAdaptiveRefinement.checked = true;
  }
  if (!blockedBySeedMode) {
    delete els.mapAdaptiveRefinement.dataset.previousChecked;
  }

  els.mapAdaptiveRefinement.disabled = !adaptiveToggleVisible || blockedBySeedMode;
  mapAdaptiveRefinementField?.classList.toggle('field-locked', blockedBySeedMode);

  const enabled = !blockedBySeedMode && (
    currentOptionKeyApplies('mapAdaptiveBudget')
    || currentOptionKeyApplies('mapAdaptiveMaxDepth')
    || currentOptionKeyApplies('mapAdaptiveMinConfidence')
    || currentOptionKeyApplies('mapAdaptiveConfidenceDelta')
  );
  [
    els.mapAdaptiveBudget,
    els.mapAdaptiveMaxDepth,
    els.mapAdaptiveMinConfidence,
    els.mapAdaptiveConfidenceDelta,
  ].forEach((input) => { input.disabled = !enabled; });
  [
    'mapAdaptiveBudgetField',
    'mapAdaptiveMaxDepthField',
    'mapAdaptiveMinConfidenceField',
    'mapAdaptiveConfidenceDeltaField',
  ].forEach((id) => {
    const field = document.getElementById(id);
    field?.classList.toggle('field-locked', !enabled);
  });
}

function applySchemaRunConfigDefaults(defaults, systemKind) {
  state.analysisOptionSchema.forEach((descriptor) => {
    if (descriptor.compatOnly === true || isSchemaRunConfigSpecialCaseKey(descriptor.key)) return;
    const control = optionDescriptorControl(descriptor) as HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement | null;
    if (!control) return;
    const value = defaults[descriptor.key] ?? schemaDefaultRunConfig([descriptor], systemKind)[descriptor.key];
    if (descriptor.type === 'bool' && control instanceof HTMLInputElement) {
      control.checked = value === true;
      return;
    }
    if (descriptor.type === 'multi_select' && control instanceof HTMLSelectElement) {
      setMultiSelectValues(control, Array.isArray(value) ? value : []);
      return;
    }
    control.value = formatSchemaInputValue(descriptor, value);
  });
}

function collectSpecialCaseRunConfig() {
  const analysis = els.analysisType.value;
  const systemKind = currentSystemSpec()?.kind;
  const values: Record<string, unknown> = {};
  const assignIfApplicable = (key, value) => {
    const descriptor = optionDescriptorByKey(key);
    if (descriptor && optionDescriptorMatchesContext(descriptor, analysis, systemKind)) {
      values[key] = value;
    }
  };
  assignIfApplicable('bifurcationParam', els.bifurcationParam.value);
  assignIfApplicable('linkedBifurcationParams', selectedSelectValues(els.linkedBifurcationParams));
  assignIfApplicable('mapAParam', els.mapAParam.value);
  assignIfApplicable('mapBParam', els.mapBParam.value);
  assignIfApplicable('mapALinkedParams', selectedSelectValues(els.mapALinkedParams));
  assignIfApplicable('mapBLinkedParams', selectedSelectValues(els.mapBLinkedParams));
  const mapSeedModeDescriptor = optionDescriptorByKey('mapSeedMode');
  if (mapSeedModeDescriptor && optionDescriptorMatchesContext(mapSeedModeDescriptor, analysis, systemKind)) {
    const mapSeedConfig = serializeMapSeedRunConfig(
      currentMapSeedMode(),
      els.mapNeighborTransient.value,
      els.mapNeighborTileSizeA.value,
      els.mapNeighborTileSizeB.value,
    );
    Object.assign(values, mapSeedConfig);
  }
  return values;
}

function collectSchemaRunConfig() {
  const spec = currentSystemSpec();
  const analysis = els.analysisType.value;
  const visibilityContext = currentOptionVisibilityContext();
  const runConfig = {} as Record<string, unknown>;
  applicableOptionDescriptors(state.analysisOptionSchema, analysis, spec?.kind, visibilityContext).forEach((descriptor) => {
    if (descriptor.compatOnly === true || isSchemaRunConfigSpecialCaseKey(descriptor.key)) return;
    const control = optionDescriptorControl(descriptor) as HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement | null;
    if (!control) return;
    const value = parseSchemaInputValue(
      descriptor,
      control.value,
      control instanceof HTMLSelectElement ? selectedSelectValues(control) : [],
      control instanceof HTMLInputElement ? control.checked : false,
    );
    if (value !== undefined) {
      runConfig[descriptor.key] = value;
    }
  });
  return {
    ...runConfig,
    ...collectSpecialCaseRunConfig(),
  };
}

// Presets-first disclosure for the left option stack. With no named preset the
// wrapper is invisible chrome (sections show directly, via CSS). When a named
// preset is applied, it collapses into a "Using preset … · Customize" bar that
// the user expands only to override the preset.
function syncCustomizeSettingsDisclosure(preset) {
  const details = els.customizeSettingsDetails;
  const hasPreset = !!preset;
  details.classList.toggle('has-active-preset', hasPreset);
  details.open = !hasPreset;
  const text = details.querySelector('.customize-summary-text') as HTMLElement | null;
  if (text) {
    text.textContent = hasPreset ? `Using preset “${preset.label}” · Customize` : 'Customize settings';
  }
}

function applySystemDefaults(spec, preset = null) {
  const schemaDefaults = schemaDefaultRunConfig(state.analysisOptionSchema, spec.kind);
  const defaults: any = mergeRunConfig(mergeRunConfig(schemaDefaults, spec.analysisDefaults || {}), preset?.runConfig || {});
  const systemOptions = preset?.systemOptions || {};
  renderAnalysisPresets(spec, preset?.id || '');
  renderSystemOptions(spec, systemOptions);
  renderAnalysisParams(spec, defaults);
  renderParamSelectors(spec, defaults);
  renderAdvancedOptions(spec);
  const names = Object.keys(defaults.analysisParams || {});

  els.bifurcationParam.value = defaults.bifurcationParam || Object.keys(defaults.analysisParams || {})[0] || '';
  syncLinkedBifurcationOptions(defaults.linkedBifurcationParams || []);
  applySchemaRunConfigDefaults(defaults, spec.kind);
  setSkeletonSuggestionStatus('Use a coarse period scan to propose continuation seed locations.');
  els.mapAParam.value = defaults.mapAParam || names[0] || '';
  els.mapBParam.value = defaults.mapBParam || names[Math.min(1, Math.max(0, names.length - 1))] || '';
  syncMapLinkedOptions(defaults.mapALinkedParams || [], defaults.mapBLinkedParams || []);
  els.mapSeedMode.value = resolveMapSeedMode(defaults);
  els.discoverMissingPeriods.checked = defaults.discoverMissingPeriods !== false;
  els.extendExistingOnly.checked = defaults.extendExistingOnly === true;
  syncCustomizeSettingsDisclosure(preset);
  updateAnalysisVisibility();
  syncSweptParameterInputs();
  updateParameterSelectorTooltips(spec);
}

function populateSystemSelect() {
  const systems = availableSystemsForAnalysis();
  const current = systems.some((item) => item.id === els.systemSelect.value) ? els.systemSelect.value : systems[0]?.id;
  els.systemSelect.innerHTML = systems.map((item) => `<option value="${escapeHtml(item.id)}" title="${escapeHtml(item.description || '')}">${escapeHtml(item.label)}</option>`).join('');
  if (current) {
    els.systemSelect.value = current;
    applySystemDefaults(currentSystemSpec());
  }
  updateSystemTooltip();
}

function collectAnalysisParams(spec) {
  const params = {};
  Object.keys(spec.analysisDefaults?.analysisParams || {}).forEach((name) => {
    const input = document.getElementById(`analysis_${name}`) as HTMLInputElement | null;
    if (input) params[name] = Number(input.value);
  });
  return params;
}

function gatherPayload() {
  const spec = currentSystemSpec();
  const systemOptions = {};
  (spec.constructorOptions || []).forEach((option) => {
    const input = document.getElementById(`constructor_${option.name}`) as HTMLInputElement | null;
    if (input && input.value !== '') {
      systemOptions[option.name] = Number(input.value);
    }
  });

  const runConfig = {
    ...collectSchemaRunConfig(),
    analysisParams: collectAnalysisParams(spec),
  };

  return {
    analysisType: els.analysisType.value,
    systemKey: spec.id,
    systemOptions,
    runConfig,
  };
}

function suggestionSummary(suggestion) {
  if (!suggestion) return 'No suggestions available.';
  if (!suggestion.values?.length) return 'No matching low-period windows were found.';
  const periods = [...new Set((suggestion.matches || []).map((item) => `P${item.period}`))];
  const prefix = suggestion.source === 'fallback'
    ? 'No matching windows detected; using evenly spaced fallback suggestions.'
    : `Suggested ${suggestion.values.length} seed value${suggestion.values.length === 1 ? '' : 's'} from ${periods.join(', ') || 'the coarse period scan'}.`;
  const values = suggestion.values.map((value) => formatCompactNumber(value)).join(', ');
  return `${prefix} ${values ? `Values: ${values}.` : ''}`.trim();
}

async function suggestSkeletonParams() {
  try {
    setBusy(true, 'Suggesting skeleton parameters…');
    setSkeletonSuggestionStatus('Scanning the current parameter interval for low-period windows…');
    const data = await api('/api/suggestions/skeleton-params', {
      method: 'POST',
      body: JSON.stringify(gatherPayload()),
    });
    const suggestion = data.suggestion || { values: [] };
    if (suggestion.values?.length) {
      if (els.analysisType.value === 'skeleton') {
        // Standalone skeleton uses a single fixed parameter value — seed it with
        // the first proposed low-period location.
        els.skeletonParamInput.value = formatCompactNumber(suggestion.values[0]);
        setSkeletonSuggestionStatus(suggestionSummary(suggestion));
        addLog(`Skeleton parameter suggested: ${els.skeletonParamInput.value}.`, 'success');
      } else {
        els.skeletonParamsInput.value = suggestion.values.map((value) => formatCompactNumber(value)).join(', ');
        setSkeletonSuggestionStatus(suggestionSummary(suggestion));
        addLog(`Skeleton-parameter suggestions ready: ${els.skeletonParamsInput.value}.`, 'success');
      }
    } else {
      setSkeletonSuggestionStatus(suggestionSummary(suggestion), 'error');
      addLog('The coarse period scan did not find matching low-period windows.', 'error');
    }
  } catch (error) {
    setStatus('Error', 'error');
    setSkeletonSuggestionStatus(error.message, 'error');
    addLog(error.message, 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

function setSelection(selection, modeLabel = 'selection', options: { logClear?: boolean } = {}) {
  const logClear = options.logClear !== false;
  state.selection = selection;
  if (!selection) {
    if (logClear) addLog('Cleared the active selection.');
  } else {
    syncManualInputsFromSelection(selection);
    addLog(`Updated ${modeLabel}: ${describeSelection(selection)}.`);
  }
  refreshSelectionSummary();
  renderPlot();
}

function selectedPeriods() {
  return Array.from(els.periodFilterContainer.querySelectorAll<HTMLInputElement>('input[type="checkbox"]:checked')).map((input) => Number(input.dataset.period));
}

function renderPeriodFilters(periods = [], selected = periods) {
  els.periodFilterContainer.innerHTML = '';
  periods.forEach((period) => {
    const pill = document.createElement('label');
    pill.className = 'period-pill';
    pill.innerHTML = `<input type="checkbox" data-period="${period}" ${selected.includes(period) ? 'checked' : ''} /><span>P${period}</span>`;
    els.periodFilterContainer.appendChild(pill);
  });
  els.periodFilterContainer.querySelectorAll<HTMLInputElement>('input[type="checkbox"]').forEach((input) => {
    input.addEventListener('change', () => renderPlot());
  });
}

function selectionShape() {
  if (!state.selection) return [];
  return [{
    type: 'rect',
    x0: state.selection.xMin,
    x1: state.selection.xMax,
    y0: state.selection.yMin,
    y1: state.selection.yMax,
    line: { color: '#facc15', width: 1.8, dash: 'dot' },
    fillcolor: 'rgba(250, 204, 21, 0.08)',
  }];
}

function atlasOverlayShapes(plotSpec: OverlayPlotSpec) {
  if (state.plotControls.mode !== 'bifurcation' || !plotSpec.atlas) return [];
  const shapes: Dictionary[] = [];
  if (state.plotControls.showAtlasWindows) {
    (plotSpec.atlas.windows || []).forEach((window) => {
      shapes.push({
        type: 'rect',
        xref: 'x',
        yref: 'paper',
        x0: window.paramMin,
        x1: window.paramMax,
        y0: 0,
        y1: 1,
        line: { color: 'rgba(96, 165, 250, 0.32)', width: 1 },
        fillcolor: window.status === 'recovered' ? 'rgba(34, 197, 94, 0.08)' : 'rgba(96, 165, 250, 0.08)',
        layer: 'below',
      });
    });
  }
  if (state.plotControls.showAtlasGaps) {
    (plotSpec.atlas.gaps || []).forEach((gap) => {
      shapes.push({
        type: 'rect',
        xref: 'x',
        yref: 'paper',
        x0: gap.paramMin,
        x1: gap.paramMax,
        y0: 0,
        y1: 1,
        line: { color: 'rgba(248, 113, 113, 0.42)', width: 1.2, dash: 'dot' },
        fillcolor: 'rgba(239, 68, 68, 0.10)',
        layer: 'below',
      });
    });
  }
  return shapes;
}

function atlasSeedTrace(plotSpec: OverlayPlotSpec) {
  if (!plotSpec.atlas || !state.plotControls.showAtlasSeedPoints || state.plotControls.mode !== 'bifurcation') return null;
  const seeds = plotSpec.atlas.seedPoints || [];
  if (!seeds.length) return null;
  const sampled = decimateIndexedValues(seeds, MAX_RENDERED_ATLAS_SEEDS);
  return {
    type: 'scattergl',
    mode: 'markers',
    x: sampled.items.map((seed) => seed.x),
    y: sampled.items.map((seed) => seed.y),
    name: sampled.decimated ? `Atlas seed points (${sampled.items.length}/${sampled.originalCount})` : 'Atlas seed points',
    marker: {
      color: sampled.items.map((seed) => seed.confidence >= 0.75 ? '#facc15' : '#fb7185'),
      size: Math.max(state.plotControls.pointSize + 2, 5),
      symbol: 'diamond',
      line: { color: 'rgba(15,23,42,0.85)', width: 0.9 },
      opacity: 0.9,
    },
    hovertemplate: 'Atlas seed<br>param=%{x:.5f}<br>x=%{y:.5f}<extra></extra>',
    showlegend: false,
  };
}

function overlayPeriodLabelsEnabled(plotSpec = state.session?.plot) {
  return plotSpec?.kind === 'overlay'
    && state.plotControls.mode === 'bifurcation'
    && !state.plotControls.smallMultiples
    && state.plotControls.periodLabelMode === 'annotations';
}

function capturePeriodLabelRelayout(event: unknown) {
  if (!overlayPeriodLabelsEnabled() || !event || typeof event !== 'object' || Array.isArray(event)) return;
  const annotations = Array.isArray(state.lastRenderedPlot.layout?.annotations)
    ? state.lastRenderedPlot.layout.annotations as Array<Dictionary & { _periodLabelKey?: string }>
    : [];
  if (!annotations.length) return;
  Object.entries(event).forEach(([key, value]) => {
    const match = /^annotations\[(\d+)\]\.(ax|ay)$/.exec(key);
    if (!match) return;
    const annotationIndex = Number(match[1]);
    const property = match[2] as 'ax' | 'ay';
    const annotation = annotations[annotationIndex];
    const periodKey = annotation?._periodLabelKey;
    const numericValue = Number(value);
    if (!periodKey || !Number.isFinite(numericValue)) return;
    const existing = state.plotControls.periodLabelOffsets[periodKey] || defaultPeriodLabelOffset();
    state.plotControls.periodLabelOffsets[periodKey] = {
      ax: property === 'ax' ? numericValue : existing.ax,
      ay: property === 'ay' ? numericValue : existing.ay,
    };
    annotation[property] = numericValue;
  });
}

function captureManualAnnotationRelayout(event: unknown) {
  if (!event || typeof event !== 'object' || Array.isArray(event)) return;
  const annotations = Array.isArray(state.lastRenderedPlot.layout?.annotations)
    ? state.lastRenderedPlot.layout.annotations as Array<Dictionary & { _manualAnnotationId?: string }>
    : [];
  if (!annotations.length) return;

  const updateAnnotation = (annotationIndex: number, values: Dictionary) => {
    const annotationId = annotations[annotationIndex]?._manualAnnotationId;
    if (!annotationId) return;
    const manual = state.plotControls.manualAnnotations.find((item) => item.id === annotationId);
    if (!manual) return;
    const numericKeys = ['x', 'y', 'ax', 'ay'] as const;
    numericKeys.forEach((property) => {
      if (!(property in values)) return;
      const numericValue = Number(values[property]);
      if (!Number.isFinite(numericValue)) return;
      manual[property] = numericValue;
      annotations[annotationIndex][property] = numericValue;
    });
    if ('text' in values) {
      manual.text = manualAnnotationTextFromHtml(values.text);
      annotations[annotationIndex].text = manualAnnotationTextToHtml(manual.text);
    }
  };

  const evt = event as Dictionary;
  if (Array.isArray(evt.annotations)) {
    evt.annotations.forEach((annotation, index) => {
      if (annotation && typeof annotation === 'object') updateAnnotation(index, annotation as Dictionary);
    });
  }
  Object.entries(evt).forEach(([key, value]) => {
    const match = /^annotations\[(\d+)\]\.(x|y|ax|ay|text)$/.exec(key);
    if (!match) return;
    updateAnnotation(Number(match[1]), { [match[2]]: value });
  });
  renderManualAnnotationControls();
}

function axisValueFromPixel(axis: any, pixel: number, kind: 'x' | 'y'): number | null {
  const offset = Number(axis?._offset);
  const length = Number(axis?._length);
  if (!Number.isFinite(offset) || !Number.isFinite(length) || length <= 0) return null;
  const localPixel = pixel - offset;
  const converters = ['p2r', 'p2d', 'p2l', 'p2c'];
  for (const converter of converters) {
    if (typeof axis?.[converter] !== 'function') continue;
    const value = Number(axis[converter](localPixel));
    if (Number.isFinite(value)) return value;
  }
  const range = Array.isArray(axis?.range) ? axis.range.map(Number) : null;
  if (!range || !Number.isFinite(range[0]) || !Number.isFinite(range[1])) return null;
  const fraction = Math.min(1, Math.max(0, localPixel / length));
  const linear = kind === 'y'
    ? range[1] - fraction * (range[1] - range[0])
    : range[0] + fraction * (range[1] - range[0]);
  return axis?.type === 'log' ? 10 ** linear : linear;
}

function plotAxisObjects(kind: 'x' | 'y'): Array<{ ref: string; axis: any }> {
  const fullLayout = (els.plot as any)._fullLayout;
  if (!fullLayout) return [];
  return Object.entries(fullLayout)
    .filter(([key, axis]) => key.startsWith(`${kind}axis`) && axis && typeof axis === 'object')
    .map(([key, axis]) => ({
      ref: String((axis as any)._id || key.replace('axis', '')),
      axis,
    }));
}

function axisContainsPixel(axis: any, pixel: number): boolean {
  const offset = Number(axis?._offset);
  const length = Number(axis?._length);
  return Number.isFinite(offset) && Number.isFinite(length) && pixel >= offset - 2 && pixel <= offset + length + 2;
}

function annotationTargetFromPointer(event: MouseEvent): { x: number; y: number; xref: string; yref: string } | null {
  const rect = els.plot.getBoundingClientRect();
  const xPixel = event.clientX - rect.left;
  const yPixel = event.clientY - rect.top;
  const xAxis = plotAxisObjects('x').find((item) => axisContainsPixel(item.axis, xPixel)) || plotAxisObjects('x')[0];
  const yAxis = plotAxisObjects('y').find((item) => axisContainsPixel(item.axis, yPixel)) || plotAxisObjects('y')[0];
  if (!xAxis || !yAxis) return null;
  const x = axisValueFromPixel(xAxis.axis, xPixel, 'x');
  const y = axisValueFromPixel(yAxis.axis, yPixel, 'y');
  if (!Number.isFinite(x) || !Number.isFinite(y)) return null;
  return { x: x as number, y: y as number, xref: normalizeAxisRef(xAxis.ref, 'x'), yref: normalizeAxisRef(yAxis.ref, 'y') };
}

function handleManualAnnotationPlotClick(event: MouseEvent) {
  if (state.annotationPlacementMode === 'idle') return;
  if (!manualAnnotationsSupported()) {
    clearManualAnnotationPlacement();
    return;
  }
  const targetElement = event.target as HTMLElement | null;
  if (targetElement?.closest('.modebar')) return;
  const target = annotationTargetFromPointer(event);
  event.preventDefault();
  event.stopPropagation();
  event.stopImmediatePropagation();
  if (!target) {
    els.plotAnnotationPlacementNote.textContent = 'Click inside the plotted data area to place the annotation.';
    return;
  }
  updateManualAnnotationAtTarget(target);
}

function overlayTraceStyle(trace, mode) {
  const preview = mode === 'preview';
  const reference = mode === 'reference';
  const paletteSet = preview
    ? (trace.stability === 'stable' ? palette.previewStable : palette.previewUnstable)
    : (trace.stability === 'stable' ? palette.stable : palette.unstable);
  const color = paletteSet[(trace.regime - 1) % paletteSet.length];
  return {
    type: 'scattergl',
    mode: 'lines+markers',
    x: trace.x,
    y: trace.y,
    name: `${preview ? 'Preview ' : reference ? 'Reference ' : ''}P${trace.period} ${trace.stability}`,
    legendgroup: `${mode}-${trace.period}-${trace.stability}`,
    showlegend: false,
    line: {
      color,
      // Unstable branches: same width as stable so they read clearly, plus a
      // longer dash pattern (vs the default short 'dash') that survives the
      // sparser point spacing PALC produces on smooth unstable extensions.
      width: preview ? 3.0 : (trace.stability === 'unstable' ? 2.4 : 2.1),
      dash: trace.stability === 'unstable' ? 'longdashdot' : 'solid',
    },
    marker: {
      color,
      size: preview ? 4.5 : 3.2,
      opacity: preview ? 0.95 : 0.82,
    },
    opacity: mode === 'current-muted' ? 0.22 : reference ? 0.42 : 0.96,
    customdata: trace.x.map(() => [trace.branchId, trace.period, trace.stability, mode]),
    hovertemplate: `P${trace.period} ${trace.stability}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
  };
}

function referenceBranchTraces(session) {
  const plot = session?.plot;
  if (!plot || plot.kind !== 'overlay') return [];
  return (plot.currentSnapshot?.traces || []).map((trace) => overlayTraceStyle(trace, 'reference'));
}

function configurePlotHandlers(plotSpec) {
  els.plot.removeAllListeners?.('plotly_selected');
  els.plot.removeAllListeners?.('plotly_click');
  els.plot.removeAllListeners?.('plotly_deselect');
  els.plot.removeAllListeners?.('plotly_doubleclick');
  els.plot.removeAllListeners?.('plotly_relayout');

  // Heatmap analyses (basins, 2D bifurcation map, codim-2 overlays): capture a zoom box so the
  // user can re-run the underlying grid at higher resolution over just that
  // region instead of retyping six bound inputs.
  if (plotSpec.kind === 'heatmap' && ['basins', 'bifurcation_map', 'lyapunov_field', 'codim2_curves'].includes(state.session?.analysisType || '')) {
    els.plot.on?.('plotly_relayout', (event) => {
      captureViewRange(event);
      captureManualAnnotationRelayout(event);
      const relayout = interpretHeatmapZoomRelayout(event);
      if (relayout.kind === 'clear') {
        clearHeatmapZoom();
        return;
      }
      if (relayout.kind !== 'set') return;
      state.heatmapZoom = relayout.zoom;
      els.heatmapZoomRerunBtn.hidden = false;
      // Enable the slice "use current zoom" toggle now that a zoom exists.
      refreshSliceControls();
    });
    // 2D bifurcation map only: a click sets the slice locus (which parameter
    // value to hold fixed) for the drill-down to a 1D analysis.
    if (state.session?.analysisType === 'bifurcation_map') {
      els.plot.on?.('plotly_click', (event) => {
        const point = event?.points?.[0];
        if (!point || !Number.isFinite(Number(point.x)) || !Number.isFinite(Number(point.y))) return;
        setSliceLocus(Number(point.x), Number(point.y));
      });
    }
    return;
  }
  clearHeatmapZoom();

  // Remember zoom/pan for cartesian plots (overlay / scatter / 1D continuation /
  // brute force) so re-renders and view switches preserve the view. 3D scenes
  // carry camera state in relayout instead and are skipped by captureViewRange.
  els.plot.on?.('plotly_relayout', captureViewRange);
  els.plot.on?.('plotly_relayout', capturePeriodLabelRelayout);
  els.plot.on?.('plotly_relayout', captureManualAnnotationRelayout);
  // Viewport-aware level-of-detail: resample the managed brute-force cloud to
  // the new window on zoom/pan (no-op when this plot has no managed cloud).
  els.plot.on?.('plotly_relayout', applyCloudLOD);

  if (!state.session?.supportsRefinement || plotSpec.kind !== 'overlay' || state.plotControls.mode !== 'bifurcation') return;

  els.plot.on('plotly_selected', (event) => {
    if (els.selectionMode.value !== 'plot' || !event) return;
    const range = event.range;
    const rangedSelection = range ? rangeSelection(range.x, range.y) : null;
    if (rangedSelection) {
      setSelection(rangedSelection, 'plot selection');
      return;
    }
    const lasso = event.lassoPoints;
    if (lasso && Array.isArray(lasso.x) && lasso.x.length) {
      const lassoX = lasso.x.filter((value) => Number.isFinite(value));
      const lassoY = Array.isArray(lasso.y) ? lasso.y.filter((value) => Number.isFinite(value)) : [];
      setSelection(extentSelection(lassoX, lassoY), 'plot selection');
      return;
    }
    if (!event.points?.length) return;
    const xs = event.points.map((point) => point.x);
    const ys = event.points.map((point) => point.y).filter((value) => Number.isFinite(value));
    setSelection(extentSelection(xs, ys), 'plot selection');
  });

  els.plot.on('plotly_click', (event) => {
    if (els.selectionMode.value !== 'click' || !event?.points?.length) return;
    const point = event.points[0];
    const selection = clickSelection(point.x, point.y, els.clickSelectionWidth.value);
    if (selection) setSelection(selection, 'click selection');
  });

  els.plot.on?.('plotly_deselect', () => {
    if (!state.selection || els.selectionMode.value !== 'plot') return;
    setSelection(null, 'plot deselect');
  });

  els.plot.on?.('plotly_doubleclick', () => {
    if (!state.selection) return;
    setSelection(null, 'plot reset');
  });
}

function tracesHaveLegendItems(traces) {
  return traces.some((trace) => trace?.showlegend);
}

function plotLegendLayout(position, hasLegendItems, options: { rightMargin?: number; legendX?: number } = {}) {
  if (!hasLegendItems) {
    return {
      legend: { bgcolor: 'rgba(15,23,42,0.72)' },
      margin: { l: 60, r: 24, t: 56, b: 54 },
    };
  }

  if (position === 'bottom') {
    return {
      legend: {
        orientation: 'h',
        x: 0,
        xanchor: 'left',
        y: -0.2,
        yanchor: 'top',
        bgcolor: 'rgba(15,23,42,0.72)',
        bordercolor: 'rgba(148,163,184,0.28)',
        borderwidth: 1,
        tracegroupgap: 8,
      },
      margin: { l: 60, r: 24, t: 56, b: 148 },
    };
  }

  const rightMargin = options.rightMargin ?? 260;
  const legendX = options.legendX ?? 1.02;
  return {
    legend: {
      orientation: 'v',
      x: legendX,
      xanchor: 'left',
      y: 1,
      yanchor: 'top',
      bgcolor: 'rgba(15,23,42,0.72)',
      bordercolor: 'rgba(148,163,184,0.28)',
      borderwidth: 1,
      tracegroupgap: 8,
    },
    margin: { l: 60, r: rightMargin, t: 56, b: 54 },
  };
}

function renderPlot() {
  const session = state.session;
  if (!session) {
    state.exportPreviewActive = false;
    Plotly.newPlot(els.plot, [], { paper_bgcolor: 'rgba(0,0,0,0)', plot_bgcolor: 'rgba(0,0,0,0)' }, { responsive: true });
    els.plotTitle.textContent = 'Plot';
    els.plotSubtitle.textContent = 'Run an analysis to begin.';
    els.plotSourceFilterContainer.innerHTML = '<span class="muted">No filters for this session.</span>';
    els.plotGenerationFilterContainer.innerHTML = '<span class="muted">No filters for this session.</span>';
    state.lastRenderedPlot = { traces: [], rows: [], layout: {}, rowBuilder: null };
    renderExportPreview();
    return;
  }

  const plotSpec = session.plot;
  // Reset cloud LOD ownership each render; the cloud builders below re-establish
  // it when this plot has a single managed brute-force cloud.
  cloudLODSource = null;
  cloudLODSubtitleBase = null;
  const referenceSession = currentOverlayReferenceSession();
  const layout = plotSpec.layout || { xTitle: 'x', yTitle: 'y', title: session.systemLabel };
  const resolvedLabels = resolvePlotLabels(currentPlotLabelDefaults(session), currentPlotLabelOverrideState());
  const modeLabel = {
    bifurcation: 'Bifurcation view',
    phase: 'Phase / section view',
    diagnostics: 'Branch diagnostics',
  }[state.plotControls.mode] || 'Plot';
  els.plotTitle.textContent = `${currentAnalysisSpec()?.label || 'Plot'} · ${modeLabel}`;

  let traces = [] as any[];
  let visibleRows = [] as Dictionary[];
  // Lightweight handles recorded during the overlay render path so CSV export
  // can rebuild per-point rows lazily without us paying the allocation cost on
  // every renderPlot. The handle keeps references (not copies) to the
  // snapshot, the trace within it, the source layer, and the resolved branch
  // summary so a later call to overlayTraceRows produces the same data.
  const overlayExportHandles: Array<{
    snapshot: any;
    trace: any;
    layer: string;
    generation: number;
  }> = [];
  let overlayPointCount = 0;
  // Coalesce backend trace segments of the same (layer, branchId, stability)
  // into one Plotly trace, joined by NaN so WebGL still draws the same visual
  // discontinuities. Without this, a refined atlas session can present
  // thousands of single-point segments to Plotly — every interaction takes
  // hundreds of ms and the browser locks up. After grouping the typical
  // case is a couple of dozen traces per snapshot.
  type OverlayGroup = {
    x: number[];
    y: number[];
    period: number;
    layer: PeriodLabelCandidate['layer'];
    stability: string;
    branchId: string;
    name: string;
    line: any;
    marker: any;
    opacity: number;
    legendKey: string;
    showLegend: boolean;
    hovertemplate: string;
    axes: { xaxis: string; yaxis: string };
  };
  const overlayGroups = new Map<string, OverlayGroup>();
  let subtitle = layout.title;
  // Set by the phase-portrait branch when the system has >=3 state dimensions:
  // carries the Plotly 3D `scene` axis titles so the final react switches from
  // the cartesian xaxis/yaxis layout to a 3D scene.
  let sceneLayout: Dictionary | null = null;
  let spectrumAxisTitles: { x2: string; y2: string } | null = null;
  let overlayAnnotations: Dictionary[] = [];
  const selectedPeriodSet = visiblePeriodsFilter();
  const colorRegistry = createPaletteRegistry();
  const overlayVisiblePeriods = new Set<number>();
  const decimationNotes = [] as string[];
  const visibleBranchIdsByLayer = {
    current: new Set<string>(),
    preview: new Set<string>(),
    reference: new Set<string>(),
  };

  const colorForValue = (kind, value, fallbackIndex = 0) => {
    if (kind === 'stability') return value === 'unstable' || Number(value) === 0 ? '#f87171' : '#60a5fa';
    if (kind === 'period') return periodColor(value, fallbackIndex);
    if (kind === 'source') return categoricalColor(value || 'source', colorRegistry);
    if (kind === 'branchId') return categoricalColor(value || `branch-${fallbackIndex}`, colorRegistry);
    if (kind === 'familyId') return categoricalColor(value || `family-${fallbackIndex}`, colorRegistry);
    if (kind === 'generation') return categoricalColor(`g${value ?? 0}`, colorRegistry);
    if (kind === 'regime') return categoricalColor(`r${value ?? 0}`, colorRegistry);
    if (kind === 'phase') return categoricalColor(`phase-${value ?? 0}`, colorRegistry);
    if (kind === 'warnings') return value ? '#f59e0b' : '#34d399';
    return categoricalColor(`p${value ?? fallbackIndex}`, colorRegistry);
  };

  const overlayLegendKey = (layer, trace, colorValue) => {
    if (state.plotControls.branchStabilityStyling) {
      return `stability:${trace.stability}`;
    }
    const colorMode = state.plotControls.colorBy;
    const colorKey = ['period', 'stability'].includes(colorMode)
      ? `${trace.period}:${trace.stability}`
      : `${colorMode}:${String(colorValue ?? '')}:${trace.stability}`;
    return `${layer}:${colorKey}`;
  };

  const overlayLegendName = (layer, trace, colorValue) => {
    return defaultBranchLegendLabel({
      layer,
      period: trace.period,
      stability: trace.stability,
      colorBy: state.plotControls.colorBy,
      colorLabel: legendValueLabel(state.plotControls.colorBy, colorValue),
      stabilityOnly: state.plotControls.branchStabilityStyling,
    });
  };

  if (plotSpec.kind === 'overlay') {
    const showPreview = !!plotSpec.previewSnapshot;
    const comparePreview = showPreview && els.comparePreviewToggle.checked;
    const snapshotConfigs = [
      { key: 'current', snapshot: plotSpec.currentSnapshot, enabled: state.plotControls.showCurrent, muted: comparePreview },
      { key: 'preview', snapshot: showPreview ? plotSpec.previewSnapshot : null, enabled: state.plotControls.showPreview && showPreview, muted: false },
      { key: 'reference', snapshot: referenceSession?.plot?.kind === 'overlay' ? referenceSession.plot.currentSnapshot : null, enabled: state.plotControls.showReference && !!referenceSession, muted: false },
    ];
    const branchLookups = Object.fromEntries(snapshotConfigs.map((item) => [item.key, branchSummaryLookup(item.snapshot)]));
    const visibleBranchLegendKeys = new Set<string>();
    const overlayLabelCandidates: PeriodLabelCandidate[] = [];

    if (state.plotControls.mode !== 'diagnostics' && state.plotControls.showBruteForce) {
      const pointData = plotSpec.bruteForce?.pointData || {};
      const xValues = Array.isArray(pointData[state.plotControls.xProperty]) ? pointData[state.plotControls.xProperty] as number[] : [];
      const yValues = Array.isArray(pointData[state.plotControls.yProperty]) ? pointData[state.plotControls.yProperty] as number[] : [];
      if (xValues.length && yValues.length) {
        const allRows = pointDataRows(pointData, { layer: 'bruteForce' }).map((row, index) => ({
          ...row,
          x: xValues[index],
          y: yValues[index],
          stability: 'stable',
          source: 'brute_force',
        }));
        const sampledRows = decimatePointRows(allRows);
        appendAll(visibleRows, sampledRows.items);
        // When the user colors by period, give the brute-force cloud the same
        // per-point period colors as the branch overlays instead of a flat grey,
        // so the visual encoding is consistent across the whole plot.
        const periodValues = Array.isArray(pointData.period) ? pointData.period as number[] : null;
        const colorByPeriod = state.plotControls.colorBy === 'period' && !!periodValues;
        // Manage this cloud under viewport LOD: keep the full data, render only
        // the points inside the current view (capped). The relayout handler
        // resamples on zoom/pan; exports rebuild from the full source.
        cloudLODSource = {
          xFull: xValues, yFull: yValues,
          periodFull: colorByPeriod ? periodValues : null,
          colorByPeriod, baseOpacity: state.plotControls.bruteForceOpacity,
        };
        const lodView = state.session?.id ? state.plotViews[state.session.id] : null;
        const lod = cloudViewportSample(cloudLODSource, lodView?.x || null, lodView?.y || null, effectiveCloudTarget());
        // The cloud count is surfaced via the dedicated, live-updating subtitle
        // suffix (see applyCloudSubtitle), not the generic decimation notes.
        traces.push({
          type: 'scattergl',
          mode: 'markers',
          x: lod.x,
          y: lod.y,
          _period: null,
          _bruteForceCloud: true,
          name: defaultBruteForceLegendLabel(),
          marker: cloudLODMarker(cloudLODSource, lod.count, lod.color),
          customdata: colorByPeriod ? lod.periods : undefined,
          hovertemplate: colorByPeriod
            ? `%{x:.5f}, %{y:.5f}<br>P%{customdata}<extra>Brute force</extra>`
            : `%{x:.5f}, %{y:.5f}<extra>Brute force</extra>`,
          showlegend: true,
        });
      }
    }

    if (state.plotControls.mode === 'diagnostics') {
      const rows = snapshotConfigs
        .filter((item) => item.enabled && item.snapshot)
        .flatMap((item) => branchDiagnosticRows(item.snapshot, item.key))
        .filter((row) => (!selectedPeriodSet || selectedPeriodSet.has(row.period)) && branchIsVisible(row.id, row.source, row.generation));
      const periods = state.plotControls.smallMultiples ? [...new Set(rows.map((row) => row.period))].sort((a, b) => a - b) : [];
      const axisConfig = buildPeriodAxisLayout(periods, layout, resolvedLabels.x, resolvedLabels.y);
      visibleRows = rows.map((row) => ({ ...row, x: row[state.plotControls.xProperty], y: row[state.plotControls.yProperty] }));
      traces = rows.map((row, index) => {
        const axes = state.plotControls.smallMultiples && periods.length ? axisConfig.axisForPeriod(row.period) : { xaxis: 'x', yaxis: 'y' };
        return {
          type: 'scattergl',
          mode: 'markers+text',
          x: [row[state.plotControls.xProperty]],
          y: [row[state.plotControls.yProperty]],
          name: `${row.layer} · P${row.period}`,
          marker: {
            color: colorForValue(state.plotControls.colorBy, row[state.plotControls.colorBy], index),
            size: Math.max(state.plotControls.pointSize + 1, 5),
            opacity: styleOpacityForBranch(row.id, 0.92),
          },
          text: [`P${row.period}`],
          textposition: 'top center',
          hovertemplate: `${row.source}<br>${plotPropertyLabel(state.plotControls.xProperty)}=%{x:.5f}<br>${plotPropertyLabel(state.plotControls.yProperty)}=%{y:.5f}<extra></extra>`,
          showlegend: false,
          ...axes,
        };
      });
      subtitle = `Diagnostics for ${rows.length} visible branch${rows.length === 1 ? '' : 'es'}.`;
      const legendLayout = plotLegendLayout(state.plotControls.legendPosition, state.plotControls.showLegend && tracesHaveLegendItems(traces));
      const diagTheme = plotThemeColors();
      const diagLayout = {
        title: { text: resolvedLabels.title, font: { size: 18 } },
        xaxis: { title: resolvedLabels.x, gridcolor: diagTheme.grid },
        yaxis: { title: resolvedLabels.y, gridcolor: diagTheme.grid },
        paper_bgcolor: 'rgba(0,0,0,0)',
        plot_bgcolor: 'rgba(0,0,0,0)',
        font: { color: diagTheme.font },
        hovermode: 'closest',
        legend: legendLayout.legend,
        margin: legendLayout.margin,
        shapes: [],
        ...axisConfig.layout,
      };
      const presented = applyPresentationToPlot(traces, diagLayout, currentPlotPresentationState());
      const themedPlot = { traces: presented.traces, layout: applyLivePlotTheme(presented.layout) };
      state.lastRenderedPlot = {
        traces: themedPlot.traces,
        rows: visibleRows,
        layout: clonePlotValue(themedPlot.layout),
        rowBuilder: null,
      };
      Plotly.react(els.plot, themedPlot.traces, themedPlot.layout, {
        responsive: true,
        displaylogo: false,
      });
      configurePlotHandlers({ kind: 'scatter' });
      els.plotSubtitle.textContent = subtitle;
      void renderExportPreview();
      return;
    }

    snapshotConfigs.forEach((item, itemIndex) => {
      if (!item.enabled || !item.snapshot) return;
      (item.snapshot.traces || []).forEach((trace) => {
        if (selectedPeriodSet && !selectedPeriodSet.has(trace.period)) return;
        if (!branchIsVisible(trace.branchId)) return;
        if (trace.stability === 'stable' && !state.plotControls.showStable) return;
        if (trace.stability === 'unstable' && !state.plotControls.showUnstable) return;
        const xValues = traceNumericArray(item.snapshot, trace, state.plotControls.xProperty);
        const yValues = traceNumericArray(item.snapshot, trace, state.plotControls.yProperty);
        if (!xValues.length || !yValues.length) return;
        overlayVisiblePeriods.add(trace.period);
        const summary = branchLookups[item.key]?.[trace.branchId] || {};
        if (!branchIsVisible(trace.branchId, summary.source || item.key, summary.generation ?? 0)) return;
        const opacity = styleOpacityForBranch(trace.branchId, item.key === 'reference' ? 0.42 : item.key === 'preview' ? 0.96 : item.muted ? 0.24 : 0.96);
        const colorValue = state.plotControls.colorBy === 'generation' ? summary.generation : state.plotControls.colorBy === 'branchId' ? trace.branchId : trace[state.plotControls.colorBy] ?? summary[state.plotControls.colorBy] ?? traceFirstNumericValue(item.snapshot, trace, state.plotControls.colorBy);
        // When "style branches by stability" is on, all stable branches share the
        // chosen stable colour/dash and all unstable branches the unstable ones,
        // overriding the colour-by mode for branch lines/markers. This carries to
        // export automatically since the export reuses these traces.
        const color = state.plotControls.branchStabilityStyling
          ? (trace.stability === 'unstable' ? state.plotControls.unstableLineColor : state.plotControls.stableLineColor)
          : colorForValue(state.plotControls.colorBy, colorValue, itemIndex);
        if (visibleBranchIdsByLayer[item.key]) visibleBranchIdsByLayer[item.key].add(trace.branchId);
        // Defer per-point row materialisation: record a handle here, build
        // rows lazily in exportCurrentPlotCsv. Previously this call site
        // spread thousands of point objects per render and was the dominant
        // cost when the overlay had refined branches (~26k object
        // allocations for a 10-branch session with current + preview).
        overlayExportHandles.push({
          snapshot: item.snapshot,
          trace,
          layer: item.key,
          generation: summary.generation ?? 0,
        });
        overlayPointCount += xValues.length;
        if (trace.decimated) {
          decimationNotes.push(`branch ${trace.pointCount ?? xValues.length}/${trace.originalPointCount ?? xValues.length}`);
        }
        // Axis assignment is finalised by the post-loop remap further below,
        // which builds a single `buildPeriodAxisLayout` against the COMPLETE
        // set of visible periods. Computing it per-trace here with the
        // partial in-loop set was both wasteful (recomputed every iteration)
        // and incorrect for early-loop traces (they saw a subset of the
        // periods that would eventually be visible). Default to the standard
        // single-pane axes; the remap will overwrite when small multiples is
        // active.
        const axes = { xaxis: 'x', yaxis: 'y' };
        const legendKey = overlayLegendKey(item.key, trace, colorValue);
        const legendEligible = state.plotControls.branchStabilityStyling
          ? !item.muted
          : state.plotControls.periodLabelMode === 'legend';
        const showBranchLegend = legendEligible && !visibleBranchLegendKeys.has(legendKey);
        if (showBranchLegend) visibleBranchLegendKeys.add(legendKey);
        const plotPair = plotSelectModeActive() ? thinForPlotSelect(xValues, yValues) : { x: xValues, y: yValues };
        // Coalesce into a single Plotly trace per (layer, branchId, phase,
        // stability). Different phases of the same period-N orbit are
        // distinct visual curves and must never share a Plotly trace, even
        // with NaN separators — scattergl is not 100% reliable about
        // breaking lines on NaN, and any line that does form between two
        // phases at near-equal parameter values produces a vertical zig-zag
        // artefact across the period-N orbit positions. Within a single
        // (phase × stability) we still coalesce gap-separated segments
        // with NaN, which keeps the trace count down by a large factor
        // versus the pre-coalesce baseline.
        const groupKey = `${item.key}::${trace.branchId}::${trace.phase}::${trace.stability}`;
        const existing = overlayGroups.get(groupKey);
        if (existing) {
          existing.x.push(NaN);
          existing.y.push(NaN);
          appendAll(existing.x as number[], plotPair.x as number[]);
          appendAll(existing.y as number[], plotPair.y as number[]);
        } else {
          overlayGroups.set(groupKey, {
            x: Array.from(plotPair.x),
            y: Array.from(plotPair.y),
            period: trace.period,
            layer: item.key as PeriodLabelCandidate['layer'],
            stability: trace.stability,
            branchId: trace.branchId,
            name: overlayLegendName(item.key, trace, colorValue),
            line: {
              color,
              // Slightly thicker unstable strokes + `longdashdot` so the dash
              // pattern stays visible across long smooth unstable continuations
              // that have wider point spacing than the dense stable regions.
              width: (trace.branchId === state.plotControls.hoveredBranchId ? state.plotControls.lineWidth + 1.4 : state.plotControls.lineWidth) + (trace.stability === 'unstable' ? 0.4 : 0),
              dash: state.plotControls.branchStabilityStyling
                ? (trace.stability === 'unstable' ? state.plotControls.unstableLineDash : state.plotControls.stableLineDash)
                : (trace.stability === 'unstable' ? 'longdashdot' : 'solid'),
            },
            marker: {
              color,
              size: state.plotControls.pointSize,
              opacity,
            },
            opacity,
            legendKey,
            showLegend: showBranchLegend,
            hovertemplate: `${overlayLegendName(item.key, trace, colorValue)}${trace.decimated ? ` · decimated ${trace.pointCount ?? '?'}/${trace.originalPointCount ?? '?'}` : ''}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
            axes,
          });
        }
      });
    });

    // Flush coalesced overlay groups into the Plotly trace list. `_branchId`
    // travels with each trace so the hover handler can locate the affected
    // trace indices and do a surgical `Plotly.restyle` on `line.width`
    // instead of paying for a full renderPlot rebuild on every branch hover.
    for (const group of overlayGroups.values()) {
      overlayLabelCandidates.push({
        period: group.period,
        layer: group.layer,
        x: group.x,
        y: group.y,
        opacity: group.opacity,
      });
      traces.push({
        type: 'scattergl',
        mode: 'lines+markers',
        x: group.x,
        y: group.y,
        _period: group.period,
        _branchId: group.branchId,
        name: group.name,
        line: group.line,
        marker: group.marker,
        opacity: group.opacity,
        hovertemplate: group.hovertemplate,
        legendgroup: group.legendKey,
        showlegend: group.showLegend,
        ...group.axes,
      });
    }

    if (overlayPeriodLabelsEnabled(plotSpec)) {
      const labelTheme = activePlotThemePreference() === 'light'
        ? {
          bg: 'rgba(255, 255, 255, 0.94)',
          border: 'rgba(15, 23, 42, 0.18)',
          font: '#0f172a',
          arrow: 'rgba(15, 23, 42, 0.68)',
        }
        : {
          bg: 'rgba(15, 23, 42, 0.92)',
          border: 'rgba(148, 163, 184, 0.28)',
          font: '#e2e8f0',
          arrow: 'rgba(226, 232, 240, 0.72)',
        };
      const annotations = buildPeriodLabelPlacements(
        overlayLabelCandidates,
        state.plotControls.periodLabelOffsets,
      ).map((placement) => ({
        _periodLabelKey: placement.key,
        x: placement.x,
        y: placement.y,
        xref: 'x',
        yref: 'y',
        text: `P${placement.period}`,
        showarrow: true,
        ax: placement.ax,
        ay: placement.ay,
        axref: 'pixel',
        ayref: 'pixel',
        arrowhead: 2,
        arrowsize: 1,
        arrowwidth: 1.4,
        arrowcolor: labelTheme.arrow,
        bgcolor: labelTheme.bg,
        bordercolor: labelTheme.border,
        borderwidth: 1,
        borderpad: 4,
        font: {
          color: labelTheme.font,
          size: Math.max(11, state.plotControls.tickFontSize),
          family: state.plotControls.fontFamily,
        },
      }));
      overlayAnnotations = annotations;
    }

    // Bifurcation special-point markers (Hopf, fold, period-doubling, …) sit on
    // top of the branch lines they annotate. Tied to the "current branches"
    // toggle since they decorate the current snapshot.
    if (state.plotControls.mode !== 'diagnostics' && state.plotControls.showCurrent) {
      traces.push(...specialPointTraces(plotSpec.currentSnapshot, state.plotControls.xProperty, state.plotControls.yProperty));
    }

    const seedTrace = atlasSeedTrace(plotSpec);
    if (seedTrace) {
      traces.push(seedTrace);
      const atlasSeeds = plotSpec.atlas?.seedPoints || [];
      const sampledSeeds = decimateIndexedValues(atlasSeeds, MAX_RENDERED_ATLAS_SEEDS);
      if (sampledSeeds.decimated) {
        decimationNotes.push(`atlas seeds ${sampledSeeds.items.length}/${sampledSeeds.originalCount}`);
      }
      appendAll(visibleRows, sampledSeeds.items.map((seed) => ({
        layer: 'atlasSeed',
        branchId: seed.id,
        period: seed.period,
        source: seed.source,
        confidence: seed.confidence,
        param: seed.param,
        x: seed.x,
        y: seed.y,
      })));
    }

    subtitle = showPreview
      ? comparePreview
        ? `Comparing preview against current with ${overlayPointCount} visible plotted points.`
        : `Previewing refined snapshot: ${plotSpec.previewSnapshot.label}`
      : `Current snapshot: ${plotSpec.currentSnapshot?.label || 'none'}`;
    if (plotSpec.atlas) {
      const coverage = plotSpec.atlas.coverageSummary || {};
      subtitle += ` · Atlas windows ${coverage.windowCount ?? plotSpec.atlas.windows?.length ?? 0}, gaps ${plotSpec.atlas.gaps?.length ?? 0}`;
    }
    const branchCountNotes = Object.entries(visibleBranchIdsByLayer)
      .filter(([, branchIds]) => branchIds.size > 0)
      .map(([layer, branchIds]) => `${layer} ${branchIds.size}`);
    if (branchCountNotes.length) {
      subtitle += ` · Visible branches ${branchCountNotes.join(', ')}`;
    }
    if (decimationNotes.length) {
      subtitle += ` · Decimated ${decimationNotes.join(', ')}`;
    }
    if (state.selection) {
      subtitle += ` · Active selection ${describeSelection(state.selection, activeRefinementParamLabel(session))}`;
    }
  } else if (plotSpec.kind === 'scatter') {
    const pointRows = pointDataRows(plotSpec.pointData || {}).map((row: any) => ({
      ...row,
      x: row[state.plotControls.xProperty],
      y: row[state.plotControls.yProperty],
      stability: Number(row.stabilityCode) === 0 ? 'unstable' : 'stable',
    }));
    visibleRows = pointRows.filter((row) => {
      if (!Number.isFinite(Number(row.x)) || !Number.isFinite(Number(row.y))) return false;
      return !((row.stability === 'stable' && !state.plotControls.showStable)
        || (row.stability === 'unstable' && !state.plotControls.showUnstable));
    });
    const isBruteForceCloud = session.analysisType === 'brute_force';
    const colorKeyOf = (row: any) => String(
      state.plotControls.colorBy === 'stability' ? row.stability : row[state.plotControls.colorBy] ?? 'series',
    );
    // Detect a single-group cloud (the common brute-force case) cheaply without
    // grouping every point: a single colour group can use viewport LOD.
    let singleKey: string | null = null;
    let multiGroup = false;
    for (const row of visibleRows) {
      const k = colorKeyOf(row);
      if (singleKey === null) singleKey = k;
      else if (k !== singleKey) { multiGroup = true; break; }
    }

    if (isBruteForceCloud && !multiGroup && visibleRows.length > 0) {
      // Single-group brute-force cloud → viewport LOD (same machinery as atlas):
      // grid-bin to the detail target over the current window, full data kept
      // in memory for zoom resampling and full-resolution export.
      const key = singleKey ?? 'series';
      const groupColor = colorForValue(state.plotControls.colorBy, key, 0);
      const xFull = visibleRows.map((row) => Number(row.x));
      const yFull = visibleRows.map((row) => Number(row.y));
      cloudLODSource = {
        xFull, yFull, periodFull: null, colorByPeriod: false,
        baseOpacity: state.plotControls.bruteForceOpacity,
      };
      const lodView = state.session?.id ? state.plotViews[state.session.id] : null;
      const lod = cloudViewportSample(cloudLODSource, lodView?.x || null, lodView?.y || null, effectiveCloudTarget());
      traces = [{
        type: 'scattergl',
        mode: 'markers',
        x: lod.x,
        y: lod.y,
        _period: null,
        _bruteForceCloud: true,
        name: key,
        marker: { color: groupColor, size: bruteForceCloudMarkerSize(lod.count), opacity: state.plotControls.bruteForceOpacity },
        hovertemplate: `${key}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
      }];
      if (referenceSession && state.plotControls.showReference) {
        traces.push(...referenceBranchTraces(referenceSession));
      }
      // Row table / CSV uses the conservative cap; the plot uses LOD.
      visibleRows = decimatePointRows(visibleRows, MAX_RENDERED_MARKER_POINTS).items;
      // Cloud count is shown via the live-updating subtitle suffix; no base text.
      subtitle = '';
    } else {
      // Multi-group (or non-brute-force) scatter: static stride sample, one
      // trace per colour group. Skeleton / Lyapunov scatters are small.
      const scatterCap = isBruteForceCloud ? MAX_RENDERED_BRUTE_FORCE_POINTS : MAX_RENDERED_MARKER_POINTS;
      const sampledVisibleRows = decimatePointRows(visibleRows, scatterCap);
      visibleRows = sampledVisibleRows.items;
      const cloudMarkerSize = bruteForceCloudMarkerSize(sampledVisibleRows.items.length);
      const grouped: Record<string, { rows: any[]; color: string }> = {};
      visibleRows.forEach((row, index) => {
        const key = colorKeyOf(row);
        grouped[key] ||= { rows: [], color: colorForValue(state.plotControls.colorBy, key, index) };
        grouped[key].rows.push(row);
      });
      traces = Object.entries(grouped).map(([key, group]) => ({
        type: 'scattergl',
        mode: 'markers',
        x: group.rows.map((row) => row.x),
        y: group.rows.map((row) => row.y),
        _period: null,
        _bruteForceCloud: isBruteForceCloud,
        name: String(key),
        marker: isBruteForceCloud
          ? { color: group.color, size: cloudMarkerSize, opacity: state.plotControls.bruteForceOpacity }
          : { color: group.color, size: state.plotControls.pointSize },
        hovertemplate: `${String(key)}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
      }));
      if (session.analysisType === 'brute_force' && referenceSession && state.plotControls.showReference) {
        traces.push(...referenceBranchTraces(referenceSession));
      }
      subtitle = sampledVisibleRows.decimated
        ? `${visibleRows.length} visible points (decimated from ${sampledVisibleRows.originalCount}).`
        : `${visibleRows.length} visible points.`;
    }
  } else if (plotSpec.kind === 'phase_portrait' && (plotSpec.stateLabels?.length || 0) >= 3) {
    // 3-state (or higher) systems render as a true 3D scene using the first
    // three state coordinates, time-colored, so attractor geometry isn't lost
    // to a 2D projection. pointData already carries every state column.
    const pointData = plotSpec.pointData || {};
    const stateLabels = plotSpec.stateLabels || [];
    const [lx, ly, lz] = stateLabels;
    const xValues = numericArrayOrFallback(pointData[lx], plotSpec.trajectory.x);
    const yValues = numericArrayOrFallback(pointData[ly], plotSpec.trajectory.y);
    const zValues = numericArrayOrFallback(pointData[lz], plotSpec.trajectory.z);
    const pointCount = Math.min(xValues.length, yValues.length, zValues.length);
    const xSeries = xValues.slice(0, pointCount);
    const ySeries = yValues.slice(0, pointCount);
    const zSeries = zValues.slice(0, pointCount);
    const timeValues = numericArrayOrFallback(pointData.t, plotSpec.trajectory.t);
    const timeSeries = timeValues.length >= pointCount ? timeValues.slice(0, pointCount) : null;
    const timeColorable = !!timeSeries && timeSeries.length === pointCount && pointCount > 1;
    visibleRows = pointDataRows(pointData).slice(0, pointCount);
    traces = pointCount > 0 ? [{
      type: 'scatter3d',
      mode: 'lines+markers',
      x: xSeries,
      y: ySeries,
      z: zSeries,
      name: 'Trajectory tail',
      line: { color: 'rgba(148, 163, 184, 0.4)', width: Math.max(1, state.plotControls.lineWidth) },
      marker: timeColorable
        ? { color: timeSeries, colorscale: 'Viridis', size: Math.max(1.6, state.plotControls.pointSize - 1.4), showscale: true, colorbar: { title: resolvedLabels.colorbar, thickness: 12, len: 0.6 } }
        : { color: '#60a5fa', size: Math.max(1.6, state.plotControls.pointSize - 1.4) },
      customdata: timeColorable ? timeSeries : undefined,
      hovertemplate: `${plotPropertyLabel(lx)}=%{x:.4g}<br>${plotPropertyLabel(ly)}=%{y:.4g}<br>${plotPropertyLabel(lz)}=%{z:.4g}${timeColorable ? '<br>t=%{customdata:.4g}' : ''}<extra>Trajectory</extra>`,
      showlegend: true,
    }] : [];
    const px = (plotSpec.poincare as Dictionary)?.x as number[] | undefined;
    const py = (plotSpec.poincare as Dictionary)?.y as number[] | undefined;
    const pz = (plotSpec.poincare as Dictionary)?.z as number[] | undefined;
    const poincareCount = Math.min(px?.length ?? 0, py?.length ?? 0, pz?.length ?? 0);
    if (poincareCount > 0) {
      traces.push({
        type: 'scatter3d',
        mode: 'markers',
        x: px?.slice(0, poincareCount),
        y: py?.slice(0, poincareCount),
        z: pz?.slice(0, poincareCount),
        name: 'Poincaré crossings',
        marker: { color: '#ef4444', size: Math.max(3, state.plotControls.pointSize), symbol: 'circle' },
        hovertemplate: `${plotPropertyLabel(lx)}=%{x:.4g}<br>${plotPropertyLabel(ly)}=%{y:.4g}<br>${plotPropertyLabel(lz)}=%{z:.4g}<extra>Poincaré</extra>`,
        showlegend: true,
      });
    }
    sceneLayout = {
      xaxis: { title: resolvedLabels.x },
      yaxis: { title: resolvedLabels.y },
      zaxis: { title: resolvedLabels.z || plotPropertyLabel(lz) },
    };
    subtitle = `3D phase portrait over ${plotPropertyLabel(lx)}, ${plotPropertyLabel(ly)}, ${plotPropertyLabel(lz)}.`;
  } else if (plotSpec.kind === 'phase_portrait') {
    const pointData = plotSpec.pointData || {};
    const stateLabels = plotSpec.stateLabels || [];
    const xKey = state.plotControls.xProperty || stateLabels[0] || 'x1';
    const yKey = state.plotControls.yProperty || stateLabels[1] || 'x2';
    const xValues = Array.isArray(pointData[xKey]) ? pointData[xKey] as number[] : plotSpec.trajectory.x;
    const yValues = Array.isArray(pointData[yKey]) ? pointData[yKey] as number[] : plotSpec.trajectory.y;
    visibleRows = pointDataRows(pointData).map((row, index) => ({
      ...row,
      x: xValues[index],
      y: yValues[index],
      source: 'trajectory',
      stability: 'stable',
    })).filter((row) => Number.isFinite(Number(row.x)) && Number.isFinite(Number(row.y)));
    const timeValues = Array.isArray(pointData.t) ? pointData.t as number[]
      : (Array.isArray(plotSpec.trajectory.t) ? plotSpec.trajectory.t as number[] : null);
    const timeColorable = !!timeValues && timeValues.length === xValues.length && timeValues.length > 1;
    // Time-color the trajectory so transient decay and orbital winding are
    // visible. A thin neutral line keeps the path continuous; per-point markers
    // carry the Viridis time gradient with a "Time" colorbar.
    traces = timeColorable
      ? [{
        type: 'scattergl',
        mode: 'lines+markers',
        x: xValues,
        y: yValues,
        name: 'Trajectory tail',
        line: { color: 'rgba(148, 163, 184, 0.35)', width: Math.max(1, state.plotControls.lineWidth - 0.8) },
        marker: {
          color: timeValues,
          colorscale: 'Viridis',
          size: Math.max(2.5, state.plotControls.pointSize - 0.6),
          showscale: true,
          colorbar: { title: resolvedLabels.colorbar, thickness: 12, len: 0.6 },
        },
        customdata: timeValues,
        hovertemplate: `${plotPropertyLabel(xKey)}=%{x:.5f}<br>${plotPropertyLabel(yKey)}=%{y:.5f}<br>t=%{customdata:.4g}<extra>Trajectory</extra>`,
        showlegend: true,
      }]
      : [{
        type: 'scattergl',
        mode: 'lines',
        x: xValues,
        y: yValues,
        name: 'Trajectory tail',
        line: { color: '#60a5fa', width: Math.max(1.4, state.plotControls.lineWidth) },
        hovertemplate: `${plotPropertyLabel(xKey)}=%{x:.5f}<br>${plotPropertyLabel(yKey)}=%{y:.5f}<extra>Trajectory</extra>`,
        showlegend: true,
      }];
    const canShowPoincare = xKey === stateLabels[0] && yKey === stateLabels[1];
    const poincareX = plotSpec.poincare?.x || [];
    const poincareY = plotSpec.poincare?.y || [];
    if (canShowPoincare && poincareX.length && poincareY.length) {
      traces.push({
        type: 'scattergl',
        mode: 'markers',
        x: poincareX,
        y: poincareY,
        name: 'Poincaré crossings',
        marker: { color: '#ef4444', size: Math.max(5, state.plotControls.pointSize + 1.4), symbol: 'circle' },
        hovertemplate: `${plotPropertyLabel(xKey)}=%{x:.5f}<br>${plotPropertyLabel(yKey)}=%{y:.5f}<extra>Poincaré</extra>`,
        showlegend: true,
      });
    }
    subtitle = `Trajectory tail with ${canShowPoincare ? poincareX.length : 0} Poincaré crossing${poincareX.length === 1 ? '' : 's'}.`;
  } else if (plotSpec.kind === 'spectrum') {
    const runs = Array.isArray(plotSpec.runs) ? plotSpec.runs : [];
    const sampledSpectrumRows = buildSpectrumRows(plotSpec, MAX_SPECTRUM_VISIBLE_ROWS);
    visibleRows = sampledSpectrumRows.rows;
    traces = runs.flatMap((run, index) => {
      const color = colorForValue('pointIndex', run.paramValue ?? run.name, index);
      const label = run.name || `Run ${index + 1}`;
      return [
        {
          type: 'scattergl',
          mode: 'lines',
          x: run.t || [],
          y: run.signal || [],
          name: label,
          line: { color, width: Math.max(1.2, state.plotControls.lineWidth) },
          hovertemplate: `${label}<br>${plotSpec.timeTitle || 't'}=%{x:.5g}<br>${plotSpec.signalTitle || 'Signal'}=%{y:.5g}<extra>Time tail</extra>`,
          showlegend: true,
        },
        {
          type: 'scattergl',
          mode: 'lines',
          x: run.frequency || [],
          y: run.power || [],
          name: label,
          line: { color, width: Math.max(1.2, state.plotControls.lineWidth), dash: 'dot' },
          hovertemplate: `${label}<br>${plotSpec.spectrumTitle || 'Frequency'}=%{x:.5g}<br>${plotSpec.powerTitle || 'Power'}=%{y:.5g}<extra>Spectrum</extra>`,
          showlegend: false,
          xaxis: 'x2',
          yaxis: 'y2',
        },
      ];
    });
    spectrumAxisTitles = {
      x2: plotSpec.spectrumTitle || 'Frequency',
      y2: plotSpec.powerTitle || 'Power',
    };
    subtitle = `${runs.length} spectrum run${runs.length === 1 ? '' : 's'} with paired time-tail and FFT views.`;
    if (sampledSpectrumRows.decimated) {
      subtitle += ` Showing ${sampledSpectrumRows.rows.length}/${sampledSpectrumRows.originalCount} tabular samples.`;
    }
  } else if (plotSpec.kind === 'heatmap') {
    // Spread-arg form (Math.max(1, ...z.flat())) overflows the JS call stack
    // when the grid has more than ~65k cells. matrixMaxNumeric iterates in O(n)
    // without using positional argument spread.
    const heatmapState = resolveHeatmapView({
      ...plotSpec,
      lyapunovDisplay: {
        colorMin: state.plotControls.lyapunovColorMin,
        colorMax: state.plotControls.lyapunovColorMax,
        maskXBelow: state.plotControls.lyapunovMaskXBelow,
      },
    }, state.plotControls.heatmapView || 'period');
    const filledPaperPreset = state.plotControls.stylePreset === 'paper_filled';
    const paperFilledRole = heatmapState.isLyapunovView
      ? 'lyapunov'
      : (state.session?.analysisType === 'bifurcation_map' || state.session?.analysisType === 'codim2_curves'
        ? 'period'
        : 'categorical');
    const tickConfig = heatmapState.tickMode === 'lyapunov'
      ? {}
      : periodHeatmapTicks(heatmapState.maxPeriod, plotSpec.zeroLabel || '0 / chaotic');
    const shouldShowZeroContour = !!plotSpec.lyapunovLayer
      && (heatmapState.showZeroContour || (filledPaperPreset && heatmapState.isLyapunovView));
    const contourGrid = (filledPaperPreset || shouldShowZeroContour)
      ? sampleHeatmapGridForContours(plotSpec.x, plotSpec.y, heatmapState.zValues)
      : null;
    const contourTraceSource = contourGrid?.decimated
      ? {
        _fullContourX: plotSpec.x,
        _fullContourY: plotSpec.y,
        _fullContourZ: heatmapState.zValues,
      }
      : {};
    const heatmapHasLegendOverlays = state.plotControls.showLegend
      && (
        (plotSpec.curveOverlays?.length || 0) > 0
        || (shouldShowZeroContour && !!plotSpec.lyapunovLayer)
      );
    traces = [{
      type: 'heatmap',
      // Crisp, un-interpolated cells: periodicity maps are categorical and even
      // the Lyapunov field should read as honest per-cell samples, not a blurred
      // surface. Locks the intent against any Plotly default change.
      zsmooth: false,
      x: plotSpec.x,
      y: plotSpec.y,
      z: heatmapState.zValues,
      zmin: heatmapState.isLyapunovView ? (heatmapState.lyapunovColorMin ?? -(heatmapState.maxAbsLyapunov || 1)) : -0.5,
      zmax: heatmapState.isLyapunovView ? (heatmapState.lyapunovColorMax ?? (heatmapState.maxAbsLyapunov || 1)) : heatmapState.maxPeriod + 0.5,
      zmid: heatmapState.isLyapunovView ? 0 : undefined,
      colorscale: heatmapState.isLyapunovView ? 'RdBu' : periodHeatmapColorscale(heatmapState.maxPeriod),
      meta: { paperFilledRole },
      colorbar: {
        title: resolvedLabels.colorbar,
        x: state.plotControls.legendPosition === 'right' && heatmapHasLegendOverlays ? 1 : undefined,
        ...tickConfig,
      },
      hovertemplate: heatmapState.hoverTemplate,
    }];
    if (filledPaperPreset && !heatmapState.isLyapunovView && heatmapState.maxPeriod >= 1) {
      traces.push({
        type: 'contour',
        x: contourGrid?.x || plotSpec.x,
        y: contourGrid?.y || plotSpec.y,
        z: contourGrid?.z || heatmapState.zValues,
        contours: {
          start: 0.5,
          end: Math.max(0.5, heatmapState.maxPeriod - 0.5),
          size: 1,
          coloring: 'none',
        },
        line: { color: '#111827', width: 1.15 },
        hoverinfo: 'skip',
        showscale: false,
        showlegend: false,
        meta: { paperFilledRole: 'period-boundaries' },
        ...contourTraceSource,
      });
    }
    if (shouldShowZeroContour && plotSpec.lyapunovLayer) {
      traces.push({
        type: 'contour',
        x: contourGrid?.x || plotSpec.x,
        y: contourGrid?.y || plotSpec.y,
        z: contourGrid?.z || heatmapState.zValues,
        contours: {
          start: 0,
          end: 0,
          size: 1,
          coloring: 'none',
        },
        line: { color: '#111827', width: 2.2 },
        hoverinfo: 'skip',
        showscale: false,
        meta: { paperFilledRole: 'zero-contour' },
        name: plotSpec.lyapunovLayer.zeroContourLabel || 'Zero exponent',
        ...contourTraceSource,
      });
    }
    (plotSpec.curveOverlays || []).forEach((curve, index) => {
      traces.push({
        type: 'scattergl',
        mode: 'lines',
        x: curve.x || [],
        y: curve.y || [],
        name: curve.name || `Curve ${index + 1}`,
        line: {
          color: curve.lineColor || colorForValue('period', curve.period ?? index + 1, index),
          width: Math.max(1.5, state.plotControls.lineWidth + 0.4),
          dash: curve.lineDash || 'solid',
        },
        hovertemplate: `${curve.name || `Curve ${index + 1}`}<br>%{x:.5f}, %{y:.5f}<extra>${curve.bifurcationKind || 'Codim-2 curve'}</extra>`,
        showlegend: true,
      });
    });
    const adaptivePoints = Array.isArray(plotSpec.adaptiveRefinement?.points)
      ? plotSpec.adaptiveRefinement.points
      : [];
    const adaptiveRows: Array<Dictionary & {
      x: number;
      y: number;
      period: number;
      status: string;
      depth: number;
      closureConfidence: number | null;
    }> = adaptivePoints.map((point, index) => {
      const x = Number(point.a ?? point.x);
      const y = Number(point.b ?? point.y);
      const period = Number(point.period);
      const depth = Number(point.depth ?? 0);
      const closureConfidence = Number(point.closureConfidence);
      return {
        ...point,
        x,
        y,
        period: Number.isFinite(period) ? period : 0,
        status: String(point.status ?? 'unknown'),
        depth: Number.isFinite(depth) ? depth : 0,
        closureConfidence: Number.isFinite(closureConfidence) ? closureConfidence : NaN,
        pointIndex: index + 1,
        source: String(point.source ?? 'adaptive_refinement'),
      };
    }).filter((row) => Number.isFinite(row.x) && Number.isFinite(row.y));
    if (adaptiveRows.length) {
      traces.push({
        type: 'scattergl',
        mode: 'markers',
        x: adaptiveRows.map((row) => row.x),
        y: adaptiveRows.map((row) => row.y),
        name: 'Adaptive boundary samples',
        meta: { paperFilledRole },
        marker: {
          color: adaptiveRows.map((row) => Number(row.period)),
          colorscale: heatmapState.isLyapunovView ? 'RdBu' : periodHeatmapColorscale(heatmapState.maxPeriod),
          cmin: heatmapState.isLyapunovView ? -(heatmapState.maxAbsLyapunov || 1) : -0.5,
          cmax: heatmapState.isLyapunovView ? (heatmapState.maxAbsLyapunov || 1) : heatmapState.maxPeriod + 0.5,
          showscale: false,
          size: Math.max(6, state.plotControls.pointSize + 2),
          symbol: 'square-open',
          line: { color: '#0f172a', width: 1.4 },
        },
        customdata: adaptiveRows.map((row) => [
          row.period,
          row.status,
          row.depth,
          row.closureConfidence,
        ]),
        hovertemplate: `%{x:.5f}, %{y:.5f}<br>Period %{customdata[0]}<br>Status %{customdata[1]}<br>Depth %{customdata[2]}<br>Confidence %{customdata[3]:.3f}<extra>Adaptive</extra>`,
        showlegend: true,
      });
      const budgetNote = plotSpec.adaptiveRefinement?.budgetExhausted ? ' Budget exhausted.' : '';
      subtitle = `${adaptiveRows.length} adaptive boundary sample${adaptiveRows.length === 1 ? '' : 's'} across ${plotSpec.adaptiveRefinement?.flaggedBaseCells ?? 0} coarse cell${plotSpec.adaptiveRefinement?.flaggedBaseCells === 1 ? '' : 's'}.${budgetNote}`;
    } else if (heatmapState.isLyapunovView) {
      const displayNotes = [];
      if (state.plotControls.lyapunovColorMin !== null || state.plotControls.lyapunovColorMax !== null) {
        displayNotes.push(`colour clamp ${heatmapState.lyapunovColorMin?.toFixed(3)} to ${heatmapState.lyapunovColorMax?.toFixed(3)}`);
      }
      if (state.plotControls.lyapunovMaskXBelow !== null) {
        displayNotes.push(`masking x < ${state.plotControls.lyapunovMaskXBelow.toFixed(4)}`);
      }
      subtitle = heatmapState.heatmapView === 'lyapunov_zero_contour' || shouldShowZeroContour
        ? 'Showing the Lyapunov field with the zero-exponent contour overlaid.'
        : (state.session?.analysisType === 'lyapunov_field'
          ? 'Showing the directly computed Lyapunov field.'
          : 'Showing the co-computed Lyapunov field without rerunning the map.');
      if (displayNotes.length) {
        subtitle += ` Display: ${displayNotes.join('; ')}.`;
      }
    }
    visibleRows = adaptiveRows;
  }

  if (cloudLODSource) {
    // Store the base (cloud-free) subtitle and append a live cloud-count note
    // that resampleCloudToView keeps current as the viewport/detail changes.
    cloudLODSubtitleBase = subtitle;
    const cloudTrace = traces.find((t: any) => t && t._bruteForceCloud);
    const rendered = cloudTrace && Array.isArray(cloudTrace.x) ? cloudTrace.x.length : 0;
    applyCloudSubtitle(rendered, cloudLODSource.xFull.length);
  } else {
    els.plotSubtitle.textContent = subtitle;
  }

  // For the overlay path the per-point rows aren't built during render —
  // overlayExportHandles + visibleRows (atlas seeds, brute force, etc.)
  // together cover the data needed for CSV export. Build the missing
  // overlay rows lazily on demand.
  const rowBuilder = plotSpec.kind === 'overlay' && overlayExportHandles.length
    ? () => buildOverlayExportRows(overlayExportHandles, visibleRows)
    : plotSpec.kind === 'spectrum'
      ? () => buildSpectrumRows(plotSpec).rows
    : null;
  let extraAxesLayout = {};
  const annotations = [...overlayAnnotations, ...manualPlotAnnotations(plotSpec)];
  if (annotations.length) {
    extraAxesLayout = { ...extraAxesLayout, annotations };
  }
  if (plotSpec.kind === 'overlay' && state.plotControls.smallMultiples) {
    const periods = [...overlayVisiblePeriods].sort((a, b) => a - b);
    if (periods.length > 1) {
      const axisConfig = buildPeriodAxisLayout(periods, layout, resolvedLabels.x, resolvedLabels.y);
      traces = traces.map((trace) => {
        if (!Number.isFinite(trace._period)) return trace;
        return { ...trace, ...axisConfig.axisForPeriod(trace._period) };
      });
      extraAxesLayout = axisConfig.layout;
    }
  }

  const layoutShapes: Dictionary[] = [...selectionShape()];
  if (plotSpec.kind === 'overlay') {
    layoutShapes.unshift(...atlasOverlayShapes(plotSpec));
  }
  if (plotSpec.kind === 'heatmap') {
    layoutShapes.push(...sliceGuideShape());
    const endpoints = sliceEndpointTrace();
    if (endpoints) traces.push(endpoints);
  }
  const xAxisTitle = resolvedLabels.x;
  const yAxisTitle = resolvedLabels.y;
  const heatmapLegendOnRight = plotSpec.kind === 'heatmap'
    && state.plotControls.legendPosition === 'right'
    && state.plotControls.showLegend
    && traces.some((trace) => trace?.type !== 'heatmap' && trace?.showlegend);
  const legendLayout = plotLegendLayout(
    state.plotControls.legendPosition,
    state.plotControls.showLegend && tracesHaveLegendItems(traces),
    heatmapLegendOnRight ? { rightMargin: 340, legendX: 1.14 } : {},
  );
  const { xaxis, yaxis } = buildPlotAxes(plotSpec, xAxisTitle, yAxisTitle);
  if (spectrumAxisTitles) {
    xaxis.domain = [0, 0.46];
    yaxis.domain = [0, 1];
    extraAxesLayout = {
      ...extraAxesLayout,
      xaxis2: {
        ...xaxis,
        title: spectrumAxisTitles.x2,
        domain: [0.56, 1],
        anchor: 'y2',
      },
      yaxis2: {
        ...yaxis,
        title: spectrumAxisTitles.y2,
        domain: [0, 1],
        anchor: 'x2',
      },
    };
  }

  // Restore a remembered zoom/pan for this session (cartesian + heatmap), so a
  // re-render (e.g. picking a slice) or a view switch doesn't reset to autorange.
  if (!sceneLayout && state.session?.id) {
    const view = state.plotViews[state.session.id];
    if (view?.x) { xaxis.range = view.x; xaxis.autorange = false; }
    if (view?.y) { yaxis.range = view.y; yaxis.autorange = false; }
  }

  const theme = plotThemeColors();
  const reactLayout = sceneLayout
    ? {
      // 3D phase portrait: a Plotly `scene` replaces the cartesian axes.
      // Selection shapes and dragmode don't apply to 3D scenes.
      title: { text: resolvedLabels.title, font: { size: 18 } },
      paper_bgcolor: 'rgba(0,0,0,0)',
      plot_bgcolor: 'rgba(0,0,0,0)',
      font: { color: theme.font },
      hovermode: 'closest',
      legend: legendLayout.legend,
      margin: { l: 0, r: 0, t: 48, b: 0 },
      scene: {
        xaxis: { ...(sceneLayout.xaxis as Dictionary), gridcolor: theme.gridStrong },
        yaxis: { ...(sceneLayout.yaxis as Dictionary), gridcolor: theme.gridStrong },
        zaxis: { ...(sceneLayout.zaxis as Dictionary), gridcolor: theme.gridStrong },
      },
    }
    : {
      title: { text: resolvedLabels.title, font: { size: 18 } },
      xaxis,
      yaxis,
      paper_bgcolor: 'rgba(0,0,0,0)',
      plot_bgcolor: 'rgba(0,0,0,0)',
      font: { color: theme.font },
      dragmode: plotDragMode(plotSpec),
      hovermode: 'closest',
      legend: legendLayout.legend,
      margin: legendLayout.margin,
      shapes: layoutShapes,
      ...extraAxesLayout,
    };
  const presentedPlot = applyPresentationToPlot(traces, reactLayout, currentPlotPresentationState());
  const themedPlot = { traces: presentedPlot.traces, layout: applyLivePlotTheme(presentedPlot.layout) };

  state.lastRenderedPlot = {
    traces: themedPlot.traces,
    rows: visibleRows,
    layout: clonePlotValue(themedPlot.layout),
    rowBuilder,
  };
  Plotly.react(els.plot, themedPlot.traces, themedPlot.layout, buildPlotConfig(plotSpec));

  configurePlotHandlers(plotSpec);
  void renderExportPreview();
}

// Default drag interaction per plot kind: refinement overlays default to box
// selection (drives the preview workflow); everything else zooms.
function plotDragMode(plotSpec) {
  if (state.session?.supportsRefinement && plotSpec.kind === 'overlay' && state.plotControls.mode === 'bifurcation') {
    return 'select';
  }
  return 'zoom';
}

function buildPlotConfig(plotSpec) {
  const isRefinementSelect = state.session?.supportsRefinement
    && plotSpec.kind === 'overlay'
    && state.plotControls.mode === 'bifurcation';
  const draggablePeriodLabels = overlayPeriodLabelsEnabled(plotSpec);
  const editableManualAnnotations = manualAnnotationsSupported(plotSpec) && state.plotControls.manualAnnotations.length > 0;
  // Box/lasso select only belongs on refinement overlays; heatmaps capture a
  // region via zoom (plotly_relayout, see configurePlotHandlers). Drop Plotly's
  // built-in PNG button (toImage) — the toolbar has a higher-resolution export —
  // and the compare-on-hover / spike-toggle buttons that clutter dense traces.
  return {
    responsive: true,
    displaylogo: false,
    scrollZoom: true,
    edits: (draggablePeriodLabels || editableManualAnnotations)
      ? { annotationPosition: true, annotationText: editableManualAnnotations }
      : {},
    modeBarButtonsToRemove: ['toImage', 'hoverCompareCartesian', 'toggleSpikelines'],
    modeBarButtonsToAdd: isRefinementSelect ? ['select2d', 'lasso2d'] : [],
  };
}

// Build the x/y axis layout objects: shared grid + crosshair spikelines, with
// per-plot-kind equal-aspect and user-controlled log scaling layered on top.
// Plot colors that must follow the OS light/dark preference (Plotly layout is
// built in JS, so these can't be pure CSS). Trace/heatmap palettes are
// saturated and read on both themes, so only chrome (font, grid, spikes) flips.
function prefersLightTheme(): boolean {
  return typeof window !== 'undefined' && !!window.matchMedia?.('(prefers-color-scheme: light)').matches;
}

function plotThemeColors() {
  return prefersLightTheme()
    ? { font: '#0f172a', grid: 'rgba(15, 23, 42, 0.12)', gridStrong: 'rgba(15, 23, 42, 0.2)', spike: 'rgba(15, 23, 42, 0.5)' }
    : { font: '#e2e8f0', grid: 'rgba(148, 163, 184, 0.10)', gridStrong: 'rgba(148, 163, 184, 0.18)', spike: 'rgba(148, 163, 184, 0.7)' };
}

function buildPlotAxes(plotSpec, xAxisTitle, yAxisTitle) {
  const theme = plotThemeColors();
  const spike = {
    showspikes: true,
    spikemode: 'across',
    spikethickness: 1,
    spikedash: 'dot',
    spikecolor: theme.spike,
  };
  const xaxis: Dictionary = { title: xAxisTitle, gridcolor: theme.grid, ...spike };
  const yaxis: Dictionary = { title: yAxisTitle, gridcolor: theme.grid, ...spike };

  // Log scaling is exposed only for cartesian plots (see updatePlotControlVisibility).
  if (plotSpec.kind !== 'heatmap' && plotSpec.kind !== 'spectrum') {
    if (state.plotControls.logX) xaxis.type = 'log';
    if (state.plotControls.logY) yaxis.type = 'log';
  }

  // Equal aspect so phase-space geometry and basin shapes aren't distorted by
  // the container aspect ratio.
  const equalAspect = plotSpec.kind === 'phase_portrait'
    || (plotSpec.kind === 'heatmap' && state.session?.analysisType === 'basins');
  if (equalAspect) {
    yaxis.scaleanchor = 'x';
    yaxis.scaleratio = 1;
  }

  return { xaxis, yaxis };
}

function renderRefinementSummary(snapshot, supportsRefinement = !!state.session?.supportsRefinement) {
  els.refinementSummary.hidden = !supportsRefinement;
  if (!supportsRefinement) {
    els.refinementSummary.innerHTML = '';
    return;
  }
  if (!snapshot?.refinementSummary?.length) {
    els.refinementSummary.innerHTML = '<div class="summary-item muted">No preview refinements yet.</div>';
    return;
  }
  const fallbackParam = activeRefinementParamLabel();
  els.refinementSummary.innerHTML = snapshot.refinementSummary.map((item) => {
    const mode = String(item.mode || 'refine');
    const factor = Number(item.factor);
    const factorLabel = Number.isFinite(factor) ? factor.toFixed(2) : 'n/a';
    const paramName = escapeHtml(String(item.paramName || fallbackParam));
    const rangeLabel = `${paramName} ∈ [${Number(item.fromParam).toFixed(4)}, ${Number(item.toParam).toFixed(4)}]`;
    if (mode === 'discover') {
      return `
        <div class="summary-item">
          <div><strong>P${item.period}</strong> · discovery factor ${factorLabel}</div>
          <div class="muted">${rangeLabel}</div>
          <div class="muted">Candidates ${item.candidateCount ?? 0} · added ${item.addedCount ?? 0} · skipped duplicates ${item.skippedDuplicates ?? 0}</div>
        </div>
      `;
    }
    const label = mode === 'extend' ? 'extension' : 'refinement';
    const pointsLabel = `${item.originalPoints ?? 0} → ${item.refinedPoints ?? 0} points`;
    const intervalCount = Number(item.intervalCount ?? 1);
    return `
      <div class="summary-item">
        <div><strong>P${item.period}</strong> · ${label} factor ${factorLabel}</div>
        <div class="muted">${rangeLabel}</div>
        <div class="muted">${pointsLabel}${intervalCount > 1 ? ` · intervals ${intervalCount}` : ''}</div>
      </div>
    `;
  }).join('');
}

/**
 * Apply a global marker-size change via Plotly.restyle on every trace at once.
 * Sliders fire `input` events on each drag tick; using restyle avoids a full
 * renderPlot rebuild per tick. Returns false when the plot isn't ready yet
 * (caller should fall back to renderPlot in that case).
 */
function applyMarkerSizeRestyle(): boolean {
  const plotDiv = els.plot as any;
  const data = plotDiv?.data || [];
  if (!data.length) return false;
  Plotly.restyle(plotDiv, { 'marker.size': state.plotControls.pointSize });
  state.lastRenderedPlot.traces.forEach((trace: any) => {
    if (trace?.marker) trace.marker.size = state.plotControls.pointSize;
  });
  void renderExportPreview();
  return true;
}

/**
 * Apply a global line-width change via Plotly.restyle. Respects the hovered
 * branch (kept at +1.4) by restyling its indices separately. Falls back to
 * renderPlot if the plot isn't ready.
 */
function applyLineWidthRestyle(): boolean {
  const plotDiv = els.plot as any;
  const data = plotDiv?.data || [];
  if (!data.length) return false;
  const base = state.plotControls.lineWidth;
  const boost = base + 1.4;
  const hovered = state.plotControls.hoveredBranchId;
  const baseIndices: number[] = [];
  const boostIndices: number[] = [];
  for (let i = 0; i < data.length; i++) {
    const branchId = (data[i] as any)._branchId;
    if (!branchId) continue;
    if (hovered && branchId === hovered) boostIndices.push(i);
    else baseIndices.push(i);
  }
  if (baseIndices.length > 0) Plotly.restyle(plotDiv, { 'line.width': base }, baseIndices);
  if (boostIndices.length > 0) Plotly.restyle(plotDiv, { 'line.width': boost }, boostIndices);
  state.lastRenderedPlot.traces.forEach((trace: any) => {
    if (!trace?.line) return;
    const branchId = trace._branchId;
    trace.line.width = hovered && branchId === hovered ? boost : base;
  });
  void renderExportPreview();
  return true;
}

/**
 * Apply the branch-hover line-width change without rebuilding the whole plot.
 * Each Plotly trace carries its source `_branchId`; we find the indices that
 * belong to the previously-hovered and newly-hovered branches and
 * Plotly.restyle just those — a single trace's line width changes from
 * ~baseline to baseline+1.4 instead of rebuilding all 80–200 traces from
 * scratch. Falls back to a no-op when the plot data isn't ready yet (e.g.
 * mid-render).
 */
function applyHoverRestyle(prevBranchId: string | null, newBranchId: string | null) {
  const plotDiv = els.plot as any;
  const data = plotDiv?.data || [];
  if (!data.length) return;
  const base = state.plotControls.lineWidth;
  const boost = base + 1.4;
  const revertIndices: number[] = [];
  const boostIndices: number[] = [];
  for (let i = 0; i < data.length; i++) {
    const branchId = (data[i] as any)._branchId;
    if (!branchId) continue;
    if (branchId === prevBranchId && branchId !== newBranchId) revertIndices.push(i);
    if (branchId === newBranchId && branchId !== prevBranchId) boostIndices.push(i);
  }
  if (revertIndices.length > 0) Plotly.restyle(plotDiv, { 'line.width': base }, revertIndices);
  if (boostIndices.length > 0) Plotly.restyle(plotDiv, { 'line.width': boost }, boostIndices);
}

let lastBranchTableFingerprint: string | null = null;

function branchTableFingerprint(snapshot): string {
  if (!snapshot?.branches?.length) return `empty:${state.session?.analysisType || ''}`;
  // Only fields that affect the rendered HTML go in here. JSON.stringify on a
  // small projection is cheap (sub-millisecond on tens of branches) and
  // bypasses the innerHTML rebuild + N event-listener rebind when nothing
  // visible has actually changed.
  return JSON.stringify({
    sid: snapshot.id,
    branches: snapshot.branches.map((b) => [
      b.id, b.period, b.source, b.pointCount, b.generation,
      b.familyId ?? null,
      b.stableCount ?? 0, b.unstableCount ?? 0, b.parentBranchId ?? null,
      (b.diagnostics?.warnings || []).join(';'),
      b.diagnostics?.intervals?.length ?? 0,
    ]),
    hidden: state.plotControls.hiddenBranchIds,
    isolated: state.plotControls.isolatedBranchId,
  });
}

function renderBranchTable(snapshot) {
  const fingerprint = branchTableFingerprint(snapshot);
  if (fingerprint === lastBranchTableFingerprint) return;
  lastBranchTableFingerprint = fingerprint;
  if (!snapshot?.branches?.length) {
    els.showAllBranchesBtn.disabled = true;
    els.hideAllBranchesBtn.disabled = true;
    els.releaseBranchIsolationBtn.disabled = true;
    els.branchTable.textContent = analysisCapabilitiesForType(state.session?.analysisType || '').producesBranches
      ? 'No branches yet.'
      : 'Branch/provenance view appears only for analyses that emit continuation branches.';
    els.branchTable.classList.add('muted');
    return;
  }
  const childMap = buildBranchChildMap(snapshot.branches || []);
  const hiddenCount = snapshot.branches.filter((branch) => !!state.plotControls.hiddenBranchIds?.[branch.id]).length;
  els.showAllBranchesBtn.disabled = hiddenCount === 0;
  els.hideAllBranchesBtn.disabled = hiddenCount === snapshot.branches.length;
  els.releaseBranchIsolationBtn.disabled = !state.plotControls.isolatedBranchId;
  els.branchTable.classList.remove('muted');
  els.branchTable.innerHTML = snapshot.branches.map((branch) => {
    const warnings = (branch.diagnostics?.warnings || []).filter((warning) => warning !== 'well resolved');
    const gapIntervals = branch.diagnostics?.intervals || [];
    const hidden = !!state.plotControls.hiddenBranchIds?.[branch.id];
    const isolated = state.plotControls.isolatedBranchId === branch.id;
    const family = branchFamilyIds(branch.id, snapshot);
    const familySize = family.length;
    const hasChildren = (childMap[branch.id] || []).length > 0;
    const allFamilyHidden = family.every((branchId) => !!state.plotControls.hiddenBranchIds?.[branchId]);
    return `
      <div class="branch-row${isolated ? ' branch-row-isolated' : ''}${hidden ? ' branch-row-hidden' : ''}" data-branch-id="${escapeHtml(branch.id || '')}">
        <div class="branch-row-actions">
          <label class="toggle-row compact branch-toggle">
            <input type="checkbox" class="branch-visibility-toggle" data-branch-id="${escapeHtml(branch.id || '')}" ${hidden ? '' : 'checked'} />
            <span>Show</span>
          </label>
          <button class="ghost branch-isolate-btn" type="button" data-branch-id="${escapeHtml(branch.id || '')}">${isolated ? 'Release' : 'Isolate'}</button>
          ${hasChildren ? `<button class="ghost branch-family-visibility-btn" type="button" data-branch-id="${escapeHtml(branch.id || '')}" data-hidden="${allFamilyHidden ? 'true' : 'false'}">${allFamilyHidden ? 'Show family' : 'Hide family'}</button>` : ''}
        </div>
        <div class="branch-chip">P${branch.period}</div>
        <div class="branch-source">${branch.source}</div>
        <div>
          <div><strong>${branch.pointCount}</strong> points · generation ${branch.generation}</div>
          <div class="muted">param ∈ [${branch.paramMin.toFixed(4)}, ${branch.paramMax.toFixed(4)}]</div>
          <div class="muted">x ∈ [${branch.xMin.toFixed(3)}, ${branch.xMax.toFixed(3)}]</div>
          <div class="muted">Stable/unstable: ${branch.stableCount ?? 0}/${branch.unstableCount ?? 0}</div>
          ${branch.familyLabel ? `<div class="muted">Attractor family: ${escapeHtml(branch.familyLabel)}${Number.isFinite(Number(branch.familyConfidence)) ? ` · confidence ${formatCompactNumber(Number(branch.familyConfidence), 3)}` : ''}</div>` : ''}
          ${branch.basinLabel ? `<div class="muted">Observed basin: ${escapeHtml(branch.basinLabel)}${Number.isFinite(Number(branch.basinConfidence)) ? ` · confidence ${formatCompactNumber(Number(branch.basinConfidence), 3)}` : ''}</div>` : ''}
          <div class="muted">Parent: ${branch.parentBranchId || 'none'}</div>
          ${familySize > 1 ? `<div class="muted">Family: ${familySize} branches including descendants</div>` : ''}
          ${gapIntervals.length ? `<div class="muted">Gap splits: ${gapIntervals.length} · max Δparam ${formatCompactNumber(branch.diagnostics?.maxGap ?? NaN, 4)}</div>` : ''}
          ${warnings.length ? `<div class="muted">Warnings: ${warnings.join(', ')}</div>` : '<div class="muted">Warnings: none</div>'}
        </div>
      </div>
    `;
  }).join('');

  els.branchTable.querySelectorAll<HTMLElement>('.branch-row').forEach((row) => {
    const highlight = () => {
      const branchId = row.dataset.branchId || null;
      // Skip the re-render when the hovered branch doesn't actually change.
      if (state.plotControls.hoveredBranchId === branchId) return;
      const prev = state.plotControls.hoveredBranchId;
      state.plotControls.hoveredBranchId = branchId;
      applyHoverRestyle(prev, branchId);
    };
    const unhighlight = () => {
      if (state.plotControls.hoveredBranchId === row.dataset.branchId) {
        const prev = state.plotControls.hoveredBranchId;
        state.plotControls.hoveredBranchId = null;
        applyHoverRestyle(prev, null);
      }
    };
    row.addEventListener('mouseenter', highlight);
    row.addEventListener('mouseleave', unhighlight);
    // Keyboard parity: focusing any control inside the row highlights its
    // branch the same way hovering does (focusin/out bubble, unlike focus/blur).
    row.addEventListener('focusin', highlight);
    row.addEventListener('focusout', (event) => {
      const relatedTarget = event.relatedTarget as Node | null;
      if (relatedTarget && row.contains(relatedTarget)) return;
      unhighlight();
    });
  });

  els.branchTable.querySelectorAll<HTMLButtonElement>('.branch-isolate-btn').forEach((button) => {
    button.addEventListener('click', () => {
      const branchId = button.dataset.branchId || null;
      state.plotControls.isolatedBranchId = state.plotControls.isolatedBranchId === branchId ? null : branchId;
      renderBranchTable(snapshot);
      renderPlot();
    });
  });

  els.branchTable.querySelectorAll<HTMLInputElement>('.branch-visibility-toggle').forEach((toggle) => {
    toggle.addEventListener('change', () => {
      const branchId = toggle.dataset.branchId;
      if (!branchId) return;
      setBranchesHidden([branchId], !toggle.checked);
      renderBranchTable(snapshot);
      renderPlot();
    });
  });

  els.branchTable.querySelectorAll<HTMLButtonElement>('.branch-family-visibility-btn').forEach((button) => {
    button.addEventListener('click', () => {
      const branchId = button.dataset.branchId;
      if (!branchId) return;
      setBranchesHidden(branchFamilyIds(branchId, snapshot), button.dataset.hidden !== 'true');
      renderBranchTable(snapshot);
      renderPlot();
    });
  });
}

function renderHistory(session) {
  if (!session?.history?.length) {
    els.historyList.innerHTML = '<div class="summary-item muted">No history snapshots yet.</div>';
    return;
  }
  els.historyList.innerHTML = session.history.map((item) => `
    <div class="summary-item">
      <div><strong>${item.label}</strong></div>
      <div class="muted">${item.createdAt}</div>
      <div class="muted">${item.branchCount} branches</div>
      <button class="ghost restore-history-btn" type="button" data-snapshot-id="${item.id}">Restore</button>
    </div>
  `).join('');
  els.historyList.querySelectorAll<HTMLButtonElement>('.restore-history-btn').forEach((button) => {
    button.addEventListener('click', async () => {
      const stopPendingLog = beginPendingActivity('Started restoring a history snapshot.', 'Snapshot restore still running');
      try {
        setBusy(true, 'Restoring snapshot…');
        const data = await api(`/api/runs/${state.session.id}/restore`, {
          method: 'POST',
          body: JSON.stringify({ snapshotId: button.dataset.snapshotId }),
        });
        syncFormToSession(data.session);
        renderSession(data.session);
        markFormPristine();
        addLog('Snapshot restored.', 'success');
      } catch (error) {
        setStatus('Error', 'error');
        addLog(error.message, 'error');
      } finally {
        stopPendingLog();
        if (state.busy) setBusy(false);
      }
    });
  });
}

function renderSnapshotMeta() {
  if (!state.session) {
    els.snapshotMeta.textContent = 'No active session.';
    return;
  }
  const active = state.session.previewSnapshot || state.session.currentSnapshot;
  const atlasMeta = state.session.analysisType === 'atlas'
    ? `
    <div class="muted">Atlas windows: ${state.session.atlasWindowCount ?? 0}</div>
    <div class="muted">Atlas gaps: ${state.session.atlasGapCount ?? 0}</div>
    <div class="muted">Atlas covered windows: ${state.session.atlasCoverageSummary?.covered ?? 0}</div>`
    : '';
  els.snapshotMeta.innerHTML = `
    <div><strong>${state.session.systemLabel}</strong></div>
    <div class="muted">Analysis: ${state.session.analysisType}</div>
    <div class="muted">Current: ${state.session.currentSnapshot ? state.session.currentSnapshot.label : 'none'}</div>
    <div class="muted">Preview: ${state.session.previewSnapshot ? state.session.previewSnapshot.label : 'none'}</div>
    <div class="muted">History entries: ${state.session.historyLength}</div>
    <div class="muted">Saved file: ${state.session.savedFile || 'not saved yet'}</div>
    <div class="muted">Run log: ${state.session.logFile || 'n/a'}</div>
    <div class="muted">Stored result: ${state.session.resultFile || 'n/a'}</div>
    <div class="muted">Cache reuse: ${state.session.cacheHit ? 'hit' : 'fresh compute'}</div>
    <div class="muted">Execution time: ${Number.isFinite(state.session.analysisRuntimeMs) && state.session.analysisRuntimeMs > 0 ? formatDurationSummary(state.session.analysisRuntimeMs) : 'n/a'}</div>
    <div class="muted">Threaded execution: ${state.session.runConfig?.threaded ? 'enabled' : 'disabled'}</div>
    <div class="muted">Periods: ${(state.session.periods || []).join(', ') || 'n/a'}</div>
    <div class="muted">Branches/results shown: ${active?.branches?.length ?? 0}</div>
    ${atlasMeta}
  `;
}

function renderAtlasInsights(session) {
  const section = document.getElementById('atlasInsightsSection');
  if (!section) return;
  if (!session || session.analysisType !== 'atlas' || session.plot?.kind !== 'overlay' || !session.plot.atlas) {
    section.hidden = true;
    els.atlasCoverageSummary.innerHTML = 'Run an atlas analysis to inspect recovered windows and unresolved gaps.';
    els.atlasWindowsTable.innerHTML = '<div class="summary-item muted">No atlas windows yet.</div>';
    els.atlasGapsTable.innerHTML = '<div class="summary-item muted">No atlas gaps yet.</div>';
    return;
  }

  section.hidden = false;
  const coverage = session.plot.atlas.coverageSummary || session.atlasCoverageSummary || {};
  const windows = session.plot.atlas.windows || [];
  const gaps = session.plot.atlas.gaps || [];
  const unresolvedWindows = windows.filter((window) => window.status !== 'recovered');
  const manualFollowUpMessage = unresolvedWindows.length
    ? gaps.length
      ? 'Use “Select interval” on any window or gap below to move it directly into the refinement panel for a manual pass.'
      : `${unresolvedWindows.length} atlas window${unresolvedWindows.length === 1 ? '' : 's'} remain non-recovered, but there are no retryable atlas gaps left. Use “Select interval” on a failed or partial window below to continue manually.`
    : 'Atlas recovered all tracked windows. You can still use “Select interval” below for targeted manual cleanup or denser continuation.';
  els.atlasCoverageSummary.innerHTML = `
    <div class="atlas-summary-grid">
      <div class="atlas-stat"><span class="atlas-stat-value">${coverage.covered ?? 0}</span><span class="atlas-stat-label">Covered windows</span></div>
      <div class="atlas-stat"><span class="atlas-stat-value">${coverage.partial ?? 0}</span><span class="atlas-stat-label">Partial windows</span></div>
      <div class="atlas-stat"><span class="atlas-stat-value">${coverage.unresolved ?? 0}</span><span class="atlas-stat-label">Unresolved windows</span></div>
      <div class="atlas-stat"><span class="atlas-stat-value">${coverage.windowCount ?? windows.length}</span><span class="atlas-stat-label">Total windows</span></div>
      <div class="atlas-stat"><span class="atlas-stat-value">${coverage.branchCount ?? 0}</span><span class="atlas-stat-label">Recovered branches</span></div>
      <div class="atlas-stat"><span class="atlas-stat-value">${gaps.length}</span><span class="atlas-stat-label">Outstanding gaps</span></div>
    </div>
    <div class="atlas-note-banner${unresolvedWindows.length ? ' warning' : ''}">${escapeHtml(manualFollowUpMessage)}</div>
  `;

  els.atlasWindowsTable.innerHTML = windows.length ? windows.map((window) => `
    <div class="summary-item">
      <div><strong>P${window.period}</strong> · [${formatCompactNumber(window.paramMin)}, ${formatCompactNumber(window.paramMax)}]</div>
      <div class="muted">Status: ${window.status} · support ${window.support} · confidence ${formatCompactNumber(window.confidence, 3)}</div>
      <div class="atlas-action-row">
        <div class="atlas-row-meta">
          <span class="atlas-chip ${window.status === 'recovered' ? 'success' : window.status === 'partial' ? 'warning' : ''}">${window.status}</span>
          <span class="atlas-chip">${window.classification || 'periodic'}</span>
        </div>
        <button class="ghost atlas-select-btn" type="button" data-atlas-kind="window" data-x-min="${window.paramMin}" data-x-max="${window.paramMax}" data-atlas-label="P${window.period} window">Select interval</button>
      </div>
    </div>
  `).join('') : '<div class="summary-item muted">No atlas windows returned.</div>';

  els.atlasGapsTable.innerHTML = gaps.length ? gaps.map((gap) => `
    <div class="summary-item">
      <div><strong>P${gap.period}</strong> · [${formatCompactNumber(gap.paramMin)}, ${formatCompactNumber(gap.paramMax)}]</div>
      <div class="muted">Reason: ${gap.reason} · confidence ${formatCompactNumber(gap.confidence, 3)} · depth ${gap.depth}</div>
      <div class="atlas-action-row">
        <div class="atlas-row-meta">
          <span class="atlas-chip error">${gap.reason}</span>
          <span class="atlas-chip ${gap.retryable ? 'warning' : ''}">${gap.retryable ? 'retryable' : 'final'}</span>
        </div>
        <button class="ghost atlas-select-btn" type="button" data-atlas-kind="gap" data-x-min="${gap.paramMin}" data-x-max="${gap.paramMax}" data-atlas-label="P${gap.period} gap">Select interval</button>
      </div>
    </div>
  `).join('') : '<div class="summary-item muted">No unresolved atlas gaps.</div>';

  Array.from(document.querySelectorAll<HTMLButtonElement>('.atlas-select-btn')).forEach((button) => {
    button.addEventListener('click', () => {
      const xMin = Number(button.dataset.xMin);
      const xMax = Number(button.dataset.xMax);
      if (!Number.isFinite(xMin) || !Number.isFinite(xMax)) return;
      els.selectionMode.value = 'manual';
      setSelection({ xMin: Math.min(xMin, xMax), xMax: Math.max(xMin, xMax), yMin: -Infinity, yMax: Infinity }, `${button.dataset.atlasLabel || 'atlas interval'} selection`);
    });
  });
}

function syncDiscoveryControl(session, previousSession) {
  if (!session) return;
  const hasPrior = !!session.hasPriorDiscovery;
  const label = els.discoverMissingPeriods.parentElement?.querySelector('span');
  if (label) {
    label.textContent = hasPrior ? 'Re-run period discovery' : 'Find missing periods / branches';
  }
  const idChanged = previousSession?.id !== session.id;
  const priorChanged = !!previousSession?.hasPriorDiscovery !== hasPrior;
  if (idChanged || priorChanged) {
    els.discoverMissingPeriods.checked = !hasPrior;
  }
}

function renderSession(session) {
  if (session?.id) {
    state.sessionArchive[sessionArchiveKey(session)] = session;
    // Prune remembered views to sessions still reachable (archived + current),
    // so plotViews can't grow without bound across many runs.
    const liveIds = new Set<string>(
      Object.values(state.sessionArchive).map((entry) => entry.id).filter(Boolean) as string[],
    );
    liveIds.add(session.id);
    Object.keys(state.plotViews).forEach((id) => {
      if (!liveIds.has(id)) delete state.plotViews[id];
    });
  }
  if (!state.session || state.session.id !== session?.id || state.session.analysisType !== session?.analysisType) {
    resetPlotControlState();
    if (session?.analysisType === 'phase_portrait') {
      state.plotControls.mode = 'phase';
    } else if (session?.analysisType === 'lyapunov_field') {
      state.plotControls.heatmapView = 'lyapunov';
    }
  }
  syncDiscoveryControl(session, state.session);
  state.session = session;
  if (session?.uiState?.plotControls) {
    state.plotControls = normalizedPlotControlState(session.uiState.plotControls);
  }
  syncBranchVisibilityState(session);
  updatePlotControlVisibility(session);
  configurePlotPropertySelectors(session);
  updateOverlayReferenceOptions();
  updateSessionActionVisibility(session);
  renderPeriodFilters(session.periods || [], session?.uiState?.selectedPeriods || session.periods || []);
  renderPlotFilterChips(session);
  syncHeatmapZoomFromView(session);
  renderSliceControls(session);
  renderSnapshotMeta();
  renderAtlasInsights(session);
  renderBranchTable(session.previewSnapshot || session.currentSnapshot);
  renderRefinementSummary(session.previewSnapshot || { refinementSummary: [] }, session.supportsRefinement);
  renderHistory(session);
  renderPlot();
  // The plot surface now fills its grid track (height:100%) rather than a fixed
  // height, so on the first render after a load/run Plotly may have sized to a
  // not-yet-settled container. Resize once layout settles so it fills the track.
  schedulePlotResize();
  syncCloudLodControl();
  refreshSelectionSummary();
  els.applyPreviewBtn.dataset.locked = session.previewSnapshot ? 'false' : 'true';
  els.discardPreviewBtn.dataset.locked = session.previewSnapshot ? 'false' : 'true';
  els.previewRefineBtn.dataset.locked = session.supportsRefinement ? 'false' : 'true';
  els.comparePreviewToggle.disabled = !session.supportsRefinement;
  syncExecutionBadgeFromSession(session);
  markFormPristine();
  setBusy(false);
}

function clearActiveSession() {
  state.session = null;
  state.selection = null;
  clearHeatmapZoom();
  state.slice = null;
  state.pendingDerivedFrom = null;
  state.plotViews = {};
  setVisibility('sliceSection', false);
  els.sliceBackToMapChip.hidden = true;
  els.sliceForwardChip.hidden = true;
  refreshSelectionSummary();
  resetPlotControlState();
  updatePlotControlVisibility(null);
  configurePlotPropertySelectors(null);
  renderPeriodFilters([]);
  renderPlotFilterChips(null);
  updateOverlayReferenceOptions();
  updateSessionActionVisibility(null);
  renderSnapshotMeta();
  renderAtlasInsights(null);
  renderBranchTable(null);
  renderRefinementSummary(null, false);
  renderHistory(null);
  renderPlot();
  els.comparePreviewToggle.checked = false;
  els.comparePreviewToggle.disabled = true;
  els.applyPreviewBtn.dataset.locked = 'true';
  els.discardPreviewBtn.dataset.locked = 'true';
  els.previewRefineBtn.dataset.locked = 'true';
  syncExecutionBadgeFromSession(null);
  setStatus('Idle');
  addLog('Cleared the active plot/session view.', 'success');
}

function clearSelection() {
  if (!state.selection) {
    refreshSelectionSummary();
    return;
  }
  setSelection(null, 'selection clear');
}

// Record the current axis ranges (or clear them on autorange/double-click) for
// the active session, so renderPlot can restore the view after a re-render or
// when switching back to this session. Keyed by session id.
function captureViewRange(event) {
  const id = state.session?.id;
  if (!id || !event) return;
  const evt = event as Dictionary;
  if (evt.autosize) return;
  // plotly_relayout fires for many interactions (hover, legend, drag ticks).
  // Only the events that actually change axis ranges concern us.
  const touchesAxes = 'xaxis.range[0]' in evt || 'yaxis.range[0]' in evt
    || 'xaxis.autorange' in evt || 'yaxis.autorange' in evt;
  if (!touchesAxes) return;
  const view = state.plotViews[id] || {};
  const xMin = Number(evt['xaxis.range[0]']);
  const xMax = Number(evt['xaxis.range[1]']);
  const yMin = Number(evt['yaxis.range[0]']);
  const yMax = Number(evt['yaxis.range[1]']);
  if (evt['xaxis.autorange']) delete view.x;
  else if (Number.isFinite(xMin) && Number.isFinite(xMax)) view.x = [xMin, xMax];
  if (evt['yaxis.autorange']) delete view.y;
  else if (Number.isFinite(yMin) && Number.isFinite(yMax)) view.y = [yMin, yMax];
  if (view.x || view.y) state.plotViews[id] = view;
  else delete state.plotViews[id];
}

// Reconcile the ephemeral heatmap-zoom box (used by "re-run at zoomed range"
// and the slice "capture current zoom" toggle) with the remembered per-session
// view, so those affordances work after a round-trip back to a zoomed map
// instead of only right after a live zoom.
function syncHeatmapZoomFromView(session) {
  const isHeatmap = session?.plot?.kind === 'heatmap'
    && ['basins', 'bifurcation_map', 'lyapunov_field'].includes(session?.analysisType || '');
  const view = isHeatmap && session?.id ? state.plotViews[session.id] : null;
  if (view?.x && view?.y) {
    state.heatmapZoom = { xMin: view.x[0], xMax: view.x[1], yMin: view.y[0], yMax: view.y[1] };
    els.heatmapZoomRerunBtn.hidden = false;
  } else {
    state.heatmapZoom = null;
    els.heatmapZoomRerunBtn.hidden = true;
  }
}

function clearHeatmapZoom() {
  state.heatmapZoom = null;
  if (els.heatmapZoomRerunBtn) els.heatmapZoomRerunBtn.hidden = true;
  // Disable + uncheck the slice "use current zoom" toggle (no-op for non-map
  // sessions: refreshSliceControls early-returns without a map slice context).
  refreshSliceControls();
}

// Apply the captured heatmap zoom box to the grid-bound inputs for the active
// heatmap analysis, then re-run so the grid is recomputed at full resolution
// over just that region. Basins: x→IC grid X, y→IC grid Y. 2D map: x→param A,
// y→param B (axis orientation matches the rendered heatmap).
function rerunHeatmapZoom() {
  const zoom = state.heatmapZoom;
  if (!zoom) return;
  const assignments = heatmapZoomAssignments(state.session?.analysisType, zoom);
  if (!assignments.length) {
    return;
  }
  assignments.forEach(({ fieldId, value }) => setInputValue((els as Dictionary)[fieldId], value));
  clearHeatmapZoom();
  addLog('Re-running over the zoomed parameter region…');
  runAnalysis();
}

// ── 2D map → 1D slice drill-down ───────────────────────────────────

function currentMapSliceContext(): MapSliceContext | null {
  if (state.session?.analysisType !== 'bifurcation_map') return null;
  return mapSliceContext(state.session.runConfig);
}

function currentSliceOrientation(): SliceOrientation {
  return els.sliceOrientation.value === 'sweepB' ? 'sweepB' : 'sweepA';
}

// Snapshot the swept interval at slice-definition time: the current zoom range
// when "use current zoom" is on and a zoom exists, otherwise the full swept
// axis. Stored on state.slice so it persists even after the user zooms back
// out (the interval markers must stay put regardless of the live view).
function computeSliceInterval(orientation: SliceOrientation): { min: number; max: number } {
  const ctx = currentMapSliceContext();
  const sweepA = orientation === 'sweepA';
  let min = ctx ? (sweepA ? ctx.mapAMin : ctx.mapBMin) : 0;
  let max = ctx ? (sweepA ? ctx.mapAMax : ctx.mapBMax) : 1;
  if (els.sliceUseZoom.checked && state.heatmapZoom) {
    min = sweepA ? state.heatmapZoom.xMin : state.heatmapZoom.yMin;
    max = sweepA ? state.heatmapZoom.xMax : state.heatmapZoom.yMax;
  }
  return { min: Math.min(min, max), max: Math.max(min, max) };
}

// Re-snapshot the stored interval for the current orientation (called when the
// slice is (re)defined or the zoom toggle changes).
function resnapSliceInterval() {
  if (!state.slice) return;
  state.slice.sweptRange = computeSliceInterval(state.slice.orientation);
}

// The stored swept interval of the current slice — null until one is chosen.
function currentSliceSweptInterval(): { min: number; max: number } | null {
  return state.slice?.sweptRange || null;
}

// Guide for the chosen slice on the map: a faint dashed full-span line at the
// held value for context, plus a bright solid segment over the *swept interval*
// so the selected interval stays visible even when zoomed out.
function sliceGuideShape(): Dictionary[] {
  if (!state.slice || state.slice.fixedValue === null) return [];
  if (state.session?.analysisType !== 'bifurcation_map') return [];
  const interval = currentSliceSweptInterval();
  if (!interval) return [];
  const v = state.slice.fixedValue;
  const bright = { color: 'rgba(248, 250, 252, 0.95)', width: 2.5 };
  const faint = { color: 'rgba(248, 250, 252, 0.35)', width: 1, dash: 'dash' };
  return state.slice.orientation === 'sweepA'
    ? [
      { type: 'line', xref: 'paper', x0: 0, x1: 1, yref: 'y', y0: v, y1: v, line: faint },
      { type: 'line', xref: 'x', x0: interval.min, x1: interval.max, yref: 'y', y0: v, y1: v, line: bright },
    ]
    : [
      { type: 'line', yref: 'paper', y0: 0, y1: 1, xref: 'x', x0: v, x1: v, line: faint },
      { type: 'line', yref: 'y', y0: interval.min, y1: interval.max, xref: 'x', x0: v, x1: v, line: bright },
    ];
}

// End-cap markers delimiting the swept interval on the guide line, so the
// selected interval is legible at any zoom level.
function sliceEndpointTrace(): Dictionary | null {
  if (!state.slice || state.slice.fixedValue === null) return null;
  if (state.session?.analysisType !== 'bifurcation_map') return null;
  const interval = currentSliceSweptInterval();
  if (!interval) return null;
  const v = state.slice.fixedValue;
  const sweepA = state.slice.orientation === 'sweepA';
  return {
    type: 'scattergl',
    mode: 'markers',
    x: sweepA ? [interval.min, interval.max] : [v, v],
    y: sweepA ? [v, v] : [interval.min, interval.max],
    marker: {
      symbol: sweepA ? 'line-ns-open' : 'line-ew-open',
      size: 16,
      color: '#f8fafc',
      line: { width: 2.5, color: '#f8fafc' },
    },
    hovertemplate: 'slice end · %{x:.4g}, %{y:.4g}<extra></extra>',
    showlegend: false,
  };
}

function setSliceLocus(clickX: number, clickY: number) {
  const orientation = currentSliceOrientation();
  const fixedValue = fixedValueFromClick(orientation, clickX, clickY);
  state.slice = { orientation, fixedValue, clickX, clickY, sweptRange: computeSliceInterval(orientation) };
  els.sliceFixedValue.value = String(fixedValue);
  refreshSliceControls();
  renderPlot();
}

function refreshSliceControls() {
  const ctx = currentMapSliceContext();
  if (!ctx || !state.slice) return;
  const orientation = state.slice.orientation;
  const sweepA = orientation === 'sweepA';
  const sweptParam = sweepA ? ctx.mapAParam : ctx.mapBParam;
  const fixedParam = sweepA ? ctx.mapBParam : ctx.mapAParam;
  els.sliceFixedLabel.textContent = `Hold ${plotPropertyLabel(fixedParam)} =`;

  const hasFixed = state.slice.fixedValue !== null && Number.isFinite(state.slice.fixedValue);
  const hasTarget = !!els.sliceTarget.value;
  // The "capture current zoom" toggle only makes sense when a zoom box exists.
  // The chosen interval is snapshotted into state.slice (so it persists when
  // the user later zooms out), hence we never wipe it here.
  els.sliceUseZoom.disabled = !state.heatmapZoom;
  const interval = state.slice.sweptRange || (sweepA ? { min: ctx.mapAMin, max: ctx.mapAMax } : { min: ctx.mapBMin, max: ctx.mapBMax });
  const sweptMin = interval.min;
  const sweptMax = interval.max;
  let summary: string;
  if (!hasTarget) {
    summary = 'No 1D analysis targets are available for this system.';
  } else if (hasFixed) {
    summary = `Sweep ${plotPropertyLabel(sweptParam)} ∈ [${sweptMin.toPrecision(4)}, ${sweptMax.toPrecision(4)}] at ${plotPropertyLabel(fixedParam)} = ${Number(state.slice.fixedValue).toPrecision(4)}.`;
    const { periods, maxPeriod } = currentSlicePeriodInfo();
    if (periods.length) {
      summary += ` Detected periods on this cut: ${periods.join(', ')} (max ${maxPeriod}) — carried into the run.`;
    }
  } else {
    summary = 'Click the map (or type a value) to choose a slice.';
  }
  els.sliceRangeSummary.textContent = summary;

  const extrapolated = hasFixed && isFixedValueExtrapolated(ctx, orientation, Number(state.slice.fixedValue));
  if (extrapolated) {
    const [lo, hi] = fixedParamRange(ctx, orientation);
    els.sliceExtrapolationNote.textContent = `Value is outside the mapped ${plotPropertyLabel(fixedParam)} range [${lo.toPrecision(4)}, ${hi.toPrecision(4)}] — the slice will extrapolate beyond the map.`;
    els.sliceExtrapolationNote.hidden = false;
  } else {
    els.sliceExtrapolationNote.hidden = true;
  }

  const ready = hasFixed && hasTarget && !state.busy;
  els.sliceStageBtn.disabled = !ready;
  els.sliceQuickRunBtn.disabled = !ready;
}

// Resolve the chosen slice target, validated against the source system's
// supported analyses — so a stale/tampered DOM value can't stage an analysis
// the system doesn't support. Null when there is no valid selection.
function selectedSliceTarget(): SliceTarget | null {
  const value = els.sliceTarget.value;
  if (!value) return null;
  const systemSpec = state.systems.find((item) => item.id === state.session?.systemKey);
  const allowed = sliceTargetsForSystem(systemSpec?.supportedAnalyses);
  return allowed.includes(value as SliceTarget) ? (value as SliceTarget) : null;
}

function currentSliceSpec() {
  const ctx = currentMapSliceContext();
  if (!ctx || !state.slice || state.slice.fixedValue === null) return null;
  const sweptRange = state.slice.sweptRange || undefined;
  return { ctx, spec: buildSliceSpec(ctx, state.slice.orientation, Number(state.slice.fixedValue), sweptRange) };
}

// Periods present along the current slice of the map's periodicity grid, over
// the slice's stored swept interval (same range used to build the run config).
function currentSlicePeriodInfo(): SlicePeriodInfo {
  const plot = state.session?.plot;
  if (!state.slice || state.slice.fixedValue === null || plot?.kind !== 'heatmap') {
    return { periods: [], maxPeriod: 0 };
  }
  return extractSlicePeriods(
    { x: plot.x, y: plot.y, z: plot.z },
    state.slice.orientation,
    Number(state.slice.fixedValue),
    state.slice.sweptRange || undefined,
  );
}

// Build the derived 1D run config + provenance for the chosen target. Periods
// read from the slice are threaded in so continuation seeding, atlas max
// period, and brute-force resolution need no manual setup.
function buildSliceDerived(target: SliceTarget) {
  const sliced = currentSliceSpec();
  if (!sliced) return null;
  const spec = currentSystemSpec();
  const targetDefaults = spec?.analysisDefaults || {};
  const periodInfo = currentSlicePeriodInfo();
  const runConfig = buildSliceRunConfig(sliced.ctx, sliced.spec, targetDefaults, { periodInfo, target });
  const derivedFrom = {
    sourceMapSessionId: state.session?.id,
    sourceMapArchiveKey: state.session ? sessionArchiveKey(state.session) : null,
    sweptParam: sliced.spec.sweptParam,
    fixedParam: sliced.spec.fixedParam,
    fixedValue: sliced.spec.fixedValue,
    sweptRange: [sliced.spec.sweptMin, sliced.spec.sweptMax],
    periods: periodInfo.periods,
    maxPeriod: periodInfo.maxPeriod,
    targetAnalysis: target,
  };
  return { runConfig, derivedFrom };
}

// Stage the slice into the existing left-panel form (no modal): switch the
// analysis type and populate the form via applySystemDefaults — exactly how
// presets/loadSession populate it — so the user can edit solver / PALC / atlas
// options against the still-plotted map, then click Run. Returns the derived
// provenance so a caller (quick-run) can stamp the upcoming session.
function stageSliceIntoForm(target: SliceTarget) {
  const derived = buildSliceDerived(target);
  if (!derived) return null;
  const spec = currentSystemSpec();
  if (!spec) return null;
  runProgrammaticFormUpdate(() => {
    els.analysisType.value = target;
    updateAnalysisTooltip();
    updateAnalysisVisibility();
    updateSessionActionVisibility(state.session);
    applySystemDefaults(spec, { runConfig: derived.runConfig });
  });
  notePresetApplied(null);
  state.pendingDerivedFrom = derived.derivedFrom;
  setFormDirty(true);
  return derived;
}

function stageSlice() {
  const target = selectedSliceTarget();
  if (!target) {
    addLog('No supported 1D slice target for this system.', 'error');
    return;
  }
  const derived = stageSliceIntoForm(target);
  if (!derived) {
    addLog('Choose a slice on the map first.', 'error');
    return;
  }
  addLog(`Staged ${sliceTargetLabel(target)} slice: sweep ${plotPropertyLabel(String(derived.derivedFrom.sweptParam))} at ${plotPropertyLabel(String(derived.derivedFrom.fixedParam))} = ${Number(derived.derivedFrom.fixedValue).toPrecision(4)}. Adjust options on the left, then Run.`, 'success');
}

function quickRunSlice() {
  const target = selectedSliceTarget();
  if (!target) {
    addLog('No supported 1D slice target for this system.', 'error');
    return;
  }
  if (!stageSliceIntoForm(target)) {
    addLog('Choose a slice on the map first.', 'error');
    return;
  }
  runAnalysis();
}

function renderSliceControls(session) {
  const supportsSlice = analysisCapabilitiesForType(session?.analysisType || '').supportsSlice === true;
  const isSliceHeatmap = session?.plot?.kind === 'heatmap' && supportsSlice;
  setVisibility('sliceSection', isSliceHeatmap);

  // Provenance chips: "back to map" on a derived 1D result, "forward" on a map
  // that has already produced a slice. Both round-trip through the archive.
  const derivedFrom = session?.uiState?.derivedFrom as Dictionary | undefined;
  const backKey = derivedFrom?.sourceMapArchiveKey as string | undefined;
  const canBack = !!backKey && !!state.sessionArchive[backKey];
  els.sliceBackToMapChip.hidden = !canBack;
  if (canBack) {
    els.sliceBackToMapChip.textContent = `◀ 2D map · ${plotPropertyLabel(String(derivedFrom?.fixedParam))} = ${Number(derivedFrom?.fixedValue).toPrecision(4)}`;
    state.sliceReturnKey = backKey || null;
  } else {
    // Don't leave a stale target behind once the chip is hidden.
    state.sliceReturnKey = null;
  }
  const forwardAvailable = isSliceHeatmap && !!state.sliceForwardKey && !!state.sessionArchive[state.sliceForwardKey];
  els.sliceForwardChip.hidden = !forwardAvailable;
  if (!forwardAvailable) state.sliceForwardKey = null;

  if (!isSliceHeatmap) return;

  const ctx = mapSliceContext(session.runConfig);
  const aLabel = plotPropertyLabel(ctx.mapAParam);
  const bLabel = plotPropertyLabel(ctx.mapBParam);
  els.sliceOrientation.innerHTML = [
    `<option value="sweepA">Sweep ${escapeHtml(aLabel)} (hold ${escapeHtml(bLabel)})</option>`,
    `<option value="sweepB">Sweep ${escapeHtml(bLabel)} (hold ${escapeHtml(aLabel)})</option>`,
  ].join('');

  const systemSpec = state.systems.find((item) => item.id === session.systemKey);
  const targets = sliceTargetsForSystem(systemSpec?.supportedAnalyses);
  els.sliceTarget.innerHTML = targets
    .map((target) => `<option value="${target}">${escapeHtml(sliceTargetLabel(target))}</option>`)
    .join('');
  els.sliceTarget.disabled = targets.length === 0;

  // Only reset the in-progress slice when this is a *different* map session.
  // Re-rendering the same map (refresh, save, or returning to it from a 1D
  // result) must preserve the chosen locus and its guide line — otherwise the
  // round-trip would silently wipe the user's selection.
  if (!state.slice || state.sliceSessionId !== session.id) {
    state.slice = { orientation: 'sweepA', fixedValue: null, clickX: null, clickY: null, sweptRange: null };
    state.sliceSessionId = session.id || null;
    els.sliceOrientation.value = 'sweepA';
    els.sliceFixedValue.value = '';
    els.sliceUseZoom.checked = false;
  } else {
    // Reflect the preserved slice back into the inputs.
    els.sliceOrientation.value = state.slice.orientation;
    els.sliceFixedValue.value = state.slice.fixedValue !== null ? String(state.slice.fixedValue) : '';
  }
  refreshSliceControls();
}

function returnToSourceMap() {
  const key = state.sliceReturnKey;
  const mapSession = key ? state.sessionArchive[key] : null;
  if (!mapSession) return;
  // Remember where to jump forward to before we leave the 1D result.
  state.sliceForwardKey = state.session ? sessionArchiveKey(state.session) : null;
  syncFormToSession(mapSession);
  renderSession(mapSession);
  addLog('Returned to the source 2D map.');
}

function jumpToForwardSlice() {
  const key = state.sliceForwardKey;
  const sliceSession = key ? state.sessionArchive[key] : null;
  if (!sliceSession) return;
  syncFormToSession(sliceSession);
  renderSession(sliceSession);
  addLog('Jumped to the last 1D slice.');
}

// Stage a different analysis into the left-panel form from the current session's
// parameters (no run): switch the analysis type and populate the form the same
// way presets do, leaving the current plot visible so the user can review/adjust
// the new analysis's options and then click Run.
function stageDerivedAnalysis(target, runConfig: Dictionary, logMsg: string) {
  const spec = currentSystemSpec();
  if (!spec) return;
  runProgrammaticFormUpdate(() => {
    els.analysisType.value = target;
    updateAnalysisTooltip();
    updateAnalysisVisibility();
    updateSessionActionVisibility(state.session);
    applySystemDefaults(spec, { runConfig });
  });
  notePresetApplied(null);
  state.pendingDerivedFrom = null;
  setFormDirty(true);
  addLog(logMsg, 'success');
}

// P3.6 — carry a continuation session's swept interval + periods into an atlas
// run, so the user can reconnoitre the same range without re-entering bounds.
function promoteToAtlas() {
  const session = state.session;
  if (session?.analysisType !== 'continuation') return;
  const rc = (session.runConfig || {}) as Dictionary;
  stageDerivedAnalysis('atlas', {
    analysisParams: rc.analysisParams,
    bifurcationParam: rc.bifurcationParam,
    linkedBifurcationParams: rc.linkedBifurcationParams,
    paramMin: rc.paramMin,
    paramMax: rc.paramMax,
    periods: rc.periods,
  }, 'Promoted continuation settings to an atlas run — adjust atlas options on the left, then Run.');
}

// P3.8 — from a phase portrait, set up a skeleton search at the same parameter
// point (the system's bifurcation parameter held at its phase-portrait value).
function skeletonFromPhase() {
  const session = state.session;
  if (session?.analysisType !== 'phase_portrait') return;
  const rc = (session.runConfig || {}) as Dictionary;
  const params = (rc.analysisParams || {}) as Record<string, unknown>;
  const spec = currentSystemSpec();
  const seed = resolvePhasePortraitSkeletonSeed(spec?.analysisDefaults?.bifurcationParam, params);
  if (!seed) {
    addLog('Cannot stage a skeleton search from this phase portrait because it has no finite pinned analysis parameter value.', 'error');
    return;
  }
  stageDerivedAnalysis('skeleton', {
    analysisParams: params,
    bifurcationParam: seed.bifurcationParam,
    skeletonParam: seed.fixedValue,
    periods: [1],
  }, `Set up a skeleton search at ${plotPropertyLabel(seed.bifurcationParam)} = ${formatCompactNumber(seed.fixedValue)} — adjust periods/tolerances on the left, then Run.`);
}

function applyManualSelection() {
  const xMin = Number(els.manualXMin.value);
  const xMax = Number(els.manualXMax.value);
  if (!Number.isFinite(xMin) || !Number.isFinite(xMax) || xMin === xMax) {
    addLog('Provide a valid manual x interval.', 'error');
    return;
  }
  const yMin = els.manualYMin.value ? Number(els.manualYMin.value) : -Infinity;
  const yMax = els.manualYMax.value ? Number(els.manualYMax.value) : Infinity;
  setSelection({ xMin: Math.min(xMin, xMax), xMax: Math.max(xMin, xMax), yMin: Math.min(yMin, yMax), yMax: Math.max(yMin, yMax) }, 'manual selection');
}

async function runAnalysis() {
  clearRunError();
  const validationIssues = syncRunValidation();
  if (validationIssues.length) {
    const message = validationIssues[0].message;
    validationIssues[0].control.reportValidity?.();
    addLog(message, 'error');
    return;
  }
  try {
    setBusy(true, 'Running analysis…');
    showStopRun(true);
    startAnalysisTimer(0, 'Running');
    startProgressPolling();
    addLog(`Starting ${els.analysisType.value} analysis…`);
    const data = await api('/api/runs', {
      method: 'POST',
      body: JSON.stringify(gatherPayload()),
    });
    if (data.aborted) {
      // Clean abort: the server kept the previous session, so leave the current
      // plot/session untouched and just reset the status.
      rememberCompletedAnalysis(state.analysisTimer.lastDurationMs, 'aborted');
      addLog('Analysis stopped before completion.', 'muted');
      return;
    }
    const runtimeMs = Number(data.session.analysisRuntimeMs);
    const finalDurationMs = Number.isFinite(runtimeMs) ? runtimeMs : state.analysisTimer.lastDurationMs;
    // Stamp slice provenance (set when this run was staged from a 2D map) onto
    // the session so the "back to 2D map" chip can round-trip. Consumed once.
    if (state.pendingDerivedFrom) {
      data.session.uiState = { ...(data.session.uiState || {}), derivedFrom: state.pendingDerivedFrom };
      state.pendingDerivedFrom = null;
    }
    rememberCompletedAnalysis(finalDurationMs, 'complete', { cacheHit: !!data.session?.cacheHit });
    renderSession(data.session);
    notePresetApplied(state.lastAppliedPresetId);
    const cacheSuffix = data.session?.cacheHit ? ' (cached)' : '';
    addLog(`Analysis complete: ${data.session.analysisType} for ${data.session.systemLabel} in ${formatDurationSummary(finalDurationMs)}${cacheSuffix}.`, 'success');
  } catch (error) {
    rememberCompletedAnalysis(state.analysisTimer.lastDurationMs, 'error');
    setStatus('Error', 'error');
    const message = error?.message || String(error);
    setRunError(message);
    addLog(message, 'error');
  } finally {
    clearProgressPolling();
    showStopRun(false);
    if (state.busy) setBusy(false);
  }
}

function showStopRun(show: boolean, label = 'Stop analysis') {
  els.stopRunBtn.hidden = !show;
  if (show) {
    els.stopRunBtn.disabled = false;
    els.stopRunBtn.dataset.label = label;
    els.stopRunBtn.textContent = label;
  }
}

async function abortAnalysis() {
  // The run POST is still in flight; this just sets the server-side cancel flag.
  // The run resolves with { aborted: true } once the next checkpoint is reached.
  els.stopRunBtn.disabled = true;
  els.stopRunBtn.textContent = 'Stopping…';
  setStatus('Stopping…', 'busy');
  try {
    await api('/api/runs/abort', { method: 'POST', body: '{}' });
    addLog('Stop requested — finishing the current step…', 'muted');
  } catch (error) {
    els.stopRunBtn.disabled = false;
    els.stopRunBtn.textContent = els.stopRunBtn.dataset.label || 'Stop analysis';
    addLog(`Could not request stop: ${error?.message || error}`, 'error');
  }
}

async function refreshSession() {
  if (!state.session) return;
  try {
    setBusy(true, 'Refreshing…');
    const data = await api(`/api/runs/${state.session.id}`);
    renderSession(data.session);
    addLog('Session refreshed.');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

async function resolveBranchMetadata() {
  if (!state.session || state.session.plot?.kind !== 'overlay') return;
  try {
    setBusy(true, 'Resolving attractor groups…');
    addLog('Resolving attractor families and observed seed basins from existing branch data…');
    const data = await api(`/api/runs/${state.session.id}/resolve-branch-metadata`, {
      method: 'POST',
      body: '{}',
    });
    renderSession(data.session);
    addLog('Attractor grouping metadata resolved.', 'success');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message || String(error), 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

async function clearBranchMetadata() {
  if (!state.session) return;
  try {
    setBusy(true, 'Clearing attractor groups…');
    const data = await api(`/api/runs/${state.session.id}/clear-branch-metadata`, {
      method: 'POST',
      body: '{}',
    });
    renderSession(data.session);
    addLog('Cleared attractor grouping metadata.');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message || String(error), 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

async function saveSession() {
  if (!state.session) {
    addLog('Run or load a session before saving it.', 'error');
    return;
  }
  try {
    setBusy(true, 'Saving session…');
    const data = await api(`/api/runs/${state.session.id}/save`, {
      method: 'POST',
      body: JSON.stringify({ filePath: els.sessionFilePath.value, uiState: currentUiStatePayload() }),
    });
    renderSession(data.session);
    addLog(`Session saved to ${data.session.savedFile}.`, 'success');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

function syncFormToSession(session) {
  if (!session) return;

  runProgrammaticFormUpdate(() => {
    if (state.analyses.some((item) => item.id === session.analysisType)) {
      els.analysisType.value = session.analysisType;
    }
    updateAnalysisTooltip();
    populateSystemSelect();

    if (session.systemKey && state.systems.some((item) => item.id === session.systemKey)) {
      els.systemSelect.value = session.systemKey;
    }

    const spec = currentSystemSpec();
    if (spec) {
      applySystemDefaults(spec, {
        runConfig: session.runConfig || {},
        systemOptions: session.systemOptions || {},
      });
    }
    updateSystemTooltip();
  });
  markFormPristine();
}

async function loadSession() {
  try {
    setBusy(true, 'Loading session…');
    const data = await api('/api/sessions/load', {
      method: 'POST',
      body: JSON.stringify({ filePath: els.sessionFilePath.value }),
    });
    await refreshCatalog(false);
    syncFormToSession(data.session);
    renderSession(data.session);
    addLog(`Loaded session from ${data.session.savedFile}.`, 'success');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

async function importSystem() {
  let constructorKwargs: unknown;
  const raw = els.importKwargsJson.value.trim();
  if (raw) {
    try {
      constructorKwargs = JSON.parse(raw);
    } catch (error) {
      const detail = error instanceof SyntaxError ? error.message : String(error);
      addLog(`Constructor kwargs JSON is invalid: ${detail}`, 'error');
      setStatus('Error', 'error');
      return;
    }
  } else {
    constructorKwargs = {};
  }
  try {
    setBusy(true, 'Importing system…');
    const data = await api('/api/systems/import', {
      method: 'POST',
      body: JSON.stringify({
        filePath: els.importFilePath.value,
        constructorName: els.importConstructorName.value,
        label: els.importLabel.value,
        description: els.importDescription.value,
        constructorKwargs,
      }),
    });
    state.systems = data.items || state.systems;
    populateSystemSelect();
    if (data.system) {
      els.systemSelect.value = data.system.id;
      applySystemDefaults(currentSystemSpec());
    }
    const importedCount = Number(data.importedCount) || (Array.isArray(data.systems) ? data.systems.length : (data.system ? 1 : 0));
    const importErrors = Array.isArray(data.errors) ? data.errors : [];
    const skippedCount = Number(data.skippedCount) || importErrors.length;
    const catalogImport = Array.isArray(data.systems) && (data.systems.length > 1 || skippedCount > 0);
    if (catalogImport) {
      if (skippedCount > 0) {
        addLog(`Imported ${importedCount} custom models from the catalog and skipped ${skippedCount}.`, 'warning');
      } else {
        addLog(`Imported ${importedCount} custom models from the catalog.`, 'success');
      }
    } else {
      addLog(`Imported system ${data.system?.label || ''}.`, 'success');
    }
    importErrors.forEach((entry) => {
      const path = typeof entry?.path === 'string' ? entry.path : 'unknown path';
      const id = typeof entry?.id === 'string' && entry.id ? ` [${entry.id}]` : '';
      const message = typeof entry?.message === 'string' ? entry.message : 'Unknown import error.';
      addLog(`Skipped custom model ${path}${id}: ${message}`, 'warning');
    });
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    if (state.busy) setBusy(false);
  }
}

async function previewRefinement() {
  if (!state.session?.supportsRefinement) {
    addLog('Refinement preview is only available for overlay or atlas analyses.', 'error');
    return;
  }
  if (!state.selection) {
    addLog('Select a region first.', 'error');
    return;
  }
  const requestedPeriods = selectedPeriods();
  const stopPendingLog = beginPendingActivity(
    `Started refinement preview over ${describeSelection(state.selection, activeRefinementParamLabel())} for ${describePeriodSubset(requestedPeriods)}.`,
    'Refinement preview still running',
  );
  try {
    setBusy(true, 'Previewing refinement…');
    startAnalysisTimer(Number(state.session.analysisRuntimeMs) || 0, 'Refining');
    const payload: {
      selection: SelectionBounds;
      periods: number[];
      autoFactor: boolean;
      [discoverMissingPeriodsKey]: boolean;
      [extendExistingOnlyKey]: boolean;
      factor?: number;
      newtonTol?: number;
      newtonMaxIter?: number;
    } = {
      selection: state.selection,
      periods: selectedPeriods(),
      autoFactor: els.autoFactor.checked,
      [discoverMissingPeriodsKey]: els.discoverMissingPeriods.checked,
      [extendExistingOnlyKey]: els.extendExistingOnly.checked,
    };
    if (!els.autoFactor.checked && els.refineFactor.value) payload.factor = Number(els.refineFactor.value);
    if (els.previewNewtonTol.value) payload.newtonTol = Number(els.previewNewtonTol.value);
    if (els.previewNewtonMaxIter.value) payload.newtonMaxIter = Number(els.previewNewtonMaxIter.value);
    const data = await api(`/api/runs/${state.session.id}/preview`, {
      method: 'POST',
      body: JSON.stringify(payload),
    });
    clearAnalysisTimer();
    // Keep the selection rectangle visible through the preview so the user can
    // see which region the preview branches (yellow) correspond to. It is
    // cleared only once the preview is applied or discarded.
    rehydrateOmittedCurrentSnapshot(data.session, state.session);
    renderSession(data.session);
    const branchCount = data.session.previewSnapshot?.branches?.length ?? 0;
    addLog(`Refinement preview generated with ${branchCount} visible branch${branchCount === 1 ? '' : 'es'}.`, 'success');
  } catch (error) {
    clearAnalysisTimer();
    syncExecutionBadgeFromSession(state.session);
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    stopPendingLog();
    if (state.busy) setBusy(false);
  }
}

async function applyPreview() {
  if (!state.session?.previewSnapshot) return;
  const previewLabel = state.session.previewSnapshot.label;
  const stopPendingLog = beginPendingActivity(`Started applying preview ${previewLabel}.`, 'Preview apply still running');
  try {
    setBusy(true, 'Applying preview…');
    const data = await api(`/api/runs/${state.session.id}/preview/apply`, { method: 'POST' });
    state.selection = null;
    renderSession(data.session);
    addLog(`Preview ${previewLabel} applied to the current snapshot.`, 'success');
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    stopPendingLog();
    if (state.busy) setBusy(false);
  }
}

async function discardPreview() {
  if (!state.session?.previewSnapshot) return;
  const previewLabel = state.session.previewSnapshot.label;
  const stopPendingLog = beginPendingActivity(`Started discarding preview ${previewLabel}.`, 'Preview discard still running');
  try {
    setBusy(true, 'Discarding preview…');
    const data = await api(`/api/runs/${state.session.id}/preview/discard`, { method: 'POST' });
    state.selection = null;
    renderSession(data.session);
    addLog(`Preview ${previewLabel} discarded.`);
  } catch (error) {
    setStatus('Error', 'error');
    addLog(error.message, 'error');
  } finally {
    stopPendingLog();
    if (state.busy) setBusy(false);
  }
}

async function refreshCatalog(setDefaults = true) {
  const [analyses, systems] = await Promise.all([
    api('/api/analyses'),
    api('/api/systems'),
  ]);
  state.analyses = analyses.items || [];
  state.analysisOptionSchema = analyses.optionSchema || [];
  state.analysisOptionSchemaByKey = Object.fromEntries(state.analysisOptionSchema.map((descriptor) => [descriptor.key, descriptor]));
  state.advancedRenderContextKey = null;
  state.systems = systems.items || [];
  els.analysisType.innerHTML = state.analyses.map((item) => `<option value="${escapeHtml(item.id)}" title="${escapeHtml(item.description || '')}">${escapeHtml(item.label)}</option>`).join('');
  if (!els.analysisType.value && state.analyses[0]) {
    els.analysisType.value = state.analyses[0].id;
  }
  updateAnalysisTooltip();
  populateSystemSelect();
  if (setDefaults) {
    const spec = currentSystemSpec();
    if (spec) applySystemDefaults(spec);
  }
  applySchemaFieldDocs();
  updateOverlayReferenceOptions();
}

function applySelectedPreset() {
  const spec = currentSystemSpec();
  if (!spec) return;
  if (state.formDirty
    && !window.confirm('Your form has unsaved edits. Apply preset and overwrite them?')) {
    return;
  }
  const preset = currentAnalysisPreset();
  runProgrammaticFormUpdate(() => {
    applySystemDefaults(spec, preset);
  });
  notePresetApplied(preset?.id);
  if (preset) {
    addLog(`Applied preset: ${preset.label}.`, 'success');
  } else {
    addLog(`Restored default settings for ${spec.label}.`);
  }
}

async function bootstrap() {
  try {
    setBusy(true, 'Loading workbench…');
    setExecutionBadge('No analysis run yet', 'idle', 'Execution time for the latest completed analysis appears here.');
    initializeTooltips();
    await refreshCatalog();
    applyStaticFieldDocs();
    applySectionLabels();
    syncPlotFullscreenButton();
    if (window.ResizeObserver && !plotResizeObserver) {
      plotResizeObserver = new window.ResizeObserver(() => {
        schedulePlotResize();
      });
      plotResizeObserver.observe(els.plotPanel);
    }
    window.addEventListener('pagehide', () => {
      cancelScheduledPlotResize();
      plotResizeObserver?.disconnect();
      plotResizeObserver = null;
    }, { once: true });
    updateAnalysisVisibility();
    updateSessionActionVisibility(null);
    document.addEventListener('fullscreenchange', () => {
      syncPlotFullscreenButton();
      schedulePlotResize();
    });
    document.addEventListener('webkitfullscreenchange', () => {
      syncPlotFullscreenButton();
      schedulePlotResize();
    });
    // Re-theme the Plotly chrome (font/grid/spike colors are set in JS, not CSS)
    // when the OS light/dark preference flips.
    window.matchMedia?.('(prefers-color-scheme: light)').addEventListener?.('change', () => {
      if (state.session) renderPlot();
    });
    els.analysisType.addEventListener('change', () => {
      runProgrammaticFormUpdate(() => {
        populateSystemSelect();
        updateAnalysisTooltip();
        updateAnalysisVisibility();
        updateSessionActionVisibility(null);
        const spec = currentSystemSpec();
        if (spec) applySystemDefaults(spec);
      });
      notePresetApplied(null);
      state.pendingDerivedFrom = null;
      const spec = currentSystemSpec();
      if (spec) addLog(`Analysis switched to ${currentAnalysisSpec()?.label}.`);
    });
    els.systemSelect.addEventListener('change', () => {
      runProgrammaticFormUpdate(() => {
        const spec = currentSystemSpec();
        updateSystemTooltip();
        updateAnalysisVisibility();
        updateSessionActionVisibility(null);
        if (spec) applySystemDefaults(spec);
      });
      notePresetApplied(null);
      state.pendingDerivedFrom = null;
      const spec = currentSystemSpec();
      if (spec) addLog(`Loaded defaults for ${spec.label}.`);
    });
    els.analysisPresetSelect.addEventListener('change', () => {
      applyFieldDocToControl(els.analysisPresetSelect, currentAnalysisPreset()?.description || staticFieldDocs.analysisPresetSelect);
    });
    els.applyAnalysisPresetBtn.addEventListener('click', applySelectedPreset);
    els.bifurcationParam.addEventListener('change', () => {
      syncLinkedBifurcationOptions();
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.linkedBifurcationParams.addEventListener('change', () => {
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.mapAParam.addEventListener('change', () => {
      syncMapLinkedOptions();
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.mapBParam.addEventListener('change', () => {
      syncMapLinkedOptions();
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.mapALinkedParams.addEventListener('change', () => {
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.mapBLinkedParams.addEventListener('change', () => {
      updateParameterSelectorTooltips(currentSystemSpec());
      syncSweptParameterInputs();
      syncRunValidation();
    });
    (document.getElementById('spectrumParamValues') as HTMLInputElement | null)?.addEventListener('input', () => {
      syncSweptParameterInputs();
      syncRunValidation();
    });
    els.mapSeedMode.addEventListener('change', () => {
      updateAnalysisVisibility();
    });
    els.mapDivergenceBailout.addEventListener('change', () => {
      updateAnalysisVisibility();
    });
    els.mapAdaptiveRefinement.addEventListener('change', () => {
      updateAnalysisVisibility();
    });

    els.runBtn.addEventListener('click', runAnalysis);
    els.stopRunBtn.addEventListener('click', abortAnalysis);
    els.suggestSkeletonParamsBtn?.addEventListener('click', suggestSkeletonParams);
    els.clearSessionBtn.addEventListener('click', clearActiveSession);
    els.refreshSessionBtn.addEventListener('click', refreshSession);
    els.saveSessionBtn.addEventListener('click', saveSession);
    els.loadSessionBtn.addEventListener('click', loadSession);
    els.clearMatchingCacheBtn.addEventListener('click', () => clearCache('matching'));
    els.clearAllCacheBtn.addEventListener('click', () => {
      if (!window.confirm('Delete every workbench cache file (results and skeleton seeds) from disk? Future runs will recompute from scratch.')) return;
      clearCache('all');
    });
    els.importSystemBtn.addEventListener('click', importSystem);
    els.previewRefineBtn.addEventListener('click', previewRefinement);
    els.applyPreviewBtn.addEventListener('click', applyPreview);
    els.discardPreviewBtn.addEventListener('click', discardPreview);
    els.resolveBranchMetadataBtn.addEventListener('click', resolveBranchMetadata);
    els.clearBranchMetadataBtn.addEventListener('click', clearBranchMetadata);
    els.showAllBranchesBtn.addEventListener('click', () => setAllBranchesHidden(false));
    els.hideAllBranchesBtn.addEventListener('click', () => setAllBranchesHidden(true));
    els.releaseBranchIsolationBtn.addEventListener('click', releaseBranchIsolation);
    els.clearSelectionBtn.addEventListener('click', clearSelection);
    els.applyManualSelectionBtn.addEventListener('click', applyManualSelection);
    els.selectionMode.addEventListener('change', () => {
      refreshSelectionSummary();
      renderPlot();
    });
    els.comparePreviewToggle.addEventListener('change', () => {
      updateSessionActionVisibility(state.session);
      renderPlot();
    });
    els.overlayReferenceToggle.addEventListener('change', () => {
      updateOverlayReferenceOptions();
      updateSessionActionVisibility(state.session);
      renderPlot();
    });
    els.overlayReferenceSelect.addEventListener('change', renderPlot);
    els.togglePlotFullscreenBtn.addEventListener('click', togglePlotFullscreen);
    els.heatmapZoomRerunBtn.addEventListener('click', rerunHeatmapZoom);
    els.promoteToAtlasBtn.addEventListener('click', promoteToAtlas);
    els.skeletonFromPhaseBtn.addEventListener('click', skeletonFromPhase);
    els.sliceOrientation.addEventListener('change', () => {
      if (!state.slice) return;
      state.slice.orientation = currentSliceOrientation();
      // Re-derive the held value from the original click when the axes swap.
      if (state.slice.clickX !== null && state.slice.clickY !== null) {
        state.slice.fixedValue = fixedValueFromClick(state.slice.orientation, state.slice.clickX, state.slice.clickY);
        els.sliceFixedValue.value = String(state.slice.fixedValue);
      }
      resnapSliceInterval();
      refreshSliceControls();
      renderPlot();
    });
    els.sliceFixedValue.addEventListener('input', () => {
      if (!state.slice) state.slice = { orientation: currentSliceOrientation(), fixedValue: null, clickX: null, clickY: null, sweptRange: null };
      const value = Number(els.sliceFixedValue.value);
      state.slice.fixedValue = Number.isFinite(value) ? value : null;
      // A typed value supersedes the click locus.
      state.slice.clickX = null;
      state.slice.clickY = null;
      resnapSliceInterval();
      refreshSliceControls();
      renderPlot();
    });
    // Toggling "capture current zoom" re-snapshots the interval; the snapshot
    // then persists even if the user zooms back out.
    els.sliceUseZoom.addEventListener('change', () => {
      resnapSliceInterval();
      refreshSliceControls();
      renderPlot();
    });
    els.sliceStageBtn.addEventListener('click', stageSlice);
    els.sliceQuickRunBtn.addEventListener('click', quickRunSlice);
    els.sliceBackToMapChip.addEventListener('click', returnToSourceMap);
    els.sliceForwardChip.addEventListener('click', jumpToForwardSlice);
    els.plotModeSelect.addEventListener('change', () => {
      syncPlotControlsFromInputs();
      configurePlotPropertySelectors(state.session);
      updatePlotControlVisibility(state.session);
      renderPlot();
    });
    // Controls that may invalidate trace structure get the full renderPlot
    // path. Sliders that only change a single style property (marker size,
    // line width) take a surgical restyle path so each drag tick is sub-10 ms
    // instead of a full rebuild.
    const rerenderPlotControl = () => {
      syncPlotControlsFromInputs();
      updatePlotLabelInputPlaceholders(state.session);
      renderPlot();
    };
    const bindPlotControlRerender = (control: HTMLElement) => {
      control.addEventListener('change', rerenderPlotControl);
      if (
        control instanceof HTMLSelectElement
        || (control instanceof HTMLInputElement && control.type === 'checkbox')
      ) return;
      control.addEventListener('input', rerenderPlotControl);
    };
    [
      els.plotLegendPosition,
      els.plotShowTitle,
      els.plotTitleOverride,
      els.plotXLabel,
      els.plotYLabel,
      els.plotZLabel,
      els.plotColorbarLabel,
      els.plotShowLegend,
      els.plotLegendTitle,
      els.plotLegendLabels,
      els.plotStylePreset,
      els.plotFontFamily,
      els.plotTitleFontSize,
      els.plotAxisTitleFontSize,
      els.plotTickFontSize,
      els.plotLegendFontSize,
      els.plotColorbarFontSize,
      els.plotXTickFormat,
      els.plotYTickFormat,
      els.plotZTickFormat,
      els.plotColorbarTickFormat,
      els.plotExponentFormat,
      els.plotShowExponent,
      els.plotXProperty,
      els.plotYProperty,
      els.plotColorBy,
      els.plotShowBruteForce,
      els.plotShowCurrent,
      els.plotShowPreview,
      els.plotShowReference,
      els.plotShowStable,
      els.plotShowUnstable,
      els.plotSmallMultiples,
      els.plotShowAtlasWindows,
      els.plotShowAtlasGaps,
      els.plotShowAtlasSeedPoints,
      els.plotPeriodLabelMode,
      els.plotHeatmapView,
      els.plotLyapunovColorMin,
      els.plotLyapunovColorMax,
      els.plotLyapunovMaskXBelow,
      els.plotLogX,
      els.plotLogY,
      els.plotBruteForceOpacity,
      els.plotBranchStabilityStyling,
      els.plotStableColor,
      els.plotUnstableColor,
      els.plotStableDash,
      els.plotUnstableDash,
    ].forEach((control) => {
      bindPlotControlRerender(control);
    });

    els.plot.addEventListener('click', handleManualAnnotationPlotClick, true);
    els.plotAddAnnotationBtn.addEventListener('click', () => {
      if (state.annotationPlacementMode === 'add') clearManualAnnotationPlacement();
      else startManualAnnotationPlacement('add');
    });
    els.plotRetargetAnnotationBtn.addEventListener('click', () => {
      if (state.annotationPlacementMode === 'retarget') clearManualAnnotationPlacement();
      else startManualAnnotationPlacement('retarget');
    });
    els.plotDeleteAnnotationBtn.addEventListener('click', deleteActiveManualAnnotation);
    els.plotClearAnnotationsBtn.addEventListener('click', clearManualAnnotations);
    els.plotAnnotationSelect.addEventListener('change', () => {
      state.plotControls.activeManualAnnotationId = els.plotAnnotationSelect.value || null;
      state.annotationPlacementMode = 'idle';
      renderManualAnnotationControls();
      renderPlot();
    });
    [
      els.plotAnnotationArrow,
      els.plotAnnotationText,
      els.plotAnnotationFontSize,
      els.plotAnnotationOffsetX,
      els.plotAnnotationOffsetY,
      els.plotAnnotationFontColor,
      els.plotAnnotationBgColor,
      els.plotAnnotationBorderColor,
      els.plotAnnotationArrowColor,
    ].forEach((control) => {
      const updateAnnotation = () => {
        if (!syncActiveManualAnnotationFromInputs()) return;
        renderManualAnnotationControls();
        renderPlot();
      };
      control.addEventListener('input', updateAnnotation);
      control.addEventListener('change', updateAnnotation);
    });

    [
      els.exportPlotFormat,
      els.exportPlotTheme,
      els.exportPlotEngine,
      els.exportPlotWidth,
      els.exportPlotHeight,
      els.exportPlotScale,
    ].forEach((control) => {
      const refreshExportControls = () => {
        syncPlotControlsFromInputs();
        if (control === els.exportPlotFormat && state.session) {
          updatePlotControlVisibility(state.session);
          return;
        }
        if (state.exportPreviewActive && state.session) {
          renderPlot();
        } else {
          void renderExportPreview();
        }
      };
      control.addEventListener('change', refreshExportControls);
      control.addEventListener('input', refreshExportControls);
    });

    els.plotExportControls.addEventListener('toggle', () => {
      if (els.plotExportControls.open) renderExportPreview();
    });
    els.toggleExportPreviewBtn.addEventListener('click', toggleExportPreview);

    // Marker-size and line-width sliders: try restyle first, fall back to a
    // full render only if the plot isn't ready yet.
    const restyleListener = (apply: () => boolean) => () => {
      syncPlotControlsFromInputs();
      if (!apply()) renderPlot();
    };
    els.plotPointSize.addEventListener('input', restyleListener(applyMarkerSizeRestyle));
    els.plotPointSize.addEventListener('change', restyleListener(applyMarkerSizeRestyle));
    els.plotLineWidth.addEventListener('input', restyleListener(applyLineWidthRestyle));
    els.plotLineWidth.addEventListener('change', restyleListener(applyLineWidthRestyle));
    // Cloud detail target: clamp to [min, available], store, and resample the
    // managed cloud in place (no full re-render). 'change' fires on blur/Enter.
    els.plotCloudLodTarget.addEventListener('change', () => {
      const available = cloudLODSource ? cloudLODSource.xFull.length : Infinity;
      let value = Math.max(CLOUD_LOD_MIN_TARGET, Math.round(Number(els.plotCloudLodTarget.value) || CLOUD_LOD_DEFAULT_TARGET));
      value = Math.min(value, available);
      state.plotControls.cloudLodTarget = value;
      els.plotCloudLodTarget.value = String(value);
      scheduleCloudResample();
    });
    els.resetPlotControlsBtn.addEventListener('click', () => {
      resetPlotControlState();
      updatePlotControlVisibility(state.session);
      configurePlotPropertySelectors(state.session);
      renderPlot();
    });
    els.exportPlotPngBtn.addEventListener('click', async () => {
      try {
        const exported = await exportCurrentPlotImage();
        if (!exported) return;
        const exportSettings = currentPlotExportSettings();
        addLog(
          `Exported ${formatPlotExportLabel(exportSettings.format)} at ${exportSettings.width}×${exportSettings.height} using ${formatPlotExportThemeLabel(exportSettings.theme)}.`,
          'success',
        );
      } catch (error) {
        addLog(error.message || String(error), 'error');
      }
    });
    els.exportPlotCsvBtn.addEventListener('click', () => {
      try {
        exportCurrentPlotCsv();
        addLog('Exported the visible plot data as CSV.', 'success');
      } catch (error) {
        addLog(error.message || String(error), 'error');
      }
    });
    document.addEventListener('keydown', (event) => {
      const target = event.target as HTMLElement | null;
      const tagName = target?.tagName || '';
      if (event.key === 'Escape' && state.selection && !isPlotFullscreen() && !['INPUT', 'TEXTAREA', 'SELECT'].includes(tagName)) {
        event.preventDefault();
        clearSelection();
        return;
      }
      if (event.key === 'Enter' && !event.shiftKey && !event.ctrlKey && !event.metaKey && !event.altKey) {
        if (state.busy || els.runBtn.disabled) return;
        if (tagName === 'TEXTAREA') return;
        if (tagName === 'BUTTON' || tagName === 'A') return;
        const leftPanel = document.querySelector('.left-panel');
        if (!leftPanel || !target || !leftPanel.contains(target)) return;
        event.preventDefault();
        runAnalysis();
      }
    });

    renderPlot();
    updatePlotControlVisibility(null);
    refreshSelectionSummary();
    const leftPanel = document.querySelector('.left-panel');
    if (leftPanel) {
      const handler = (event) => {
        const target = event.target as HTMLElement | null;
        if (!target) return;
        if (!['INPUT', 'SELECT', 'TEXTAREA'].includes(target.tagName)) return;
        if (visibilityRefreshFieldIds.has(target.id)) {
          updateAnalysisVisibility();
        }
        if (NON_RUN_AFFECTING_FIELD_IDS.has(target.id)) return;
        syncRunValidation();
        handleFormFieldChange();
      };
      leftPanel.addEventListener('input', handler);
      leftPanel.addEventListener('change', handler);
    }
    addLog('Workbench loaded. Configure a run and launch the initial analysis.');
    setCacheStatus('Skeleton seeds and stored run results are cached on disk for reuse.');
    setBusy(false);
  } catch (error) {
    setStatus('Error', 'error');
    addLog(`Failed to load workbench: ${error.message}`, 'error');
  }
}

bootstrap();
