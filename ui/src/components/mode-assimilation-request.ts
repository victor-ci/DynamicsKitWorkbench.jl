export interface ModeAssimilationRequestTicket {
  generation: number
  sessionId: string
}

export class ModeAssimilationRequestGate {
  private generation = 0

  invalidate(): void {
    this.generation += 1
  }

  begin(sessionId: string): ModeAssimilationRequestTicket {
    this.generation += 1
    return { generation: this.generation, sessionId }
  }

  isCurrent(ticket: ModeAssimilationRequestTicket, activeSessionId: string | undefined): boolean {
    return ticket.generation === this.generation && ticket.sessionId === activeSessionId
  }
}
