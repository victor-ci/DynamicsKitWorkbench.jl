import { useUiStore, type Density, type ThemeChoice } from '../store/ui'

export function SettingsPage() {
  const { theme, setTheme, density, setDensity, reducedMotion, setReducedMotion } = useUiStore()

  return (
    <main className="page-doc">
      <div className="doc-head">
        <h1>Settings</h1>
      </div>
      <div className="settings-grid">
        <div className="set-card">
          <h3>Appearance</h3>
          <div className="field">
            <label htmlFor="setTheme">Theme</label>
            <select
              id="setTheme"
              value={theme}
              onChange={(e) => setTheme(e.target.value as ThemeChoice)}
            >
              <option value="system">Follow system</option>
              <option value="dark">Dark</option>
              <option value="light">Light</option>
            </select>
          </div>
          <div className="field">
            <label htmlFor="setDensity">Density</label>
            <select
              id="setDensity"
              value={density}
              onChange={(e) => setDensity(e.target.value as Density)}
            >
              <option value="compact">Compact</option>
              <option value="comfortable">Comfortable</option>
            </select>
          </div>
          <div className="field">
            <label htmlFor="setMotion">Reduce motion</label>
            <label className="switch">
              <input
                id="setMotion"
                type="checkbox"
                checked={reducedMotion}
                onChange={(e) => setReducedMotion(e.target.checked)}
              />
              <span className="track" />
            </label>
          </div>
        </div>
        <div className="set-card">
          <h3>Compute defaults</h3>
          <p className="set-note">
            Threads, default solver, and Newton tolerances move here from the per-run Solver
            section. They port together with the settings sections.
          </p>
        </div>
        <div className="set-card">
          <h3>Result cache</h3>
          <p className="set-note">
            Cache usage and clearing controls port with the cache phase; the server already exposes
            <span className="mono"> /api/cache/clear</span>.
          </p>
        </div>
      </div>
    </main>
  )
}
