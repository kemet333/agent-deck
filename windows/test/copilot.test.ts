// Port de Tests/CopilotChecks.swift: feed, precio de la pestaña de TradingView, riel y avisos (en castellano, como allí).
import { describe, expect, it, beforeEach } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import {
  price, tab, marketCode, decode, levels, regimeLine, points, gap, signed, newMemory, proximity, date, releaseNotices,
  next, countdown, minutesAgo, railRows, type Market,
} from '../src/core/copilot'

beforeEach(() => setLanguage('es'))

const json = `
{"generated_at":"2026-12-02T14:00:00+00:00","markets":{"ES":{"code":"ES","index":"SPX","basis":30,"regime":"positiva","gex_bn":4.2,
"flip":6010.0,"call_wall":6080.0,"put_wall":5930.0,"zero_dte":6040.0,"zero_dte_share":0.41,
"straddle":{"low":5997.5,"high":6062.5,"price":32.5,"expiry":"2026-12-02T16:00:00-05:00"},
"strikes":[{"level":6080.0,"net":900},{"level":6055.0,"net":400},{"level":5930.0,"net":-700}],
"quote_time":"2026-12-02 08:45:00","computed_at":"2026-12-02T13:50:00+00:00"}},
"releases":[{"title":"CPI m/m","currency":"USD","starts_at":"2026-12-02T13:30:00+00:00","consensus":"0.3%","previous":"0.2%","actual":"0.4%","surprise":0.1,"tone":"más caliente de lo esperado"},
{"title":"FOMC Statement","currency":"USD","starts_at":"2026-12-02T19:00:00+00:00","consensus":null,"previous":null,"actual":null}],
"source":"x","note":"y"}
`
const feed = decode(json)!
const es: Market = feed.markets.ES
const plus = (d: Date, secs: number): Date => new Date(d.getTime() + secs * 1000)

describe('precios de TradingView en cualquier formato', () => {
  it('lee los formatos', () => {
    expect(price('27.477,50')).toBe(27477.5)
    expect(price('21,512.25')).toBe(21512.25)
    expect(price('6012.25')).toBe(6012.25); expect(price('68.45')).toBe(68.45); expect(price('2650,1')).toBe(2650.1)
    expect(price('27.477')).toBe(27477); expect(price('27 477,50')).toBe(27477.5)
    expect(price('−12.5')).toBe(-12.5)
  })
  it('lo que no es un precio', () => {
    expect(price('+1.39%')).toBeNull(); expect(price('▲')).toBeNull(); expect(price('MNQZ2026')).toBeNull(); expect(price('')).toBeNull()
  })
})

describe('la pestaña activa', () => {
  it('símbolo y precio', () => {
    expect(tab(['MNQZ2026', '▲', '27.477,50', '+1.39%', '/ ', 'Indices Triad'])).toEqual({ symbol: 'MNQZ2026', price: 27477.5 })
    expect(tab(['AAPL', '▲', '231,50'])).toBeNull()
    expect(tab(['ES1!', '▼', '+0.30%', '6.012,25'])?.price).toBe(6012.25)
    expect(marketCode('MNQZ2026')).toBe('NQ'); expect(marketCode('NQ1!')).toBe('NQ'); expect(marketCode('MESH2027')).toBe('ES')
    expect(marketCode('CL1!')).toBeNull()
  })
})

describe('el feed tal y como lo sirve Kemet', () => {
  it('se lee', () => {
    expect(feed).not.toBeNull()
    expect([es.callWall, es.putWall, es.flip, es.zeroDte]).toEqual([6080, 5930, 6010, 6040])
    expect(es.straddle).toEqual({ low: 5997.5, high: 6062.5 })
    expect(feed.releases.length).toBe(2); expect(feed.releases[0].actual).toBe('0.4%'); expect(feed.releases[1].actual).toBeUndefined()
    expect(feed.generatedAt).toBe('2026-12-02T14:00:00+00:00')
    expect(decode('{"markets":{},"releases":[]}')).not.toBeNull()
  })
  it('lo que no tiene la forma, null', () => {
    expect(decode('no es json')).toBeNull()
    expect(decode('{"releases":[]}')).toBeNull()
    expect(decode('{"markets":{"ES":{"flip":1}},"releases":[]}')).toBeNull()
    expect(decode('{"markets":{},"releases":[{"title":"x"}]}')).toBeNull()
  })
  it('fechas', () => {
    expect(date('2026-12-02T13:30:00+00:00')?.toISOString()).toBe('2026-12-02T13:30:00.000Z')
    expect(date('2026-12-02T13:30:00.250Z')?.toISOString()).toBe('2026-12-02T13:30:00.250Z')
    expect(date('2026-12-02T16:00:00-05:00')?.toISOString()).toBe('2026-12-02T21:00:00.000Z')
    expect(date('2026-12-02 08:45:00')).toBeNull(); expect(date(null)).toBeNull()
  })
})

describe('el riel', () => {
  it('de arriba abajo, sin repetir el muro como strike', () => {
    const lv = levels(es)
    const vals = lv.map((l) => l.value)
    expect(vals).toEqual([...vals].sort((a, b) => b - a))
    expect(lv.filter((l) => l.value === 6080).length).toBe(1)
    expect(lv.some((l) => l.kind === 'strike' && l.value === 6055 && l.label === 'Calls')).toBe(true)
    expect(regimeLine(es, 6020)).toBe('Gamma positiva: rango, sobre el pivote')
    expect(['27.477,5', '27.477,50']).toContain(points(27477.5))
    expect(gap(-438.25)).toBe('−438'); expect(gap(8.75)).toBe('+8,75')
    expect(signed(-6)).toBe('−6'); expect(signed(14.25)).toBe('+14,25')
    const rows = railRows(es, 6077)
    expect(rows[0].level.value).toBe(6080); expect(rows[0].gap).toBe('+3'); expect(rows[0].near).toBe(true)
  })
  it('en inglés', () => {
    setLanguage('en')
    expect(points(27477.5)).toBe('27,477.5'); expect(points(6080)).toBe('6,080'); expect(points(6012.25)).toBe('6,012.25')
    expect(regimeLine(es, 6000)).toBe('Positive gamma: ranges, below the pivot')
  })
})

describe('avisos de cercanía', () => {
  it('una vez por acercamiento, se rearman al alejarse el doble', () => {
    const mem = newMemory()
    expect(proximity(es, 6020, mem)).toEqual([])
    const n1 = proximity(es, 6077, mem)
    expect(n1.length).toBe(1); expect(n1[0].title).toBe('ES a 3 pts del muro de calls 6.080'); expect(n1[0].detail).toContain('frena')
    expect(proximity(es, 6078, mem)).toEqual([])
    proximity(es, 6060, mem)                                       // a 20 pts > 2 × 4: se rearma
    expect(proximity(es, 6079, mem).length).toBe(1)
    expect(JSON.parse(JSON.stringify(mem))).toEqual(mem)          // la memoria es JSON plano
  })
  it('cruce del pivote con histéresis', () => {
    const m2 = newMemory()
    proximity(es, 6030, m2)
    expect(proximity(es, 6009.5, m2).every((n) => !n.key.includes('cross'))).toBe(true)
    const cross = proximity(es, 6008, m2).filter((n) => n.key.includes('cross'))
    expect(cross.length).toBe(1); expect(cross[0].title).toBe('ES pierde el pivote gamma 6.010')
    expect(proximity(es, 6010.5, m2).every((n) => !n.key.includes('cross'))).toBe(true)
    expect(proximity(es, 6012, m2).some((n) => n.title === 'ES recupera el pivote gamma 6.010')).toBe(true)
  })
})

describe('noticias: a 10 y a 2 min, y el dato publicado', () => {
  const fomc = date('2026-12-02T19:00:00+00:00')!
  const cpiAt = date('2026-12-02T13:30:00+00:00')!
  it('avisos previos', () => {
    const m3 = newMemory()
    expect(releaseNotices(feed.releases, plus(fomc, -30 * 60), m3)).toEqual([])
    const t10 = releaseNotices(feed.releases, plus(fomc, -9 * 60), m3)
    expect(t10.length).toBe(1); expect(t10[0].title).toBe('FOMC Statement')
    expect(t10[0].detail.startsWith('A las ')).toBe(true); expect(t10[0].detail).toContain('en 9 min.')
    expect(releaseNotices(feed.releases, plus(fomc, -8 * 60), m3)).toEqual([])
    expect(releaseNotices(feed.releases, plus(fomc, -90), m3).length).toBe(1)
    const m4 = newMemory()
    expect(releaseNotices(feed.releases, plus(fomc, -60), m4).length).toBe(1)
    expect(releaseNotices(feed.releases, plus(fomc, -30), m4)).toEqual([])
  })
  it('el dato publicado', () => {
    const pub = releaseNotices(feed.releases, plus(cpiAt, 120), newMemory())
    expect(pub.length).toBe(1)
    expect(pub[0].title).toBe('CPI m/m: 0.4% frente a 0.3% esperado'); expect(pub[0].detail).toBe('Más caliente de lo esperado.')
    expect(releaseNotices(feed.releases, plus(cpiAt, 45 * 60), newMemory())).toEqual([])
  })
  it('la próxima, la cuenta atrás y la frescura', () => {
    expect(next(feed.releases, plus(cpiAt, 60))?.title).toBe('CPI m/m')
    expect(next(feed.releases, plus(cpiAt, 600))?.title).toBe('FOMC Statement')
    expect(countdown(feed.releases[1], plus(fomc, -9 * 60)).endsWith('· en 9 min')).toBe(true)
    const nfp = { title: 'NFP', startsAt: '2026-12-04T13:30:00+00:00' }
    expect(countdown(nfp, plus(fomc, -9 * 60)).endsWith('· viernes')).toBe(true)
    expect(minutesAgo(es.computedAt, date('2026-12-02T14:02:00+00:00')!)).toBe(12)
  })
})
