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
        // Two lazy loads go apart, out of the precache (see runtimeCaching below): MathJax with its glyph
        // ranges (~10 MB), and Mermaid with its diagram types (~6 MB). highlight.js is small enough to stay in.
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
        globIgnores: ['assets/mathjax/**', 'assets/mermaid/**', 'assets/search/**', 'assets/embed.worker-*', 'assets/*.wasm'],
        // Hashed names never change: cached at first use, math then renders offline.
        runtimeCaching: [
          {
            urlPattern: /\/assets\/mathjax\//,
            handler: 'CacheFirst',
            options: { cacheName: 'mathjax', expiration: { maxEntries: 100 } },
          },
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
