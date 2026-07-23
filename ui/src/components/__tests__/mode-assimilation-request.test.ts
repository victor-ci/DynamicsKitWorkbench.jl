import { describe, expect, it } from 'vitest'
import { ModeAssimilationRequestGate } from '../mode-assimilation-request'

describe('mode assimilation request gate', () => {
  it('invalidates an in-flight request when the modal closes', () => {
    const gate = new ModeAssimilationRequestGate()
    const request = gate.begin('map-1')
    gate.invalidate()
    expect(gate.isCurrent(request, 'map-1')).toBe(false)
  })

  it('lets only the latest submission update state', () => {
    const gate = new ModeAssimilationRequestGate()
    const older = gate.begin('map-1')
    const newer = gate.begin('map-1')
    expect(gate.isCurrent(older, 'map-1')).toBe(false)
    expect(gate.isCurrent(newer, 'map-1')).toBe(true)
  })

  it('rejects a response after the active session changes', () => {
    const gate = new ModeAssimilationRequestGate()
    const request = gate.begin('map-1')
    expect(gate.isCurrent(request, 'map-2')).toBe(false)
  })
})
