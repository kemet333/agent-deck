// Agent Bar para traders: la lógica pura de Sources/Trading.swift (instrumentos, contratos por riesgo, el Freno,
// la orden dicha, las órdenes armadas y las alertas del modo trader). Sin interfaz ni ajustes guardados: los ajustes
// llegan como parámetros y el «ahora» también. Las fechas guardadas (GuardState, ArmedOrder) van en milisegundos
// desde 1970, para que el estado sea JSON plano.
import { T } from './i18n'

export type OrderSide = 'buy' | 'sell'

/** Futuros que se operan con Tradovate y las cuentas de fondeo: dólares por punto y tamaño del tick. */
export interface Instrument { symbol: string; name: string; pointValue: number; tick: number }
export function tickValue(i: Instrument): number { return i.pointValue * i.tick }

export const instruments: readonly Instrument[] = [
  { symbol: 'MNQ', name: 'Micro Nasdaq 100', pointValue: 2, tick: 0.25 },
  { symbol: 'NQ', name: 'Nasdaq 100', pointValue: 20, tick: 0.25 },
  { symbol: 'MES', name: 'Micro S&P 500', pointValue: 5, tick: 0.25 },
  { symbol: 'ES', name: 'S&P 500', pointValue: 50, tick: 0.25 },
  { symbol: 'M2K', name: 'Micro Russell 2000', pointValue: 5, tick: 0.1 },
  { symbol: 'RTY', name: 'Russell 2000', pointValue: 50, tick: 0.1 },
  { symbol: 'MYM', name: 'Micro Dow', pointValue: 0.5, tick: 1 },
  { symbol: 'YM', name: 'Dow', pointValue: 5, tick: 1 },
  { symbol: 'MGC', name: 'Micro Gold', pointValue: 10, tick: 0.1 },
  { symbol: 'GC', name: 'Gold', pointValue: 100, tick: 0.1 },
  { symbol: 'MCL', name: 'Micro Crude Oil', pointValue: 100, tick: 0.01 },
  { symbol: 'CL', name: 'Crude Oil', pointValue: 1000, tick: 0.01 },
]

// ── utilidades (equivalentes a Double(String), Int(String) y el troceado de Foundation) ──

/** Como `Double(s)` de Swift: el número entero o con decimales, o null. */
export function toDouble(s: string): number | null {
  if (!/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(s)) return null
  const n = Number(s)
  return Number.isNaN(n) ? null : n
}

/** Minúsculas, sin tildes, «2,5» → «2.5», «$» fuera, y troceado por todo lo que no sea letra, cifra o punto. */
function words(raw: string): string[] {
  return splitWords(raw.replace(/\$/g, ' '))
}
function splitWords(raw: string): string[] {
  return fold(raw.toLowerCase())
    .replace(/(\d),(\d)/g, '$1.$2')
    .split(/[^\p{L}\p{M}\p{N}.]/u)
    .map((w) => w.replace(/^\.+|\.+$/g, ''))
    .filter((w) => w.length > 0)
}
function fold(s: string): string { return s.normalize('NFD').replace(/\p{M}/gu, '') }

// ── calculadora ──

export interface Size { contracts: number; riskPerContract: number; realRisk: number; stopTicks: number }
/** Contratos para no pasar de `risk` dólares con un stop de `stopPoints` puntos (hacia abajo: nunca más riesgo del dicho). */
export function size(risk: number, stopPoints: number, instrument: Instrument): Size | null {
  if (!(risk > 0) || !(stopPoints > 0)) return null
  const ticks = Math.ceil(stopPoints / instrument.tick)
  const perContract = ticks * tickValue(instrument)
  if (!(perContract > 0)) return null
  const n = Math.floor(risk / perContract)
  return { contracts: n, riskPerContract: perContract, realRisk: n * perContract, stopTicks: ticks }
}
/** El riesgo en dólares a partir de un % de la cuenta. */
export function riskFromPercent(percent: number, balance: number): number { return Math.max(0, balance * percent / 100) }

// ── Freno ──

/** Una combinación de teclas. `key` es la letra («B», «S», «R»…). */
export interface Combo { key: string; shift?: boolean; alt?: boolean; ctrl?: boolean; meta?: boolean }
/** ¿Abre o da la vuelta a una posición? ⇧B / ⇧S (con Alt, a límite) y ⇧R (invertir en Tradovate). Cerrar (⇧X) y
 *  cancelar (⇧C) nunca cuentan ni se frenan: frenar una salida podría dejar una posición abierta. */
export function isEntry(c: Combo): boolean {
  if (!c.shift || c.ctrl || c.meta) return false
  const k = c.key.toUpperCase()
  if (k === 'B' || k === 'S') return true
  return k === 'R' && !c.alt
}

export interface GuardSettings { on: boolean; maxEntries: number; pauseMinutes: number }
/** El estado del Freno, JSON plano. `last`: milisegundos desde 1970. */
export interface GuardState { day: string; count: number; last: number | null; closed: boolean }
export function newGuardState(day = ''): GuardState { return { day, count: 0, last: null, closed: false } }
export type Verdict = { kind: 'go'; state: GuardState } | { kind: 'stop'; reason: string }

const NY = 'America/New_York'
const nyParts = new Intl.DateTimeFormat('en-US', {
  timeZone: NY, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit',
})
function nyFields(ms: number): { y: number; mo: number; d: number; h: number; mi: number; s: number } {
  const p: Record<string, number> = {}
  for (const x of nyParts.formatToParts(new Date(ms))) if (x.type !== 'literal') p[x.type] = Number(x.value)
  return { y: p.year, mo: p.month, d: p.day, h: p.hour === 24 ? 0 : p.hour, mi: p.minute, s: p.second }
}
/** El instante en que en Nueva York son las `h`:`mi` de ese día (el mes y el día pueden desbordar, como Date.UTC). */
function nyInstant(y: number, mo: number, d: number, h: number, mi: number): number {
  const wall = Date.UTC(y, mo - 1, d, h, mi)
  const offset = (ms: number): number => {
    const f = nyFields(ms)
    return Date.UTC(f.y, f.mo - 1, f.d, f.h, f.mi, f.s) - Math.floor(ms / 1000) * 1000
  }
  let t = wall - offset(wall)
  t = wall - offset(t)
  return t
}
const pad = (n: number, w = 2): string => String(n).padStart(w, '0')

/** El día de trading de los futuros empieza a las 18:00 de Nueva York: es la fecha de NY seis horas después. */
export function tradingDay(d: Date): string {
  const f = nyFields(d.getTime() + 6 * 3600_000)
  return `${pad(f.y, 4)}-${pad(f.mo)}-${pad(f.d)}`
}
/** La próxima apertura de sesión (18:00 de Nueva York) después de `d`. */
export function nextSession(after: Date): Date {
  const f = nyFields(after.getTime())
  const six = nyInstant(f.y, f.mo, f.d, 18, 0)
  return new Date(six > after.getTime() ? six : nyInstant(f.y, f.mo, f.d + 1, 18, 0))
}
/** «HH:mm» en la hora del equipo. */
export function clock(d: Date): string { return `${pad(d.getHours())}:${pad(d.getMinutes())}` }

/** ¿Dejar pasar esta entrada? Con el freno apagado solo se cuentan. */
export function check(s: GuardSettings, state: GuardState, now: Date): Verdict {
  const day = tradingDay(now)
  const st: GuardState = state.day === day ? { ...state } : newGuardState(day)
  if (s.on) {
    if (st.closed) {
      const at = clock(nextSession(now))
      return { kind: 'stop', reason: T.s(`Brake: you closed the day. Keys back at ${at}.`, `Freno: has cerrado el día. Vuelven a las ${at}.`) }
    }
    if (s.maxEntries > 0 && st.count >= s.maxEntries) {
      return { kind: 'stop', reason: T.s(`Brake: ${st.count} entries today, your maximum.`, `Freno: ya llevas ${st.count} entradas hoy, tu máximo.`) }
    }
    if (s.pauseMinutes > 0 && st.last != null) {
      const left = s.pauseMinutes * 60 - (now.getTime() - st.last) / 1000
      if (left > 0) {
        const secs = Math.trunc(left)
        const t = `${Math.trunc(secs / 60)}:${pad(secs % 60)}`
        return { kind: 'stop', reason: T.s(`Brake: wait ${t} before the next entry.`, `Freno: espera ${t} antes de la siguiente entrada.`) }
      }
    }
  }
  st.count += 1; st.last = now.getTime()
  return { kind: 'go', state: st }
}
/** «He terminado por hoy»: las entradas quedan cerradas hasta la próxima sesión. */
export function closeDay(state: GuardState, now: Date): GuardState {
  const day = tradingDay(now)
  const st: GuardState = state.day === day ? { ...state } : newGuardState(day)
  st.closed = true
  return st
}
/** Lo de hoy (si el estado guardado es de otro día, cero). */
export function today(state: GuardState, now: Date): GuardState {
  const day = tradingDay(now)
  return state.day === day ? state : newGuardState(day)
}
/** Lee un GuardState guardado; lo que no se entienda, estado vacío. */
export function decodeGuardState(json: string | null | undefined): GuardState {
  try {
    const o = JSON.parse(json ?? '') as Partial<GuardState>
    return {
      day: typeof o.day === 'string' ? o.day : '',
      count: typeof o.count === 'number' ? o.count : 0,
      last: typeof o.last === 'number' ? o.last : null,
      closed: o.closed === true,
    }
  } catch { return newGuardState() }
}

// ── Orden por riesgo ──

/** El símbolo del ticket («MNQZ6», «MNQZ2026», «MNQ1!», «CME_MINI:MNQZ2026») → el instrumento. */
export function instrument(ticketSymbol: string): Instrument | null {
  let s = ticketSymbol.toUpperCase().replace(/^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu, '')
  const colon = s.lastIndexOf(':')
  if (colon >= 0) s = s.slice(colon + 1)
  if (s.endsWith('!')) s = s.slice(0, -1).replace(/\d+$/, '')
  else {
    const m = /[FGHJKMNQUVXZ]\d{1,4}$/.exec(s)
    if (m) s = s.slice(0, m.index)
  }
  return instruments.find((i) => i.symbol === s) ?? null
}

export interface OrderPlan { contracts: number; stopTicks: number; targetTicks: number; risk: number }
/** Contratos por riesgo y stop, y el objetivo a `rr` veces el riesgo (0 = sin objetivo). */
export function orderPlan(risk: number, stopPoints: number, rr: number, inst: Instrument): OrderPlan | null {
  const s = size(risk, stopPoints, inst)
  if (!s || s.contracts <= 0) return null
  return { contracts: s.contracts, stopTicks: s.stopTicks, targetTicks: rr > 0 ? swiftRound(s.stopTicks * rr) : 0, risk: s.realRisk }
}
/** `.rounded()` de Swift: a la mitad, lejos del cero. */
function swiftRound(v: number): number { return Math.sign(v) * Math.round(Math.abs(v)) }

/** «72 ticks» / «−120 ticks» → 72 / 120. */
export function ticks(label: string): number | null {
  if (!label.toLowerCase().includes('tick')) return null
  const digits = Array.from(label).filter((c) => /\p{N}/u.test(c)).join('')
  if (!/^\d+$/.test(digits)) return null
  const n = Number(digits)
  return Number.isSafeInteger(n) ? n : null
}
/** El botón final dice lo que vamos a mandar: «Comprar 5 MNQZ6 MERCADO» / «Sell 3 MNQZ6 MARKET». */
export function submitMatches(title: string, side: OrderSide, contracts: number): boolean {
  const t = ' ' + title.toLowerCase().replace(/ /g, ' ') + ' '
  const sideOK = side === 'buy' ? (t.includes(' comprar ') || t.includes(' buy ')) : (t.includes(' vender ') || t.includes(' sell '))
  return sideOK && t.includes(` ${contracts} `) && (t.includes('mercado') || t.includes('market'))
}

/** Una orden dicha con TradingView delante: «compra con stop de 18», «vende stop 12 objetivo 3», «compra con
 *  riesgo de 150 y stop de 20», «buy stop 18 target 2». Solo si empieza por comprar/vender y es corta: lo demás se escribe. */
export interface TradeCommand { side: OrderSide; stopPoints?: number; rr?: number; risk?: number }

const numberWords: Record<string, number> = {
  uno: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7, ocho: 8, nueve: 9, diez: 10,
  once: 11, doce: 12, trece: 13, catorce: 14, quince: 15, veinte: 20, treinta: 30, cuarenta: 40, cincuenta: 50,
  cien: 100, doscientos: 200, trescientos: 300, quinientos: 500, one: 1, two: 2, three: 3, four: 4, five: 5,
  ten: 10, twenty: 20, fifty: 50, hundred: 100,
}
const commandFiller = new Set(['con', 'de', 'del', 'a', 'el', 'la', 'un', 'una', 'y', 'en', 'with', 'of', 'and', 'at', 'puntos', 'points', 'pts', 'dolares', 'dollars', 'usd'])

export function tradeCommand(raw: string): TradeCommand | null {
  const ws = splitWords(raw)
  const first = ws[0]
  if (first === undefined || ws.length > 14) return null
  let side: OrderSide
  if (['compra', 'comprar', 'compro', 'buy'].includes(first)) side = 'buy'
  else if (['vende', 'vender', 'vendo', 'sell'].includes(first)) side = 'sell'
  else return null
  const num = (w: string): number | null => toDouble(w.replace(/^\.+|\.+$/g, '')) ?? (Object.hasOwn(numberWords, w) ? numberWords[w] : null)
  const cmd: TradeCommand = { side }
  let i = 1, pending: number | null = null, extra = 0
  // el número que sigue a la palabra clave (saltando «de», «con»…)
  const next = (): number | null => {
    let j = i + 1
    while (j < ws.length && commandFiller.has(ws[j])) j += 1
    if (j < ws.length) { const n = num(ws[j]); if (n != null) { i = j; return n } }
    return null
  }
  while (i < ws.length) {
    const w = ws[i]
    if (['stop', 'stoploss', 'sl'].includes(w)) {
      const n = next(); if (n != null) cmd.stopPoints = n; else if (pending != null) { cmd.stopPoints = pending; pending = null }
    } else if (['objetivo', 'target', 'tp', 'erre', 'r'].includes(w)) {
      const n = next(); if (n != null) cmd.rr = n; else if (pending != null) { cmd.rr = pending; pending = null }
    } else if (['riesgo', 'risk', 'riesgando', 'risking'].includes(w)) {
      const n = next(); if (n != null) cmd.risk = n; else if (pending != null) { cmd.risk = pending; pending = null }
    } else {
      const n = num(w)
      if (n != null) pending = n                                   // «18 puntos de stop»: el número va antes
      else if (!commandFiller.has(w) && !['mercado', 'market', 'ya', 'now', 'ahora', 'por'].includes(w)) extra += 1
    }
    i += 1
  }
  // un número suelto sin palabra clave («compra 18») se toma como el stop
  if (cmd.stopPoints === undefined && pending != null && (cmd.risk === undefined || cmd.risk !== pending)) cmd.stopPoints = pending
  // cualquier palabra que no sea de una orden: es una frase normal («compra pan»), se escribe
  if (extra !== 0) return null
  if (cmd.stopPoints !== undefined && !(cmd.stopPoints > 0 && cmd.stopPoints < 2000)) return null
  if (cmd.rr !== undefined && !(cmd.rr >= 0 && cmd.rr <= 10)) return null
  if (cmd.risk !== undefined && !(cmd.risk >= 10 && cmd.risk <= 100_000)) return null
  return cmd
}

export interface OrderSettings { risk: number; stopPoints: number; rr: number; sendAlone: boolean }
export function applying(c: TradeCommand, s: OrderSettings): OrderSettings {
  const o = { ...s }
  if (c.stopPoints !== undefined) o.stopPoints = c.stopPoints
  if (c.rr !== undefined) o.rr = c.rr
  if (c.risk !== undefined) o.risk = c.risk
  return o
}
/** Los ajustes de la orden a partir de lo guardado (riesgo fijo, o un % de la cuenta). Por defecto, como en Swift. */
export function orderSettingsFrom(p: {
  riskMode?: boolean; percent?: number; balance?: number; risk?: number; stop?: number; rr?: number; sendAlone?: boolean
}): OrderSettings {
  const risk = p.riskMode ? riskFromPercent(p.percent ?? 0.5, p.balance ?? 50_000) : (p.risk ?? 200)
  return { risk, stopPoints: p.stop ?? 20, rr: p.rr ?? 2, sendAlone: p.sendAlone ?? false }
}

// ── Orden armada: «abre short arriesgando 500 si hay un SMT bajista diario y luego un CISD» ──

/** Espera a que las alertas de TradingView digan cada condición, en orden. `created` / `expires`: ms desde 1970. */
export interface ArmedOrder {
  id: string
  side: OrderSide
  risk?: number; stopPoints?: number; rr?: number
  conditions: string[]
  met: number
  created: number
  expires: number
  spoken: string
  /** La alerta de prueba del modo trader: entrar solo dice lo que habría mandado. */
  test?: boolean
}
export function isDone(o: ArmedOrder): boolean { return o.met >= o.conditions.length }

function uuid(): string {
  const c = (globalThis as { crypto?: { randomUUID?: () => string } }).crypto
  if (c?.randomUUID) return c.randomUUID().toUpperCase()
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (ch) => {
    const r = Math.floor(Math.random() * 16)
    return (ch === 'x' ? r : (r & 3) | 8).toString(16)
  }).toUpperCase()
}

export function armedOrder(raw: string, now: Date): ArmedOrder | null {
  const w = words(raw)
  // «si hay…» / «cuando…» / «if…» / «when…»: sin condición no es una orden armada
  const cut = w.findIndex((x) => ['si', 'cuando', 'if', 'when', 'once'].includes(x))
  if (cut <= 0 || cut >= w.length - 1) return null
  const head = w.slice(0, cut), tail = w.slice(cut + 1)
  const shortWords = new Set(['short', 'corto', 'venta', 'vende', 'vender', 'vendo', 'sell', 'bajista'])
  const longWords = new Set(['long', 'largo', 'compra', 'comprar', 'compro', 'buy', 'alcista'])
  const verbs = ['abre', 'abrir', 'abreme', 'entra', 'entrar', 'open', 'enter', 'go', 'compra', 'comprar', 'vende', 'vender', 'buy', 'sell', 'short', 'long']
  if (!head.some((x) => verbs.includes(x))) return null
  let side: OrderSide
  if (head.some((x) => shortWords.has(x))) side = 'sell'
  else if (head.some((x) => longWords.has(x))) side = 'buy'
  else return null
  const numAfter = (keys: string[]): number | undefined => {
    const i = head.findIndex((x) => keys.includes(x))
    if (i < 0) return undefined
    for (const x of head.slice(i + 1)) { const n = toDouble(x); if (n != null) return n }
    return undefined
  }
  const order: ArmedOrder = { id: uuid(), side, conditions: [], met: 0, created: now.getTime(), expires: nextSession(now).getTime(), spoken: raw }
  const risk = numAfter(['arriesgando', 'riesgo', 'risk', 'risking']); if (risk !== undefined) order.risk = risk
  const stop = numAfter(['stop', 'sl']); if (stop !== undefined) order.stopPoints = stop
  const rr = numAfter(['objetivo', 'target', 'tp']); if (rr !== undefined) order.rr = rr
  if (order.risk === undefined) {                                   // «abre short 500 si…»
    const n = head.map(toDouble).find((x): x is number => x != null)
    if (n !== undefined && n >= 10) order.risk = n
  }
  // las condiciones, separadas por «y luego», «luego», «después», «then»
  let parts = [' ' + tail.join(' ') + ' ']
  for (const sep of [' y luego ', ' y despues ', ' luego ', ' despues ', ' and then ', ' then ', ' after that ']) parts = parts.flatMap((p) => p.split(sep))
  const filler = new Set(['hay', 'haya', 'un', 'una', 'el', 'la', 'los', 'las', 'de', 'en', 'a', 'an', 'the', 'there', 'is', 'se', 'da', 'forma', 'aparece', 'y'])
  order.conditions = parts.map((p) => p.split(' ').filter((x) => x.length > 0 && !filler.has(x)).join(' ')).filter((p) => p.length > 0)
  if (order.conditions.length === 0 || order.conditions.length > 4) return null
  if (order.risk !== undefined && !(order.risk >= 10 && order.risk <= 100_000)) return null
  return order
}

const alertGroups: string[][] = [
  ['bajista', 'bearish', 'short', 'sell', 'venta', 'bajistas'], ['alcista', 'bullish', 'long', 'buy', 'compra', 'alcistas'],
  ['diario', 'diaria', 'daily', '1d', 'd', 'dia', 'day'], ['semanal', 'weekly', '1w', 'w'], ['cisd', 'cisdot'], ['smt', 'ssmt'],
  ['4h', '240', '4horas'], ['1h', '60', '1hora'], ['15m', '15'], ['5m', '5', '5min'], ['1m', '1min'],
]
/** ¿Dice esta alerta la condición? Todas sus palabras tienen que estar (con sinónimos: bajista = bearish = short…). Si
 *  la condición no dice dirección («un CISD»), vale la de la orden: un short espera un CISD bajista. */
export function alertMatches(condition: string, alert: string, side: OrderSide): boolean {
  const a = new Set(words(alert))
  const has = (word: string): boolean => {
    if (a.has(word)) return true
    const g = alertGroups.find((x) => x.includes(word))
    return g ? g.some((x) => a.has(x)) : false
  }
  const cw = words(condition)
  if (cw.length === 0 || !cw.every(has)) return false
  const bear = alertGroups[0], bull = alertGroups[1]
  if (!cw.some((x) => bear.includes(x) || bull.includes(x))) {
    const wanted = side === 'sell' ? bear : bull, other = side === 'sell' ? bull : bear
    if (other.some((x) => a.has(x)) && !wanted.some((x) => a.has(x))) return false
  }
  return true
}
/** «Desarma», «cancela las órdenes armadas», «disarm». */
export function isDisarm(raw: string): boolean {
  const w = words(raw)
  return w.length <= 6 && (w.includes('desarma') || w.includes('desarmar') || w.includes('disarm')
    || (w.some((x) => ['cancela', 'cancelar', 'cancel'].includes(x)) && w.some((x) => x.startsWith('armad') || x === 'armed')))
}
/** Una alerta nueva hace avanzar la orden armada si dice su siguiente condición. */
export function advance(o: ArmedOrder, alert: string): ArmedOrder {
  if (isDone(o) || !alertMatches(o.conditions[o.met], alert, o.side)) return o
  return { ...o, met: o.met + 1 }
}
/** Lee las órdenes armadas guardadas (JSON) y quita las caducadas. Lo que no se entienda, se descarta. */
export function decodeArmed(json: string | null | undefined, now: Date): ArmedOrder[] {
  let list: unknown
  try { list = JSON.parse(json ?? '') } catch { return [] }
  if (!Array.isArray(list)) return []
  const out: ArmedOrder[] = []
  const optNum = (v: unknown): v is number | undefined | null => v === undefined || v === null || typeof v === 'number'
  for (const x of list as Record<string, unknown>[]) {
    if (!x || typeof x !== 'object') continue
    if (typeof x.id !== 'string' || (x.side !== 'buy' && x.side !== 'sell') || !Array.isArray(x.conditions) || !x.conditions.every((c) => typeof c === 'string')) continue
    if (typeof x.created !== 'number' || typeof x.expires !== 'number' || typeof x.spoken !== 'string') continue
    if (!optNum(x.risk) || !optNum(x.stopPoints) || !optNum(x.rr) || !optNum(x.met)) continue
    const o: ArmedOrder = { id: x.id, side: x.side, conditions: x.conditions as string[], met: typeof x.met === 'number' ? x.met : 0, created: x.created, expires: x.expires, spoken: x.spoken }
    if (typeof x.risk === 'number') o.risk = x.risk
    if (typeof x.stopPoints === 'number') o.stopPoints = x.stopPoints
    if (typeof x.rr === 'number') o.rr = x.rr
    if (typeof x.test === 'boolean') o.test = x.test
    if (o.expires > now.getTime()) out.push(o)
  }
  return out
}

// ── Modo trader: qué hace Agent Bar con cada alerta nueva de TradingView ──

export type AlertMode = 'off' | 'manual' | 'semi'
export const alertModes: readonly AlertMode[] = ['off', 'manual', 'semi']
export function alertModeTitle(m: AlertMode): string {
  switch (m) { case 'off': return T.s('Off', 'Apagado'); case 'manual': return T.s('Manual', 'A mano'); case 'semi': return T.s('Semi', 'Semi') }
}
export function alertModeDetail(m: AlertMode): string {
  switch (m) {
    case 'off': return T.s('Alerts are only read for your armed orders.', 'Las alertas solo se leen para tus órdenes armadas.')
    case 'manual': return T.s('Each alert shows up on the bar with your size and how the Brake stands. You place the order.',
      'Cada alerta sale en la barra con tu tamaño y cómo va el Freno. La orden la pones tú.')
    case 'semi': return T.s('Same card, plus «Enter»: one tap sends it at market with your risk, stop and target. Untouched for 60 s, it goes away.',
      'La misma tarjeta y además «Entrar»: un toque la manda a mercado con tu riesgo, tu stop y tu objetivo. Si no la tocas en 60 s, se va.')
  }
}
export function alertModeFrom(raw: string | null | undefined): AlertMode {
  return raw === 'manual' || raw === 'semi' || raw === 'off' ? raw : 'off'
}
/** La alerta de prueba: el formato de las alertas Kemet HTF, en micro. */
export const testAlert = 'Kemet · SMT bajista 1D · MNQ1!'

/** Lo que dice una alerta: dirección, tipo (SMT, CISD…), temporalidad y símbolo. Lo que no se reconoce queda vacío. */
export interface AlertInfo { side: OrderSide | null; kind: string; timeframe: string; ticker: string; instrument: Instrument | null; raw: string }

/** «SMT bajista 1D · MNQ1!»; si no se entiende nada, el principio de la alerta. */
export function alertTitle(info: AlertInfo): string {
  const dir = info.side ? (info.side === 'sell' ? T.s('bearish', 'bajista') : T.s('bullish', 'alcista')) : ''
  const head = [info.kind, dir, info.timeframe].filter((x) => x.length > 0).join(' ')
  // sin tipo ni dirección («NQ1! cruza 21500»): la alerta tal cual, que es lo que dice
  if (info.kind.length === 0 && info.side == null) return Array.from(info.raw.trim()).slice(0, 48).join('')
  return [head, info.ticker].filter((x) => x.length > 0).join(' · ')
}

export function alertInfo(raw: string): AlertInfo {
  const info: AlertInfo = { side: null, kind: '', timeframe: '', ticker: '', instrument: null, raw }
  const w = words(raw)
  const bear = new Set(['bajista', 'bearish', 'short', 'sell', 'venta', 'bajistas']), bull = new Set(['alcista', 'bullish', 'long', 'buy', 'compra', 'alcistas'])
  const isBear = w.some((x) => bear.has(x)), isBull = w.some((x) => bull.has(x))
  if (isBear !== isBull) info.side = isBear ? 'sell' : 'buy'           // las dos a la vez: no se sabe
  if (w.some((x) => x === 'smt' || x === 'ssmt')) info.kind = 'SMT'
  else if (w.some((x) => x.startsWith('cisd'))) info.kind = 'CISD'
  else if (w.some((x) => x === 'ifvg' || x === 'fvg')) info.kind = w.includes('ifvg') ? 'IFVG' : 'FVG'
  // los trozos tal cual (con mayúsculas): un símbolo va en mayúsculas («NQ1!», «MNQZ2026», «CME_MINI:ES1!»)
  const tokens = raw.split(/[ \t\n·,;|()[\]]/).map((t) => t.replace(/^[.\-–]+|[.\-–]+$/g, '')).filter((t) => t.length > 0)
  const t = tokens.find((x) => x === x.toUpperCase() && /\p{L}/u.test(x) && instrument(x) != null)
  if (t !== undefined) { info.ticker = t; info.instrument = instrument(t) }
  const tf = tokens.find((x) => /^\d{1,3}(m|min|H|h|D|W|M)$/.test(x))
  if (tf !== undefined) info.timeframe = tf.endsWith('min') ? tf.slice(0, -3) + 'm' : (tf.endsWith('h') ? tf.slice(0, -1) + 'H' : tf)
  return info
}

/** Un número como `Double.formatted()`: con separador de miles y los decimales que tenga. */
function formatted(v: number): string {
  return new Intl.NumberFormat(T.es ? 'es-ES' : 'en-US', { maximumFractionDigits: 6 }).format(v)
}

/** La tarjeta de una alerta: lo que te tocaría con tu riesgo y cómo va el Freno hoy. */
export function alertContext(info: AlertInfo, settings: OrderSettings, guardSettings: GuardSettings, guardState: GuardState, now: Date): string {
  const lines: string[] = []
  const risk = money(settings.risk)
  const inst = info.instrument
  if (inst) {
    const p = orderPlan(settings.risk, settings.stopPoints, settings.rr, inst)
    if (p) {
      lines.push(T.s(`Your risk ${risk}: ${p.contracts} ${inst.symbol} · SL ${p.stopTicks} ticks`, `Tu riesgo ${risk}: ${p.contracts} ${inst.symbol} · SL ${p.stopTicks} ticks`)
        + (p.targetTicks > 0 ? ` · TP ${p.targetTicks} ticks` : ''))
    } else {
      const sp = formatted(settings.stopPoints)
      lines.push(T.s(`Your risk ${risk} doesn't cover one ${inst.symbol} with a ${sp} pt stop`, `Tu riesgo ${risk} no cubre ni 1 ${inst.symbol} con un stop de ${sp} puntos`))
    }
  } else {
    const sp = formatted(settings.stopPoints)
    lines.push(T.s(`Your risk ${risk} · stop ${sp} pts`, `Tu riesgo ${risk} · stop ${sp} puntos`))
  }
  const v = check(guardSettings, guardState, now)
  if (v.kind === 'stop') lines.push(v.reason)
  else {
    const n = today(guardState, now).count
    const done = n === 1 ? T.s('1 entry today', '1 entrada hoy') : T.s(`${n} entries today`, `${n} entradas hoy`)
    lines.push(guardSettings.on && guardSettings.maxEntries > 0 ? T.s(`Brake: ${n} of ${guardSettings.maxEntries} entries today`, `Freno: ${n} de ${guardSettings.maxEntries} entradas hoy`) : done)
  }
  return lines.join('\n')
}
/** En modo Semi, una alerta con dirección se convierte en la tarjeta de un toque (ya cumplida, caduca en 60 s). */
export function signalOrder(info: AlertInfo, now: Date, test = false): ArmedOrder | null {
  if (!info.side) return null
  const o: ArmedOrder = { id: uuid(), side: info.side, conditions: [alertTitle(info)], met: 1, created: now.getTime(), expires: now.getTime() + 60_000, spoken: info.raw }
  if (test) o.test = true
  return o
}

/** «200 US$» / «$12.50». */
export function money(v: number): string {
  const whole = swiftRound(v) === v
  try {
    return new Intl.NumberFormat(T.es ? 'es-ES' : 'en-US', { style: 'currency', currency: 'USD', minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: whole ? 0 : 2 }).format(v)
  } catch { return `${v} $` }
}
