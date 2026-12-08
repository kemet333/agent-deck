// Solo en Windows: no hay Accesibilidad para leer la pestaña de TradingView, pero TradingView (la app de escritorio y
// la pestaña del navegador) pone en el título de la ventana el gráfico activo:
// «MNQZ2026 27,477.50 ▲ +1.39% Unnamed», «MNQ1! 21512.25 ▼ −0.4% Indices Triad — TradingView»,
// a veces con « - Google Chrome» / « — Mozilla Firefox» detrás o «(1) » delante.
import { tab, type Tab } from './copilot'

const browserSuffix = /\s+[-—–]\s+(Google Chrome|Mozilla Firefox|Microsoft​? Edge|Microsoft Edge|Brave|Opera|Vivaldi|Arc)\s*$/i

/** Los trozos del título, en orden; un precio con miles separados por espacio («27 477,50») queda en un trozo. */
function tokens(title: string): string[] {
  const s = title.replace(browserSuffix, '').replace(/^\s*\(\d+\)\s*/, '')
  const raw = s.split(/[ \t]+/).filter((t) => t.length > 0)
  const out: string[] = []
  for (const t of raw) {
    const prev = out[out.length - 1]
    if (prev !== undefined && /^[-−]?\d{1,3}( \d{3})*$/.test(prev) && /^\d{3}([.,]\d+)?$/.test(t)) out[out.length - 1] = prev + ' ' + t
    else out.push(t)
  }
  return out
}

/** El gráfico activo a partir del título de la ventana: el símbolo es el primer trozo que es un futuro conocido;
 *  el precio, el primer número que no es un porcentaje. null si el título no es de un gráfico de futuros. */
export function tabFromWindowTitle(title: string): Tab | null {
  return tab(tokens(title))
}

/** ¿Es una ventana de TradingView? La pestaña del navegador lo dice en el título; la app de escritorio solo enseña el
 *  gráfico («MNQZ2026 27,477.50 ▲ +1.39% Unnamed»), así que también vale un título con símbolo, precio, ▲/▼ y %. */
export function isTradingViewTitle(title: string): boolean {
  if (/tradingview/i.test(title)) return true
  return /[▲▼]/.test(title) && title.includes('%') && tabFromWindowTitle(title) != null
}

/** ¿Es Tradovate (la web o la app)? El título lo nombra, como en AppRule de la versión de Mac. */
export function isTradovateTitle(title: string): boolean {
  return /tradovate/i.test(title)
}
