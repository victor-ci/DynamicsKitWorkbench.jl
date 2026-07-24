import { useRef, useState } from 'react'
import { postImportSystems, postImportUpload } from '../api/client'
import {
  STARTER_CONSTRUCTOR_NAME,
  STARTER_DESCRIPTION,
  STARTER_LABEL,
  STARTER_SOURCE,
  buildSwitchingCircuitUploadPayload,
} from '../import/switching-circuit-starter'
import { useCatalogStore } from '../store/catalog'
import { useRunStore } from '../store/run'
import { useUiStore } from '../store/ui'

interface ImportError {
  path?: string
  error?: string
}

interface UploadFile {
  name: string
  content: string
}

const UPLOAD_ACCEPT = /\.(jl|json)$/i

/** Import custom system models: drop/browse the files themselves (uploaded
 * into the server's confined uploads directory), or point the server at a
 * path on its own filesystem — a Julia source file (plus constructor
 * details), a model.json manifest, or a catalog directory of manifests. */
export function ImportModal() {
  const open = useUiStore((s) => s.importOpen)
  const setOpen = useUiStore((s) => s.setImportOpen)
  const toast = useUiStore((s) => s.toast)
  const addLog = useRunStore((s) => s.addLog)
  const refresh = useCatalogStore((s) => s.refresh)
  const selectSystem = useCatalogStore((s) => s.selectSystem)

  const [mode, setMode] = useState<'upload' | 'path' | 'switching'>('upload')
  const [files, setFiles] = useState<UploadFile[]>([])
  const [dragOver, setDragOver] = useState(false)
  const [filePath, setFilePath] = useState('')
  const [constructorName, setConstructorName] = useState('')
  const [label, setLabel] = useState('')
  const [description, setDescription] = useState('')
  const [kwargsJson, setKwargsJson] = useState('')
  const [switchingSource, setSwitchingSource] = useState(STARTER_SOURCE)
  const [errors, setErrors] = useState<ImportError[]>([])
  const [formError, setFormError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const fileInputRef = useRef<HTMLInputElement>(null)

  if (!open) return null

  const close = () => {
    setOpen(false)
    setErrors([])
    setFormError(null)
  }

  // Seed blank metadata fields with starter defaults on first visiting the
  // switching tab, without overwriting anything the user has already entered.
  const handleModeChange = (newMode: 'upload' | 'path' | 'switching') => {
    if (newMode === 'switching') {
      if (!constructorName.trim()) setConstructorName(STARTER_CONSTRUCTOR_NAME)
      if (!label.trim()) setLabel(STARTER_LABEL)
      if (!description.trim()) setDescription(STARTER_DESCRIPTION)
    }
    setMode(newMode)
  }

  const addFiles = async (list: FileList | File[]) => {
    const added: UploadFile[] = []
    for (const file of Array.from(list)) {
      if (!UPLOAD_ACCEPT.test(file.name)) {
        setFormError(`'${file.name}' skipped — upload .jl sources or model.json manifests.`)
        continue
      }
      added.push({ name: file.name, content: await file.text() })
    }
    if (added.length) {
      setFormError(null)
      setFiles((current) => [
        ...current.filter((f) => !added.some((a) => a.name === f.name)),
        ...added,
      ])
    }
  }

  const ready =
    mode === 'upload'
      ? files.length > 0
      : mode === 'switching'
        ? switchingSource.trim() !== '' && constructorName.trim() !== ''
        : filePath.trim() !== ''

  const doImport = async () => {
    if (!ready || busy) return
    let constructorKwargs: Record<string, unknown> = {}
    const rawKwargs = kwargsJson.trim()
    if (rawKwargs) {
      try {
        const parsed = JSON.parse(rawKwargs) as unknown
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          setFormError('Constructor kwargs must be a JSON object, e.g. {"R1": 425.0}.')
          return
        }
        constructorKwargs = parsed as Record<string, unknown>
      } catch (error) {
        setFormError(`Constructor kwargs JSON is invalid: ${error instanceof Error ? error.message : String(error)}`)
        return
      }
    }
    setFormError(null)
    setBusy(true)
    try {
      // Blank optionals are omitted, not sent as '' — the server keeps empty
      // strings verbatim (an empty label would blank the catalog card).
      const shared: {
        constructorName?: string
        label?: string
        description?: string
        constructorKwargs: Record<string, unknown>
      } = { constructorKwargs }
      if (constructorName.trim()) shared.constructorName = constructorName.trim()
      if (label.trim()) shared.label = label.trim()
      if (description.trim()) shared.description = description.trim()
      const data =
        mode === 'upload'
          ? await postImportUpload({ files, ...shared })
          : mode === 'switching'
            ? await postImportUpload(
                buildSwitchingCircuitUploadPayload({
                  source: switchingSource,
                  constructorName: shared.constructorName,
                  label: shared.label,
                  description: shared.description,
                  constructorKwargs,
                }),
              )
            : await postImportSystems({ filePath: filePath.trim(), ...shared })
      const importedCount = Number(data.importedCount) || (data.system ? 1 : 0)
      const importErrors = Array.isArray(data.errors) ? data.errors : []
      const skippedCount = Number(data.skippedCount) || importErrors.length
      await refresh()
      if (data.system?.id) selectSystem(data.system.id)
      if (importedCount > 0) {
        const summary =
          skippedCount > 0
            ? `Imported ${importedCount} model${importedCount === 1 ? '' : 's'}, skipped ${skippedCount}`
            : importedCount === 1
              ? `Imported ${data.system?.label ?? 'system'}`
              : `Imported ${importedCount} models`
        addLog(`${summary}.`, skippedCount > 0 ? 'muted' : 'success')
        toast(summary, skippedCount > 0 ? 'warn' : 'success')
      }
      if (importErrors.length > 0) {
        setErrors(importErrors)
        importErrors.forEach((entry) =>
          addLog(`Import failed for ${entry.path ?? 'unknown path'}: ${entry.error ?? 'unknown error'}`, 'error'),
        )
        // Keep the modal open so the errors stay readable.
        return
      }
      if (importedCount === 0) {
        setFormError('Nothing was imported — check the path.')
        return
      }
      close()
      setFilePath('')
      setFiles([])
    } catch (error) {
      setFormError(error instanceof Error ? error.message : String(error))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && close()}>
      <div className="modal" role="dialog" aria-label="Import system model">
        <div className="modal-head">
          <h2>Import system model</h2>
          <button className="icon-btn" onClick={close} aria-label="Close">
            ✕
          </button>
        </div>
        <div className="modal-body">
          <div className="seg" role="group" aria-label="Import source">
            <button
              type="button"
              className={mode === 'upload' ? 'on' : undefined}
              aria-pressed={mode === 'upload'}
              onClick={() => handleModeChange('upload')}
            >
              Upload files
            </button>
            <button
              type="button"
              className={mode === 'path' ? 'on' : undefined}
              aria-pressed={mode === 'path'}
              onClick={() => handleModeChange('path')}
            >
              Path on the server
            </button>
            <button
              type="button"
              className={mode === 'switching' ? 'on' : undefined}
              aria-pressed={mode === 'switching'}
              onClick={() => handleModeChange('switching')}
            >
              Switching circuit
            </button>
          </div>
          {mode === 'upload' ? (
            <>
              <div
                className={'drop-zone' + (dragOver ? ' over' : '')}
                onDragOver={(e) => {
                  e.preventDefault()
                  setDragOver(true)
                }}
                onDragLeave={() => setDragOver(false)}
                onDrop={(e) => {
                  e.preventDefault()
                  setDragOver(false)
                  void addFiles(e.dataTransfer.files)
                }}
                onClick={() => fileInputRef.current?.click()}
                role="button"
                tabIndex={0}
                onKeyDown={(e) => e.key === 'Enter' && fileInputRef.current?.click()}
              >
                {files.length === 0
                  ? 'Drop a .jl source here (or model.jl + model.json together) — or click to browse'
                  : 'Drop more files or click to browse'}
              </div>
              <input
                ref={fileInputRef}
                type="file"
                accept=".jl,.json"
                multiple
                hidden
                onChange={(e) => {
                  if (e.target.files) void addFiles(e.target.files)
                  e.target.value = ''
                }}
              />
              {files.length > 0 && (
                <div className="chip-row" aria-label="Files to upload">
                  {files.map((file) => (
                    <button
                      key={file.name}
                      type="button"
                      className="chip mono on"
                      title="Remove"
                      onClick={() => setFiles((current) => current.filter((f) => f.name !== file.name))}
                    >
                      {file.name} ✕
                    </button>
                  ))}
                </div>
              )}
              <span className="set-note">
                Files upload into the server&rsquo;s confined imports directory. A lone{' '}
                <span className="mono">.jl</span> needs the constructor below; a{' '}
                <span className="mono">model.json</span> manifest dropped with its source describes
                itself.
              </span>
            </>
          ) : mode === 'path' ? (
            <>
              <div className="field wide">
                <label htmlFor="impPath">Path on the server</label>
                <input
                  id="impPath"
                  className="mono-input"
                  placeholder="/path/to/model.jl · model.json · catalog directory"
                  value={filePath}
                  onChange={(e) => setFilePath(e.target.value)}
                  onKeyDown={(e) => e.key === 'Enter' && void doImport()}
                />
              </div>
              <span className="set-note">
                The Julia server reads the file from its own machine: a Julia source file (fill in
                the constructor below), a <span className="mono">model.json</span> manifest, or a
                catalog directory containing one or more manifests.
              </span>
            </>
          ) : (
            <>
              <span className="set-note">
                Edit the Julia source below, then click{' '}
                <strong>Create system</strong> to upload and register it. The template defines a
                current-mode controlled buck converter — rename the constructor and adjust
                parameters to describe your circuit. A companion manifest supplies useful analysis
                defaults and parameter help while the Iref/Ein parameter names are retained.
              </span>
              <div className="field wide">
                <label htmlFor="impSwitchingSrc">Julia source</label>
                <textarea
                  id="impSwitchingSrc"
                  className="mono-input"
                  rows={18}
                  style={{ resize: 'vertical', minHeight: '14rem' }}
                  value={switchingSource}
                  onChange={(e) => setSwitchingSource(e.target.value)}
                />
              </div>
            </>
          )}
          <span className="micro">Direct .jl imports</span>
          <div className="field wide">
            <label htmlFor="impCtor">Constructor function name</label>
            <input
              id="impCtor"
              className="mono-input"
              placeholder="required for .jl files; ignored for manifests"
              value={constructorName}
              onChange={(e) => setConstructorName(e.target.value)}
            />
          </div>
          <div className="field wide">
            <label htmlFor="impLabel">Display name</label>
            <input
              id="impLabel"
              placeholder="shown in the system picker"
              value={label}
              onChange={(e) => setLabel(e.target.value)}
            />
          </div>
          <div className="field wide">
            <label htmlFor="impDesc">Description</label>
            <input
              id="impDesc"
              placeholder="optional summary for the catalog card"
              value={description}
              onChange={(e) => setDescription(e.target.value)}
            />
          </div>
          <div className="field wide">
            <label htmlFor="impKwargs">Constructor kwargs (JSON)</label>
            <textarea
              id="impKwargs"
              className="mono-input"
              rows={3}
              placeholder='{"R1": 425.0, "beta": 200.0}'
              value={kwargsJson}
              onChange={(e) => setKwargsJson(e.target.value)}
            />
          </div>
          {formError && (
            <div className="run-error" role="alert">
              {formError}
            </div>
          )}
          {errors.length > 0 && (
            <div className="run-error" role="alert">
              <ul>
                {errors.map((entry, index) => (
                  <li key={index}>
                    <span className="mono">{entry.path ?? 'unknown path'}</span>: {entry.error ?? 'unknown error'}
                  </li>
                ))}
              </ul>
            </div>
          )}
        </div>
        <div className="modal-foot">
          <div className="grow" />
          <button className="btn" onClick={close}>
            Cancel
          </button>
          <button className="btn primary" disabled={!ready || busy} onClick={() => void doImport()}>
            {busy
              ? mode === 'switching'
                ? 'Creating…'
                : 'Importing…'
              : mode === 'upload'
                ? 'Upload & import'
                : mode === 'switching'
                  ? 'Create system'
                  : 'Import'}
          </button>
        </div>
      </div>
    </div>
  )
}
