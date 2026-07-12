import { useMemo, useState } from 'react'
import type { SystemSpec } from '../../api/types'
import type { AnalysisOptionDescriptor, SystemKind } from '../../schema/types'
import { applicableOptionDescriptors } from '../../schema/schema-utils'
import { HIDDEN_OPTION_KEYS, SECTION_ORDER, sectionTitle } from '../../schema/section-map'
import { parseOptionalNumber } from '../../schema/form-utils'
import { useConfigStore } from '../../store/config'
import { DraftInput } from './DraftInput'
import { DocDot, OptionField } from './OptionField'
import { SkeletonSuggest } from './SkeletonSuggest'

interface ConfigureSectionsProps {
  schema: AnalysisOptionDescriptor[]
  analysisId: string
  system: SystemSpec
  /** Search text from the "Filter settings…" box. */
  query: string
}

interface Section {
  group: string
  title: string
  basic: AnalysisOptionDescriptor[]
  advanced: AnalysisOptionDescriptor[]
}

function matchesQuery(descriptor: AnalysisOptionDescriptor, q: string): boolean {
  return `${descriptor.label ?? ''} ${descriptor.key} ${descriptor.doc ?? ''}`
    .toLowerCase()
    .includes(q)
}

/** Model parameter values (runConfig.analysisParams) edited as a grid at the
 * top of the Analysis parameters section, like the legacy #analysisParamsGrid. */
function ModelParamsGrid({ system, query }: { system: SystemSpec; query: string }) {
  const params = useConfigStore((s) => (s.runConfig.analysisParams as Record<string, number>) ?? {})
  const setAnalysisParam = useConfigStore((s) => s.setAnalysisParam)
  const setFieldError = useConfigStore((s) => s.setFieldError)
  const fieldErrors = useConfigStore((s) => s.fieldErrors)
  const entries = Object.entries(params).filter(
    ([name]) =>
      !query ||
      `${name} ${system.parameterDocs?.[name] ?? ''}`.toLowerCase().includes(query),
  )
  if (entries.length === 0) return null
  return (
    <div className="param-grid">
      {entries.map(([name, value]) => {
        const errorKey = `param:${name}`
        return (
          <div className={'field' + (fieldErrors[errorKey] ? ' has-error' : '')} key={name}>
            <label htmlFor={`param-${name}`} className="mono">
              {name}
              <DocDot doc={system.parameterDocs?.[name]} />
            </label>
            <DraftInput
              id={`param-${name}`}
              formatted={value === undefined || value === null ? '' : String(value)}
              commit={(raw) => {
                const parsed = parseOptionalNumber(raw)
                if (parsed === undefined) return false
                setAnalysisParam(name, parsed)
                return true
              }}
              onValidityChange={(invalid) =>
                setFieldError(errorKey, invalid ? `Model parameter ${name}: enter a number.` : null)
              }
            />
            {fieldErrors[errorKey] && <span className="field-error">{fieldErrors[errorKey]}</span>}
          </div>
        )
      })}
    </div>
  )
}

/** Model options (system constructorOptions), shown above the schema sections
 * when the system declares any — the legacy #systemOptionsGrid. */
function ModelOptionsSection({ system, query }: { system: SystemSpec; query: string }) {
  const systemOptions = useConfigStore((s) => s.systemOptions)
  const setSystemOption = useConfigStore((s) => s.setSystemOption)
  const options = (system.constructorOptions ?? []).filter(
    (o) =>
      !query ||
      `${String(o.label ?? o.name)} ${String(o.description ?? '')}`.toLowerCase().includes(query),
  )
  if (options.length === 0) return null
  return (
    <details className="section" open>
      <summary>
        <span className="micro">Model options</span>
      </summary>
      <div className="section-body">
        {options.map((opt) => {
          const name = String(opt.name)
          const value = systemOptions[name]
          if (opt.type === 'bool') {
            return (
              <div className="field" key={name}>
                <label htmlFor={`sysopt-${name}`}>
                  {String(opt.label ?? name)}
                  <DocDot doc={opt.description ? String(opt.description) : undefined} />
                </label>
                <label className="switch">
                  <input
                    id={`sysopt-${name}`}
                    type="checkbox"
                    checked={value === true}
                    onChange={(e) => setSystemOption(name, e.target.checked)}
                  />
                  <span className="track" />
                </label>
              </div>
            )
          }
          return (
            <div className="field" key={name}>
              <label htmlFor={`sysopt-${name}`}>
                {String(opt.label ?? name)}
                <DocDot doc={opt.description ? String(opt.description) : undefined} />
              </label>
              <DraftInput
                id={`sysopt-${name}`}
                formatted={value === undefined || value === null ? '' : String(value)}
                commit={(raw) => {
                  const parsed = parseOptionalNumber(raw)
                  if (parsed === undefined) return false
                  setSystemOption(name, parsed)
                  return true
                }}
              />
            </div>
          )
        })}
      </div>
    </details>
  )
}

/** A schema field plus any key-specific companion control — currently the
 * skeleton-parameter auto-suggest action (legacy #suggestSkeletonParamsBtn). */
function FieldWithExtras({
  descriptor,
  paramNames,
}: {
  descriptor: AnalysisOptionDescriptor
  paramNames: string[]
}) {
  return (
    <>
      <OptionField descriptor={descriptor} paramNames={paramNames} />
      {descriptor.key === 'skeletonParams' && <SkeletonSuggest targetKey="skeletonParams" />}
      {descriptor.key === 'skeletonParam' && <SkeletonSuggest targetKey="skeletonParam" />}
    </>
  )
}

export function ConfigureSections({ schema, analysisId, system, query }: ConfigureSectionsProps) {
  const runConfig = useConfigStore((s) => s.runConfig)
  const q = query.trim().toLowerCase()

  // Sections open by default; the rest start closed like the legacy app.
  const [openGroups, setOpenGroups] = useState<Record<string, boolean>>({ analysis: true })
  const [advancedOpen, setAdvancedOpen] = useState<Record<string, boolean>>({})

  const systemKind = (system.kind === 'continuous' || system.kind === 'discrete'
    ? system.kind
    : undefined) as SystemKind | undefined

  const sections = useMemo<Section[]>(() => {
    const applicable = applicableOptionDescriptors(schema, analysisId, systemKind, runConfig).filter(
      (d) => !d.compatOnly && !HIDDEN_OPTION_KEYS.has(d.key) && (!q || matchesQuery(d, q)),
    )
    const byGroup = new Map<string, AnalysisOptionDescriptor[]>()
    for (const d of applicable) {
      const group = d.group ?? 'analysis'
      if (!byGroup.has(group)) byGroup.set(group, [])
      byGroup.get(group)!.push(d)
    }
    const ordered = [
      ...SECTION_ORDER.map((s) => s.group).filter((g) => byGroup.has(g)),
      ...[...byGroup.keys()].filter((g) => !SECTION_ORDER.some((s) => s.group === g)),
    ]
    return ordered.map((group) => {
      const fields = byGroup.get(group)!
      return {
        group,
        title: sectionTitle(group),
        basic: fields.filter((d) => !d.advanced),
        advanced: fields.filter((d) => d.advanced),
      }
    })
  }, [schema, analysisId, systemKind, runConfig, q])

  const paramNames = Object.keys((runConfig.analysisParams as Record<string, number>) ?? {})
  const filtering = q !== ''

  return (
    <>
      <ModelOptionsSection system={system} query={q} />
      {sections.map((section) => {
        const open = filtering ? true : (openGroups[section.group] ?? false)
        const advOpen = filtering ? section.advanced.length > 0 : (advancedOpen[section.group] ?? false)
        const count = section.basic.length + section.advanced.length
        return (
          <details className="section" key={section.group} open={open}>
            <summary
              onClick={(e) => {
                e.preventDefault()
                setOpenGroups((s) => ({ ...s, [section.group]: !open }))
              }}
            >
              <span className="micro">{section.title}</span>
              <span className="section-count num">{count}</span>
            </summary>
            <div className="section-body">
              {section.group === 'analysis' && <ModelParamsGrid system={system} query={q} />}
              {section.basic.map((d) => (
                <FieldWithExtras key={d.key} descriptor={d} paramNames={paramNames} />
              ))}
              {section.advanced.length > 0 && (
                <>
                  <button
                    type="button"
                    className="adv-toggle"
                    onClick={() =>
                      setAdvancedOpen((s) => ({ ...s, [section.group]: !advOpen }))
                    }
                  >
                    {advOpen ? 'Advanced ▾' : 'Advanced ▸'} {section.advanced.length} option
                    {section.advanced.length === 1 ? '' : 's'}
                  </button>
                  {advOpen && (
                    <div className="adv-grid">
                      {section.advanced.map((d) => (
                        <FieldWithExtras key={d.key} descriptor={d} paramNames={paramNames} />
                      ))}
                    </div>
                  )}
                </>
              )}
            </div>
          </details>
        )
      })}
      {filtering && sections.length === 0 && (
        <div className="empty-state" style={{ margin: '18px auto' }}>
          <span>No settings match “{query.trim()}”.</span>
        </div>
      )}
    </>
  )
}
