import { useState } from 'react'
import { postRestoreSnapshot } from '../../api/client'
import { useRunStore } from '../../store/run'
import { useUiStore } from '../../store/ui'

interface SnapshotSummary {
  id: string
  label: string
  createdAt?: string
  branchCount?: number
}

function summaries(value: unknown): SnapshotSummary[] {
  if (!Array.isArray(value)) return []
  return value
    .map((item) => item as Record<string, unknown>)
    .filter((item) => typeof item.id === 'string')
    .map((item) => ({
      id: String(item.id),
      label: String(item.label ?? 'Snapshot'),
      createdAt: typeof item.createdAt === 'string' ? item.createdAt : undefined,
      branchCount: Number.isFinite(Number(item.branchCount)) ? Number(item.branchCount) : undefined,
    }))
}

function timePart(createdAt?: string): string {
  if (!createdAt) return ''
  // Server stamps look like "2026-07-11T09:36:47.123"; the time is the useful part.
  const match = createdAt.match(/T(\d{2}:\d{2}:\d{2})/)
  return match ? match[1] : createdAt
}

export function HistoryTab() {
  const session = useRunStore((s) => s.session)
  const setSession = useRunStore((s) => s.setSession)
  const addLog = useRunStore((s) => s.addLog)
  const log = useRunStore((s) => s.log)
  const progressTail = useRunStore((s) => s.progressTail)
  const phase = useRunStore((s) => s.phase)
  const toast = useUiStore((s) => s.toast)
  const [restoringId, setRestoringId] = useState<string | null>(null)

  const current = session?.currentSnapshot as Record<string, unknown> | null | undefined
  // Newest first: the server appends snapshots chronologically.
  const history = summaries(session?.history).reverse()

  const restore = async (snapshot: SnapshotSummary) => {
    if (!session || restoringId) return
    setRestoringId(snapshot.id)
    try {
      const data = await postRestoreSnapshot(session.id, snapshot.id)
      setSession(data.session)
      addLog(`Restored snapshot ${snapshot.label}.`, 'success')
      toast(`Restored “${snapshot.label}”`)
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Snapshot restore failed — see the activity log', 'warn')
    } finally {
      setRestoringId(null)
    }
  }

  return (
    <>
      {session && (
        <>
          <span className="micro">Snapshots</span>
          {current && (
            <div className="snap current">
              <div className="grow">
                <div>{String(current.label ?? 'Current snapshot')}</div>
                <div className="snap-meta num">
                  {timePart(typeof current.createdAt === 'string' ? current.createdAt : undefined)} · current
                </div>
              </div>
            </div>
          )}
          {history.map((snapshot) => (
            <div className="snap" key={snapshot.id}>
              <div className="grow">
                <div>{snapshot.label}</div>
                <div className="snap-meta num">
                  {timePart(snapshot.createdAt)}
                  {snapshot.branchCount !== undefined
                    ? ` · ${snapshot.branchCount} branch${snapshot.branchCount === 1 ? '' : 'es'}`
                    : ''}
                </div>
              </div>
              <button
                className="btn sm snap-restore"
                disabled={restoringId !== null}
                onClick={() => void restore(snapshot)}
              >
                {restoringId === snapshot.id ? 'Restoring…' : 'Restore'}
              </button>
            </div>
          ))}
          {history.length === 0 && (
            <span className="set-note">No older snapshots yet — applied refinements land here.</span>
          )}
        </>
      )}
      {phase !== 'idle' && progressTail.length > 0 && (
        <>
          <span className="micro">Live log</span>
          <div className="log">{progressTail.join('\n')}</div>
        </>
      )}
      <span className="micro">Activity</span>
      {log.length === 0 ? (
        <div className="empty-state" style={{ margin: '18px auto' }}>
          <span>No runs yet this session.</span>
        </div>
      ) : (
        <div className="log">
          {log.map((line, i) => (
            <div key={i} className={`log-line ${line.tone}`}>
              <span className="num">{line.time}</span>  {line.message}
            </div>
          ))}
        </div>
      )}
    </>
  )
}
