import { useEffect, useMemo, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { getRun } from '../api/client'
import { useCatalogStore } from '../store/catalog'
import { useRunStore } from '../store/run'
import { startAnalysisRun } from '../store/run-action'
import { useUiStore } from '../store/ui'

interface Command {
  id: string
  category: string
  label: string
  hint?: string
  run: () => void
}

export function CommandPalette() {
  const open = useUiStore((s) => s.paletteOpen)
  const setOpen = useUiStore((s) => s.setPaletteOpen)
  const { toggleLeft, toggleRight, setTheme, toast } = useUiStore()
  const refresh = useCatalogStore((s) => s.refresh)
  const navigate = useNavigate()

  const [query, setQuery] = useState('')
  const [sel, setSel] = useState(0)
  const inputRef = useRef<HTMLInputElement>(null)

  const commands = useMemo<Command[]>(
    () => [
      {
        id: 'run',
        category: 'Run',
        label: 'Run analysis',
        hint: '⏎',
        run: startAnalysisRun,
      },
      {
        id: 'stop',
        category: 'Run',
        label: 'Stop current run',
        run: () => void useRunStore.getState().abort(),
      },
      {
        id: 'export',
        category: 'Export',
        label: 'Export figure…',
        run: () => {
          const session = useRunStore.getState().session
          if (!session) {
            toast('Run an analysis first — there is nothing to export yet', 'warn')
          } else if ((session.plot as { kind?: string } | undefined)?.kind === 'certificate') {
            toast('Figure export is unavailable for structured certificates; save the session to preserve its data.', 'warn')
          } else {
            useUiStore.getState().setExportOpen(true)
          }
        },
      },
      {
        id: 'import-system',
        category: 'Systems',
        label: 'Import system model…',
        run: () => useUiStore.getState().setImportOpen(true),
      },
      {
        id: 'clear-session',
        category: 'Session',
        label: 'Clear session view',
        run: () => {
          const run = useRunStore.getState()
          if (!run.session) return
          run.clearSession()
          run.addLog('Cleared the session view (the server keeps the session).')
          toast('Session view cleared', 'warn')
        },
      },
      {
        id: 'refresh-session',
        category: 'Session',
        label: 'Refresh session from server',
        run: () => {
          const run = useRunStore.getState()
          const id = run.session?.id
          if (!id) return
          void getRun(id).then(
            (data) => {
              run.setSession(data.session)
              toast('Session refreshed')
            },
            () => toast('Could not refresh — the session is gone from the server', 'warn'),
          )
        },
      },
      {
        id: 'save-session',
        category: 'Session',
        label: 'Save session…',
        run: () => {
          if (useRunStore.getState().session) navigate('/sessions')
          else toast('Run an analysis first — there is nothing to save yet', 'warn')
        },
      },
      { id: 'go-workbench', category: 'Go to', label: 'Workbench', run: () => navigate('/') },
      { id: 'go-systems', category: 'Go to', label: 'Systems', run: () => navigate('/systems') },
      { id: 'go-sessions', category: 'Go to', label: 'Sessions', run: () => navigate('/sessions') },
      { id: 'go-settings', category: 'Go to', label: 'Settings', run: () => navigate('/settings') },
      { id: 'panel-left', category: 'View', label: 'Toggle configure panel', run: toggleLeft },
      { id: 'panel-right', category: 'View', label: 'Toggle inspect panel', run: toggleRight },
      { id: 'theme-system', category: 'Theme', label: 'Follow system theme', run: () => setTheme('system') },
      { id: 'theme-dark', category: 'Theme', label: 'Dark theme', run: () => setTheme('dark') },
      { id: 'theme-light', category: 'Theme', label: 'Light theme', run: () => setTheme('light') },
      {
        id: 'reconnect',
        category: 'Server',
        label: 'Reconnect to server',
        run: () => {
          void refresh()
          toast('Reconnecting…', 'info')
        },
      },
    ],
    [navigate, refresh, setTheme, toast, toggleLeft, toggleRight],
  )

  const matches = useMemo(() => {
    const q = query.trim().toLowerCase()
    if (!q) return commands
    return commands.filter((c) => `${c.category} ${c.label}`.toLowerCase().includes(q))
  }, [commands, query])

  useEffect(() => {
    if (open) {
      setQuery('')
      setSel(0)
      // Focus after the overlay renders.
      requestAnimationFrame(() => inputRef.current?.focus())
    }
  }, [open])

  useEffect(() => {
    setSel(0)
  }, [query])

  if (!open) return null

  const runCommand = (cmd: Command) => {
    setOpen(false)
    cmd.run()
  }

  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === 'ArrowDown') {
      e.preventDefault()
      setSel((s) => Math.min(s + 1, matches.length - 1))
    } else if (e.key === 'ArrowUp') {
      e.preventDefault()
      setSel((s) => Math.max(s - 1, 0))
    } else if (e.key === 'Enter' && matches[sel]) {
      e.preventDefault()
      runCommand(matches[sel])
    }
  }

  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && setOpen(false)}>
      <div className="palette" role="dialog" aria-label="Command palette">
        <input
          ref={inputRef}
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={onKeyDown}
          placeholder="Type a command or search…"
          autoComplete="off"
        />
        <div className="cmd-list">
          {matches.length === 0 && <div className="cmd-empty">No matching commands.</div>}
          {matches.map((c, i) => (
            <button
              key={c.id}
              className={'cmd' + (i === sel ? ' sel' : '')}
              onMouseEnter={() => setSel(i)}
              onClick={() => runCommand(c)}
            >
              <span className="cat">{c.category}</span>
              {c.label}
              {c.hint && <span className="hint">{c.hint}</span>}
            </button>
          ))}
        </div>
      </div>
    </div>
  )
}
