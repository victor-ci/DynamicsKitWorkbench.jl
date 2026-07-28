import { create } from 'zustand'
import { getActiveProgress, postAbort, postRun } from '../api/client'
import type { RunRequest, SessionPayload } from '../api/types'
import type { BranchLike } from '../plot/branch-visibility-utils'
import { useBranchViewStore } from './branch-view'
import { analysisLabel } from './catalog'
import { useUiStore } from './ui'

/** Keep the branch-visibility state coherent with the session that just
 * arrived: full reset on a new session, prune on same-session updates. */
function syncBranchView(session: SessionPayload) {
  const plot = session.plot as { currentSnapshot?: { branches?: BranchLike[] } } | undefined
  useBranchViewStore.getState().syncSession(session.id, plot?.currentSnapshot?.branches ?? [])
}

export type RunPhase = 'idle' | 'running' | 'stopping'
export type LogTone = 'info' | 'success' | 'error' | 'muted'

export interface LogLine {
  time: string
  message: string
  tone: LogTone
}

export interface LastRun {
  outcome: 'complete' | 'aborted' | 'error'
  durationMs: number
  cacheHit: boolean
}

export function formatDurationMs(ms: number): string {
  if (!Number.isFinite(ms) || ms < 0) return '—'
  if (ms < 1000) return `${Math.round(ms)} ms`
  if (ms < 60_000) return `${(ms / 1000).toFixed(1)} s`
  return `${Math.floor(ms / 60_000)} m ${Math.round((ms % 60_000) / 1000)} s`
}

export function preserveClientDerivedFrom(
  incoming: SessionPayload,
  current: SessionPayload | null,
): SessionPayload {
  if (!current || current.id !== incoming.id) return incoming
  const currentDerived = (current.uiState as { derivedFrom?: unknown } | undefined)?.derivedFrom
  const incomingDerived = (incoming.uiState as { derivedFrom?: unknown } | undefined)?.derivedFrom
  if (currentDerived == null || incomingDerived != null) return incoming
  return {
    ...incoming,
    uiState: {
      ...((incoming.uiState as Record<string, unknown> | undefined) ?? {}),
      derivedFrom: currentDerived,
    },
  }
}

interface RunState {
  phase: RunPhase
  session: SessionPayload | null
  /** Validation or server errors for the run banner (null = no error). */
  runError: string[] | null
  progressLabel: string | null
  progressTail: string[]
  elapsedMs: number
  lastRun: LastRun | null
  log: LogLine[]
  run: (request: RunRequest) => Promise<void>
  abort: () => Promise<void>
  setRunError: (errors: string[] | null) => void
  addLog: (message: string, tone?: LogTone) => void
  /** Replace the session (refinement preview/apply, refresh) and keep the
   * branch-visibility state coherent with it. */
  setSession: (session: SessionPayload) => void
  /** Drop the active session view (the server keeps its copy). */
  clearSession: () => void
  /** Provenance stamped onto the next completed run's uiState (slice
   * drill-downs record their source map here; consumed once). */
  pendingDerivedFrom: Record<string, unknown> | null
  setPendingDerivedFrom: (derived: Record<string, unknown> | null) => void
}

let pollTimer: ReturnType<typeof setInterval> | null = null
let elapsedTimer: ReturnType<typeof setInterval> | null = null

function stopTimers() {
  if (pollTimer !== null) clearInterval(pollTimer)
  if (elapsedTimer !== null) clearInterval(elapsedTimer)
  pollTimer = null
  elapsedTimer = null
}

/** Phase text if the server tagged one, otherwise the last non-empty log
 * line, truncated — same derivation as the legacy deriveProgressLabel. */
function deriveProgressLabel(phase: string, tail: string[]): string | null {
  const trimmed = phase.trim()
  if (trimmed) return trimmed
  for (let idx = tail.length - 1; idx >= 0; idx -= 1) {
    const line = (tail[idx] ?? '').trim()
    if (line) return line.slice(0, 64)
  }
  return null
}

const timestamp = () => new Date().toTimeString().slice(0, 8)

/** Start the shared run/preview timer, progress polling, and visible phase. */
export function beginRunPhase(): number {
  stopTimers()
  useRunStore.setState({ phase: 'running', runError: null, progressLabel: null, progressTail: [], elapsedMs: 0 })
  const startedAt = Date.now()
  elapsedTimer = setInterval(() => useRunStore.setState({ elapsedMs: Date.now() - startedAt }), 1000)

  // Poll the phase-tagged log tail while the request is in flight.
  let pollInFlight = false
  const pollTick = async () => {
    if (pollInFlight) return
    pollInFlight = true
    try {
      const progress = await getActiveProgress()
      const label = deriveProgressLabel(progress.phase ?? '', progress.tail ?? [])
      useRunStore.setState((s) => ({
        progressLabel: label ?? s.progressLabel,
        progressTail: progress.tail ?? [],
      }))
    } catch {
      /* transient poll failures are ignored */
    } finally {
      pollInFlight = false
    }
  }
  pollTimer = setInterval(() => void pollTick(), 5000)
  void pollTick()
  return startedAt
}

export function endRunPhase(): void {
  stopTimers()
  useRunStore.setState({ phase: 'idle', progressLabel: null, progressTail: [], elapsedMs: 0 })
}

export const useRunStore = create<RunState>((set, get) => ({
  phase: 'idle',
  session: null,
  runError: null,
  progressLabel: null,
  progressTail: [],
  elapsedMs: 0,
  lastRun: null,
  log: [],
  pendingDerivedFrom: null,
  setPendingDerivedFrom: (pendingDerivedFrom) => set({ pendingDerivedFrom }),
  addLog: (message, tone = 'info') =>
    set((s) => ({ log: [{ time: timestamp(), message, tone }, ...s.log].slice(0, 200) })),
  setRunError: (runError) => set({ runError }),
  setSession: (session) => {
    syncBranchView(session)
    set({ session })
  },
  clearSession: () => set({
    session: null,
    lastRun: null,
    runError: null,
    pendingDerivedFrom: null,
  }),
  run: async (request) => {
    if (get().phase !== 'idle') return
    const toast = useUiStore.getState().toast
    get().addLog(`Starting ${analysisLabel(request.analysisType)} run…`)
    const startedAt = beginRunPhase()

    try {
      const data = await postRun(request)
      if ('aborted' in data && data.aborted) {
        // Clean abort: the server kept the previous session; leave ours alone.
        set({ lastRun: { outcome: 'aborted', durationMs: Date.now() - startedAt, cacheHit: false }, pendingDerivedFrom: null })
        get().addLog('Analysis stopped before completion.', 'muted')
        toast('Run stopped — previous results kept', 'warn')
        return
      }
      const session = data.session
      const runtime = Number(session.analysisRuntimeMs)
      const durationMs = Number.isFinite(runtime) ? runtime : Date.now() - startedAt
      // Slice provenance: stamp the source-map pointer onto the session so
      // the back-to-map chip can round-trip (legacy pendingDerivedFrom).
      const derived = get().pendingDerivedFrom
      if (derived) {
        session.uiState = { ...((session.uiState as Record<string, unknown>) ?? {}), derivedFrom: derived }
        set({ pendingDerivedFrom: null })
      }
      syncBranchView(session)
      set({
        session,
        lastRun: { outcome: 'complete', durationMs, cacheHit: !!session.cacheHit },
      })
      const cacheSuffix = session.cacheHit ? ' (cached)' : ''
      get().addLog(
        `Analysis complete: ${analysisLabel(session.analysisType)} for ${session.systemLabel ?? session.systemKey} in ${formatDurationMs(durationMs)}${cacheSuffix}.`,
        'success',
      )
      toast(`${analysisLabel(session.analysisType)} complete in ${formatDurationMs(durationMs)}${cacheSuffix}`)
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      set({
        runError: [message],
        lastRun: { outcome: 'error', durationMs: Date.now() - startedAt, cacheHit: false },
        pendingDerivedFrom: null,
      })
      get().addLog(message, 'error')
    } finally {
      endRunPhase()
    }
  },
  abort: async () => {
    if (get().phase !== 'running') return
    // The run POST stays in flight; this only sets the server-side cancel
    // flag. The run resolves with {aborted: true} at the next checkpoint.
    set({ phase: 'stopping' })
    try {
      await postAbort()
      get().addLog('Stop requested — finishing the current step…', 'muted')
    } catch (error) {
      set({ phase: 'running' })
      get().addLog(
        `Could not request stop: ${error instanceof Error ? error.message : String(error)}`,
        'error',
      )
    }
  },
}))
