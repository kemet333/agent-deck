// Compila la app de Windows en dist/: el proceso principal, los preloads, las páginas (barra, ajustes, riel) y el
// tablero de agentes, que es la misma página React del Mac (../board/src) servida desde aquí.
import { build } from 'esbuild'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const out = path.join(here, 'dist')
fs.rmSync(out, { recursive: true, force: true })
const common = { bundle: true, minify: true, sourcemap: false, logLevel: 'warning', define: { 'process.env.NODE_ENV': '"production"' } }

await build({ ...common, entryPoints: { main: 'src/main/main.ts' }, outdir: out, platform: 'node', format: 'cjs', target: 'node22',
  external: ['electron', '@lydell/node-pty', 'koffi', 'uiohook-napi'] })
await build({ ...common, entryPoints: { preload: 'src/preload/preload.ts', boardPreload: 'src/preload/boardPreload.ts' }, outdir: out,
  platform: 'node', format: 'cjs', target: 'node22', external: ['electron'] })
await build({ ...common, entryPoints: { bar: 'src/renderer/bar.tsx', settings: 'src/renderer/settings.tsx', rail: 'src/renderer/rail.tsx' },
  outdir: path.join(out, 'renderer'), platform: 'browser', format: 'iife', target: 'chrome120', jsx: 'automatic', loader: { '.css': 'css' } })
for (const p of ['bar', 'settings', 'rail']) fs.copyFileSync(path.join(here, 'src/renderer/html', p + '.html'), path.join(out, 'renderer', p + '.html'))

// el tablero: ../board/src con las dependencias de esta carpeta
const boardOut = path.join(out, 'board')
await build({ ...common, entryPoints: [path.join(here, '../board/src/main.tsx')], outfile: path.join(boardOut, 'board.js'), platform: 'browser',
  format: 'iife', jsx: 'automatic', nodePaths: [path.join(here, 'node_modules')], loader: { '.css': 'css' } })
fs.copyFileSync(path.join(here, '../board/index.html'), path.join(boardOut, 'index.html'))
console.log('dist →', fs.readdirSync(out).join(' '))
