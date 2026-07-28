import { useEffect, useRef, useState } from 'react'
import { postModeAssimilation } from '../api/client'
import type {
  ModeAssimilationRequest,
  ModeAssimilationView,
  SessionPayload,
} from '../api/types'
import { ModeAssimilationRequestGate } from './mode-assimilation-request'

interface MapAxis {
  name: string
  values: number[]
}

export function mapAxesFromSession(session: SessionPayload): [MapAxis, MapAxis] | null {
  const plot = session.plot as {
    x?: unknown
    y?: unknown
    layout?: { xTitle?: unknown; yTitle?: unknown }
  } | undefined
  if (!plot || !Array.isArray(plot.x) || !Array.isArray(plot.y)) return null
  const x = plot.x.map(Number).filter(Number.isFinite)
  const y = plot.y.map(Number).filter(Number.isFinite)
  if (x.length === 0 || y.length === 0) return null
  return [
    { name: String(plot.layout?.xTitle ?? 'a'), values: x },
    { name: String(plot.layout?.yTitle ?? 'b'), values: y },
  ]
}

function midpoint(values: number[]): number {
  return values[Math.floor((values.length - 1) / 2)]
}

export function modeSourceLabelFromFilename(name: string): string {
  const words = name
    .replace(/\.[^.]+$/, '')
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
  return words ? words[0].toUpperCase() + words.slice(1) : 'Experiment'
}

interface ModeAssimilationModalProps {
  open: boolean
  session: SessionPayload | null
  certificateSessionId?: string | null
  onClose: () => void
  onComplete: (view: ModeAssimilationView) => void
}

export function ModeAssimilationModal({
  open,
  session,
  certificateSessionId = null,
  onClose,
  onComplete,
}: ModeAssimilationModalProps) {
  const axes = session ? mapAxesFromSession(session) : null
  const [file, setFile] = useState<File | null>(null)
  const [varyingParameter, setVaryingParameter] = useState('')
  const [fixedValue, setFixedValue] = useState('')
  const [source, setSource] = useState('')
  const [scale, setScale] = useState('1')
  const [offset, setOffset] = useState('0')
  const [tolerance, setTolerance] = useState('0')
  const [parameterColumn, setParameterColumn] = useState('parameter')
  const [modeColumn, setModeColumn] = useState('mode')
  const [weightColumn, setWeightColumn] = useState('weight')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const inputRef = useRef<HTMLInputElement>(null)
  const requestGate = useRef(new ModeAssimilationRequestGate())
  const activeSessionId = useRef(session?.id)
  activeSessionId.current = session?.id

  useEffect(() => {
    requestGate.current.invalidate()
    setBusy(false)
    if (!open || !axes) return
    const initial = axes[0]
    setVaryingParameter(initial.name)
    setFixedValue(String(midpoint(axes[1].values)))
    setError(null)
  }, [open, session?.id])

  if (!open || !session || !axes) return null

  const close = () => {
    requestGate.current.invalidate()
    onClose()
  }

  const selectAxis = (name: string) => {
    setVaryingParameter(name)
    const fixedAxis = axes.find((axis) => axis.name !== name) ?? axes[1]
    setFixedValue(String(midpoint(fixedAxis.values)))
  }

  const submit = async () => {
    if (!file || busy) return
    if (!/\.csv$/i.test(file.name)) {
      setError('Choose a .csv file.')
      return
    }
    if (file.size > 1_000_000) {
      setError('CSV files must be 1 MB or smaller.')
      return
    }
    const numeric = {
      fixedValue: Number(fixedValue),
      experimentalScale: Number(scale),
      experimentalOffset: Number(offset),
      transitionTolerance: Number(tolerance),
    }
    if (!Number.isFinite(numeric.fixedValue)) {
      setError('Fixed value: enter a finite number.')
      return
    }
    if (!Number.isFinite(numeric.experimentalScale) || numeric.experimentalScale <= 0) {
      setError('Scale: enter a number greater than zero.')
      return
    }
    if (!Number.isFinite(numeric.experimentalOffset)) {
      setError('Offset: enter a finite number.')
      return
    }
    if (!Number.isFinite(numeric.transitionTolerance) || numeric.transitionTolerance < 0) {
      setError('Transition tolerance: enter zero or a positive number.')
      return
    }
    if (!parameterColumn.trim() || !modeColumn.trim()) {
      setError('Parameter and mode column names cannot be blank.')
      return
    }

    setBusy(true)
    setError(null)
    const sourceSessionId = session.id
    const ticket = requestGate.current.begin(sourceSessionId)
    try {
      const request: ModeAssimilationRequest = {
        csv: await file.text(),
        source: source.trim() || modeSourceLabelFromFilename(file.name),
        varyingParameter,
        fixedValue: numeric.fixedValue,
        parameterColumn: parameterColumn.trim(),
        modeColumn: modeColumn.trim(),
        weightColumn: weightColumn.trim(),
        experimentalScale: numeric.experimentalScale,
        experimentalOffset: numeric.experimentalOffset,
        transitionTolerance: numeric.transitionTolerance,
      }
      if (certificateSessionId) {
        request.hardwareAcceptance = {
          enabled: true,
          certificateSessionId,
          edgePolicy: 'ignore',
        }
      }
      const response = await postModeAssimilation(session.id, request)
      if (!requestGate.current.isCurrent(ticket, activeSessionId.current)) return
      setBusy(false)
      onComplete(response.view)
      close()
    } catch (cause) {
      if (requestGate.current.isCurrent(ticket, activeSessionId.current)) {
        setError(cause instanceof Error ? cause.message : String(cause))
      }
    } finally {
      if (requestGate.current.isCurrent(ticket, activeSessionId.current)) {
        setBusy(false)
      }
    }
  }

  return (
    <div className="overlay" onMouseDown={(event) => event.target === event.currentTarget && !busy && close()}>
      <div className="modal wide" role="dialog" aria-label="Compare measured modes">
        <div className="modal-head">
          <h2>Compare measured modes</h2>
          <button className="icon-btn" onClick={close} aria-label="Close" disabled={busy}>✕</button>
        </div>
        <div className="modal-body">
          <p className="mode-help">
            Upload ordered measurements with <span className="mono">parameter</span> and{' '}
            <span className="mono">mode</span> columns. Optional positive weights adjust the
            observation score.
          </p>
          {certificateSessionId && (
            <p className="mode-help">
              The comparison will also run a hardware acceptance check against the active certificate
              and the source map&apos;s boundary margins.
            </p>
          )}
          <button
            type="button"
            className="drop-zone"
            onClick={() => inputRef.current?.click()}
          >
            {file ? file.name : 'Choose a measured mode CSV'}
          </button>
          <input
            ref={inputRef}
            type="file"
            accept=".csv,text/csv"
            hidden
            onChange={(event) => {
              setFile(event.target.files?.[0] ?? null)
              setError(null)
              event.target.value = ''
            }}
          />
          <div className="mode-form-grid">
            <div className="field">
              <label htmlFor="mode-varying-axis">Sweep axis</label>
              <select id="mode-varying-axis" value={varyingParameter} onChange={(event) => selectAxis(event.target.value)}>
                {axes.map((axis) => <option key={axis.name} value={axis.name}>{axis.name}</option>)}
              </select>
            </div>
            <div className="field">
              <label htmlFor="mode-fixed-value">Fixed value</label>
              <input id="mode-fixed-value" className="num" value={fixedValue} onChange={(event) => setFixedValue(event.target.value)} />
            </div>
            <div className="field">
              <label htmlFor="mode-source">Source label</label>
              <input id="mode-source" value={source} placeholder={file ? modeSourceLabelFromFilename(file.name) : 'Hardware'} onChange={(event) => setSource(event.target.value)} />
            </div>
            <div className="field">
              <label htmlFor="mode-transition-tolerance">Transition tolerance</label>
              <input id="mode-transition-tolerance" className="num" value={tolerance} onChange={(event) => setTolerance(event.target.value)} />
            </div>
          </div>
          <details>
            <summary>CSV columns and coordinate transform</summary>
            <div className="mode-form-grid mode-details">
              <div className="field"><label htmlFor="mode-param-column">Parameter column</label><input id="mode-param-column" className="mono" value={parameterColumn} onChange={(event) => setParameterColumn(event.target.value)} /></div>
              <div className="field"><label htmlFor="mode-mode-column">Mode column</label><input id="mode-mode-column" className="mono" value={modeColumn} onChange={(event) => setModeColumn(event.target.value)} /></div>
              <div className="field"><label htmlFor="mode-weight-column">Weight column</label><input id="mode-weight-column" className="mono" value={weightColumn} placeholder="blank for equal weights" onChange={(event) => setWeightColumn(event.target.value)} /></div>
              <div className="field"><label htmlFor="mode-scale">Measured scale</label><input id="mode-scale" className="num" value={scale} onChange={(event) => setScale(event.target.value)} /></div>
              <div className="field"><label htmlFor="mode-offset">Measured offset</label><input id="mode-offset" className="num" value={offset} onChange={(event) => setOffset(event.target.value)} /></div>
            </div>
            <p className="mode-help mono">aligned = scale × measured + offset</p>
          </details>
          {error && <div className="field-error">{error}</div>}
        </div>
        <div className="modal-foot">
          <div className="grow" />
          <button className="btn" onClick={close} disabled={busy}>Cancel</button>
          <button className="btn primary" onClick={() => void submit()} disabled={!file || busy}>
            {busy ? 'Comparing…' : 'Compare'}
          </button>
        </div>
      </div>
    </div>
  )
}
