// Prueba de humo: abre la app (o el .exe ya instalado/desempaquetado que se pase), recorre sus ventanas, guarda
// capturas en smoke-out/ y falla si algo no carga. Con datos en una carpeta temporal: no toca los del usuario.
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
const out = path.resolve('smoke-out'), data = fs.mkdtempSync(path.join(os.tmpdir(), 'agentbar-smoke-'))
const exe = process.argv[2]
const [cmd, args] = exe ? [exe, []] : [require('electron'), ['.']]
const r = spawnSync(cmd, args, { env: { ...process.env, AGENTBAR_SMOKE: out, AGENTBAR_USER_DATA: data }, encoding: 'utf8', timeout: 240_000 })
console.log(r.stdout, r.stderr, r.error ? 'spawn: ' + r.error.message : '', 'exit', r.status, r.signal)
const result = fs.existsSync(path.join(out, 'smoke.txt')) ? fs.readFileSync(path.join(out, 'smoke.txt'), 'utf8') : 'no smoke.txt'
console.log(result)
process.exit(result === 'SMOKE_OK' && r.status === 0 ? 0 : 1)
