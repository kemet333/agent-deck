// Agents board checks (port of Tests/BoardChecks.swift): real pseudo-terminals running small shell programs in place
// of the agent CLIs (never Claude Code or Codex, no plan spent), in a temporary folder. On Windows the programs are
// PowerShell commands (the engine's default shell there); elsewhere /bin/sh programs run through the login shell.
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'
import { afterAll, describe, expect, it } from 'vitest'
import * as Core from '../src/core/boardCore'
import { BoardEngine } from '../src/main/boardEngine'

const W = process.platform === 'win32'
/** seconds to wait for something a real terminal does (PowerShell starts slower, ConPTY repaints) */
const LIMITE = W ? 25 : 10
const PASO = W ? 60_000 : 30_000

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
async function until(what: string, cond: () => boolean, secs = LIMITE): Promise<void> {
  const end = Date.now() + secs * 1000
  while (Date.now() < end) {
    if (cond()) return
    await sleep(50)
  }
  throw new Error(`no se cumple a tiempo: ${what}`)
}
/** ConPTY may turn runs of spaces into cursor moves, so text is compared without whitespace */
const sinEsp = (s: string) => s.replace(/\s+/g, '')

// the fake agents, one per platform
const P = W
  ? {
      eco: "Write-Output ('size:' + [Console]::WindowHeight + 'x' + [Console]::WindowWidth); while ($true) { $l = [Console]::ReadLine(); if ($null -eq $l) { break }; Write-Output ('recibido:' + $l) }",
      tamano: 'size:26x80',
      pide: "foreach ($i in 1..6) { Write-Output ('trabajo ' + $i); Start-Sleep -Milliseconds 300 }; Write-Output 'Do you want to make this edit? (y/n)'; $r = [Console]::ReadLine(); Write-Output ('vale:' + $r); Start-Sleep 30",
      cat: "while ($true) { $l = [Console]::ReadLine(); if ($null -eq $l) { break }; Write-Output $l }",
      orq: "Write-Output 'Plan:'; Write-Output '@eco: escribe las pruebas'; Write-Output '@nadie: no existe'; Start-Sleep 30",
      objetivo: 'if (Test-Path listo) { exit 0 } else { exit 1 }',
      dormir: 'Start-Sleep 30',
    }
  : {
      eco: `/bin/sh -c 'stty size; while IFS= read -r l; do echo "recibido:$l"; done'`,
      tamano: '26 80',
      pide: `/bin/sh -c 'for i in 1 2 3 4 5 6; do echo trabajo $i; sleep 0.3; done; echo "Do you want to make this edit? (y/n)"; read r; echo vale:$r; sleep 30'`,
      cat: `/bin/sh -c 'cat'`,
      orq: `/bin/sh -c 'echo Plan:; echo "@eco: escribe las pruebas"; echo "@nadie: no existe"; sleep 30'`,
      objetivo: 'test -f listo',
      dormir: 'sleep 30',
    }

describe('BoardCore (pure)', () => {
  it('sin ANSI', () => {
    expect(Core.sinAnsi('\x1b[32m✓\x1b[0m hola\r\nmundo\rx')).toBe('✓ hola\nmundo\nx')
    expect(Core.sinAnsi('\x1b]0;título\x07a\x1b(Bb\x1b=c\x01')).toBe('abc')
  })
  it('órdenes', () => {
    const o = Core.ordenes('@eco: primera\n@equipo, segunda\nsuelta\n@: nada')
    expect(o.ordenes).toEqual([{ destino: 'eco', texto: 'primera' }, { destino: 'equipo', texto: 'segunda' }])
    expect(o.sueltas).toEqual(['suelta', '@: nada'])
  })
  it('nombres únicos y personajes', () => {
    expect(Core.nombreLibre('eco', ['eco', 'eco-2'])).toBe('eco-3')
    expect(Core.nombreLibre('nuevo', ['eco'])).toBe('nuevo')
    expect(Core.personajeLibre(['mila', 'Ren'])).toBe('Juno')
  })
  it('pregunta y aviso de Codex', () => {
    expect(Core.pidePermiso('Do you want to make this edit? (y/n)')).toBe(true)
    expect(Core.pidePermiso('todo bien')).toBe(false)
    expect(Core.pidePermiso('Hooks need review\nPress enter to confirm or esc')).toBe(true)
  })
  it('estado', () => {
    const base = { vivo: true, salida: null, ahora: 100, inicio: 90, ultimaSalida: 99, desdeEntrada: '' }
    expect(Core.estado(base)).toBe('trabajando')
    expect(Core.estado({ ...base, ultimaSalida: 90 })).toBe('en_reposo')
    expect(Core.estado({ ...base, ultimaSalida: 90, desdeEntrada: 'Allow once?' })).toBe('te_necesita')
    expect(Core.estado({ ...base, ultimaSalida: 90, avisoPide: true })).toBe('te_necesita')
    expect(Core.estado({ ...base, pausada: true })).toBe('pausada')
    expect(Core.estado({ ...base, salida: 0 })).toBe('terminada')
    expect(Core.estado({ ...base, vivo: false })).toBe('dormida')
  })
  it('línea de cada CLI', () => {
    const c: Core.Console = { id: '1', nombre: 'a', cli: 'claude', rol: '', equipo: '', cwd: '/', prompt: "it's", x: 0, y: 0, w: 580, h: 410, creada: 0 }
    expect(Core.linea(c)).toBe("claude 'it'\\''s'")
    expect(Core.linea(c, false, true)).toBe("claude 'it''s'")
    expect(Core.linea(c, true)).toBe('claude --continue')
    expect(Core.linea({ ...c, cli: 'codex' }, true)).toBe('codex resume --last')
    expect(Core.linea({ ...c, cli: 'shell' })).toBe('')
    expect(Core.linea({ ...c, cli: 'custom', comando: 'ls' })).toBe('ls')
    expect(Core.cliNombre({ ...c, cli: 'custom' })).toBe('Comando')
  })
  it('colocar sin solaparse, tres por fila', () => {
    const mk = (w: number): Core.Console => ({ id: '', nombre: '', cli: 'shell', rol: '', equipo: '', cwd: '', x: 0, y: 0, w, h: 400, creada: 0 })
    const ex = [{ ...mk(500), y: 10 }]
    const n = [mk(780), mk(700), mk(500), mk(500)]
    Core.colocar(n, ex)
    expect(n[0]).toMatchObject({ x: 24, y: 434 })
    expect(n[1].x).toBe(24 + 780 + 24)
    expect(n[3]).toMatchObject({ x: 24, y: 434 + 400 + 24 })
  })
  it('propuestas solo de un orquestador, a consolas que existen', () => {
    const orq: Core.Console = { id: 'o', nombre: 'jefa', cli: 'custom', rol: 'Orquestadora', equipo: '', cwd: '', x: 0, y: 0, w: 0, h: 0, creada: 0 }
    const p = Core.propuestas(orq, '⏺ @eco: escribe las pruebas\n│ @eco: escribe las pruebas\n@nadie: x y z\n@jefa: a mí no\n@eco: no', ['eco', 'jefa'])
    expect(p).toEqual([{ de: 'o', deNombre: 'jefa', a: 'eco', texto: 'escribe las pruebas' }])
    expect(Core.propuestas({ ...orq, rol: '' }, '@eco: algo', ['eco'])).toEqual([])
  })
  it('paso de un bucle', () => {
    const b: Core.Loop = { id: 'b', consola: 'c', mensaje: 'sigue', disparo: 'inactividad', segundos: 10, objetivo: '', max: 2, vueltas: 0, activo: true, motivo: '', ultimo: 0, creado: 0 }
    expect(Core.paso(b, 'te_necesita', 0, 100)).toBe('esperar')
    expect(Core.paso(b, 'trabajando', 0, 100)).toBe('esperar')
    expect(Core.paso(b, 'terminada', 0, 100)).toBe('consolaMuerta')
    expect(Core.paso(b, 'en_reposo', 95, 100)).toBe('esperar')
    expect(Core.paso(b, 'en_reposo', 50, 100)).toBe('escribir')
    expect(Core.paso({ ...b, vueltas: 2 }, 'en_reposo', 50, 100)).toBe('tope')
    expect(Core.paso({ ...b, objetivo: 'x' }, 'en_reposo', 50, 100)).toBe('comprobarObjetivo')
    expect(Core.paso({ ...b, disparo: 'cada', ultimo: 95 }, 'en_reposo', 0, 100)).toBe('esperar')
  })
  it('pegado y último', () => {
    expect(Core.pegado('a')).toBe('a')
    expect(Core.pegado('a\nb')).toBe('\x1b[200~a\nb\x1b[201~')
    expect(Core.ultimo('\n\nuno  \n\n\n\ndos\t\n\n')).toBe('uno\n\ndos')
  })
})

describe('BoardEngine (real terminals)', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'board-checks-'))
  const repo = path.join(dir, 'repo')
  fs.mkdirSync(repo)
  const activity = path.join(dir, 'activity.jsonl')
  const emitted: [string, string][] = []
  const e = new BoardEngine({ dataDir: dir, emit: (ev, d) => { emitted.push([ev, d]) }, activityFile: () => activity })
  let e2: BoardEngine | null = null
  const tiene = (eng: BoardEngine, id: string, s: string) => sinEsp(eng.ultimo(id)).includes(sinEsp(s))
  let eco = '', pide = '', rev = ''

  afterAll(async () => {
    e.dispose()
    e2?.dispose()
    await sleep(500)
    try { fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }) } catch { /* a Windows file still busy */ }
  })

  it('una consola en una terminal de su tamaño: teclas, texto, dictado sin Intro', async () => {
    eco = e.lanzar([{ nombre: 'eco', cli: 'custom', comando: P.eco, equipo: 'pruebas', cwd: repo, w: 672, h: 478 }])[0]
    expect(emitted).toContainEqual(['nueva', eco])
    await until('tamaño', () => tiene(e, eco, P.tamano))
    expect(e.escribir(eco, 'hola', true)).toBe(true)
    await until('texto con Intro', () => tiene(e, eco, 'recibido:hola'))
    await e.handle('/teclear', { id: eco, d: Buffer.from('a mano\r').toString('base64') })
    await until('teclas', () => tiene(e, eco, 'recibido:a mano'))
    e.escribir(eco, 'sin intro', false)
    await sleep(600)
    expect(tiene(e, eco, 'recibido:sin intro')).toBe(false) // el dictado solo escribe
    e.escribir(eco, '', true)
    await until('Intro después', () => tiene(e, eco, 'recibido:sin intro'))
    expect(emitted.some(([ev, d]) => ev === 'o' && d.startsWith(eco + ' '))).toBe(true) // la salida llega a la página
  }, PASO)

  it('estados: trabajando, te necesita, en reposo; un bucle no contesta a un permiso', async () => {
    pide = e.lanzar([{ nombre: 'pide', cli: 'custom', comando: P.pide, cwd: repo }])[0]
    await until('trabajando', () => e.estado(pide) === 'trabajando')
    await until('te necesita', () => e.estado(pide) === 'te_necesita')
    const bp = e.nuevoBucle({ consola: pide, mensaje: 'y', disparo: 'cada', segundos: 10, max: 3 })
    e.tick(Date.now() / 1000 + 60)
    await sleep(500)
    expect(tiene(e, pide, 'vale:')).toBe(false)
    expect(e.pararBucle(bp, true)).toBe(true)
    e.teclear(pide, 'y\r')
    await until('contestada', () => tiene(e, pide, 'vale:y'))
    await until('ya no te necesita', () => e.estado(pide) === 'en_reposo')
    await until('eco en reposo', () => e.estado(eco) === 'en_reposo')
  }, PASO)

  it('un aviso de Claude Code no marca una consola que no es de un agente', () => {
    fs.writeFileSync(activity, '{"t":1,"kind":"permission","place":"repo","text":""}\n')
    e.leerAvisos()
    expect(e.estado(eco)).toBe('en_reposo')
  })

  it('órdenes por nombre y equipo; los nombres desconocidos vuelven', async () => {
    const r = await e.handle('/orden', { texto: '@eco: primera orden\n@pruebas, segunda orden\n@nadie: se pierde?\nsin destino' })
    expect(r.entregadas).toEqual(['eco', 'eco'])
    expect(r.sinDestino).toHaveLength(2)
    await until('orden por equipo', () => tiene(e, eco, 'recibido:segunda orden') && tiene(e, eco, 'recibido:primera orden'))
  }, PASO)

  it('traspaso', async () => {
    rev = e.lanzar([{ nombre: 'revisor', cli: 'custom', comando: P.cat, cwd: repo }])[0]
    await sleep(W ? 3000 : 500)
    expect(e.traspaso(eco, rev, 'Revisa esto', false)).toBe(true)
    await until('traspaso llega', () => tiene(e, rev, '--- Lo último de eco ---') && tiene(e, rev, 'recibido:hola'))
  }, PASO)

  it('las líneas de un orquestador son propuestas, nunca se envían solas', async () => {
    const orq = e.lanzar([{ nombre: 'orquestador', cli: 'custom', comando: P.orq, cwd: repo }])[0]
    const props = () => (e.vista().propuestas as Core.Propuesta[])
    await until('propuesta', () => props().length === 1)
    expect(props()[0].a).toBe('eco')
    await sleep(400)
    expect(tiene(e, eco, 'recibido:escribe las pruebas')).toBe(false)
    e.cerrar(orq, true)
    expect(e.state.consolas.some((c) => c.id === orq)).toBe(false)
  }, PASO)

  it('un bucle escribe en reposo y se retira cuando su objetivo sale bien', async () => {
    await until('eco quieto', () => e.estado(eco) === 'en_reposo')
    const b = e.nuevoBucle({ consola: eco, mensaje: 'sigue', disparo: 'inactividad', segundos: 10, objetivo: P.objetivo, max: 5 })
    e.vueltaBucles(Date.now() / 1000 + 20)
    await until('el bucle comprueba y escribe', () => tiene(e, eco, 'recibido:sigue'))
    fs.writeFileSync(path.join(repo, 'listo'), '')
    await until('eco quieto 2', () => e.estado(eco) === 'en_reposo')
    e.vueltaBucles(Date.now() / 1000 + 40)
    await until('objetivo cumplido', () => e.state.bucles.find((x) => x.id === b)?.activo === false)
    expect(e.state.bucles.find((x) => x.id === b)?.motivo.startsWith('Objetivo cumplido')).toBe(true)
  }, PASO)

  it('pausa: SIGSTOP/SIGCONT en Mac y Linux, un error claro en Windows', async () => {
    if (W) {
      await expect(e.handle('/pausar', { id: eco, si: true })).rejects.toThrow()
      return
    }
    await e.handle('/pausar', { id: eco, si: true })
    expect(e.estado(eco)).toBe('pausada')
    await e.handle('/pausar', { id: eco, si: false })
    expect(e.estado(eco)).not.toBe('pausada')
    e.escribir(eco, 'despierta', true)
    await until('sigue tras la pausa', () => tiene(e, eco, 'recibido:despierta'))
  }, PASO)

  it('límites del compositor y colocación sin solaparse', async () => {
    expect(() => e.lanzar(Array.from({ length: 13 }, () => ({ cli: 'shell' })))).toThrow()
    expect(() => e.lanzar([{ cli: 'custom' }])).toThrow()
    await expect(e.handle('/nada', {})).rejects.toThrow('No encontrado.')
    const { ids } = await e.handle('/lanzar', { consolas: [{ nombre: 'a', cli: 'custom', comando: P.dormir, w: 780 }, { nombre: 'b', cli: 'custom', comando: P.dormir, w: 700 }] })
    const ca = e.state.consolas.find((c) => c.id === ids[0])!, cb = e.state.consolas.find((c) => c.id === ids[1])!
    expect(cb.x).toBeGreaterThanOrEqual(ca.x + ca.w)
    const v = await e.handle('', {})
    expect(v.consolas.find((c: { id: string }) => c.id === ids[0]).cliNombre).toBe('Comando')
    expect(Object.keys(v.cuenta).sort()).toEqual([...Core.estados].sort())
  }, PASO)

  it('la página que se reabre recibe lo que había', async () => {
    const antes = emitted.length
    await e.handle('/flujo', {})
    expect(emitted.slice(antes).some(([ev, d]) => ev === 'o' && d.startsWith(eco + ' '))).toBe(true)
  })

  it('una consola viva solo se cierra si se confirma; el tablero sobrevive a un reinicio y vuelve dormido', async () => {
    expect(() => e.cerrar(rev, false)).toThrow()
    e.cerrar(rev, true)
    e.mover(eco, { x: 123, y: 456, w: 900 })
    e.dispose()
    await sleep(500)
    e2 = new BoardEngine({ dataDir: dir, emit: () => {} })
    expect(e2.estado(eco)).toBe('dormida')
    expect(e2.state.consolas.find((c) => c.id === eco)?.w).toBe(900)
    expect(e2.state.consolas.some((c) => c.id === rev)).toBe(false)
    expect(e2.reanudar(eco)).toBe(true)
    await until('reanudada', () => e2!.estado(eco) !== 'dormida')
  }, PASO)
})
