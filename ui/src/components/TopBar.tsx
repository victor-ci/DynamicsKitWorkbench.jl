import { useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useUiStore, type ThemeChoice } from '../store/ui'
import { IconMoon, IconRun, IconSearch, IconSun, IconThemeAuto } from './Icons'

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

function statusLabel(status: 'connecting' | 'online' | 'offline') {
  if (status === 'online') return 'Idle'
  if (status === 'connecting') return 'Connecting…'
  return 'Server offline'
}

export function TopBar() {
  const status = useCatalogStore((s) => s.status)
  const system = useCatalogStore(selectedSystem)
  const analysis = useCatalogStore(selectedAnalysis)
  const { theme, setTheme, setPaletteOpen, toast } = useUiStore()

  const ThemeIcon = theme === 'dark' ? IconMoon : theme === 'light' ? IconSun : IconThemeAuto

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
      <span className={'status-chip' + (status === 'offline' ? ' offline' : '')}>
        <span className="dot" />
        <span>{statusLabel(status)}</span>
      </span>
      <button
        className="btn primary"
        onClick={() => toast('The analysis runner ports in the next phase', 'warn')}
      >
        <IconRun />
        Run
      </button>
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
