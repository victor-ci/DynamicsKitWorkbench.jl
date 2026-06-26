export const SPECIAL_CASE_KEY_GROUPS = {
  schemaRunConfig: [
    'bifurcationParam',
    'linkedBifurcationParams',
    'mapAParam',
    'mapBParam',
    'mapALinkedParams',
    'mapBLinkedParams',
    'mapSeedMode',
  ],
  refinementPreview: [
    'discoverMissingPeriods',
    'extendExistingOnly',
  ],
} as const;

export const SPECIAL_CASE_KEYS = [
  ...SPECIAL_CASE_KEY_GROUPS.schemaRunConfig,
  ...SPECIAL_CASE_KEY_GROUPS.refinementPreview,
] as const;

const schemaRunConfigSpecialCaseKeySet = new Set<string>(SPECIAL_CASE_KEY_GROUPS.schemaRunConfig);
const refinementPreviewSpecialCaseKeySet = new Set<string>(SPECIAL_CASE_KEY_GROUPS.refinementPreview);
const specialCaseKeySet = new Set<string>(SPECIAL_CASE_KEYS);

export function isSchemaRunConfigSpecialCaseKey(key: string): boolean {
  return schemaRunConfigSpecialCaseKeySet.has(key);
}

export function isRefinementPreviewSpecialCaseKey(key: string): boolean {
  return refinementPreviewSpecialCaseKeySet.has(key);
}

export function isSpecialCaseKey(key: string): boolean {
  return specialCaseKeySet.has(key);
}
