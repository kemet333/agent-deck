// Copiloto de Kemet: la lógica pura de Sources/Copilot.swift. El mapa de gamma de tu mercado en puntos del futuro y
// las noticias de alto impacto, con avisos solo cuando importa. Contexto, no señales. Lo vivo (red, ventana, la lectura
// de TradingView) va aparte; aquí el «ahora» llega como parámetro.
import { T } from './i18n'
import { instrument } from './trading'

// ── el feed (lo que sirve kemet-capital.com/api/agentbar/feed) ──

export interface Band { low: number; high: number }
export interface Strike { level: number; net: number }
export interface Market {
  code: string
  regime?: string
  flip?: number
  callWall?: number
  putWall?: number
  zeroDte?: number
  straddle?: Band
  strikes: Strike[]
  computedAt?: string
  provider?: string
}
export interface Release { title: string; startsAt: string; consensus?: string; previous?: string; actual?: string; tone?: string }
export interface Feed { generatedAt?: string; markets: Record<string, Market>; releases: Release[]; stale?: boolean }

/** ¿Gamma positiva? null si no hay régimen. */
export function positive(m: Market): boolean | null { return m.regime == null ? null : m.regime.toLowerCase().startsWith('pos') }
export function releaseAt(r: Release): Date | null { return date(r.startsAt) }

class Bad extends Error {}
type Obj = Record<string, unknown>
const isObj = (v: unknown): v is Obj => typeof v === 'object' && v !== null && !Array.isArray(v)
function obj(v: unknown): Obj { if (!isObj(v)) throw new Bad(); return v }
function num(v: unknown): number { if (typeof v !== 'number') throw new Bad(); return v }
function str(v: unknown): string { if (typeof v !== 'string') throw new Bad(); return v }
function arr(v: unknown): unknown[] { if (!Array.isArray(v)) throw new Bad(); return v }
/** decodeIfPresent: ausente o null → undefined; presente con otro tipo → error, como JSONDecoder. */
function opt<V>(o: Obj, k: string, f: (v: unknown) => V): V | undefined { return o[k] === undefined || o[k] === null ? undefined : f(o[k]) }

function band(v: unknown): Band { const o = obj(v); return { low: num(o.low), high: num(o.high) } }
function strike(v: unknown): Strike { const o = obj(v); return { level: num(o.level), net: num(o.net) } }
function market(v: unknown): Market {
  const o = obj(v)
  const m: Market = { code: str(o.code), strikes: (opt(o, 'strikes', arr) ?? []).map(strike) }
  const set = <K extends keyof Market>(k: K, val: Market[K] | undefined): void => { if (val !== undefined) m[k] = val }
  set('regime', opt(o, 'regime', str))
  set('flip', opt(o, 'flip', num))
  set('callWall', opt(o, 'call_wall', num))
  set('putWall', opt(o, 'put_wall', num))
  set('zeroDte', opt(o, 'zero_dte', num))
  set('straddle', opt(o, 'straddle', band))
  set('computedAt', opt(o, 'computed_at', str))
  set('provider', opt(o, 'provider', str))
  return m
}
function release(v: unknown): Release {
  const o = obj(v)
  const r: Release = { title: str(o.title), startsAt: str(o.starts_at) }
  for (const k of ['consensus', 'previous', 'actual', 'tone'] as const) { const x = opt(o, k, str); if (x !== undefined) r[k] = x }
  return r
}

/** El feed desde su JSON (texto u objeto ya leído); null si no tiene la forma (como `try? JSONDecoder().decode`). */
export function decode(data: string | unknown): Feed | null {
  try {
    const o = obj(typeof data === 'string' ? JSON.parse(data) : data)
    const ms = obj(o.markets)
    const markets: Record<string, Market> = {}
    for (const k of Object.keys(ms)) markets[k] = market(ms[k])
    const feed: Feed = { markets, releases: arr(o.releases).map(release) }
    const g = opt(o, 'generated_at', str); if (g !== undefined) feed.generatedAt = g
    const s = opt(o, 'stale', (v) => { if (typeof v !== 'boolean') throw new Bad(); return v }); if (s !== undefined) feed.stale = s
    return feed
  } catch { return null }
}

/** ISO 8601 de internet, con o sin fracción de segundo: «2026-12-02T13:30:00+00:00», «…T13:30:00.123Z». */
export function date(s: string | null | undefined): Date | null {
  if (s == null) return null
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})$/i.exec(s)
  if (!m) return null
  const [, y, mo, d, h, mi, se, frac, tz] = m
  const ms = frac ? Math.floor(Number('0' + frac) * 1000) : 0
  let t = Date.UTC(Number(y), Number(mo) - 1, Number(d), Number(h), Number(mi), Number(se), ms)
  if (Number(mo) < 1 || Number(mo) > 12 || Number(d) < 1 || Number(d) > 31 || Number(h) > 23 || Number(mi) > 59 || Number(se) > 60) return null
  if (tz.toUpperCase() !== 'Z') {
    const sign = tz[0] === '-' ? -1 : 1
    const digits = tz.slice(1).replace(':', '')
    t -= sign * (Number(digits.slice(0, 2)) * 60 + Number(digits.slice(2))) * 60_000
  }
  return new Date(t)
}

// ── el precio de TradingView ──

/** «27.477,50», «21,512.25», «6012.25», «68.45»: el último separador con 1 o 2 cifras detrás es el decimal; uno solo
 *  seguido de exactamente 3 cifras es de miles (los futuros de índices siempre enseñan sus decimales). */
export function price(raw: string): number | null {
  const s = raw.replace(/^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu, '').replace(/−/g, '-')
  if (!/^-?\d{1,3}([.,   ]?\d{3})*([.,]\d+)?$|^-?\d+([.,]\d+)?$/.test(s)) return null
  const seps = Array.from(s).filter((c) => c === '.' || c === ',')
  let clean = s.replace(/[   ]/g, '')
  const last = Math.max(clean.lastIndexOf('.'), clean.lastIndexOf(','))
  if (last >= 0) {
    const tail = clean.length - last - 1
    const kinds = new Set(seps)
    const decimal = kinds.size === 2 || (seps.length === 1 && tail !== 3)
    if (decimal) clean = clean.slice(0, last).replace(/[.,]/g, '') + '.' + clean.slice(last + 1)
    else clean = clean.replace(/[.,]/g, '')
  }
  if (!/^-?\d+(\.\d+)?$/.test(clean)) return null
  return Number(clean)
}

export interface Tab { symbol: string; price: number }
/** Los textos de la pestaña activa de TradingView, en orden: «MNQZ2026», «▲», «27.477,50», «+1.39%», «/ », «Indices Triad».
 *  El símbolo es el primero que mapea a un futuro conocido; el precio, el primer número que no es un porcentaje. */
export function tab(texts: string[]): Tab | null {
  const symbol = texts.find((t) => instrument(t) != null)
  if (symbol === undefined) return null
  for (const t of texts) {
    if (t.includes('%')) continue
    const p = price(t)
    if (p != null) return { symbol, price: p }
  }
  return null
}

/** El mapa que corresponde a lo que tienes en el gráfico: MNQ y NQ leen el de NQ; MES y ES, el de ES. */
export function marketCode(symbol: string): string | null {
  switch (instrument(symbol)?.symbol) {
    case 'NQ': case 'MNQ': return 'NQ'
    case 'ES': case 'MES': return 'ES'
    default: return null
  }
}

/** A partir de qué distancia un nivel está «cerca»: unos 15 puntos de NQ y 4 de ES (aprox. 0,06 % del precio). */
export function near(code: string): number { return code === 'NQ' ? 15 : 4 }

// ── el riel ──

export type Kind = 'callWall' | 'putWall' | 'flip' | 'zeroDte' | 'bandHigh' | 'bandLow' | 'strike'
export interface Level { kind: Kind; value: number; label: string }
export function distance(l: Level, from: number): number { return l.value - from }

export function levels(m: Market): Level[] {
  const out: Level[] = []
  if (m.callWall !== undefined) out.push({ kind: 'callWall', value: m.callWall, label: T.s('Call wall', 'Muro calls') })
  if (m.zeroDte !== undefined) out.push({ kind: 'zeroDte', value: m.zeroDte, label: '0DTE' })
  if (m.flip !== undefined) out.push({ kind: 'flip', value: m.flip, label: T.s('Pivot', 'Pivote') })
  if (m.putWall !== undefined) out.push({ kind: 'putWall', value: m.putWall, label: T.s('Put wall', 'Muro puts') })
  if (m.straddle) {
    out.push({ kind: 'bandHigh', value: m.straddle.high, label: T.s('Range top', 'Techo rango') })
    out.push({ kind: 'bandLow', value: m.straddle.low, label: T.s('Range floor', 'Suelo rango') })
  }
  const named = out.map((l) => l.value)
  for (const s of m.strikes) {
    if (named.some((v) => Math.abs(v - s.level) < 0.6)) continue
    out.push({ kind: 'strike', value: s.level, label: s.net >= 0 ? T.s('Calls', 'Calls') : T.s('Puts', 'Puts') })
  }
  return out.sort((a, b) => b.value - a.value)
}

/** «Gamma positiva: rango» o «Gamma negativa: se amplía», con el lado del pivote. */
export function regimeLine(m: Market, price: number | null): string {
  const pos = positive(m)
  if (pos == null) return T.s('Gamma regime unknown', 'Régimen de gamma sin dato')
  let s = pos ? T.s('Positive gamma: ranges', 'Gamma positiva: rango') : T.s('Negative gamma: moves extend', 'Gamma negativa: se amplía')
  if (price != null && m.flip !== undefined) s += price >= m.flip ? T.s(', above the pivot', ', sobre el pivote') : T.s(', below the pivot', ', bajo el pivote')
  return s
}

/** `.rounded()` de Swift: a la mitad, lejos del cero. */
function swiftRound(v: number): number { return Math.sign(v) * Math.round(Math.abs(v)) }

/** «6.080», «27.477,5», «6.012,25» (en inglés «6,080», «27,477.5»): a mano, al cuarto de punto. */
export function points(v: number): string {
  const q = swiftRound(Math.abs(v) * 4), whole = Math.trunc(q / 4), frac = q % 4
  let digits = String(whole), grouped = ''
  while (digits.length > 3) { grouped = (T.es ? '.' : ',') + digits.slice(-3) + grouped; digits = digits.slice(0, -3) }
  grouped = digits + grouped
  const dec = ['', '25', '5', '75'][frac]
  return (v < 0 && q > 0 ? '-' : '') + grouped + (dec === '' ? '' : (T.es ? ',' : '.') + dec)
}
export function signed(v: number): string { return (v >= 0 ? '+' : '−') + points(Math.abs(v)) }
/** La distancia en el riel: al cuarto de punto cerca, en puntos enteros lejos (los decimales ahí solo estorban). */
export function gap(v: number): string { return Math.abs(v) >= 20 ? (v >= 0 ? '+' : '−') + points(swiftRound(Math.abs(v))) : signed(v) }

export function minutesAgo(iso: string | null | undefined, now: Date): number | null {
  const d = date(iso)
  if (!d) return null
  return Math.max(0, Math.trunc((now.getTime() - d.getTime()) / 60_000))
}

/** Una fila del riel: el nivel, su distancia al precio («+8,75», «−438») y si está cerca. */
export interface RailRow { level: Level; distance: number | null; gap: string; near: boolean }
export function railRows(m: Market, price: number | null): RailRow[] {
  const n = near(m.code)
  return levels(m).map((l) => {
    const d = price == null ? null : distance(l, price)
    return { level: l, distance: d, gap: d == null ? '' : gap(d), near: d != null && Math.abs(d) <= n }
  })
}

// ── avisos ──

export interface Notice { key: string; title: string; detail: string }

/** Memoria entre lecturas: qué niveles ya avisaron (se rearman al alejarte el doble) y de qué lado del pivote estás.
 *  JSON plano (listas en vez de conjuntos); las funciones de aviso la modifican en el sitio, como `inout` en Swift. */
export interface Memory { fired: string[]; flipSide: boolean | null; releases: string[] }
export function newMemory(): Memory { return { fired: [], flipSide: null, releases: [] } }

const addTo = (list: string[], k: string): void => { if (!list.includes(k)) list.push(k) }

/** Avisos de cercanía: muro de calls, muro de puts, strike 0DTE y pivote, una vez por acercamiento; y el cruce
 *  del pivote, con histéresis para que no repita si el precio baila encima. Modifica `memory`. */
export function proximity(m: Market, price: number, memory: Memory): Notice[] {
  const nr = near(m.code)
  const out: Notice[] = []
  const pos = positive(m)
  const check = (kind: Kind, value: number | undefined, what: string, reading: string): void => {
    if (value === undefined) return
    const key = m.code + ':' + kind + ':' + points(value)
    const d = Math.abs(value - price)
    if (d <= nr && !memory.fired.includes(key)) {
      addTo(memory.fired, key)
      out.push({ key, title: T.s(`${m.code} ${points(d)} pts from the ${what} ${points(value)}`, `${m.code} a ${points(d)} pts del ${what} ${points(value)}`), detail: reading })
    } else if (d > nr * 2) {
      memory.fired = memory.fired.filter((k) => k !== key)
    }
  }
  const wallReading = pos === true
    ? T.s('In positive gamma dealers tend to sell into it: it often slows the move.', 'En gamma positiva los dealers suelen vender ahí: a menudo frena el movimiento.')
    : T.s('In negative gamma a break can speed up: dealers chase it.', 'En gamma negativa una ruptura puede acelerar: los dealers la persiguen.')
  const putReading = pos === true
    ? T.s('In positive gamma dealers tend to buy into it: it often holds.', 'En gamma positiva los dealers suelen comprar ahí: a menudo sujeta.')
    : T.s('In negative gamma losing it can speed up the drop.', 'En gamma negativa perderlo puede acelerar la caída.')
  check('callWall', m.callWall, T.s('call wall', 'muro de calls'), wallReading)
  check('putWall', m.putWall, T.s('put wall', 'muro de puts'), putReading)
  check('zeroDte', m.zeroDte, T.s('0DTE strike', 'strike 0DTE'),
    T.s("Today's most loaded strike: price is often pulled to it into the close.", 'El strike más cargado de hoy: el precio suele acercarse a él hacia el cierre.'))
  const f = m.flip
  if (f !== undefined) {
    const h = nr / 3
    if (memory.flipSide == null) memory.flipSide = price >= f
    else if (memory.flipSide === true && price < f - h) {
      memory.flipSide = false
      out.push({ key: m.code + ':cross:' + points(f), title: T.s(`${m.code} loses the gamma pivot ${points(f)}`, `${m.code} pierde el pivote gamma ${points(f)}`),
        detail: T.s('Below the pivot dealers speed moves up: wider ranges, stops further away.', 'Bajo el pivote los dealers aceleran los movimientos: rangos más amplios, stops más lejos.') })
    } else if (memory.flipSide === false && price > f + h) {
      memory.flipSide = true
      out.push({ key: m.code + ':cross:' + points(f), title: T.s(`${m.code} takes back the gamma pivot ${points(f)}`, `${m.code} recupera el pivote gamma ${points(f)}`),
        detail: T.s('Above the pivot dealers damp moves: ranges usually narrow.', 'Sobre el pivote los dealers frenan los movimientos: los rangos suelen estrecharse.') })
    }
  }
  return out
}

/** La próxima noticia de alto impacto (o la que acaba de salir hace menos de 2 min). */
export function next(releases: Release[], now: Date): Release | null {
  let best: Release | null = null, bestAt = Infinity
  for (const r of releases) {
    const at = releaseAt(r)
    if (!at || !(at.getTime() > now.getTime() - 120_000)) continue
    if (at.getTime() < bestAt) { best = r; bestAt = at.getTime() }
  }
  return best
}

const pad = (n: number): string => String(n).padStart(2, '0')
/** «HH:mm» en la hora del equipo. */
export function clock(d: Date): string { return `${pad(d.getHours())}:${pad(d.getMinutes())}` }
function sameLocalDay(a: Date, b: Date): boolean { return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate() }

/** «CPI m/m 14:30 · en 9 min», «… · ahora», «… · mañana», «… · viernes». */
export function countdown(r: Release, now: Date): string {
  const at = releaseAt(r)
  if (!at) return r.title
  const m = Math.ceil((at.getTime() - now.getTime()) / 60_000)
  let when: string
  if (m <= 0) when = T.s('now', 'ahora')
  else if (m < 60) when = T.s(`in ${m} min`, `en ${m} min`)
  else if (sameLocalDay(at, now)) when = T.s(`in ${Math.trunc(m / 60)} h ${m % 60} min`, `en ${Math.trunc(m / 60)} h ${m % 60} min`)
  else {
    const t = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, now.getHours(), now.getMinutes(), now.getSeconds())
    when = sameLocalDay(at, t) ? T.s('tomorrow', 'mañana') : new Intl.DateTimeFormat(T.es ? 'es-ES' : 'en-US', { weekday: 'long' }).format(at)
  }
  return `${r.title} ${clock(at)} · ${when}`
}

/** A 10 y a 2 minutos de una noticia de alto impacto, y el dato en cuanto se publica (hasta 30 min después). Modifica `memory`. */
export function releaseNotices(releases: Release[], now: Date, memory: Memory): Notice[] {
  const out: Notice[] = []
  for (const r of releases) {
    const at = releaseAt(r)
    if (!at) continue
    const left = (at.getTime() - now.getTime()) / 1000
    for (const [mins, tag] of [[10, 't10'], [2, 't2']] as const) {
      if (!(left > 0 && left <= mins * 60)) continue
      const key = r.title + '|' + r.startsAt + '|' + tag
      if (memory.releases.includes(key)) continue
      addTo(memory.releases, key)
      if (tag === 't10' && left <= 120) addTo(memory.releases, r.title + '|' + r.startsAt + '|t2') // visto ya dentro de los 2 min: un aviso, no dos
      const detail = [
        r.consensus !== undefined ? T.s(`Expected ${r.consensus}`, `Se espera ${r.consensus}`) : null,
        r.previous !== undefined ? T.s(`previous ${r.previous}`, `anterior ${r.previous}`) : null,
      ].filter((x): x is string => x != null).join(', ')
      const inMin = Math.ceil(left / 60)
      const when = T.s(`At ${clock(at)}, in ${inMin} min. `, `A las ${clock(at)}, en ${inMin} min. `)
      out.push({ key, title: r.title,
        detail: when + (detail === '' ? T.s('High impact: spreads widen and moves jump.', 'Alto impacto: se abre el spread y el precio salta.') : detail + '.') })
      break
    }
    if (r.actual !== undefined && left <= 0 && left > -30 * 60) {
      const key = r.title + '|' + r.startsAt + '|actual'
      if (memory.releases.includes(key)) continue
      addTo(memory.releases, key)
      const vs = r.consensus !== undefined ? T.s(` vs ${r.consensus} expected`, ` frente a ${r.consensus} esperado`) : ''
      // Intelligence ya escribe la lectura («más caliente de lo esperado», «en línea con lo esperado»); en castellano.
      const tone = r.tone !== undefined
        ? Array.from(r.tone).slice(0, 1).join('').toUpperCase() + Array.from(r.tone).slice(1).join('') + '.'
        : T.s('Just published: spreads stay wide for a minute.', 'Recién publicado: el spread tarda un minuto en cerrarse.')
      out.push({ key, title: `${r.title}: ${r.actual}${vs}`, detail: tone })
    }
  }
  return out
}
