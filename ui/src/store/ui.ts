import { create } from 'zustand'

export type ThemeChoice = 'system' | 'dark' | 'light'
export type Density = 'compact' | 'comfortable'
export type ToastKind = 'success' | 'warn' | 'info'

export interface Toast {
  id: number
  message: string
  kind: ToastKind
}

const THEME_KEY = 'dkw.theme'
const DENSITY_KEY = 'dkw.density'
const MOTION_KEY = 'dkw.reducedMotion'
const FIELD_HELP_KEY = 'dkw.fieldHelp'
const STABLE_COLOR_KEY = 'dkw.stableBranchColor'
const UNSTABLE_COLOR_KEY = 'dkw.unstableBranchColor'

export const DEFAULT_STABLE_COLOR = '#60a5fa'
export const DEFAULT_UNSTABLE_COLOR = '#f87171'

function readInitialColor(key: string, fallback: string): string {
  try {
    const v = localStorage.getItem(key)
    return v && /^#[0-9a-fA-F]{6}$/.test(v) ? v : fallback
  } catch {
    return fallback
  }
}

function applyTheme(theme: ThemeChoice) {
  if (theme === 'system') delete document.documentElement.dataset.theme
  else document.documentElement.dataset.theme = theme
}
function applyDensity(density: Density) {
  if (density === 'compact') delete document.documentElement.dataset.density
  else document.documentElement.dataset.density = density
}
function applyReducedMotion(reduced: boolean) {
  if (reduced) document.documentElement.dataset.reducedMotion = 'true'
  else delete document.documentElement.dataset.reducedMotion
}

function readInitial<T extends string>(key: string, allowed: readonly T[], fallback: T): T {
  try {
    const v = localStorage.getItem(key)
    return allowed.includes(v as T) ? (v as T) : fallback
  } catch {
    return fallback
  }
}

interface UiState {
  leftCollapsed: boolean
  rightCollapsed: boolean
  paletteOpen: boolean
  exportOpen: boolean
  importOpen: boolean
  theme: ThemeChoice
  density: Density
  reducedMotion: boolean
  showFieldHelp: boolean
  /** App-wide branch colors for the stability encoding (Settings → Appearance). */
  stableBranchColor: string
  unstableBranchColor: string
  toasts: Toast[]
  toggleLeft: () => void
  toggleRight: () => void
  setPaletteOpen: (open: boolean) => void
  setExportOpen: (open: boolean) => void
  setImportOpen: (open: boolean) => void
  setTheme: (theme: ThemeChoice) => void
  setDensity: (density: Density) => void
  setReducedMotion: (reduced: boolean) => void
  setShowFieldHelp: (show: boolean) => void
  setStabilityColors: (stable: string, unstable: string) => void
  toast: (message: string, kind?: ToastKind) => void
  dismissToast: (id: number) => void
}

let toastId = 0

export const useUiStore = create<UiState>((set) => ({
  leftCollapsed: window.matchMedia('(max-width: 1100px)').matches,
  rightCollapsed: window.matchMedia('(max-width: 1100px)').matches,
  paletteOpen: false,
  exportOpen: false,
  importOpen: false,
  theme: readInitial(THEME_KEY, ['system', 'dark', 'light'] as const, 'system'),
  density: readInitial(DENSITY_KEY, ['compact', 'comfortable'] as const, 'compact'),
  reducedMotion: readInitial(MOTION_KEY, ['true', 'false'] as const, 'false') === 'true',
  showFieldHelp: readInitial(FIELD_HELP_KEY, ['true', 'false'] as const, 'true') === 'true',
  stableBranchColor: readInitialColor(STABLE_COLOR_KEY, DEFAULT_STABLE_COLOR),
  unstableBranchColor: readInitialColor(UNSTABLE_COLOR_KEY, DEFAULT_UNSTABLE_COLOR),
  toasts: [],
  toggleLeft: () => set((s) => ({ leftCollapsed: !s.leftCollapsed })),
  toggleRight: () => set((s) => ({ rightCollapsed: !s.rightCollapsed })),
  setPaletteOpen: (paletteOpen) => set({ paletteOpen }),
  setExportOpen: (exportOpen) => set({ exportOpen }),
  setImportOpen: (importOpen) => set({ importOpen }),
  setTheme: (theme) => {
    try {
      localStorage.setItem(THEME_KEY, theme)
    } catch {
      /* private-mode storage failures are non-fatal */
    }
    applyTheme(theme)
    set({ theme })
  },
  setDensity: (density) => {
    try {
      localStorage.setItem(DENSITY_KEY, density)
    } catch {
      /* non-fatal */
    }
    applyDensity(density)
    set({ density })
  },
  setReducedMotion: (reducedMotion) => {
    try {
      localStorage.setItem(MOTION_KEY, String(reducedMotion))
    } catch {
      /* non-fatal */
    }
    applyReducedMotion(reducedMotion)
    set({ reducedMotion })
  },
  setShowFieldHelp: (showFieldHelp) => {
    try {
      localStorage.setItem(FIELD_HELP_KEY, String(showFieldHelp))
    } catch {
      /* non-fatal */
    }
    set({ showFieldHelp })
  },
  setStabilityColors: (stableBranchColor, unstableBranchColor) => {
    try {
      localStorage.setItem(STABLE_COLOR_KEY, stableBranchColor)
      localStorage.setItem(UNSTABLE_COLOR_KEY, unstableBranchColor)
    } catch {
      /* non-fatal */
    }
    set({ stableBranchColor, unstableBranchColor })
  },
  toast: (message, kind = 'success') => {
    const id = ++toastId
    set((s) => ({ toasts: [...s.toasts, { id, message, kind }] }))
    setTimeout(() => {
      useUiStore.getState().dismissToast(id)
    }, 4200)
  },
  dismissToast: (id) => set((s) => ({ toasts: s.toasts.filter((t) => t.id !== id) })),
}))

// Re-apply persisted appearance on module load (index.html already did the
// theme/density stamp pre-paint; this covers reduced motion and keeps the
// three attributes consistent with the store).
applyTheme(useUiStore.getState().theme)
applyDensity(useUiStore.getState().density)
applyReducedMotion(useUiStore.getState().reducedMotion)
