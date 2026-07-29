export type ConnectionEventStatus = 'available' | 'unavailable' | 'degenerate'

export interface ConnectionEventRow {
  id: string
  kind: string
  label: string
  branchIndex: number
  primaryParam: number
  secondaryParam: number
  testValue: number
  status: ConnectionEventStatus
  quality: number
}

export interface ConnectionTestStatusRow {
  kind: string
  label: string
  available: number
  unavailable: number
  degenerate: number
}

const CONNECTION_EVENT_LABELS: Record<string, string> = {
  nns: 'Neutral saddle',
  nsf: 'Neutral saddle-focus',
  nff: 'Neutral focus-focus',
  drs: 'Double real stable eigenvalue',
  dru: 'Double real unstable eigenvalue',
  tls: 'Triple leading stable eigenvalue',
  tlu: 'Triple leading unstable eigenvalue',
  nch: 'Neutral center-homoclinic',
  sh: 'Shilnikov condition',
  bt: 'Bogdanov-Takens point',
  ofu: 'Unstable orbit flip',
  ofs: 'Stable orbit flip',
  ifu: 'Unstable inclination flip',
  ifs: 'Stable inclination flip',
}

export function connectionEventRows(specialPoints: unknown): ConnectionEventRow[] {
  if (!Array.isArray(specialPoints)) return []
  const rows: ConnectionEventRow[] = []
  for (const [pointIndex, point] of specialPoints.entries()) {
    if (!point || typeof point !== 'object') continue
    const p = point as Record<string, unknown>
    const kind = String(p.kind ?? '')
    const label = String(p.label ?? kind.toUpperCase())
    const branchIndex = Number(p.branchIndex) || 0
    const primaryParam = Number(p.primaryParam)
    const secondaryParam = Number(p.secondaryParam)
    const testValue = Number(p.testValue)
    const status = (['available', 'unavailable', 'degenerate'] as const).includes(
      String(p.status) as ConnectionEventStatus,
    )
      ? (String(p.status) as ConnectionEventStatus)
      : 'unavailable'
    const quality = Number(p.quality ?? 0)
    if (!Number.isFinite(primaryParam) || !Number.isFinite(secondaryParam)) continue
    rows.push({
      id: [
        kind,
        branchIndex,
        primaryParam.toPrecision(17),
        secondaryParam.toPrecision(17),
        pointIndex,
      ].join(':'),
      kind,
      label,
      branchIndex,
      primaryParam,
      secondaryParam,
      testValue: Number.isFinite(testValue) ? testValue : NaN,
      status,
      quality: Number.isFinite(quality) ? Math.max(0, Math.min(1, quality)) : 0,
    })
  }

  return rows.sort((a, b) => a.primaryParam - b.primaryParam)
}

export function connectionTestStatusRows(testStatuses: unknown): ConnectionTestStatusRow[] {
  if (!testStatuses || typeof testStatuses !== 'object' || Array.isArray(testStatuses)) return []
  const rows: ConnectionTestStatusRow[] = []
  for (const [kind, rawStatuses] of Object.entries(testStatuses)) {
    if (!Array.isArray(rawStatuses) || rawStatuses.length === 0) continue
    let available = 0
    let unavailable = 0
    let degenerate = 0
    for (const rawStatus of rawStatuses) {
      const status = String(rawStatus)
      if (status === 'available') available += 1
      else if (status === 'unavailable') unavailable += 1
      else if (status === 'degenerate') degenerate += 1
    }
    if (available + unavailable + degenerate === 0) continue
    rows.push({
      kind,
      label: CONNECTION_EVENT_LABELS[kind] ?? kind.toUpperCase(),
      available,
      unavailable,
      degenerate,
    })
  }
  return rows.sort((a, b) => a.label.localeCompare(b.label))
}

export function connectionKindLabel(kind: string): string {
  if (kind === 'homoclinic') return 'Homoclinic'
  if (kind === 'heteroclinic') return 'Heteroclinic'
  if (kind === 'saddle_cycle') return 'Saddle-cycle homoclinic'
  if (kind === 'cycle_connection') return 'Cycle-to-cycle connection'
  return 'Connecting orbit'
}
