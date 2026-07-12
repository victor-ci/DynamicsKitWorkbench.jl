import { NavLink } from 'react-router-dom'
import { IconSessions, IconSettings, IconSystems, IconWorkbench } from './Icons'

const railClass = ({ isActive }: { isActive: boolean }) =>
  'rail-btn' + (isActive ? ' active' : '')

export function NavRail() {
  return (
    <nav className="rail" aria-label="Primary">
      <div className="mark" title="DynamicsKit Workbench">
        DK
      </div>
      <NavLink to="/" end className={railClass} title="Workbench" aria-label="Workbench">
        <IconWorkbench />
      </NavLink>
      <NavLink to="/systems" className={railClass} title="Systems" aria-label="Systems">
        <IconSystems />
      </NavLink>
      <NavLink to="/sessions" className={railClass} title="Sessions" aria-label="Sessions">
        <IconSessions />
      </NavLink>
      <div className="spacer" />
      <NavLink to="/settings" className={railClass} title="Settings" aria-label="Settings">
        <IconSettings />
      </NavLink>
    </nav>
  )
}
