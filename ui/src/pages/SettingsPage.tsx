import { useCallback, useEffect, useState } from 'react'
import { getCacheStats, postCacheClear } from '../api/client'
import type { CacheStats } from '../api/types'
import { useCatalogStore, selectedAnalysis, selectedSystem, analysisLabel } from '../store/catalog'
import { buildRunRequest } from '../store/run-action'
import { useRunStore } from '../store/run'
import { useUiStore, type Density, type ThemeChoice } from '../store/ui'
import { gpuAvailabilityStatus, gpuEligibleAnalysesCopy } from '../schema/compute-backend'

function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`
}

function CacheCard() {
  const status = useCatalogStore((s) => s.status)
  const analysis = useCatalogStore(selectedAnalysis)
  const system = useCatalogStore(selectedSystem)
  const toast = useUiStore((s) => s.toast)
  const addLog = useRunStore((s) => s.addLog)
  const [stats, setStats] = useState<CacheStats | null>(null)
  const [busy, setBusy] = useState<'matching' | 'all' | null>(null)
  const [confirmAll, setConfirmAll] = useState(false)

  const refresh = useCallback(async () => {
    try {
      setStats(await getCacheStats())
    } catch {
      setStats(null)
    }
  }, [])

  useEffect(() => {
    if (status === 'online') void refresh()
  }, [status, refresh])

  const clear = async (scope: 'matching' | 'all') => {
    if (busy) return
    if (scope === 'all' && !confirmAll) {
      setConfirmAll(true)
      setTimeout(() => setConfirmAll(false), 4000)
      return
    }
    setConfirmAll(false)
    const payload = scope === 'matching' ? buildRunRequest() : {}
    if (scope === 'matching' && !payload) {
      toast('Select a system and analysis first — matching uses the current configuration', 'warn')
      return
    }
    setBusy(scope)
    try {
      const data = await postCacheClear(scope, (payload ?? {}) as Record<string, unknown>)
      const removed = data.cleared?.removedCount ?? 0
      addLog(
        `Cleared ${removed} cached artifact${removed === 1 ? '' : 's'} (${scope} scope).`,
        'success',
      )
      toast(
        removed > 0
          ? `Cleared ${removed} cached artifact${removed === 1 ? '' : 's'}`
          : 'Nothing matched — cache unchanged',
        removed > 0 ? 'success' : 'warn',
      )
      await refresh()
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Cache clear failed — see the activity log', 'warn')
    } finally {
      setBusy(null)
    }
  }

  const total = stats?.totalBytes ?? 0
  return (
    <div className="set-card">
      <h3>Result cache</h3>
      {status !== 'online' ? (
        <p className="set-note">Cache usage needs the Julia server.</p>
      ) : stats === null ? (
        <p className="set-note">Loading cache usage…</p>
      ) : (
        <>
          <div className="meter cache-meter">
            {stats.caches.map(
              (cache, index) =>
                cache.sizeBytes > 0 && (
                  <i
                    key={cache.key}
                    style={{
                      width: `${(cache.sizeBytes / Math.max(1, total)) * 100}%`,
                      opacity: 1 - index * 0.18,
                    }}
                    title={`${cache.label}: ${formatBytes(cache.sizeBytes)}`}
                  />
                ),
            )}
          </div>
          <span className="set-note num">
            {formatBytes(total)} across {stats.totalFiles} file{stats.totalFiles === 1 ? '' : 's'}
          </span>
          <div className="cache-rows">
            {stats.caches.map((cache) => (
              <div className="cache-row num" key={cache.key}>
                <span>{cache.label}</span>
                <span>
                  {cache.fileCount} · {formatBytes(cache.sizeBytes)}
                </span>
              </div>
            ))}
          </div>
        </>
      )}
      <div style={{ display: 'flex', gap: 6 }}>
        <button
          className="btn sm"
          disabled={busy !== null || status !== 'online'}
          title={
            analysis && system
              ? `Clear artifacts matching ${analysis.label} on ${system.label} with the current configuration`
              : undefined
          }
          onClick={() => void clear('matching')}
        >
          {busy === 'matching' ? 'Clearing…' : 'Clear matching'}
        </button>
        <button
          className={'btn sm ' + (confirmAll ? 'danger' : 'ghost')}
          disabled={busy !== null || status !== 'online'}
          onClick={() => void clear('all')}
        >
          {busy === 'all' ? 'Clearing…' : confirmAll ? 'Really clear all?' : 'Clear all…'}
        </button>
      </div>
      <p className="set-note">
        Cached results make repeat runs instant; clearing forces the next run to recompute.
        &ldquo;Matching&rdquo; clears only artifacts for the current system, analysis, and
        configuration.
      </p>
    </div>
  )
}

export function SettingsPage() {
  const {
    theme,
    setTheme,
    density,
    setDensity,
    reducedMotion,
    setReducedMotion,
    showFieldHelp,
    setShowFieldHelp,
    threadedDefault,
    setThreadedDefault,
    gpuDefault,
    setGpuDefault,
  } = useUiStore()
  const computeCapabilities = useCatalogStore((s) => s.computeCapabilities)
  const optionSchema = useCatalogStore((s) => s.optionSchema)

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
            <label htmlFor="setFieldHelp">Field help markers (?)</label>
            <label className="switch">
              <input
                id="setFieldHelp"
                type="checkbox"
                checked={showFieldHelp}
                onChange={(e) => setShowFieldHelp(e.target.checked)}
              />
              <span className="track" />
            </label>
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
          <div className="field">
            <label htmlFor="setThreaded">Threaded runs</label>
            <label className="switch">
              <input
                id="setThreaded"
                type="checkbox"
                checked={threadedDefault}
                onChange={(e) => setThreadedDefault(e.target.checked)}
              />
              <span className="track" />
            </label>
          </div>
          <p className="set-note">
            Applies to newly initialized run configurations. A per-run override lives in the
            Configure panel under Solver &amp; compute → Advanced.
          </p>
          <div className="field">
            <label htmlFor="setGpu">Use GPU when available</label>
            <label className="switch">
              <input
                id="setGpu"
                type="checkbox"
                checked={gpuDefault}
                onChange={(e) => setGpuDefault(e.target.checked)}
              />
              <span className="track" />
            </label>
          </div>
          <p className="set-note">{gpuAvailabilityStatus(computeCapabilities, optionSchema, analysisLabel)}</p>
          <p className="set-note">
            Applies to newly initialized run configurations for {gpuEligibleAnalysesCopy(optionSchema, analysisLabel)} —
            the only analyses with a GPU-capable implementation. A per-run override (CPU, Auto, or a
            specific detected vendor) lives in those analyses' Configure panel under Advanced.
          </p>
        </div>
        <CacheCard />
      </div>
    </main>
  )
}
