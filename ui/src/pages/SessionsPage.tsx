import { useUiStore } from '../store/ui'

export function SessionsPage() {
  const toast = useUiStore((s) => s.toast)
  return (
    <main className="page-doc">
      <div className="doc-head">
        <h1>Sessions</h1>
        <div className="grow" />
        <button
          className="btn"
          onClick={() => toast('Session load ports with the session phase', 'warn')}
        >
          Load from file…
        </button>
      </div>
      <div className="empty-state" style={{ margin: '48px auto' }}>
        <span>
          <b>No sessions to list yet.</b>
        </span>
        <span>
          Today the server saves and loads sessions by file path only; a listing endpoint is
          proposed so this page can show saved sessions with restore and
          overlay actions.
        </span>
      </div>
    </main>
  )
}
