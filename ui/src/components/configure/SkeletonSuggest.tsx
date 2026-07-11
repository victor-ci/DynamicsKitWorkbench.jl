import { useState } from 'react'
import { postSkeletonParamSuggestion } from '../../api/client'
import type { SkeletonSuggestion } from '../../api/types'
import { formatCompactNumber } from '../../format-utils'
import { useCatalogStore } from '../../store/catalog'
import { useConfigStore } from '../../store/config'
import { buildRunRequest } from '../../store/run-action'
import { useRunStore } from '../../store/run'

/** Legacy suggestionSummary: one line describing where the values came from. */
function suggestionSummary(suggestion: SkeletonSuggestion): string {
  if (!suggestion.values?.length) return 'No matching low-period windows were found.'
  const periods = [...new Set((suggestion.matches ?? []).map((m) => `P${m.period}`))]
  const prefix =
    suggestion.source === 'fallback'
      ? 'No matching windows detected; using evenly spaced fallback suggestions.'
      : `Suggested ${suggestion.values.length} seed value${suggestion.values.length === 1 ? '' : 's'} from ${periods.join(', ') || 'the coarse period scan'}.`
  const values = suggestion.values.map((v) => formatCompactNumber(v)).join(', ')
  return `${prefix}${values ? ` Values: ${values}.` : ''}`
}

/** "Auto-suggest" action next to the skeleton-parameter fields: a coarse
 * server-side period scan over the configured interval proposes seed
 * locations and fills the field (legacy #suggestSkeletonParamsBtn). */
export function SkeletonSuggest({ targetKey }: { targetKey: 'skeletonParams' | 'skeletonParam' }) {
  const online = useCatalogStore((s) => s.status === 'online')
  const runPhase = useRunStore((s) => s.phase)
  const setOption = useConfigStore((s) => s.setOption)
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState<{ text: string; tone: 'muted' | 'error' } | null>(null)

  const suggest = async () => {
    const request = buildRunRequest()
    if (!request) return
    setBusy(true)
    setNote({ text: 'Scanning the parameter interval for low-period windows…', tone: 'muted' })
    try {
      const { suggestion } = await postSkeletonParamSuggestion(request)
      if (suggestion.values?.length) {
        // The standalone skeleton analysis takes a single fixed value; the
        // continuation list takes every proposed location.
        if (targetKey === 'skeletonParam') setOption('skeletonParam', suggestion.values[0])
        else setOption('skeletonParams', suggestion.values)
        setNote({ text: suggestionSummary(suggestion), tone: 'muted' })
      } else {
        setNote({ text: suggestionSummary(suggestion), tone: 'error' })
      }
    } catch (error) {
      setNote({ text: error instanceof Error ? error.message : String(error), tone: 'error' })
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="field wide suggest-row">
      <button
        type="button"
        className="btn sm ghost"
        disabled={!online || busy || runPhase !== 'idle'}
        onClick={() => void suggest()}
      >
        {busy ? 'Scanning…' : 'Auto-suggest from period scan'}
      </button>
      {note && (
        <span className="set-note" style={note.tone === 'error' ? { color: 'var(--crit)' } : undefined}>
          {note.text}
        </span>
      )}
    </div>
  )
}
