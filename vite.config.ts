import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { VitePWA } from 'vite-plugin-pwa'

export default defineConfig({
  base: '/kan/',
  server: { host: true },
  // Pre-bundling would duplicate MathJax modules, and the glyph ranges would register on a copy of the font.
  optimizeDeps: { exclude: ['@mathjax/src', '@mathjax/mathjax-newcm-font'] },
  build: {
    rolldownOptions: {
      output: {
        // Two lazy loads go apart: MathJax with its glyph ranges (~11 MB, 3.6 MB gzipped), precached so that math
        // renders offline even on a device that never showed a formula, and Mermaid with its diagram types (~6 MB),
        // left out of the precache (see runtimeCaching below). highlight.js is small enough to stay in.
        // The entry imports the rolldown runtime chunk statically: it must stay precached, or after a background
        // update the app opens blank offline (new index precached, its runtime chunk in no cache).
        chunkFileNames: (chunk) =>
          chunk.name === 'rolldown-runtime'
            ? 'assets/[name]-[hash].js'
            : chunk.moduleIds.some((id) => /\/node_modules\/(minisearch|chrono-node)\/|\/src\/lib\/hybrid/.test(id))
            ? 'assets/search/[name]-[hash].js'
            : chunk.moduleIds.some((id) => id.includes('/node_modules/highlight.js/'))
            ? 'assets/[name]-[hash].js'
            : chunk.moduleIds.some((id) => id.includes('/node_modules/@mathjax/'))
              ? 'assets/mathjax/[name]-[hash].js'
              : 'assets/mermaid/[name]-[hash].js',
      },
    },
  },
  plugins: [
    react(),
    tailwindcss(),
    VitePWA({
      registerType: 'autoUpdate',
      includeAssets: ['icons/icon.svg'],
      workbox: {
        // The hybrid search, its worker and their 27 MB runtime are for computers: phones must not download them.
        globIgnores: ['assets/mermaid/**', 'assets/search/**', 'assets/embed.worker-*', 'assets/*.wasm'],
        // The largest MathJax chunk is ~1.4 MB, close to the 2 MiB default: a chunk over the limit would be skipped
        // with a mere warning, and math would then fail offline.
        maximumFileSizeToCacheInBytes: 4 * 1024 * 1024,
        // Hashed names never change: cached at first use, diagrams then render offline.
        runtimeCaching: [
          {
            urlPattern: /\/assets\/mermaid\//,
            handler: 'CacheFirst',
            options: { cacheName: 'mermaid', expiration: { maxEntries: 300 } },
          },
          {
            urlPattern: /\/assets\/(search\/.*|embed\.worker-.*|.*\.wasm)$/,
            handler: 'CacheFirst',
            options: { cacheName: 'embeddings', expiration: { maxEntries: 8 } },
          },
        ],
      },
      manifest: {
        name: 'Issues',
        short_name: 'Issues',
        description: 'Minimal issue tracker synced across devices',
        theme_color: '#1f2b42',
        background_color: '#1f2b42',
        display: 'standalone',
        start_url: '.',
        scope: '.',
        icons: [
          { src: 'icons/icon-192.png', sizes: '192x192', type: 'image/png' },
          { src: 'icons/icon-512.png', sizes: '512x512', type: 'image/png' },
          { src: 'icons/icon-maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
        ],
      },
    }),
  ],
})
