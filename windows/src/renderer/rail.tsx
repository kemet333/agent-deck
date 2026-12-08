import { useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { setLanguage } from '../core/i18n'
import { points, type RailRow } from '../core/copilot'
import { api } from './api'
import './rail.css'

interface Rail { code: string; symbol: string; price: number; regime: string; rows: RailRow[]; age: number | null; next: string | null; es: boolean }

/** El riel de gamma sobre el gráfico de TradingView: los niveles de arriba abajo, con tu precio en su sitio. */
function RailView() {
  const [r, setR] = useState<Rail | null>(null)
  useEffect(() => api.onRail((x: Rail) => { setLanguage(x.es ? 'es' : 'en'); setR(x) }), [])
  if (!r) return null
  const rows = [...r.rows].sort((a, b) => b.level.value - a.level.value)
  const at = rows.findIndex(x => x.level.value < r.price)
  const items: (RailRow | 'price')[] = [...rows]
  items.splice(at < 0 ? rows.length : at, 0, 'price')
  return <div className="rail">
    <header><b>{r.code}</b><span>{r.regime}</span></header>
    <ol>{items.map((x, i) => x === 'price'
      ? <li key="p" className="price"><span>{r.symbol}</span><b>{points(r.price)}</b></li>
      : <li key={i} className={`${x.level.kind} ${x.near ? 'near' : ''}`}><span>{x.level.label}</span><b>{points(x.level.value)}</b><em>{x.gap}</em></li>)}
    </ol>
    {r.next && <footer>{r.next}</footer>}
  </div>
}
createRoot(document.getElementById('root')!).render(<RailView />)
