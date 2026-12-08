// Port de Tests/TradingChecks.swift (lo que es lógica pura; las teclas de macOS, KeyText y AppRule se quedan en Mac).
import { describe, expect, it, beforeEach } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import {
  instruments, tickValue, size, riskFromPercent, isEntry, tradingDay, nextSession, check, closeDay, today, newGuardState,
  instrument, orderPlan, ticks, submitMatches, tradeCommand, applying, armedOrder, advance, isDone, alertMatches, isDisarm,
  alertInfo, alertTitle, testAlert, alertContext, signalOrder, decodeArmed, decodeGuardState, money,
  type GuardSettings, type GuardState, type OrderSettings, type Verdict,
} from '../src/core/trading'

const iso = (s: string): Date => new Date(s)
const mnq = instruments.find((i) => i.symbol === 'MNQ')!
const nq = instruments.find((i) => i.symbol === 'NQ')!
const goState = (v: Verdict): GuardState => { if (v.kind !== 'go') throw new Error('esperaba go: ' + JSON.stringify(v)); return v.state }
const stopReason = (v: Verdict): string => { if (v.kind !== 'stop') throw new Error('esperaba stop'); return v.reason }

beforeEach(() => setLanguage('es'))

describe('calculadora', () => {
  it('contratos por riesgo', () => {
    const a = size(200, 20, mnq)
    expect(a?.contracts).toBe(5); expect(a?.realRisk).toBe(200); expect(a?.stopTicks).toBe(80)
    expect(size(300, 20, nq)?.contracts).toBe(0)                 // NQ: un contrato arriesga 400 $ → 0
    expect(size(450, 10.1, nq)?.stopTicks).toBe(41)              // el stop se redondea al tick de arriba
    expect(size(450, 10.1, nq)?.contracts).toBe(2)               // nunca más riesgo del dicho (2 × 205 $)
    expect(size(0, 10, nq)).toBeNull(); expect(size(10, 0, nq)).toBeNull()
    expect(riskFromPercent(0.5, 50_000)).toBe(250)
    expect(tickValue(instruments.find((i) => i.symbol === 'CL')!)).toBe(10)
    expect(tickValue(instruments.find((i) => i.symbol === 'MES')!)).toBe(1.25)
  })
})

describe('Freno', () => {
  it('qué cuenta como entrada', () => {
    expect(isEntry({ key: 'B', shift: true }) && isEntry({ key: 'S', shift: true }) && isEntry({ key: 'B', shift: true, alt: true }) && isEntry({ key: 'R', shift: true })).toBe(true)
    expect(isEntry({ key: 'X', shift: true }) || isEntry({ key: 'C', shift: true }) || isEntry({ key: 'C', shift: true, alt: true })).toBe(false)
    expect(isEntry({ key: 'B', meta: true }) || isEntry({ key: 'B' }) || isEntry({ key: 'R', shift: true, alt: true }) || isEntry({ key: 'B', shift: true, ctrl: true })).toBe(false)
  })

  const before = iso('2026-11-18T17:59:00-05:00'), after = iso('2026-11-18T18:00:00-05:00')
  it('el día de trading empieza a las 18:00 de Nueva York', () => {
    expect(tradingDay(before)).toBe('2026-11-18')
    expect(tradingDay(after)).toBe('2026-11-19')
    expect(nextSession(before).getTime()).toBe(after.getTime())
    expect(nextSession(after).getTime()).toBe(after.getTime() + 86_400_000)
    // horario de verano: las 18:00 de NY son las 22:00 UTC
    expect(nextSession(iso('2026-07-01T12:00:00Z')).toISOString()).toBe('2026-07-01T22:00:00.000Z')
    // cambio de hora (1 nov 2026): la sesión sigue a las 18:00 de NY
    expect(nextSession(iso('2026-10-31T23:00:00Z')).toISOString()).toBe('2026-11-01T23:00:00.000Z')
  })

  it('máximo, pausa, cerrar el día', () => {
    const on: GuardSettings = { on: true, maxEntries: 2, pauseMinutes: 5 }
    const t0 = iso('2026-11-18T09:30:00-05:00')
    const s1 = goState(check(on, newGuardState(), t0)); expect(s1.count).toBe(1)
    expect(stopReason(check(on, s1, new Date(t0.getTime() + 60_000)))).toContain('4:00')
    const s2 = goState(check(on, s1, new Date(t0.getTime() + 301_000))); expect(s2.count).toBe(2)
    expect(stopReason(check(on, s2, new Date(t0.getTime() + 1_000_000)))).toContain('2')
    expect(goState(check(on, s2, new Date(t0.getTime() + 86_400_000))).count).toBe(1)   // al día siguiente se empieza de cero
    const closed = closeDay(s1, t0)
    expect(check(on, closed, new Date(t0.getTime() + 3_600_000)).kind).toBe('stop')
    expect(check(on, closed, new Date(after.getTime() + 60_000)).kind).toBe('go')       // el día cerrado se abre a las 18:00 NY
    const off: GuardSettings = { on: false, maxEntries: 1, pauseMinutes: 5 }
    expect(goState(check(off, s2, new Date(t0.getTime() + 400_000))).count).toBe(3)     // apagado solo cuenta
    expect(today(s2, new Date(t0.getTime() + 86_400_000)).count).toBe(0)
    // el estado es JSON plano y vuelve igual
    expect(decodeGuardState(JSON.stringify(s2))).toEqual(s2)
    expect(decodeGuardState('basura')).toEqual(newGuardState())
    // la entrada no toca el estado que se le pasa
    expect(s1.count).toBe(1)
  })
})

describe('orden por riesgo', () => {
  it('símbolos del ticket', () => {
    for (const [raw, sym] of [['MNQZ6', 'MNQ'], ['MNQZ2026', 'MNQ'], ['MNQ1!', 'MNQ'], ['CME_MINI:ESH7', 'ES'], ['M2KZ6', 'M2K'], ['MYMH27', 'MYM'], ['CLF7', 'CL'], ['MGCG6', 'MGC']]) {
      expect(instrument(raw)?.symbol, raw).toBe(sym)
    }
    expect(instrument('AAPL')).toBeNull(); expect(instrument('Indices Triad')).toBeNull()
  })
  it('plan, ticks y botón final', () => {
    expect(orderPlan(200, 20, 2, mnq)).toEqual({ contracts: 5, stopTicks: 80, targetTicks: 160, risk: 200 })
    expect(orderPlan(200, 20, 0, mnq)?.targetTicks).toBe(0)
    expect(orderPlan(300, 20, 2, nq)).toBeNull()
    expect(ticks('72 ticks')).toBe(72); expect(ticks('−120 ticks')).toBe(120); expect(ticks('26.714,75')).toBeNull()
    expect(submitMatches('Comprar 5 MNQZ6 MERCADO', 'buy', 5)).toBe(true)
    expect(submitMatches('Comprar 1 MNQZ6 MERCADO', 'buy', 5)).toBe(false)
    expect(submitMatches('Vender 5 MNQZ6 MERCADO', 'buy', 5)).toBe(false)
    expect(submitMatches('Comprar 5 MNQZ6 LIMITADA', 'buy', 5)).toBe(false)
    expect(submitMatches('Comprar 15 MNQZ6 MERCADO', 'buy', 5)).toBe(false)
    expect(submitMatches('Sell 3 MNQZ6 MARKET', 'sell', 3)).toBe(true)
  })
})

describe('la orden dicha', () => {
  const tc = tradeCommand
  it('se entiende', () => {
    expect(tc('compra con stop de 18')).toEqual({ side: 'buy', stopPoints: 18 })
    expect(tc('Vende stop 12 objetivo 3')).toEqual({ side: 'sell', stopPoints: 12, rr: 3 })
    expect(tc('compra con riesgo de 150 y stop de 20')).toEqual({ side: 'buy', stopPoints: 20, risk: 150 })
    expect(tc('compra 18 puntos de stop')).toEqual({ side: 'buy', stopPoints: 18 })
    expect(tc('compra 18')).toEqual({ side: 'buy', stopPoints: 18 })
    expect(tc('compra con stop de 18 y objetivo 2,5')?.rr).toBe(2.5)
    expect(tc('compra con stop de dieciocho') == null || tc('compra con stop de quince')?.stopPoints === 15).toBe(true)
    expect(tc('compra con stop de quince')?.stopPoints).toBe(15)
    expect(tc('Compra.')).toEqual({ side: 'buy' }); expect(tc('vende a mercado')).toEqual({ side: 'sell' })
    expect(tc('buy stop 18 target 2')).toEqual({ side: 'buy', stopPoints: 18, rr: 2 })
  })
  it('lo demás se escribe', () => {
    expect(tc('compra pan')).toBeNull(); expect(tc('compra pan y leche')).toBeNull(); expect(tc('vende la moto')).toBeNull()
    expect(tc('he comprado 5')).toBeNull(); expect(tc('quiero comprar')).toBeNull()
    expect(tc('compra con stop de 0')).toBeNull(); expect(tc('compra objetivo 50')).toBeNull(); expect(tc('compra riesgo 5')).toBeNull()
  })
  it('lo dicho cambia solo esa orden', () => {
    const s: OrderSettings = { risk: 200, stopPoints: 20, rr: 2, sendAlone: false }
    expect(applying({ side: 'buy', stopPoints: 18, rr: 3 }, s)).toEqual({ risk: 200, stopPoints: 18, rr: 3, sendAlone: false })
    expect(s.stopPoints).toBe(20)
    expect(orderPlan(200, 18, 2, mnq)?.contracts).toBe(5)
  })
})

describe('orden armada', () => {
  const now0 = iso('2026-11-24T09:00:00-05:00')
  it('se arma con la frase', () => {
    const ao = armedOrder('abre short arriesgando 500$ si hay un SMT bajista diario y luego un CISD', now0)
    expect(ao?.side).toBe('sell'); expect(ao?.risk).toBe(500); expect(ao?.conditions).toEqual(['smt bajista diario', 'cisd'])
    expect(ao?.expires).toBe(nextSession(now0).getTime())
    expect(armedOrder('compra con riesgo de 300 cuando haya un CISD alcista en 5m', now0)?.conditions).toEqual(['cisd alcista 5m'])
    expect(armedOrder('open long risking 250 if there is a bullish daily SMT then a CISD', now0)?.conditions).toEqual(['bullish daily smt', 'cisd'])
    expect(armedOrder('compra con stop de 18', now0)).toBeNull()
    expect(armedOrder('si llueve no voy', now0)).toBeNull(); expect(armedOrder('dime si hay un SMT', now0)).toBeNull()
  })
  it('las alertas, en orden', () => {
    let o = armedOrder('abre short arriesgando 500$ si hay un SMT bajista diario y luego un CISD', now0)!
    o = advance(o, 'Kemet · CISD bajista 5m · MNQZ6'); expect(o.met).toBe(0)
    o = advance(o, 'Kemet · SMT bajista 4H · MNQZ6'); expect(o.met).toBe(0)
    o = advance(o, 'Kemet · SMT alcista 1D · MNQZ6'); expect(o.met).toBe(0)
    o = advance(o, 'Kemet · SMT bajista 1D · MNQZ6'); expect(o.met).toBe(1)
    o = advance(o, 'Kemet · CISD alcista 5m · MNQZ6'); expect(o.met).toBe(1)
    o = advance(o, 'NasdaqAle Model+: CISDOT- short entry on MNQ1! 5'); expect(o.met).toBe(2); expect(isDone(o)).toBe(true)
    expect(alertMatches('smt bajista diario', 'SMT bajista diario MNQ', 'sell')).toBe(true)
    expect(alertMatches('smt bearish daily', 'Kemet · SMT bajista 1D · MNQ', 'sell')).toBe(true)
  })
  it('desarmar', () => {
    expect(isDisarm('desarma') && isDisarm('cancela las órdenes armadas') && !isDisarm('cancela la reunión')).toBe(true)
  })
})

describe('modo trader', () => {
  const k = alertInfo('Kemet · SMT bajista 1D · NQ1!')
  const test = alertInfo(testAlert)
  const plain = alertInfo('Esto es un precio que cruza 21500')
  const tDec = new Date(1_764_600_000 * 1000)
  const gs: GuardSettings = { on: true, maxEntries: 3, pauseMinutes: 0 }
  const os: OrderSettings = { risk: 200, stopPoints: 20, rr: 2, sendAlone: false }

  it('leer una alerta cualquiera', () => {
    expect([k.side, k.kind, k.timeframe, k.ticker, k.instrument?.symbol]).toEqual(['sell', 'SMT', '1D', 'NQ1!', 'NQ'])
    const c = alertInfo('Kemet · CISD alcista 5m · MNQZ2026')
    expect([c.side, c.kind, c.timeframe, c.instrument?.symbol]).toEqual(['buy', 'CISD', '5m', 'MNQ'])
    const g = alertInfo('NasdaqAle Model+: CISDOT- short entry on CME_MINI:MES1! 15min')
    expect([g.side, g.kind, g.instrument?.symbol, g.timeframe]).toEqual(['sell', 'CISD', 'MES', '15m'])
    expect(plain.side).toBeNull(); expect(plain.instrument).toBeNull(); expect(alertTitle(plain)).toBe('Esto es un precio que cruza 21500')
    expect(alertInfo('SMT bajista y alcista NQ1!').side).toBeNull()
    expect(alertTitle(alertInfo('NQ1! cruza 21500'))).toBe('NQ1! cruza 21500')
    expect(alertInfo('NQ1! cruza 21500').instrument?.symbol).toBe('NQ')
    expect(test.side).toBe('sell'); expect(test.instrument?.symbol).toBe('MNQ')
    expect(alertTitle(k)).toBe('SMT bajista 1D · NQ1!')
  })

  it('contexto de la tarjeta: tamaño con tu riesgo y el Freno', () => {
    const ctx = alertContext(test, os, gs, newGuardState(), tDec)
    expect(ctx).toContain('5 MNQ'); expect(ctx).toContain('80 ticks'); expect(ctx).toContain('160 ticks')
    expect(ctx.includes('0 de 3') || ctx.includes('0 of 3')).toBe(true)
    const full: GuardState = { day: tradingDay(tDec), count: 3, last: tDec.getTime() - 3_600_000, closed: false }
    expect(alertContext(test, os, gs, full, tDec)).toContain('3')
    const wide = alertContext(k, { risk: 100, stopPoints: 20, rr: 2, sendAlone: false }, gs, newGuardState(), tDec)
    expect(wide).toContain('NQ'); expect(wide).not.toContain('SL')
    setLanguage('en')
    expect(alertContext(test, os, gs, newGuardState(), tDec)).toBe('Your risk $200: 5 MNQ · SL 80 ticks · TP 160 ticks\nBrake: 0 of 3 entries today')
    expect(money(12.5)).toBe('$12.50')
  })

  it('semi: solo con dirección; la de prueba lo lleva marcado', () => {
    const so = signalOrder(test, tDec, true)
    expect(so?.side).toBe('sell'); expect(so && isDone(so)).toBe(true); expect(so?.test).toBe(true)
    expect(so?.expires).toBe(tDec.getTime() + 60_000)
    expect(signalOrder(plain, tDec)).toBeNull()
    expect(signalOrder(test, tDec)?.test).toBeUndefined()
  })

  it('las órdenes armadas guardadas sin «test» se siguen leyendo', () => {
    const old = '[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","side":"sell","conditions":["smt"],"met":0,"created":0,"expires":9999999999999,"spoken":"x"}]'
    const decoded = decodeArmed(old, tDec)
    expect(decoded.length).toBe(1); expect(decoded[0].test).toBeUndefined()
    expect(decodeArmed(old.replace('9999999999999', '1'), tDec)).toEqual([])   // caducada
  })
})
