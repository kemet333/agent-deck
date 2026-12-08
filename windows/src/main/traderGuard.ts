import { T } from '../core/i18n'
import { Combo } from '../core/keyText'
import * as Tr from '../core/trading'
import type { Settings } from './store'

/**
 * El Freno contra el sobretrading (Trading.swift): cuenta cada entrada (Mayús+B, Mayús+S y Mayús+R de las teclas de
 * trader) y, encendido, para al llegar a tu máximo del día, entre entradas durante la pausa y después de «He terminado
 * por hoy». Cerrar y cancelar nunca se frenan. El día de trading empieza a las 18:00 de Nueva York.
 */
export class TraderGuard {
  constructor(private get: () => Settings, private set: (p: Partial<Settings>) => void) {}

  private settings(): Tr.GuardSettings { const s = this.get(); return { on: s.guardOn, maxEntries: s.guardMax, pauseMinutes: s.guardPause } }
  private state(): Tr.GuardState { const raw = this.get().guardState; return raw ? Tr.decodeGuardState(JSON.stringify(raw)) : Tr.newGuardState() }

  static entry(c: Combo): boolean {
    const key = c.vk >= 0x41 && c.vk <= 0x5a ? String.fromCharCode(c.vk) : ''
    return !!key && Tr.isEntry({ key, shift: c.shift, alt: c.alt, ctrl: c.ctrl })
  }

  /** ok: se puede pulsar (y ya se ha contado). message: lo que se dice en la barra. */
  check(c: Combo, now = new Date()): { ok: boolean; message: string } {
    if (!TraderGuard.entry(c)) return { ok: true, message: '' }
    const s = this.settings()
    const v = Tr.check(s, this.state(), now)
    if (v.kind === 'stop') return { ok: false, message: v.reason }
    this.set({ guardState: v.state })
    if (!s.on) return { ok: true, message: '' }
    return { ok: true, message: T.s(`Entry ${v.state.count}${s.maxEntries ? ' of ' + s.maxEntries : ''} today`, `Entrada ${v.state.count}${s.maxEntries ? ' de ' + s.maxEntries : ''} hoy`) }
  }

  doneForToday(now = new Date()) { this.set({ guardState: Tr.closeDay(this.state(), now) }) }
  reset(now = new Date()) { this.set({ guardState: Tr.newGuardState(Tr.tradingDay(now)) }) }

  summary(now = new Date()) {
    const st = Tr.today(this.state(), now)
    return { count: st.count, closed: st.closed, reopens: Tr.clock(Tr.nextSession(now)) }
  }
}
