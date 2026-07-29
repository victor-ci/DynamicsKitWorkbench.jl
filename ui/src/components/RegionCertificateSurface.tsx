import type { RobustChaosRegionPayload, RobustChaosRegionResultPayload } from '../api/types'
import { formatFiniteNumber, formatFinitePercent } from '../schema/certificate-view'

function verdictLabel(verdict: string): string {
  if (verdict === 'certified') return 'Certified'
  if (verdict === 'fragile') return 'Fragile'
  if (verdict === 'inconclusive') return 'Inconclusive'
  if (verdict === 'pass') return 'Pass'
  if (verdict === 'fail') return 'Fail'
  return verdict || '—'
}

function verdictColor(verdict: string): string {
  if (verdict === 'certified' || verdict === 'pass') return 'var(--good)'
  if (verdict === 'fragile' || verdict === 'fail') return 'var(--crit)'
  if (verdict === 'inconclusive') return 'var(--accent)'
  return 'var(--ink-2)'
}

function fmtRange(lo: number, hi: number): string {
  return `[${formatFiniteNumber(lo, 4)}, ${formatFiniteNumber(hi, 4)}]`
}

function RegionCard({ region, paramNames }: { region: RobustChaosRegionPayload; paramNames: [string, string] }) {
  const color = verdictColor(region.verdict)
  return (
    <section className="certificate-card">
      <div className="region-cert-card-head">
        <span className="region-cert-id">Region {region.id}</span>
        <span className="region-cert-badge" style={{ borderColor: color, color }}>
          {verdictLabel(region.verdict)}
        </span>
        <span className="num">score {formatFiniteNumber(region.robustnessScore, 3)}</span>
      </div>
      <div className="region-cert-grid">
        <div>
          <b>{paramNames[0]}</b> {fmtRange(region.bounds.aMin, region.bounds.aMax)}
        </div>
        <div>
          <b>{paramNames[1]}</b> {fmtRange(region.bounds.bMin, region.bounds.bMax)}
        </div>
        <div>area {formatFiniteNumber(region.area, 4)}</div>
        <div>depth {region.coarsestDepth}–{region.finestDepth}</div>
        <div>λ+ {formatFinitePercent(region.lyapunov.positiveFraction)}</div>
        <div>atlas {region.atlas.passedSlices}/{region.atlas.sliceCount} slices</div>
        <div>basin {formatFinitePercent(region.basins.chaoticFraction)}</div>
        <div>margin {formatFiniteNumber(region.boundary.margin, 4)}{region.boundary.edgeCensored ? ' (edge censored)' : ''}</div>
      </div>
      {region.counterEvidence.length > 0 && (
        <div className="region-cert-counter">
          {region.counterEvidence.map((item) => <span key={item}>{item}</span>)}
        </div>
      )}
    </section>
  )
}

export function RegionCertificateSurface({ result }: { result: RobustChaosRegionResultPayload }) {
  const certified = result.regions.filter((region) => region.verdict === 'certified').length
  const fragile = result.regions.filter((region) => region.verdict === 'fragile').length
  const inconclusive = result.regions.filter((region) => region.verdict === 'inconclusive').length
  const paramNames = result.paramNames
  return (
    <div className="region-cert-surface mono num">
      <section className="certificate-card region-cert-summary">
        <div>
          <div className="region-cert-title">Robust-chaos regions</div>
          <p>
            {certified} certified · {fragile} fragile · {inconclusive} inconclusive · {result.regions.length} total
          </p>
        </div>
        <div className="region-cert-grid">
          <div>candidate cells {result.candidateLeafCount}</div>
          <div>budget {result.adaptiveBudgetUsed}/{result.adaptiveTotalBudget}</div>
          <div>max depth {result.adaptiveMaxDepthReached}/{result.adaptiveMaxDepthAllowed}</div>
          <div>λ method {result.lyapunovMethod}</div>
        </div>
        <p className="region-cert-note">
          Verdicts are bounded to the adaptive-map scale, Lyapunov grid, atlas slices, basin knots, and finite boundary-margin convention recorded here.
        </p>
      </section>
      {result.regions.length === 0 ? (
        <section className="certificate-card">No candidate regions satisfied the configured candidate-status and area filters.</section>
      ) : (
        result.regions.map((region) => (
          <RegionCard key={region.id} region={region} paramNames={paramNames as [string, string]} />
        ))
      )}
    </div>
  )
}
