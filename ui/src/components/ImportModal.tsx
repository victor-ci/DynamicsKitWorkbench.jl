import { useState } from 'react'
import { postImportSystems } from '../api/client'
import { useCatalogStore } from '../store/catalog'
import { useRunStore } from '../store/run'
import { useUiStore } from '../store/ui'

interface ImportError {
  path?: string
  error?: string
}

/** Import custom system models. The server reads from its own filesystem:
 * a Julia source file (plus constructor details), a model.json manifest, or
 * a catalog directory of manifests — same contract as the legacy Tools form. */
export function ImportModal() {
  const open = useUiStore((s) => s.importOpen)
  const setOpen = useUiStore((s) => s.setImportOpen)
  const toast = useUiStore((s) => s.toast)
  const addLog = useRunStore((s) => s.addLog)
  const refresh = useCatalogStore((s) => s.refresh)
  const selectSystem = useCatalogStore((s) => s.selectSystem)

  const [filePath, setFilePath] = useState('')
  const [constructorName, setConstructorName] = useState('')
  const [label, setLabel] = useState('')
  const [description, setDescription] = useState('')
  const [kwargsJson, setKwargsJson] = useState('')
  const [errors, setErrors] = useState<ImportError[]>([])
  const [formError, setFormError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  if (!open) return null

  const close = () => {
    setOpen(false)
    setErrors([])
    setFormError(null)
  }

  const doImport = async () => {
    if (!filePath.trim() || busy) return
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
      const data = await postImportSystems({
        filePath: filePath.trim(),
        constructorName: constructorName.trim(),
        label: label.trim(),
        description: description.trim(),
        constructorKwargs,
      })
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
            The Julia server reads the file from its own machine: a Julia source file (fill in the
            constructor below), a <span className="mono">model.json</span> manifest, or a catalog
            directory containing one or more manifests.
          </span>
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
          <button className="btn primary" disabled={!filePath.trim() || busy} onClick={() => void doImport()}>
            {busy ? 'Importing…' : 'Import'}
          </button>
        </div>
      </div>
    </div>
  )
}
