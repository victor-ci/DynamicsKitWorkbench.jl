import { useCallback, useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { getSessions, postDeleteSession, postLoadSession, postSaveSession } from '../api/client'
import type { SessionListItem } from '../api/types'
import { analysisLabel, useCatalogStore } from '../store/catalog'
import { useRunStore } from '../store/run'
import { adoptSession, plotControlsSnapshot } from '../store/session-actions'
import { useUiStore } from '../store/ui'

function formatSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return '—'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

function formatWhen(item: SessionListItem): string {
  const stamp = item.savedAt ?? item.modifiedAt
  const match = stamp?.match(/^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})/)
  return match ? `${match[1]} ${match[2]}` : (stamp ?? '—')
}

export function SessionsPage() {
  const status = useCatalogStore((s) => s.status)
  const session = useRunStore((s) => s.session)
  const addLog = useRunStore((s) => s.addLog)
  const toast = useUiStore((s) => s.toast)
  const navigate = useNavigate()

  const [items, setItems] = useState<SessionListItem[] | null>(null)
  const [listError, setListError] = useState<string | null>(null)
  const [saveName, setSaveName] = useState('')
  const [pathInput, setPathInput] = useState('')
  const [busy, setBusy] = useState<string | null>(null)
  const [confirmPath, setConfirmPath] = useState<string | null>(null)

  const refresh = useCallback(async () => {
    try {
      const data = await getSessions()
      setItems(data.items ?? [])
      setListError(null)
    } catch (error) {
      setListError(error instanceof Error ? error.message : String(error))
    }
  }, [])

  useEffect(() => {
    if (status === 'online') void refresh()
  }, [status, refresh])

  const saveCurrent = async () => {
    if (!session || !saveName.trim() || busy) return
    setBusy('save')
    try {
      await postSaveSession(session.id, {
        name: saveName.trim(),
        uiState: {
          ...((session.uiState as Record<string, unknown> | undefined) ?? {}),
          plotControls: plotControlsSnapshot(),
        },
      })
      addLog(`Saved session “${saveName.trim()}”.`, 'success')
      toast(`Saved “${saveName.trim()}”`)
      setSaveName('')
      await refresh()
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Save failed — see the activity log', 'warn')
    } finally {
      setBusy(null)
    }
  }

  const load = async (filePath: string, label: string) => {
    if (busy) return
    setBusy(filePath)
    try {
      const data = await postLoadSession(filePath)
      adoptSession(data.session, label)
      navigate('/')
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Load failed — see the activity log', 'warn')
    } finally {
      setBusy(null)
    }
  }

  const remove = async (item: SessionListItem) => {
    if (busy) return
    if (confirmPath !== item.filePath) {
      setConfirmPath(item.filePath)
      setTimeout(() => setConfirmPath((current) => (current === item.filePath ? null : current)), 4000)
      return
    }
    setBusy(item.filePath)
    setConfirmPath(null)
    try {
      const data = await postDeleteSession(item.filePath)
      setItems(data.items ?? [])
      addLog(`Deleted session “${item.name}”.`)
      toast(`Deleted “${item.name}”`, 'warn')
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Delete failed — see the activity log', 'warn')
    } finally {
      setBusy(null)
    }
  }

  return (
    <main className="page-doc">
      <div className="doc-head">
        <h1>Sessions</h1>
        <div className="grow" />
        <input
          type="text"
          placeholder="Name this session…"
          aria-label="Session name"
          value={saveName}
          disabled={!session}
          title={session ? undefined : 'Run an analysis first — there is nothing to save yet'}
          onChange={(e) => setSaveName(e.target.value)}
          onKeyDown={(e) => e.key === 'Enter' && void saveCurrent()}
        />
        <button
          className="btn primary"
          disabled={!session || !saveName.trim() || busy !== null}
          onClick={() => void saveCurrent()}
        >
          {busy === 'save' ? 'Saving…' : 'Save current session'}
        </button>
      </div>

      {status !== 'online' ? (
        <div className="empty-state" style={{ margin: '48px auto' }}>
          <span>
            <b>Sessions need the Julia server.</b>
          </span>
        </div>
      ) : listError ? (
        <div className="empty-state" style={{ margin: '48px auto' }}>
          <span>{listError}</span>
          <button className="btn" onClick={() => void refresh()}>
            Retry
          </button>
        </div>
      ) : items === null ? (
        <div className="empty-state" style={{ margin: '48px auto' }}>
          <span>Loading sessions…</span>
        </div>
      ) : items.length === 0 ? (
        <div className="empty-state" style={{ margin: '48px auto' }}>
          <span>
            <b>No saved sessions yet.</b>
          </span>
          <span>Run an analysis, then name and save it above — it will appear here.</span>
        </div>
      ) : (
        <div className="table-wrap">
          <table className="data">
            <thead>
              <tr>
                <th>Session</th>
                <th>System</th>
                <th>Analysis</th>
                <th style={{ textAlign: 'right' }}>Snapshots</th>
                <th>Saved</th>
                <th style={{ textAlign: 'right' }}>Size</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              {items.map((item) => (
                <tr key={item.filePath}>
                  <td>
                    <b>{item.name}</b>
                  </td>
                  <td>{item.systemLabel ?? item.systemKey ?? '—'}</td>
                  <td>{item.analysisType ? analysisLabel(item.analysisType) : '—'}</td>
                  <td className="num" style={{ textAlign: 'right' }}>
                    {item.historyLength !== undefined ? item.historyLength + 1 : '—'}
                  </td>
                  <td className="num">{formatWhen(item)}</td>
                  <td className="num" style={{ textAlign: 'right' }}>
                    {formatSize(item.sizeBytes)}
                  </td>
                  <td>
                    <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                      <button
                        className="btn sm"
                        disabled={busy !== null}
                        onClick={() => void load(item.filePath, item.name)}
                      >
                        {busy === item.filePath ? 'Loading…' : 'Load'}
                      </button>
                      <button
                        className={'btn sm ' + (confirmPath === item.filePath ? 'danger' : 'ghost')}
                        disabled={busy !== null}
                        onClick={() => void remove(item)}
                      >
                        {confirmPath === item.filePath ? 'Really delete?' : 'Delete'}
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="doc-head" style={{ marginTop: 8 }}>
        <span className="micro">Load from file</span>
        <input
          type="text"
          className="mono-input"
          style={{ flex: 1, maxWidth: 520 }}
          placeholder="/path/to/session.jld2"
          aria-label="Session file path"
          value={pathInput}
          onChange={(e) => setPathInput(e.target.value)}
          onKeyDown={(e) =>
            e.key === 'Enter' && pathInput.trim() && void load(pathInput.trim(), pathInput.trim())
          }
        />
        <button
          className="btn"
          disabled={!pathInput.trim() || busy !== null}
          onClick={() => void load(pathInput.trim(), pathInput.trim())}
        >
          Load file
        </button>
      </div>
      <p className="set-note">
        Saved sessions live in the server&rsquo;s session directory and include the run
        configuration and plot-control state; loading one restores all of it and makes the session
        active in the workbench.
      </p>
    </main>
  )
}
