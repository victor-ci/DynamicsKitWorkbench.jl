import { useEffect } from 'react'
import { Route, Routes } from 'react-router-dom'
import { NavRail } from './components/NavRail'
import { TopBar } from './components/TopBar'
import { CommandPalette } from './components/CommandPalette'
import { ExportModal } from './components/ExportModal'
import { ImportModal } from './components/ImportModal'
import { Toasts } from './components/Toasts'
import { WorkbenchPage } from './pages/WorkbenchPage'
import { SystemsPage } from './pages/SystemsPage'
import { SessionsPage } from './pages/SessionsPage'
import { SettingsPage } from './pages/SettingsPage'
import { isEditableTarget } from './keyboard-utils'
import { useCatalogStore } from './store/catalog'
import { useRefineStore } from './store/refine'
import { startAnalysisRun } from './store/run-action'
import { useUiStore } from './store/ui'

export default function App() {
  // Boot the catalog; keep retrying quietly while the server is unreachable.
  useEffect(() => {
    void useCatalogStore.getState().refresh()
    const timer = setInterval(() => {
      if (useCatalogStore.getState().status === 'offline') {
        void useCatalogStore.getState().refresh()
      }
    }, 10_000)
    return () => clearInterval(timer)
  }, [])

  // Global shortcuts: ⌘K / Ctrl+K opens the command palette, ⌘⏎ / Ctrl+Enter
  // runs the analysis (deliberate chord — plain Enter never runs anything,
  // avoiding the legacy Enter-to-run surprise), Escape closes/clears.
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault()
        useUiStore.getState().setPaletteOpen(true)
      } else if ((e.metaKey || e.ctrlKey) && e.key === 'Enter') {
        e.preventDefault()
        startAnalysisRun()
      } else if (e.key === 'Escape') {
        const ui = useUiStore.getState()
        if (ui.paletteOpen) {
          ui.setPaletteOpen(false)
        } else if (ui.exportOpen) {
          ui.setExportOpen(false)
        } else if (ui.importOpen) {
          ui.setImportOpen(false)
        } else if (!isEditableTarget(e.target) && useRefineStore.getState().selection) {
          // PlotSurface removes the corresponding Plotly overlay.
          useRefineStore.getState().setSelection(null)
        }
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [])

  return (
    <div className="app">
      <NavRail />
      <div className="main-col">
        <TopBar />
        <Routes>
          <Route path="/" element={<WorkbenchPage />} />
          <Route path="/systems" element={<SystemsPage />} />
          <Route path="/sessions" element={<SessionsPage />} />
          <Route path="/settings" element={<SettingsPage />} />
        </Routes>
      </div>
      <CommandPalette />
      <ExportModal />
      <ImportModal />
      <Toasts />
    </div>
  )
}
