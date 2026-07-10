import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// The dev server proxies /api to the Julia workbench server
// (`julia --threads auto,2 --project=. examples/workbench.jl`, port 9384).
// Without the server running the shell works in offline mode.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      '/api': { target: 'http://127.0.0.1:9384', changeOrigin: true },
    },
  },
})
