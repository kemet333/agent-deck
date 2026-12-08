// Agents board, the pure part (no Electron, no processes): what a console is, how its state is read from what it
// prints, orders by name, an orchestrator's proposals, where new consoles go, and what a loop does on each turn.
// Port of Sources/BoardCore.swift (same names, same rules), so the Mac and Windows boards behave the same.
// Rules: dictation and keys only type; an order is sent because the person gave it; a loop never answers a permission
// nor interrupts; a live console only closes when confirmed.

export interface Console {
  id: string
  nombre: string
  cli: string // claude · codex · gemini · shell · custom
  comando?: string
  rol: string
  equipo: string
  cwd: string
  prompt?: string
  x: number
  y: number
  w: number
  h: number
  creada: number
}

export interface Loop {
  id: string
  consola: string
  mensaje: string
  disparo: string // inactividad · cada
  segundos: number
  objetivo: string
  max: number
  vueltas: number
  activo: boolean
  motivo: string
  ultimo: number
  creado: number
}

export interface State {
  consolas: Console[]
  bucles: Loop[]
}

export const clis: { id: string; nombre: string; cmd: string; continuar: string }[] = [
  { id: 'claude', nombre: 'Claude Code', cmd: 'claude', continuar: 'claude --continue' },
  { id: 'codex', nombre: 'Codex', cmd: 'codex', continuar: 'codex resume --last' },
  { id: 'gemini', nombre: 'Gemini CLI', cmd: 'gemini', continuar: 'gemini' },
  { id: 'shell', nombre: 'Terminal', cmd: '', continuar: '' },
]

/** every agent gets a character name, so a board of twelve reads like a crew, not a list of «claude-7» */
export const personajes = ['Mila', 'Ren', 'Juno', 'Ada', 'Bex', 'Cy', 'Pip', 'Otto', 'Nova', 'Lia', 'Kai', 'Zoe', 'Ivo', 'Uma', 'Teo', 'Nia', 'Rui', 'Eli', 'Sol', 'Vera', 'Leo', 'Ona', 'Gus', 'Max']

export function personajeLibre(usados: string[]): string {
  const u = new Set(usados.map((s) => s.toLowerCase()))
  const p = personajes.find((n) => !u.has(n.toLowerCase()))
  if (p) return p
  return nombreLibre(personajes[usados.length % personajes.length], usados)
}

export const maxLanzar = 12
export const maxConsolas = 24
export const rawMax = 512 * 1024
export const textoMax = 8000
export const trabajandoSegundos = 2.5

// MARK: text

const ansi = /\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Za-z0-9]|\x1b[=>78]/g

/** what a terminal printed, as plain text (no colours, no cursor moves; a lone \r becomes a new line) */
export function sinAnsi(s: string): string {
  const t = s.replace(ansi, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n')
  let out = ''
  for (const ch of t) {
    const v = ch.codePointAt(0)!
    if (ch === '\n' || ch === '\t' || (v >= 0x20 && v !== 0x7f)) out += ch
  }
  return out
}

/** What an agent CLI prints when it waits for a person (a permission, a choice, a question). Read only on what it
 *  printed since the last input reached it: once answered, the old question still on screen no longer counts. */
const pide = /(Do you want to|Would you like to|\(y\/n\)|\[y\/N\]|\[Y\/n\]|❯\s*1\.\s*Yes|Allow (once|always)|Approve|requires (your )?approval|Press Enter to (continue|confirm)|Enter to confirm|needs? (your )?review|Trust (this|all)|waiting for (your )?(input|approval)|¿Quieres|Permitir)/i

export function pidePermiso(textoDesdeEntrada: string): boolean {
  return pide.test(textoDesdeEntrada.slice(-900))
}

export type Estado = 'trabajando' | 'te_necesita' | 'en_reposo' | 'pausada' | 'terminada' | 'dormida'
export const estados: Estado[] = ['trabajando', 'te_necesita', 'en_reposo', 'pausada', 'terminada', 'dormida']

export function estado(o: {
  vivo: boolean
  salida: number | null | undefined
  ahora: number
  inicio: number
  ultimaSalida: number
  desdeEntrada: string
  avisoPide?: boolean
  pausada?: boolean
}): Estado {
  if (!o.vivo) return 'dormida'
  if (o.salida != null) return 'terminada'
  if (o.pausada) return 'pausada'
  if (o.ahora - o.ultimaSalida < trabajandoSegundos && o.ahora - o.inicio > 1.5) return 'trabajando'
  return o.avisoPide || pidePermiso(o.desdeEntrada) ? 'te_necesita' : 'en_reposo'
}

// MARK: consoles

/** a single-quoted argument: POSIX shells (`'\''`) or PowerShell (`''`) */
export function comillas(s: string, powershell = false): string {
  return powershell ? "'" + s.replace(/'/g, "''") + "'" : "'" + s.replace(/'/g, "'\\''") + "'"
}

/** the command a console runs inside the shell, so the CLIs on the person's PATH are found from the app too */
export function linea(c: Console, reanudar = false, powershell = false): string {
  if (c.cli === 'custom') return c.comando ?? ''
  const def = clis.find((d) => d.id === c.cli)
  if (!def || !def.cmd) return ''
  const base = reanudar ? def.continuar : def.cmd
  if (c.prompt && !reanudar) return base + ' ' + comillas(c.prompt, powershell)
  return base
}

export function cliNombre(c: Console): string {
  return c.cli === 'custom' ? 'Comando' : clis.find((d) => d.id === c.cli)?.nombre ?? c.cli
}

/** a unique name: «claude», «claude-2»… */
export function nombreLibre(pedido: string, usados: string[]): string {
  const u = new Set(usados.map((s) => s.toLowerCase()))
  if (!u.has(pedido.toLowerCase())) return pedido
  let k = 2
  while (u.has(`${pedido}-${k}`.toLowerCase())) k++
  return `${pedido}-${k}`
}

/** new consoles left to right by their real width, three per row, below what is already on the board (in place) */
export function colocar(nuevas: Console[], existentes: Console[]): void {
  let y = existentes.length === 0 ? 24 : Math.max(0, ...existentes.map((c) => c.y + c.h)) + 24
  let x = 24, alto = 0, enFila = 0
  for (const n of nuevas) {
    if (enFila === 3) { y += alto + 24; x = 24; alto = 0; enFila = 0 }
    n.x = x; n.y = y
    x += n.w + 24; alto = Math.max(alto, n.h); enFila++
  }
}

// MARK: orders and proposals

export interface Orden { destino: string; texto: string }

/** «@nombre: texto» one per line (also «@equipo», «@todos»); lines without a name come back unsent */
export function ordenes(texto: string): { ordenes: Orden[]; sueltas: string[] } {
  const out: Orden[] = [], sueltas: string[] = []
  for (const raw of texto.split('\n')) {
    const l = raw.trim()
    if (!l) continue
    const fin = l.search(/[:, ]/)
    if (!l.startsWith('@') || fin < 0) { sueltas.push(l); continue }
    const nombre = l.slice(1, fin)
    const resto = l.slice(fin).replace(/^[:, ]+/, '')
    if (!nombre || !resto) { sueltas.push(l); continue }
    out.push({ destino: nombre, texto: resto })
  }
  return { ordenes: out, sueltas }
}

export function destinos(nombre: string, consolas: Console[]): Console[] {
  const q = nombre.toLowerCase()
  return consolas.filter((c) => q === 'todos' || c.nombre.toLowerCase() === q || (c.equipo !== '' && c.equipo.toLowerCase() === q))
}

export interface Propuesta { de: string; deNombre: string; a: string; texto: string }

/** what an orchestrator console (rol or nombre «orquestador») wrote as «@nombre: tarea» since its last input, for
 *  consoles that exist; shown with a send button, never sent on their own */
export function propuestas(c: Console, desdeEntrada: string, nombres: string[]): Propuesta[] {
  if (!(c.rol + ' ' + c.nombre).toLowerCase().includes('orquest')) return []
  const validos = new Set(nombres.map((n) => n.toLowerCase()))
  const out: Propuesta[] = []
  for (const raw of desdeEntrada.split('\n')) {
    const l = raw.replace(/^[ │|>*•⏺-]+/u, '')
    const dp = l.indexOf(':')
    if (!l.startsWith('@') || dp < 0) continue
    const a = l.slice(1, dp).trim()
    const texto = l.slice(dp + 1).trim()
    if ([...texto].length < 3 || !validos.has(a.toLowerCase()) || a.toLowerCase() === c.nombre.toLowerCase()) continue
    const p: Propuesta = { de: c.id, deNombre: c.nombre, a, texto: [...texto].slice(0, 2000).join('') }
    if (!out.some((q) => q.de === p.de && q.deNombre === p.deNombre && q.a === p.a && q.texto === p.texto)) out.push(p)
  }
  return out.slice(-12)
}

// MARK: loops

export type PasoBucle = 'esperar' | 'comprobarObjetivo' | 'escribir' | 'tope' | 'consolaMuerta'

/** what a loop does now: never while its console works or waits for a permission */
export function paso(b: Loop, e: Estado, ultimaSalida: number, ahora: number): PasoBucle {
  if (e === 'terminada' || e === 'dormida') return 'consolaMuerta'
  if (e === 'te_necesita' || e === 'trabajando') return 'esperar'
  const listo = b.disparo === 'cada' ? ahora - b.ultimo >= b.segundos : ahora - Math.max(ultimaSalida, b.ultimo) >= b.segundos
  if (!listo) return 'esperar'
  if (b.objetivo) return 'comprobarObjetivo'
  return b.vueltas >= b.max ? 'tope' : 'escribir'
}

/** text the person sends (dictation, an order, a handoff) pasted as one block when it has several lines */
export function pegado(t: string): string {
  return t.includes('\n') ? '\x1b[200~' + t + '\x1b[201~' : t
}

/** the last screenfuls of a console as plain text, blank runs collapsed (what a handoff carries) */
export function ultimo(texto: string, chars = 3000): string {
  const lines: string[] = []
  for (const raw of texto.split('\n')) {
    const l = raw.replace(/\s+$/, '')
    if (l === '' && (lines.length === 0 || lines[lines.length - 1] === '')) continue
    lines.push(l)
  }
  return lines.join('\n').slice(-chars).trim()
}
