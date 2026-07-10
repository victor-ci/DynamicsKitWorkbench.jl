import type { ReactNode } from 'react'
import { IconChevronLeft, IconChevronRight } from './Icons'

interface SidePanelProps {
  side: 'left' | 'right'
  title: string
  collapsed: boolean
  onToggle: () => void
  children: ReactNode
  footer?: ReactNode
}

/** Collapsible workbench side panel. Convention: the collapse button sits at
 * the right end of the header for both sides; the chevron points in the
 * collapse direction. */
export function SidePanel({ side, title, collapsed, onToggle, children, footer }: SidePanelProps) {
  const Chevron = side === 'left' ? IconChevronLeft : IconChevronRight
  return (
    <aside
      className={`side-panel ${side}${collapsed ? ' collapsed' : ''}`}
      aria-label={title}
      aria-hidden={collapsed}
    >
      <div className="panel-head">
        <span className="micro">{title}</span>
        <div className="grow" />
        <button className="icon-btn" onClick={onToggle} title="Collapse panel">
          <Chevron />
        </button>
      </div>
      <div className="panel-body">{children}</div>
      {footer && <div className="panel-footer">{footer}</div>}
    </aside>
  )
}
