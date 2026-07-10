import { useMemo, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { useCatalogStore } from '../store/catalog'
import { useUiStore } from '../store/ui'

function kindLabel(kind?: string) {
  if (kind === 'discrete') return 'Map'
  if (kind === 'continuous') return 'Flow'
  return kind ?? 'System'
}

export function SystemsPage() {
  const { status, systems, selectSystem, refresh } = useCatalogStore()
  const toast = useUiStore((s) => s.toast)
  const navigate = useNavigate()
  const [query, setQuery] = useState('')

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase()
    if (!q) return systems
    return systems.filter((s) =>
      `${s.label} ${s.description ?? ''} ${s.kind ?? ''}`.toLowerCase().includes(q),
    )
  }, [systems, query])

  return (
    <main className="page-doc">
      <div className="doc-head">
        <h1>Systems</h1>
        <div className="grow" />
        <input
          type="search"
          placeholder="Search catalog…"
          aria-label="Search systems"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <button
          className="btn primary"
          onClick={() => toast('The import modal ports with the systems phase', 'warn')}
        >
          Import system…
        </button>
      </div>
      {status !== 'online' ? (
        <div className="empty-state" style={{ margin: '48px auto' }}>
          <span>
            <b>The system catalog needs the Julia server.</b>
          </span>
          <span>
            Start it with <span className="mono">examples/workbench.jl</span>, then retry.
          </span>
          <button className="btn" onClick={() => void refresh()}>
            Retry connection
          </button>
        </div>
      ) : (
        <div className="card-grid">
          {filtered.map((s) => (
            <div className="sys-card" key={s.id}>
              <span className="kind">{kindLabel(s.kind)}</span>
              <h3>{s.label}</h3>
              <span className="meta">
                {Object.keys(s.analysisDefaults?.analysisParams ?? {}).length || '—'} parameters ·{' '}
                {s.analysisPresets?.length ?? 0} presets
              </span>
              {s.description && <span className="meta">{s.description}</span>}
              <div className="actions">
                <button
                  className="btn sm"
                  onClick={() => {
                    selectSystem(s.id)
                    navigate('/')
                  }}
                >
                  Open in workbench
                </button>
              </div>
            </div>
          ))}
          {filtered.length === 0 && (
            <div className="empty-state">
              <span>No systems match “{query}”.</span>
            </div>
          )}
        </div>
      )}
    </main>
  )
}
