import { useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useRunStore } from '../store/run'
import { useUiStore, type ThemeChoice } from '../store/ui'
import { IconMoon, IconSearch, IconSun, IconThemeAuto } from './Icons'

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

  const ThemeIcon = theme === 'dark' ? IconMoon : theme === 'light' ? IconSun : IconThemeAuto

  let chipClass = 'status-chip'
  let chipText: string
  if (status === 'offline') {
    chipClass += ' offline'
    chipText = 'Server offline'
  } else if (runPhase === 'stopping') {
    chipClass += ' running'
    chipText = 'Stopping…'
  } else if (runPhase === 'running') {
    chipClass += ' running'
    chipText = `Running · ${Math.floor(elapsedMs / 1000)}s`
  } else if (status === 'connecting') {
    chipText = 'Connecting…'
  } else {
    chipText = 'Idle'
  }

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
