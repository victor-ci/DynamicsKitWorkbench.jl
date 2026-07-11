import { useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useConfigStore } from '../store/config'
import { useRunStore } from '../store/run'
import { startAnalysisRun } from '../store/run-action'
import { useUiStore, type ThemeChoice } from '../store/ui'
import { IconMoon, IconRun, IconSearch, IconSun, IconThemeAuto } from './Icons'
import { Tip } from './Tip'

const THEME_CYCLE: Record<ThemeChoice, ThemeChoice> = {
  system: 'dark',
  dark: 'light',
  light: 'system',
}
const THEME_TITLE: Record<ThemeChoice, string> = {
  system: 'Theme: follow system',
  dark: 'Theme: dark',
  light: 'Theme: light',
}

export function TopBar() {
  const status = useCatalogStore((s) => s.status)
  const system = useCatalogStore(selectedSystem)
  const analysis = useCatalogStore(selectedAnalysis)
  const { theme, setTheme, setPaletteOpen } = useUiStore()
  const runPhase = useRunStore((s) => s.phase)
  const elapsedMs = useRunStore((s) => s.elapsedMs)
  const abort = useRunStore((s) => s.abort)
  const invalidFieldCount = useConfigStore((s) => Object.keys(s.fieldErrors).length)

  const ThemeIcon = theme === 'dark' ? IconMoon : theme === 'light' ? IconSun : IconThemeAuto

  // The chip reports run state; server connectivity lives in the dot by the
  // Run button (hover/focus for detail).
  let chipClass = 'status-chip'
  let chipText: string
  if (runPhase === 'stopping') {
    chipClass += ' running'
    chipText = 'Stopping…'
  } else if (runPhase === 'running') {
    chipClass += ' running'
    chipText = `Running · ${Math.floor(elapsedMs / 1000)}s`
  } else {
    chipText = 'Idle'
  }
  const connText =
    status === 'online'
      ? 'Server connected'
      : status === 'connecting'
        ? 'Connecting to the Julia server…'
        : 'Server offline — start it with examples/workbench.jl; the app retries every 10s.'

  return (
    <header className="topbar">
      <span className="crumb-chip">
        <b>{system?.label ?? '—'}</b>
      </span>
      <span className="crumb-sep">▸</span>
      <span className="crumb-chip">{analysis?.label ?? '—'}</span>
      <div className="grow" />
      <button className="search-btn" onClick={() => setPaletteOpen(true)}>
        <IconSearch />
        Search or run a command
        <kbd>⌘K</kbd>
      </button>
      <span className={chipClass}>
        <span className="dot" />
        <span className="num">{chipText}</span>
      </span>
      <Tip text={connText}>
        <span className={`conn-dot ${status}`} tabIndex={0} aria-label={connText} />
      </Tip>
      {runPhase === 'idle' ? (
        <button
          className="btn primary"
          onClick={startAnalysisRun}
          disabled={status !== 'online' || invalidFieldCount > 0}
          title={
            invalidFieldCount > 0
              ? `Fix ${invalidFieldCount} invalid input${invalidFieldCount === 1 ? '' : 's'} in the Configure panel first`
              : 'Run the analysis (⌘⏎ / Ctrl+Enter)'
          }
        >
          <IconRun />
          Run
        </button>
      ) : (
        <button className="btn danger" onClick={() => void abort()} disabled={runPhase === 'stopping'}>
          {runPhase === 'stopping' ? 'Stopping…' : 'Stop'}
        </button>
      )}
      <button
        className="icon-btn"
        title={THEME_TITLE[theme]}
        aria-label={THEME_TITLE[theme]}
        onClick={() => setTheme(THEME_CYCLE[theme])}
      >
        <ThemeIcon />
      </button>
    </header>
  )
}
