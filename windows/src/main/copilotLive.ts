import { BrowserWindow, screen } from 'electron'
import { T } from '../core/i18n'
import * as C from '../core/copilot'
import { tabFromWindowTitle, isTradingViewTitle } from '../core/tvTitle'
import type { Settings } from './store'
import * as win from './win32'

/**
 * Copiloto de Kemet en Windows (CopilotLive.swift): pide el feed a Kemet cada minuto con la clave del miembro (kab_…) y
 * cada segundo mira la ventana de delante. En el Mac el símbolo y el precio se leen por Accesibilidad; en Windows, del
 * título de la ventana de TradingView, que dice el gráfico activo («MNQZ2026 27,477.50 ▲ +1.39% …»). El riel de gamma
 * se pone sobre esa ventana solo mientras está delante; los avisos van a la barra y a las notificaciones de Windows.
 * Contexto, no señales: nunca compra ni vende.
 */
export interface CopilotDeps {
  settings: () => Settings
  readKey: () => string | null
  writeKey: (k: string | null) => boolean
  alert: (title: string, body: string) => void
  changed: () => void
  preload: string
  page: string
}

const KEY = /^kab_[A-Za-z0-9_-]{40,60}$/

export class CopilotLive {
  private feed: C.Feed | null = null
  private tab: C.Tab | null = null
  private problem: string | null = null
  private memory = C.newMemory()
  private poll: NodeJS.Timeout | null = null
  private tick: NodeJS.Timeout | null = null
  private rail: BrowserWindow | null = null
  private lastRail = ''
  constructor(private d: CopilotDeps) {}

  private get connected() { const k = this.d.readKey(); return !!k && KEY.test(k) }
  private get base() { return this.d.settings().copilotBaseURL || 'https://www.kemet-capital.com' }

  status() {
    return { connected: this.connected, problem: this.problem, markets: Object.keys(this.feed?.markets ?? {}).sort(), symbol: this.tab?.symbol ?? null, price: this.tab?.price ?? null }
  }

  connect(raw: string): boolean {
    const k = raw.trim()
    if (!KEY.test(k)) { this.problem = T.s("That isn't a Kemet key.", 'Eso no es una clave de Kemet.'); return false }
    if (!this.d.writeKey(k)) { this.problem = T.s("Couldn't save the key on this computer.", 'No se ha podido guardar la clave en este ordenador.'); return false }
    this.problem = null
    this.restart(); void this.fetch()
    return true
  }
  disconnect() { this.d.writeKey(null); this.feed = null; this.stop(); this.d.changed() }

  start() {
    const s = this.d.settings()
    if (!s.copilotOn || !this.connected) { this.stop(); return }
    if (!this.poll) { this.poll = setInterval(() => void this.fetch(), 60_000); void this.fetch() }
    if (!this.tick) this.tick = setInterval(() => this.step(), 1000)
  }
  stop() {
    if (this.poll) clearInterval(this.poll); if (this.tick) clearInterval(this.tick)
    this.poll = this.tick = null
    this.rail?.hide()
  }
  restart() { this.stop(); this.start() }

  async fetch() {
    const key = this.d.readKey()
    if (!key) return
    try {
      const r = await fetch(new URL('api/agentbar/feed', this.base.endsWith('/') ? this.base : this.base + '/'), {
        headers: { Authorization: 'Bearer ' + key, Accept: 'application/json' }, signal: AbortSignal.timeout(15_000) })
      if (r.status === 401) {
        this.problem = T.s('Kemet no longer accepts this key: connect again from the app.', 'Kemet ya no acepta esta clave: vuelve a conectar desde la app.')
        this.d.writeKey(null); this.stop(); this.d.changed(); return
      }
      const f = r.status === 200 ? C.decode(await r.text()) : null
      if (!f) { this.problem = T.s(`Kemet didn't answer (${r.status}).`, `Kemet no ha respondido (${r.status}).`); this.d.changed(); return }
      this.feed = f
      this.problem = f.stale ? T.s("Kemet's data is a few minutes old.", 'Los datos de Kemet llevan unos minutos sin actualizarse.') : null
    } catch { this.problem = T.s('No connection with Kemet.', 'Sin conexión con Kemet.') }
    this.d.changed()
  }

  private step() {
    const fg = win.foreground()
    const tv = fg && isTradingViewTitle(fg.title) ? fg : null
    const t = tv ? tabFromWindowTitle(tv.title) : null
    if (t?.symbol !== this.tab?.symbol) { this.tab = t; this.d.changed() } else this.tab = t
    const s = this.d.settings(), now = new Date(), f = this.feed
    if (f && tv) {
      const code = t ? C.marketCode(t.symbol) : null
      const m = code ? f.markets[code] : undefined
      if (s.copilotLevelAlerts && t && m) {
        const age = C.minutesAgo(m.computedAt, now)
        if (age != null && age < 20 * 60) for (const n of C.proximity(m, t.price, this.memory)) this.d.alert(`${code} · ${n.title}`, n.detail)
      }
      if (s.copilotNewsAlerts) for (const n of C.releaseNotices(f.releases, now, this.memory)) this.d.alert(n.title, n.detail)
    }
    this.placeRail(tv, t)
  }

  private placeRail(tv: win.Foreground | null, t: C.Tab | null) {
    const s = this.d.settings()
    const code = t ? C.marketCode(t.symbol) : null
    const m = code ? this.feed?.markets[code] : undefined
    const r = tv ? win.windowRect(tv.hwnd) : null
    if (!s.copilotRail || !tv || !t || !m || !r) { this.rail?.hide(); return }
    // GetWindowRect da píxeles físicos; Electron trabaja en píxeles lógicos
    const dip = process.platform === 'win32' ? screen.screenToDipRect(null, r) : r
    const w = 208, h = Math.min(380, Math.max(240, dip.height - 220))
    const x = s.copilotRailRight ? dip.x + dip.width - w - 78 : dip.x + 60
    const bounds = { x: Math.round(x), y: Math.round(dip.y + (dip.height - h) / 2), width: w, height: Math.round(h) }
    if (!this.rail || this.rail.isDestroyed()) {
      this.rail = new BrowserWindow({ ...bounds, frame: false, transparent: true, resizable: false, focusable: false, skipTaskbar: true,
        alwaysOnTop: true, hasShadow: false, show: false, backgroundColor: '#00000000',
        webPreferences: { preload: this.d.preload, contextIsolation: true, sandbox: true } })
      this.rail.setIgnoreMouseEvents(true)
      this.rail.setAlwaysOnTop(true, 'floating')
      this.rail.webContents.on('did-finish-load', () => { this.lastRail = '' })
      this.rail.loadFile(this.d.page)
      this.lastRail = ''
    }
    const now = new Date()
    const payload = { code, symbol: t.symbol, price: t.price, regime: C.regimeLine(m, t.price), rows: C.railRows(m, t.price),
      age: C.minutesAgo(m.computedAt, now), next: (() => { const n = C.next(this.feed?.releases ?? [], now); return n ? `${n.title} · ${C.countdown(n, now)}` : null })(), es: T.es }
    const key = JSON.stringify(payload)
    if (key !== this.lastRail) { this.lastRail = key; this.rail.webContents.send('rail', payload) }
    const b = this.rail.getBounds()
    if (b.x !== bounds.x || b.y !== bounds.y || b.width !== bounds.width || b.height !== bounds.height) this.rail.setBounds(bounds)
    if (!this.rail.isVisible()) this.rail.showInactive()
  }
}
