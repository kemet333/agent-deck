// The agents board's engine: the consoles (each a real pseudo-terminal through node-pty), their state, the composer,
// orders, handoffs, the orchestrator's proposals and the loops. Port of Sources/BoardEngine.swift + BoardPty.swift.
// The page talks to it with `handle(path, body)` (the same paths the Mac engine serves) and receives the live output
// through `emit`: «o» "<id> <base64>", «nueva» "<id>", «fin» "<id> <code>". Layout, teams and loops are saved in
// <dataDir>/board.json (never the output). Claude Code alerts (an activity jsonl: «ask», «permission», «done» with the
// project folder), when there is such a file, tell the board which console waits for you.
import * as pty from '@lydell/node-pty'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'
import * as Core from '../core/boardCore'
import { T } from '../core/i18n'

export interface BoardEngineOptions {
  dataDir: string // where board.json (layout, teams, loops; never output) is saved
  emit: (event: string, data: string) => void
  activityFile?: () => string | null // optional jsonl of Claude Code alerts; tolerated as null
  shell?: { file: string; args: (line: string) => string[] } // how a console's command runs
}

const win = process.platform === 'win32'

/** the shell a console's command runs in: PowerShell on Windows, the person's login shell elsewhere */
export function shellPorDefecto(): { file: string; args: (line: string) => string[] } {
  if (win) {
    return { file: 'powershell.exe', args: (l) => (l ? ['-NoLogo', '-NoProfile', '-Command', l] : ['-NoLogo']) }
  }
  const sh = process.env.SHELL || (process.platform === 'darwin' ? '/bin/zsh' : '/bin/sh')
  return { file: sh, args: (l) => (l ? ['-l', '-c', 'exec ' + l] : ['-l']) }
}

interface Live {
  pty: pty.IPty
  raw: Buffer[]
  rawBytes: number
  texto: string
  desdeEntrada: string
  ultimaSalida: number
  inicio: number
  salida: number | null
  avisoPide: boolean
  pausada: boolean
  turnos: number
  ultimoEstado: string
  exited: boolean
}

type Comprobar = (cmd: string, cwd: string, done: (ok: boolean) => void) => void

const str = (v: unknown, d = ''): string => (typeof v === 'string' ? v : d)
const num = (v: unknown): number | undefined => (typeof v === 'number' && Number.isFinite(v) ? v : undefined)
const clamp = (v: number, lo: number, hi: number): number => Math.min(hi, Math.max(lo, v))

export class BoardEngine {
  state: Core.State = { consolas: [], bucles: [] }
  /** seconds since 1970, like the Swift engine (the page's `ahora`, `inicio`) */
  now: () => number = () => Date.now() / 1000
  private vivos = new Map<string, Live>()
  private colas = new Map<string, { d: string; intro: boolean }[]>()
  private escribiendo = new Set<string>()
  private comprobando = new Set<string>()
  private readonly file: string
  private readonly emitFn: (event: string, data: string) => void
  private readonly activityFile: () => string | null
  private readonly shell: { file: string; args: (line: string) => string[] }
  private readonly shellPropio: boolean
  private activityOffset = 0
  private timer: ReturnType<typeof setInterval> | null = null

  constructor(opts: BoardEngineOptions) {
    this.file = path.join(opts.dataDir, 'board.json')
    this.emitFn = opts.emit
    this.activityFile = opts.activityFile ?? (() => null)
    this.shellPropio = !!opts.shell
    this.shell = opts.shell ?? shellPorDefecto()
    try { fs.mkdirSync(opts.dataDir, { recursive: true }) } catch { /* reported when saving */ }
    try {
      const s = JSON.parse(fs.readFileSync(this.file, 'utf8'))
      if (s && Array.isArray(s.consolas) && Array.isArray(s.bucles)) this.state = { consolas: s.consolas, bucles: s.bucles }
    } catch { /* a first run or an unreadable file: an empty board */ }
    try {
      const f = this.activityFile()
      if (f) this.activityOffset = fs.statSync(f).size
    } catch { /* no file yet */ }
  }

  private emit(ev: string, data: string): void {
    try { this.emitFn(ev, data) } catch { /* the page may be gone */ }
  }

  start(): void {
    if (this.timer) return
    this.timer = setInterval(() => this.tick(), 2000)
  }

  dispose(): void {
    if (this.timer) clearInterval(this.timer)
    this.timer = null
    for (const v of this.vivos.values()) this.matar(v)
  }

  private save(): void {
    try {
      const tmp = this.file + '.tmp'
      fs.writeFileSync(tmp, JSON.stringify(this.state))
      fs.renameSync(tmp, this.file)
    } catch { /* the board keeps working; the layout is just not kept */ }
  }

  // MARK: state

  estado(id: string): Core.Estado {
    const v = this.vivos.get(id)
    if (!v) return 'dormida'
    return Core.estado({ vivo: true, salida: v.salida, ahora: this.now(), inicio: v.inicio, ultimaSalida: v.ultimaSalida, desdeEntrada: v.desdeEntrada, avisoPide: v.avisoPide, pausada: v.pausada })
  }

  vista(): Record<string, unknown> {
    const cuenta: Record<string, number> = { trabajando: 0, te_necesita: 0, en_reposo: 0, pausada: 0, terminada: 0, dormida: 0 }
    const lista = this.state.consolas.map((c) => {
      const e = this.estado(c.id)
      cuenta[e] = (cuenta[e] ?? 0) + 1
      const v = this.vivos.get(c.id)
      return { ...c, estado: e, cliNombre: Core.cliNombre(c), salida: v?.salida ?? null, inicio: v?.inicio ?? 0, turnos: v?.turnos ?? 0 }
    })
    const nombres = this.state.consolas.map((c) => c.nombre)
    const props = this.state.consolas.flatMap((c) => {
      const v = this.vivos.get(c.id)
      return v ? Core.propuestas(c, v.desdeEntrada, nombres) : []
    })
    let turnos = 0
    for (const v of this.vivos.values()) turnos += v.turnos
    return {
      consolas: lista, bucles: this.state.bucles.map((b) => ({ ...b })), cuenta, max: Core.maxLanzar, ahora: this.now(), turnos,
      propuestas: props.slice(-12).map((p) => ({ de: p.de, deNombre: p.deNombre, a: p.a, texto: p.texto })),
    }
  }

  // MARK: consoles

  private cwdValido(s: unknown): string {
    const home = os.homedir()
    let p = str(s).trim()
    if (!p) return home
    if (p === '~') p = home
    else if (p.startsWith('~/') || p.startsWith('~\\')) p = home + p.slice(1)
    try { return fs.statSync(p).isDirectory() ? p : home } catch { return home }
  }

  lanzar(lista: Record<string, unknown>[]): string[] {
    if (lista.length === 0) throw new Error('No hay consolas que lanzar.')
    if (lista.length > Core.maxLanzar) throw new Error(`Como mucho ${Core.maxLanzar} consolas de una vez.`)
    if (this.state.consolas.length + lista.length > Core.maxConsolas) throw new Error(`El tablero admite ${Core.maxConsolas} consolas; cierra alguna antes.`)
    const nuevas: Core.Console[] = []
    for (const n of lista) {
      const cliPedido = str(n.cli, 'claude')
      const cli = ['claude', 'codex', 'gemini', 'shell', 'custom'].includes(cliPedido) ? cliPedido : 'claude'
      const comando = str(n.comando).trim()
      if (cli === 'custom' && !comando) throw new Error('Falta el comando de la consola.')
      const base = str(n.nombre).trim()
      const usados = [...this.state.consolas, ...nuevas].map((c) => c.nombre)
      const nombre = base ? Core.nombreLibre(base.slice(0, 40), usados) : Core.personajeLibre(usados)
      const w = clamp(num(n.w) ?? 580, 380, 1600), h = clamp(num(n.h) ?? 410, 240, 1200)
      const prompt = str(n.prompt)
      const c: Core.Console = {
        id: randomUUID().toLowerCase(), nombre, cli, rol: str(n.rol).slice(0, 60), equipo: str(n.equipo).slice(0, 40), cwd: this.cwdValido(n.cwd),
        x: 0, y: 0, w, h, creada: this.now(),
      }
      if (cli === 'custom') c.comando = comando.slice(0, 500)
      if (prompt) c.prompt = prompt.slice(0, 4000)
      nuevas.push(c)
    }
    Core.colocar(nuevas, this.state.consolas)
    lista.forEach((n, i) => {
      const x = num(n.x), y = num(n.y)
      if (x !== undefined && y !== undefined) { nuevas[i].x = x; nuevas[i].y = y }
    })
    this.state.consolas.push(...nuevas)
    try {
      for (const c of nuevas) this.arrancar(c)
    } finally {
      this.save()
    }
    return nuevas.map((c) => c.id)
  }

  private arrancar(c: Core.Console, reanudar = false): void {
    const cols = Math.max(40, Math.round(c.w / 8.4)), rows = Math.max(10, Math.round((c.h - 34) / 17))
    const env: Record<string, string> = {}
    for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v
    env.TERM = 'xterm-256color'
    env.COLORTERM = 'truecolor'
    if (!win && !env.LANG) env.LANG = 'es_ES.UTF-8'
    const l = Core.linea(c, reanudar, win && !this.shellPropio)
    let p: pty.IPty
    try {
      p = pty.spawn(this.shell.file, this.shell.args(l), { name: 'xterm-256color', cols: Math.max(20, cols), rows: Math.max(5, rows), cwd: c.cwd, env })
    } catch (e) {
      throw new Error(`No se ha podido abrir la consola de ${c.nombre}: ${e instanceof Error ? e.message : String(e)}`)
    }
    const t = this.now()
    const v: Live = { pty: p, raw: [], rawBytes: 0, texto: '', desdeEntrada: '', ultimaSalida: t, inicio: t, salida: null, avisoPide: false, pausada: false, turnos: 0, ultimoEstado: '', exited: false }
    this.vivos.set(c.id, v)
    this.emit('nueva', c.id)
    const id = c.id
    p.onData((d) => { if (this.vivos.get(id) === v) this.recibir(id, v, d) })
    p.onExit(({ exitCode, signal }) => {
      v.exited = true
      const code = signal ? 128 + signal : exitCode
      if (this.vivos.get(id) === v) v.salida = code
      this.emit('fin', `${id} ${code}`)
    })
  }

  private recibir(id: string, v: Live, d: string): void {
    const b = Buffer.from(d, 'utf8')
    v.raw.push(b); v.rawBytes += b.length
    while (v.rawBytes > Core.rawMax && v.raw.length > 1) v.rawBytes -= v.raw.shift()!.length
    const limpio = Core.sinAnsi(d)
    v.texto = (v.texto + limpio).slice(-Core.textoMax)
    v.desdeEntrada = (v.desdeEntrada + limpio).slice(-Core.textoMax)
    v.ultimaSalida = this.now()
    this.emit('o', id + ' ' + b.toString('base64'))
  }

  /** what a page that (re)opens needs: everything each live console has buffered, and which have finished */
  replay(): void {
    for (const [id, v] of this.vivos) {
      if (v.raw.length) this.emit('o', id + ' ' + Buffer.concat(v.raw).toString('base64'))
      if (v.salida != null) this.emit('fin', `${id} ${v.salida}`)
    }
  }

  private buscar(id: string): Core.Console {
    const c = this.state.consolas.find((x) => x.id === id)
    if (!c) throw new Error('Esa consola ya no está en el tablero.')
    return c
  }

  reanudar(id: string): boolean {
    const c = this.buscar(id)
    const v = this.vivos.get(id)
    if (v && v.salida == null) return false
    this.vivos.delete(id)
    this.arrancar(c, c.cli === 'claude' || c.cli === 'codex')
    return true
  }

  mover(id: string, p: Record<string, unknown>): void {
    const c = this.buscar(id)
    const x = num(p.x), y = num(p.y), w = num(p.w), h = num(p.h)
    if (x !== undefined) c.x = Math.round(x)
    if (y !== undefined) c.y = Math.round(y)
    if (w !== undefined) c.w = clamp(Math.round(w), 380, 1600)
    if (h !== undefined) c.h = clamp(Math.round(h), 240, 1200)
    this.save()
  }

  tam(id: string, cols: number, rows: number): void {
    const v = this.vivos.get(id)
    if (!v || v.exited) return
    try { v.pty.resize(clamp(Math.round(cols), 20, 400), clamp(Math.round(rows), 5, 200)) } catch { /* it just ended */ }
  }

  /** raw keystrokes from the console's own terminal view */
  teclear(id: string, data: string): void {
    this.buscar(id)
    this.enviar(id, data)
  }

  private enviar(id: string, data: string): void {
    const v = this.vivos.get(id)
    if (!v || v.salida != null || v.exited) return
    v.desdeEntrada = ''; v.avisoPide = false
    try { v.pty.write(data) } catch { /* it just ended */ }
  }

  /** text from the person (dictation, an order, a handoff): one block; Enter only when `intro`. One message at a time
   *  per console: its text, a breath for the TUI, then its Enter, before the next one starts. */
  escribir(id: string, texto: string, intro: boolean): boolean {
    this.buscar(id)
    const v = this.vivos.get(id)
    if (!v || v.salida != null) return false
    const t = texto.slice(0, 20000)
    if (!t && !intro) return false
    const cola = this.colas.get(id) ?? []
    cola.push({ d: Core.pegado(t), intro })
    this.colas.set(id, cola)
    if (!this.escribiendo.has(id)) this.siguiente(id)
    return true
  }

  private siguiente(id: string): void {
    const cola = this.colas.get(id)
    if (!cola || cola.length === 0) { this.escribiendo.delete(id); this.colas.delete(id); return }
    this.escribiendo.add(id)
    const { d, intro } = cola.shift()!
    if (d) this.enviar(id, d)
    const espera = intro ? (d ? 150 : 0) : 0
    setTimeout(() => {
      if (intro) this.enviar(id, '\r')
      setTimeout(() => this.siguiente(id), 60)
    }, espera)
  }

  /** a live console only dies when confirmed; a dormant or finished one is just removed */
  cerrar(id: string, confirmar: boolean): void {
    this.buscar(id)
    const v = this.vivos.get(id)
    if (v && v.salida == null) {
      if (!confirmar) throw new Error('La consola sigue viva: confirma para cerrarla.')
      this.matar(v)
    }
    this.vivos.delete(id)
    this.state.consolas = this.state.consolas.filter((c) => c.id !== id)
    this.state.bucles = this.state.bucles.filter((b) => b.consola !== id)
    this.save()
  }

  /** Windows: end the console (ConPTY closes its whole tree). Elsewhere: hang up the whole session (SIGHUP), SIGKILL
   *  3 s later if it is still there. */
  private matar(v: Live): void {
    if (v.exited) return
    if (win) { try { v.pty.kill() } catch { /* already gone */ } return }
    const pid = v.pty.pid
    try { process.kill(-pid, 'SIGHUP') } catch { /* no group */ }
    try { process.kill(pid, 'SIGHUP') } catch { /* already gone */ }
    if (v.pausada) { try { process.kill(-pid, 'SIGCONT') } catch { /* no group */ } }
    const t = setTimeout(() => { if (!v.exited) { try { process.kill(pid, 'SIGKILL') } catch { /* gone */ } } }, 3000)
    t.unref?.()
  }

  ultimo(id: string): string {
    return Core.ultimo(this.vivos.get(id)?.texto ?? '')
  }

  traspaso(de: string, a: string, instruccion: string, intro: boolean): boolean {
    const origen = this.buscar(de)
    this.buscar(a)
    const cuerpo = this.ultimo(de)
    if (!cuerpo) throw new Error(`${origen.nombre} todavía no ha escrito nada que pasar.`)
    const inst = instruccion.trim()
    return this.escribir(a, (inst || 'Sigue a partir de esto.') + `\n\n--- Lo último de ${origen.nombre} ---\n` + cuerpo, intro)
  }

  orden(texto: string): { entregadas: string[]; sinDestino: string[] } {
    const { ordenes, sueltas } = Core.ordenes(texto)
    const entregadas: string[] = [], sinDestino = [...sueltas]
    for (const o of ordenes) {
      const ds = Core.destinos(o.destino, this.state.consolas)
      if (ds.length === 0) { sinDestino.push(`@${o.destino}: ${o.texto}`); continue }
      for (const c of ds) {
        let ok = false
        try { ok = this.escribir(c.id, o.texto, true) } catch { ok = false }
        if (ok) entregadas.push(c.nombre)
      }
    }
    return { entregadas, sinDestino }
  }

  // MARK: loops

  nuevoBucle(b: Record<string, unknown>): string {
    const consola = str(b.consola)
    this.buscar(consola)
    const mensaje = str(b.mensaje).trim()
    if (!mensaje) throw new Error('El bucle necesita un mensaje.')
    const max = num(b.max)
    const bucle: Core.Loop = {
      id: randomUUID().toLowerCase(), consola, mensaje: mensaje.slice(0, 4000), disparo: b.disparo === 'cada' ? 'cada' : 'inactividad',
      segundos: clamp(num(b.segundos) ?? 60, 10, 86400), objetivo: str(b.objetivo).slice(0, 500),
      max: clamp(max !== undefined ? Math.trunc(max) : 10, 1, 200), vueltas: 0, activo: true, motivo: '', ultimo: this.now(), creado: this.now(),
    }
    this.state.bucles.push(bucle)
    this.save()
    return bucle.id
  }

  pararBucle(id: string, quitar: boolean): boolean {
    const i = this.state.bucles.findIndex((b) => b.id === id)
    if (i < 0) return false
    if (quitar) this.state.bucles.splice(i, 1)
    else { this.state.bucles[i].activo = false; this.state.bucles[i].motivo = 'Parado por ti.' }
    this.save()
    return true
  }

  /** one turn of every active loop (every 2 s, and from the tests with a chosen `ahora`, in seconds) */
  vueltaBucles(ahora?: number, comprobar?: Comprobar): void {
    const t = ahora ?? this.now()
    for (const b of this.state.bucles) {
      if (!b.activo) continue
      const c = this.state.consolas.find((x) => x.id === b.consola)
      if (!c) { b.activo = false; continue }
      const v = this.vivos.get(c.id)
      switch (Core.paso(b, this.estado(c.id), v?.ultimaSalida ?? 0, t)) {
        case 'esperar': continue
        case 'consolaMuerta': b.activo = false; b.motivo = 'La consola ya no está viva.'; this.save(); break
        case 'tope': b.activo = false; b.motivo = `Tope de ${b.max} vueltas.`; this.save(); break
        case 'escribir': {
          b.ultimo = t
          let ok = false
          try { ok = this.escribir(c.id, b.mensaje, true) } catch { ok = false }
          if (ok) b.vueltas++
          this.save()
          break
        }
        case 'comprobarObjetivo': {
          if (this.comprobando.has(b.id)) continue
          this.comprobando.add(b.id)
          b.ultimo = t
          const id = b.id
          ;(comprobar ?? this.comprobarComando)(b.objetivo, c.cwd, (ok) => {
            this.comprobando.delete(id)
            const bb = this.state.bucles.find((x) => x.id === id)
            if (!bb) return
            if (ok) { bb.activo = false; bb.motivo = `Objetivo cumplido: «${bb.objetivo}» ha salido bien.` }
            else if (bb.vueltas >= bb.max) { bb.activo = false; bb.motivo = `Tope de ${bb.max} vueltas.` }
            else {
              let escrito = false
              try { escrito = this.escribir(c.id, bb.mensaje, true) } catch { escrito = false }
              if (escrito) bb.vueltas++
            }
            this.save()
          })
          break
        }
      }
    }
  }

  /** a loop's goal: a command that succeeds (exit 0) in the console's folder; 180 s at most */
  comprobarComando = (cmd: string, cwd: string, done: (ok: boolean) => void): void => {
    let hecho = false
    const fin = (ok: boolean) => { if (!hecho) { hecho = true; done(ok) } }
    const args = this.shellPropio ? this.shell.args(cmd) : win ? ['-NoLogo', '-NoProfile', '-Command', cmd] : ['-l', '-c', cmd]
    try {
      const p = spawn(this.shell.file, args, { cwd, stdio: 'ignore', windowsHide: true })
      const t = setTimeout(() => { try { p.kill() } catch { /* gone */ } }, 180_000)
      t.unref?.()
      p.on('error', () => { clearTimeout(t); fin(false) })
      p.on('exit', (code) => { clearTimeout(t); fin(code === 0) })
    } catch {
      fin(false)
    }
  }

  // MARK: Claude Code alerts

  /** «ask»/«permission» for a project folder marks the live consoles in that folder as waiting for you (until input
   *  reaches them); «done» clears it. Read from where the last read stopped. */
  leerAvisos(): void {
    let f: string | null = null
    try { f = this.activityFile() } catch { f = null }
    if (!f) return
    let d: Buffer
    try {
      const fin = fs.statSync(f).size
      if (fin < this.activityOffset) this.activityOffset = 0
      if (fin === this.activityOffset) return
      const fd = fs.openSync(f, 'r')
      try {
        d = Buffer.alloc(fin - this.activityOffset)
        fs.readSync(fd, d, 0, d.length, this.activityOffset)
      } finally { fs.closeSync(fd) }
      this.activityOffset = fin
    } catch { return }
    for (const line of d.toString('utf8').split('\n')) {
      if (!line.trim()) continue
      let o: unknown
      try { o = JSON.parse(line) } catch { continue }
      if (!o || typeof o !== 'object') continue
      const kind = str((o as Record<string, unknown>).kind), place = str((o as Record<string, unknown>).place)
      if (!kind || !place) continue
      for (const c of this.state.consolas) {
        if (baseName(c.cwd).toLowerCase() !== place.toLowerCase() || !['claude', 'codex'].includes(c.cli)) continue
        const v = this.vivos.get(c.id)
        if (!v) continue
        if (kind === 'ask' || kind === 'permission') v.avisoPide = true
        if (kind === 'done' || kind === 'allowed') v.avisoPide = false
      }
    }
  }

  /** a turn is finished each time a console goes from working to waiting (at rest or needing you) */
  contarTurnos(): void {
    for (const [id, v] of this.vivos) {
      const e = this.estado(id)
      if (v.ultimoEstado === 'trabajando' && (e === 'en_reposo' || e === 'te_necesita')) v.turnos++
      v.ultimoEstado = e
    }
  }

  /** one turn: alerts, turns, loops (`now` in seconds, for the loops; the real clock otherwise) */
  tick(now?: number): void {
    this.leerAvisos()
    this.contarTurnos()
    this.vueltaBucles(now)
  }

  /** pause or resume a console's whole session (SIGSTOP / SIGCONT): it keeps its place and its conversation */
  pausar(id: string, si: boolean): void {
    this.buscar(id)
    if (win) throw new Error(T.s("Pause isn't available on Windows yet.", 'La pausa aún no está disponible en Windows.'))
    const v = this.vivos.get(id)
    if (!v || v.salida != null || v.exited) return
    const sig = si ? 'SIGSTOP' : 'SIGCONT'
    try { process.kill(-v.pty.pid, sig) } catch { /* no group */ }
    try { process.kill(v.pty.pid, sig) } catch { /* gone */ }
    v.pausada = si
  }

  todas(pausar: boolean): void {
    for (const c of this.state.consolas) { try { this.pausar(c.id, pausar) } catch { /* next */ } }
  }

  agrupar(ids: string[], equipo: string): void {
    const nombre = equipo.trim().slice(0, 40)
    for (const c of this.state.consolas) if (ids.includes(c.id)) c.equipo = nombre
    this.save()
  }

  // MARK: the page's calls

  async handle(p: string, body: any): Promise<any> {
    const m: Record<string, any> = body && typeof body === 'object' ? body : {}
    const id = str(m.id)
    switch (p) {
      case '': return this.vista()
      case '/lanzar': return { ids: this.lanzar(Array.isArray(m.consolas) ? m.consolas : [m]) }
      case '/reanudar': return { ok: this.reanudar(id) }
      case '/mover': this.mover(id, m); return { ok: true }
      case '/tam': this.tam(id, num(m.cols) ?? 80, num(m.rows) ?? 24); return { ok: true }
      case '/teclear': this.teclear(id, Buffer.from(str(m.d), 'base64').toString('utf8')); return { ok: true }
      case '/escribir': return { ok: this.escribir(id, str(m.texto), m.enviar === true) }
      case '/cerrar': this.cerrar(id, m.confirmar === true); return { ok: true }
      case '/traspaso': return { ok: this.traspaso(str(m.de), str(m.a), str(m.instruccion), m.enviar === true) }
      case '/orden': return this.orden(str(m.texto))
      case '/bucle': return { id: this.nuevoBucle(m) }
      case '/bucle/parar': return { ok: this.pararBucle(id, m.quitar === true) }
      case '/pausar': this.pausar(id, m.si !== false); return { ok: true }
      case '/todas': this.todas(m.pausar === true); return { ok: true }
      case '/agrupar': this.agrupar(Array.isArray(m.ids) ? m.ids.filter((x: unknown) => typeof x === 'string') : [], str(m.equipo)); return { ok: true }
      case '/flujo': this.replay(); return { ok: true }
      default: throw new Error('No encontrado.')
    }
  }
}

/** the last folder of a path, with either separator (a board saved on one platform, read on another) */
function baseName(p: string): string {
  const parts = p.split(/[\\/]+/).filter(Boolean)
  return parts[parts.length - 1] ?? ''
}
