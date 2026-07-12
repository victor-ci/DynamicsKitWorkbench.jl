import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { HashRouter } from 'react-router-dom'
import App from './App'
import './theme/tokens.css'
import './styles/shell.css'

// HashRouter: the Julia server serves static assets with no SPA history
// fallback, so hash-based routing keeps deep links working when this build
// is eventually served from src/assets.
createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <HashRouter>
      <App />
    </HashRouter>
  </StrictMode>,
)
