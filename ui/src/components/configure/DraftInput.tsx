import { useState } from 'react'

interface DraftInputProps {
  /** Canonical formatted value from the store. */
  formatted: string
  /** Parse and store the raw text; return false to reject (input shows an
   * invalid state and the store keeps its previous value). */
  commit: (raw: string) => boolean
  /** Fires when a commit attempt fails (true) and when the field becomes
   * valid again (false) — commit success or Escape revert. Lets the field
   * surface a persistent error message and gate the Run action. */
  onValidityChange?: (invalid: boolean) => void
  id?: string
  placeholder?: string
  textarea?: boolean
  ariaLabel?: string
}

/** Text input that lets the user type freely and only commits on blur/Enter,
 * so canonical reformatting never fights half-typed values like "1e-". */
export function DraftInput({ formatted, commit, onValidityChange, id, placeholder, textarea, ariaLabel }: DraftInputProps) {
  const [draft, setDraft] = useState<string | null>(null)
  const [invalid, setInvalid] = useState(false)

  const finish = (raw: string) => {
    if (commit(raw)) {
      setDraft(null)
      setInvalid(false)
      onValidityChange?.(false)
    } else {
      setInvalid(true)
      onValidityChange?.(true)
    }
  }

  const shared = {
    id,
    placeholder,
    'aria-label': ariaLabel,
    'aria-invalid': invalid || undefined,
    className: 'mono-input' + (invalid ? ' invalid' : ''),
    value: draft ?? formatted,
    onChange: (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => {
      setDraft(e.target.value)
      if (invalid) setInvalid(false)
    },
    onBlur: () => {
      if (draft !== null) finish(draft)
    },
    onKeyDown: (e: React.KeyboardEvent) => {
      if (e.key === 'Enter' && !textarea && draft !== null) {
        e.preventDefault()
        finish(draft)
      } else if (e.key === 'Escape') {
        setDraft(null)
        setInvalid(false)
        onValidityChange?.(false)
      }
    },
  }

  return textarea ? <textarea rows={3} {...shared} /> : <input type="text" {...shared} />
}
