import { T } from './i18n'

/**
 * Lo que escribe una tecla (port de KeyText en Keys.swift).
 * Variables: {selección}/{selection} · {portapapeles}/{clipboard} · {app} · {archivo}/{file} · {fecha}/{date} · {hora}/{time}.
 * Cadena: una línea con solo «---» separa pasos; «{espera 5}»/«{wait 5}» espera; «{pulsa ⇧B}»/«{press shift+b}» pulsa una
 * combinación en vez de escribir; «{orden compra}»/«{order buy}» es la orden por riesgo de TradingView (solo en el Mac).
 */
export type Var = 'selection' | 'clipboard' | 'app' | 'file' | 'date' | 'time'
export const names: Record<string, Var> = {
  seleccion: 'selection', selection: 'selection', portapapeles: 'clipboard', clipboard: 'clipboard',
  app: 'app', archivo: 'file', file: 'file', fecha: 'date', date: 'date', hora: 'time', time: 'time',
}

export function fold(s: string): string {
  return s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim()
}

const pattern = /\{([^{}\n]{1,20})\}/g

export function uses(text: string): Set<Var> {
  const out = new Set<Var>()
  for (const m of text.matchAll(pattern)) { const v = names[fold(m[1])]; if (v) out.add(v) }
  return out
}

/** Cambia cada variable por su valor; las que no conoce las deja tal cual. */
export function fill(text: string, values: Partial<Record<Var, string>>): string {
  return text.replace(pattern, (whole, inner: string) => { const v = names[fold(inner)]; return v ? (values[v] ?? '') : whole })
}

/** Una combinación de teclas de Windows: código virtual (VK_*) y modificadoras. */
export interface Combo { vk: number; shift: boolean; ctrl: boolean; alt: boolean; label: string }
export type OrderSide = 'buy' | 'sell'
export interface Step { text: string; wait: number; press?: Combo; order?: OrderSide }

const VK: Record<string, number> = {
  intro: 0x0d, enter: 0x0d, return: 0x0d, tab: 0x09, espacio: 0x20, space: 0x20, esc: 0x1b, escape: 0x1b,
  izquierda: 0x25, left: 0x25, arriba: 0x26, up: 0x26, derecha: 0x27, right: 0x27, abajo: 0x28, down: 0x28,
}
for (let c = 0; c < 26; c++) VK[String.fromCharCode(97 + c)] = 0x41 + c
for (let d = 0; d < 10; d++) VK[String(d)] = 0x30 + d
for (let f = 1; f <= 12; f++) VK['f' + f] = 0x6f + f

/**
 * «⇧B», «⇧⌥S», «shift+b», «mayús+alt+s», «ctrl+enter» → la combinación. En Windows ⌥ es Alt y ⌘ es Ctrl (los atajos de
 * TradingView ⇧⌥B del Mac son Mayús+Alt+B en Windows). null si no se entiende.
 */
export function combo(raw: string): Combo | null {
  let s = raw.trim()
  let shift = false, ctrl = false, alt = false
  const symbols: Record<string, () => void> = { '⇧': () => { shift = true }, '⌥': () => { alt = true }, '⌘': () => { ctrl = true }, '⌃': () => { ctrl = true } }
  while (s.length && symbols[s[0]]) { symbols[s[0]](); s = s.slice(1).trim() }
  const parts = fold(s).split(/[+ ]/).filter(Boolean)
  const last = parts.pop()
  if (!last) return null
  const words: Record<string, 'shift' | 'alt' | 'ctrl'> = {
    shift: 'shift', mayus: 'shift', mayusculas: 'shift', alt: 'alt', option: 'alt', opt: 'alt', opcion: 'alt',
    cmd: 'ctrl', command: 'ctrl', comando: 'ctrl', ctrl: 'ctrl', control: 'ctrl',
  }
  for (const w of parts) {
    const m = words[w]; if (!m) return null
    if (m === 'shift') shift = true; else if (m === 'alt') alt = true; else ctrl = true
  }
  const vk = VK[last]
  if (vk === undefined) return null
  const mods = [ctrl && 'Ctrl', alt && 'Alt', shift && T.s('Shift', 'Mayús')].filter(Boolean) as string[]
  const name = last.length === 1 ? last.toUpperCase() : last[0].toUpperCase() + last.slice(1)
  return { vk, shift, ctrl, alt, label: [...mods, name].join('+') }
}

function pressCombo(line: string): Combo | null {
  const k = line.trim()
  if (!k.startsWith('{') || !k.endsWith('}')) return null
  const inner = k.slice(1, -1)
  for (const p of ['pulsa ', 'press ']) if (fold(inner).startsWith(p)) return combo(inner.slice(p.length))
  return null
}

export function orderSide(line: string): OrderSide | null {
  switch (fold(line)) {
    case '{orden compra}': case '{order buy}': case '{orden comprar}': return 'buy'
    case '{orden vende}': case '{order sell}': case '{orden vender}': return 'sell'
    default: return null
  }
}

function waitSeconds(line: string): number | null {
  const k = fold(line)
  for (const p of ['{espera ', '{wait ']) {
    if (k.startsWith(p) && k.endsWith('}')) {
      const n = Number(k.slice(p.length, -1).replace(/s/g, '').replace(',', '.').trim())
      return isFinite(n) ? n : null
    }
  }
  return null
}

/** Los pasos de una tecla en cadena. Sin «---», un solo paso. */
export function steps(text: string): Step[] {
  const out: Step[] = []
  let current: string[] = [], wait = 0
  const flush = () => {
    const t = current.join('\n').trim()
    if (t) out.push({ text: t, wait })
    current = []; wait = 0
  }
  const pending = () => current.join('').trim().length > 0
  for (const line of text.split('\n')) {
    const l = line.trim()
    if (l === '---') { flush(); continue }
    const side = orderSide(l)
    if (side) { if (pending()) flush(); out.push({ text: '', wait, order: side }); wait = 0; continue }
    const c = pressCombo(l)
    if (c) { if (pending()) flush(); out.push({ text: '', wait, press: c }); wait = 0; continue }
    const w = waitSeconds(l)
    if (w !== null) { if (pending()) flush(); wait = Math.min(600, wait + w); continue }
    current.push(line)
  }
  flush()
  return out
}

/** Un resumen corto para la lista de teclas: «3 pasos» o el texto. */
export function preview(text: string): string {
  const s = steps(text)
  if (s.length === 1 && s[0].order) return s[0].order === 'buy' ? T.s('Buys at market by your risk', 'Compra a mercado por tu riesgo') : T.s('Sells at market by your risk', 'Vende a mercado por tu riesgo')
  if (s.length === 1 && s[0].press) return T.s('Presses ', 'Pulsa ') + s[0].press.label
  if (s.length <= 1) return text
  const shown = s.map(st => st.order ? (st.order === 'buy' ? T.s('buy by risk', 'compra por riesgo') : T.s('sell by risk', 'vende por riesgo'))
    : st.press ? T.s('press ', 'pulsa ') + st.press.label : st.text.slice(0, 24))
  return T.s(`${s.length} steps: `, `${s.length} pasos: `) + shown.join(' → ')
}
