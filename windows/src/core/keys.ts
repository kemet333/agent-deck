import { T } from './i18n'

/** Una tecla de la barra: el mismo JSON que keys.json en el Mac (DeskKey.swift), así un keys.json se copia tal cual. */
export interface DeskKey {
  id: string
  label: string
  text: string
  /** Atajo global Ctrl+Alt + dígito (1…9); null = sin atajo. */
  hotkey?: number | null
  /** Pulsar Intro después de escribir. */
  sendEnter: boolean
  /** Nombre de símbolo SF del Mac («arrow.right.circle»); la barra de Windows lo traduce a su icono. */
  icon: string
  group: string
  /** Solo con estas apps delante (vacío = en todas): ver `allows`. */
  apps: string[]
  hold: string
  team: string
}

export function makeKey(p: Partial<DeskKey> & { label: string; text: string }): DeskKey {
  return { id: p.id ?? globalThis.crypto.randomUUID().toUpperCase(), label: p.label, text: p.text, hotkey: p.hotkey ?? null, sendEnter: p.sendEnter ?? true,
    icon: p.icon ?? 'circle', group: p.group ?? 'mías', apps: p.apps ?? [], hold: p.hold ?? '', team: p.team ?? '' }
}

export function defaults(): DeskKey[] {
  const k = (label: string, text: string, hotkey: number, icon: string, group: string) => makeKey({ label, text, hotkey, icon, group })
  return T.es ? [
    k('Continúa', 'continúa', 1, 'arrow.right.circle', 'flujo'),
    k('Pruébalo', 'pasa los tests y dime qué falla', 2, 'testtube.2', 'flujo'),
    k('Arréglalo', 'arregla esos errores y sigue', 3, 'wrench.and.screwdriver', 'flujo'),
    k('Preview', 'enséñame una preview antes de seguir', 4, 'eye', 'control'),
    k('Deshaz', 'deshaz el último cambio', 5, 'arrow.uturn.backward.circle', 'control'),
    k('Para', 'para, no sigas con eso', 6, 'stop.circle', 'control'),
  ] : [
    k('Continue', 'continue', 1, 'arrow.right.circle', 'flujo'),
    k('Test it', 'run the tests and tell me what fails', 2, 'testtube.2', 'flujo'),
    k('Fix it', 'fix those errors, then continue', 3, 'wrench.and.screwdriver', 'flujo'),
    k('Preview', 'show me a preview before you go on', 4, 'eye', 'control'),
    k('Undo', 'undo that last change', 5, 'arrow.uturn.backward.circle', 'control'),
    k('Stop', "stop, don't go on with that", 6, 'stop.circle', 'control'),
  ]
}

/** Lee keys.json (del Mac o de Windows) y completa lo que falte; basura → las de fábrica. */
export function parseKeys(json: string | null): DeskKey[] {
  if (!json) return defaults()
  let raw: unknown
  try { raw = JSON.parse(json) } catch { return defaults() }
  if (!Array.isArray(raw)) return defaults()
  const out: DeskKey[] = []
  for (const r of raw) {
    if (!r || typeof r !== 'object' || typeof (r as any).label !== 'string' || typeof (r as any).text !== 'string') continue
    const o = r as any
    out.push(makeKey({ id: typeof o.id === 'string' ? o.id : undefined, label: o.label, text: o.text,
      hotkey: Number.isInteger(o.hotkey) && o.hotkey >= 1 && o.hotkey <= 9 ? o.hotkey : null,
      sendEnter: typeof o.sendEnter === 'boolean' ? o.sendEnter : true, icon: typeof o.icon === 'string' ? o.icon : 'circle',
      group: typeof o.group === 'string' ? o.group : 'mías', apps: Array.isArray(o.apps) ? o.apps.filter((a: unknown) => typeof a === 'string') : [],
      hold: typeof o.hold === 'string' ? o.hold : '', team: typeof o.team === 'string' ? o.team : '' }))
  }
  return out.length ? out : defaults()
}

/** El primer atajo libre (1…9) o null. */
export function freeHotkey(keys: DeskKey[]): number | null {
  const used = new Set(keys.map(k => k.hotkey).filter(Boolean))
  for (let n = 1; n <= 9; n++) if (!used.has(n)) return n
  return null
}

// MARK: «Solo en estas apps», en Windows

export const BROWSERS = ['chrome', 'msedge', 'firefox', 'brave', 'opera', 'vivaldi', 'arc', 'browser']
/** Las reglas del Mac (bundle ids) que tienen equivalente en Windows. */
const MAC_RULES: Record<string, string> = {
  'com.tradingview.tradingviewapp.desktop': 'tradingview',
}
/** regla → lo que dice el título de la ventana cuando es esa web en un navegador */
const SITES: Record<string, string> = { tradingview: 'TradingView', 'web:tradovate': 'Tradovate' }

export function exeBase(exe: string): string {
  const b = exe.split(/[\\/]/).pop() ?? ''
  return b.toLowerCase().replace(/\.exe$/, '')
}

/**
 * ¿Puede actuar la tecla con esta ventana delante? Reglas: el nombre del programa («tradingview», «Code.exe»), una regla
 * del Mac con equivalente (TradingView) o una web («web:tradovate») que vale en un navegador cuya ventana la nombra.
 */
export function allows(apps: string[], exe: string, title: string): boolean {
  if (!apps.length) return true
  const base = exeBase(exe), t = title.toLowerCase(), browser = BROWSERS.includes(base)
  return apps.some(raw => {
    const rule = MAC_RULES[raw] ?? raw
    if (rule === 'tradingview') return base === 'tradingview' || (browser && t.includes('tradingview'))
    if (rule === 'web:tradovate') return base === 'tradovate' || (browser && t.includes('tradovate'))
    if (SITES[rule]) return browser && t.includes(SITES[rule].toLowerCase())
    return exeBase(rule) === base
  })
}

export function ruleName(rule: string): string {
  const r = MAC_RULES[rule] ?? rule
  if (r === 'tradingview') return 'TradingView'
  if (r === 'web:tradovate') return 'Tradovate (web)'
  return r
}

// MARK: los packs de trader, con sus teclas (docs/packs/packs.json en el Mac)

export interface PackKey { label: string; text: string; icon: string; enter: boolean; apps: string[] }
export interface Pack { id: string; name: string; about: string; keys: PackKey[] }

export function traderPacks(): Pack[] {
  const tv = ['tradingview'], tdv = ['web:tradovate']
  const k = (label: string, text: string, icon: string, apps: string[]): PackKey => ({ label, text, icon, enter: false, apps })
  const p = T.s('press', 'pulsa')
  return [
    { id: 'trader-tradingview', name: 'Trader · TradingView',
      about: T.s('Buy, sell and scale in with your preset order in TradingView (its trading shortcuts: Shift+B, Shift+S, Shift+Alt+B…).',
        'Compra, vende y promedia con tu orden preestablecida en TradingView (sus atajos de trading: Mayús+B, Mayús+S, Mayús+Alt+B…).'),
      keys: [
        k(T.s('Buy market', 'Compra mercado'), `{${p} ⇧B}`, 'arrow.up.circle.fill', tv),
        k(T.s('Sell market', 'Vende mercado'), `{${p} ⇧S}`, 'arrow.down.circle.fill', tv),
        k(T.s('Buy limit', 'Compra límite'), `{${p} ⇧⌥B}`, 'arrow.up.to.line', tv),
        k(T.s('Sell limit', 'Vende límite'), `{${p} ⇧⌥S}`, 'arrow.down.to.line', tv),
        k(T.s('Center DOM', 'Centrar DOM'), `{${p} ⇧⌥C}`, 'scope', tv),
      ] },
    { id: 'trader-tradovate', name: 'Trader · Tradovate',
      about: T.s("Buy, sell, reverse, close and cancel with one key on Tradovate's web platform. Set the same hotkeys once in Tradovate.",
        'Compra, vende, invierte, cierra y cancela con una tecla en la plataforma web de Tradovate. Pon una vez los mismos atajos en Tradovate.'),
      keys: [
        k(T.s('Buy market', 'Compra mercado'), `{${p} ⇧B}`, 'arrow.up.circle.fill', tdv),
        k(T.s('Sell market', 'Vende mercado'), `{${p} ⇧S}`, 'arrow.down.circle.fill', tdv),
        k(T.s('Reverse', 'Invertir'), `{${p} ⇧R}`, 'arrow.left.arrow.right.circle.fill', tdv),
        k(T.s('Close position', 'Cerrar posición'), `{${p} ⇧X}`, 'xmark.circle.fill', tdv),
        k(T.s('Cancel orders', 'Cancelar órdenes'), `{${p} ⇧C}`, 'trash.circle.fill', tdv),
      ] },
  ]
}

/** Añade un pack: sin repetir teclas iguales, con atajos libres y en su propio grupo. */
export function installPack(keys: DeskKey[], pack: Pack, replace = false): DeskKey[] {
  const out = replace ? keys.filter(k => k.team) : [...keys]
  for (const pk of pack.keys) {
    if (out.some(k => k.text === pk.text && JSON.stringify(k.apps) === JSON.stringify(pk.apps))) continue
    out.push(makeKey({ label: pk.label, text: pk.text, icon: pk.icon, sendEnter: pk.enter, apps: pk.apps, group: pack.id, hotkey: freeHotkey(out) }))
  }
  return out
}
