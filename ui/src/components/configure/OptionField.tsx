import { useEffect } from 'react'
import type { AnalysisOptionDescriptor } from '../../schema/types'
import { expandIntRanges } from '../../schema/period-input'
import {
  formatSchemaInputValue,
  parseSchemaInputValue,
  schemaInputValid,
} from '../../schema/schema-utils'
import {
  PARAM_MULTI_SELECT_PRIMARY,
  PARAM_SELECT_KEYS,
  STATIC_SELECT_OPTIONS,
} from '../../schema/section-map'
import { useConfigStore } from '../../store/config'
import { useUiStore } from '../../store/ui'
import { Tip } from '../Tip'
import { DraftInput } from './DraftInput'

/** What a rejected input should say, per descriptor type — shown under the
 * field until a valid value commits. */
export function schemaInputHint(descriptor: AnalysisOptionDescriptor): string {
  const label = descriptor.label ?? descriptor.key
  if (descriptor.key === 'periods') {
    return `${label}: enter whole numbers separated by commas — ranges like 1-16 or 1-4, 8, 10-12 also work.`
  }
  switch (descriptor.type) {
    case 'int':
      return `${label}: enter a whole number.`
    case 'number':
      return `${label}: enter a number.`
    case 'csv_int':
      return `${label}: enter whole numbers separated by commas (e.g. 1, 2, 4).`
    case 'csv_number':
      return `${label}: enter numbers separated by commas (e.g. 0.1, 0.25).`
    case 'optional_number':
      return `${label}: enter a number, or leave it empty.`
    case 'optional_positive_int':
      return `${label}: enter a whole number above zero, or leave it empty.`
    case 'optional_nonnegative_int':
      return `${label}: enter a whole number (0 or more), or leave it empty.`
    case 'optional_positive_number':
      return `${label}: enter a number above zero, or leave it empty.`
    default:
      return `${label}: this value is not valid.`
  }
}

interface OptionFieldProps {
  descriptor: AnalysisOptionDescriptor
  /** Parameter names of the selected system (for param-driven selects). */
  paramNames: string[]
}

export function DocDot({ doc }: { doc?: string }) {
  const show = useUiStore((s) => s.showFieldHelp)
  if (!doc || !show) return null
  return (
    <Tip text={doc}>
      <span className="doc-dot" tabIndex={0} aria-label={doc}>
        ?
      </span>
    </Tip>
  )
}

export function OptionField({ descriptor, paramNames }: OptionFieldProps) {
  const value = useConfigStore((s) => s.runConfig[descriptor.key])
  const setOption = useConfigStore((s) => s.setOption)
  const setFieldError = useConfigStore((s) => s.setFieldError)
  const fieldError = useConfigStore((s) => s.fieldErrors[descriptor.key])
  const primaryKey = PARAM_MULTI_SELECT_PRIMARY[descriptor.key]
  const primary = useConfigStore((s) => (primaryKey ? s.runConfig[primaryKey] : undefined))
  const label = descriptor.label ?? descriptor.key
  const inputId = `opt-${descriptor.key}`

  // A collapsed section unmounts its fields; a stale error must not keep
  // blocking Run for an input the user can no longer see.
  const key = descriptor.key
  useEffect(() => () => setFieldError(key, null), [key, setFieldError])

  if (descriptor.type === 'bool') {
    return (
      <div className="field">
        <label htmlFor={inputId}>
          {label}
          <DocDot doc={descriptor.doc} />
        </label>
        <label className="switch">
          <input
            id={inputId}
            type="checkbox"
            checked={value === true}
            onChange={(e) => setOption(descriptor.key, parseSchemaInputValue(descriptor, '', [], e.target.checked))}
          />
          <span className="track" />
        </label>
      </div>
    )
  }

  if (descriptor.type === 'select') {
    const options =
      descriptor.options ??
      STATIC_SELECT_OPTIONS[descriptor.key] ??
      (PARAM_SELECT_KEYS.has(descriptor.key)
        ? paramNames.map((name) => ({ value: name, label: name }))
        : [])
    return (
      <div className="field">
        <label htmlFor={inputId}>
          {label}
          <DocDot doc={descriptor.doc} />
        </label>
        <select
          id={inputId}
          value={typeof value === 'string' ? value : ''}
          onChange={(e) => setOption(descriptor.key, parseSchemaInputValue(descriptor, e.target.value))}
        >
          {options.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label ?? o.value}
            </option>
          ))}
        </select>
      </div>
    )
  }

  if (descriptor.type === 'multi_select') {
    const choices = paramNames.filter((name) => name !== primary)
    const selected = Array.isArray(value) ? (value as string[]) : []
    const toggle = (name: string) => {
      const next = selected.includes(name)
        ? selected.filter((n) => n !== name)
        : [...selected, name]
      setOption(descriptor.key, parseSchemaInputValue(descriptor, '', next))
    }
    return (
      <div className="field wide">
        <label>
          {label}
          <DocDot doc={descriptor.doc} />
        </label>
        <div className="chip-row" role="group" aria-label={label}>
          {choices.length === 0 && <span className="chip-none">No other parameters</span>}
          {choices.map((name) => (
            <button
              key={name}
              type="button"
              className={'chip mono' + (selected.includes(name) ? ' on' : '')}
              aria-pressed={selected.includes(name)}
              onClick={() => toggle(name)}
            >
              {name}
            </button>
          ))}
        </div>
      </div>
    )
  }

  // All text-backed types: numbers, optional numbers, csv, vector, matrix, string.
  const isMatrix = descriptor.type === 'matrix'
  return (
    <div className={'field' + (isMatrix ? ' wide' : '') + (fieldError ? ' has-error' : '')}>
      <label htmlFor={inputId}>
        {label}
        <DocDot doc={descriptor.doc} />
      </label>
      <DraftInput
        id={inputId}
        textarea={isMatrix}
        formatted={formatSchemaInputValue(descriptor, value)}
        commit={(raw) => {
          // The periods list accepts range shorthand (1-16, 1-4,8,10-12).
          const effective = descriptor.key === 'periods' ? expandIntRanges(raw) : raw
          if (effective === null || !schemaInputValid(descriptor, effective)) return false
          setOption(descriptor.key, parseSchemaInputValue(descriptor, effective))
          return true
        }}
        onValidityChange={(invalid) =>
          setFieldError(descriptor.key, invalid ? schemaInputHint(descriptor) : null)
        }
      />
      {fieldError && <span className="field-error">{fieldError}</span>}
    </div>
  )
}
