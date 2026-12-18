import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Die ModernUI wird vom BeaverHabits-Backend unter /modern gemountet.
export default defineConfig({
  base: '/modern/',
  plugins: [react()],
  build: {
    outDir: '../modern/static',
    emptyOutDir: true,
    assetsDir: 'assets',
  },
})
