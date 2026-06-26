export interface AnalysisOptionDependency {
  key: string;
  equals?: unknown;
  in?: unknown[];
}

export interface AnalysisOptionDescriptor {
  key: string;
  label?: string;
  doc?: string;
  type?: string;
  group?: string;
  fieldId?: string;
  inputId?: string;
  appliesTo?: string[];
  systemKinds?: ('continuous' | 'discrete')[];
  dependsOn?: AnalysisOptionDependency;
  options?: { value: string; label?: string }[];
  default?: unknown;
  defaultByKind?: Record<string, unknown>;
  advanced?: boolean;
  compatOnly?: boolean;
}
