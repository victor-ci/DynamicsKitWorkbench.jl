import { create } from 'zustand'
import { postLoadSession } from '../api/client'
import type { SessionListItem, SessionPayload } from '../api/types'
import { useRunStore } from './run'
import { useUiStore } from './ui'

/** A saved session rendered behind the current plot for comparison. The full
 * payload is loaded once and held here; the figure builder draws its current
 * snapshot as a low-opacity reference layer while it stays compatible with
 * the active session. */

interface ReferenceState {
  session: SessionPayload | null
  label: string
  /** filePath of the active reference (select value). */
  filePath: string
  busy: boolean
  activate: (item: SessionListItem) => Promise<void>
  clear: () => void
}

export const useReferenceStore = create<ReferenceState>((set, get) => ({
  session: null,
  label: '',
  filePath: '',
  busy: false,
  activate: async (item) => {
    if (get().busy) return
    set({ busy: true })
    try {
      const data = await postLoadSession(item.filePath)
      set({ session: data.session, label: item.name, filePath: item.filePath })
      useRunStore.getState().addLog(`Reference overlay: ${item.name}.`)
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      useRunStore.getState().addLog(message, 'error')
      useUiStore.getState().toast('Could not load the reference session', 'warn')
    } finally {
      set({ busy: false })
    }
  },
  clear: () => set({ session: null, label: '', filePath: '' }),
}))
