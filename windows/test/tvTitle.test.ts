// Solo en Windows: el gráfico activo de TradingView sale del título de su ventana.
import { describe, expect, it } from 'vitest'
import { tabFromWindowTitle, isTradingViewTitle, isTradovateTitle } from '../src/core/tvTitle'

describe('tabFromWindowTitle', () => {
  it('la app de escritorio', () => {
    expect(tabFromWindowTitle('MNQZ2026 27,477.50 ▲ +1.39% Unnamed')).toEqual({ symbol: 'MNQZ2026', price: 27477.5 })
  })
  it('la pestaña del navegador', () => {
    expect(tabFromWindowTitle('MNQ1! 21512.25 ▼ −0.4% Indices Triad — TradingView')).toEqual({ symbol: 'MNQ1!', price: 21512.25 })
    expect(tabFromWindowTitle('CME_MINI:ESZ2026 6,012.25 ▲ +0.10% Unnamed — TradingView - Google Chrome')).toEqual({ symbol: 'CME_MINI:ESZ2026', price: 6012.25 })
    expect(tabFromWindowTitle('MNQ1! 21512.25 ▼ −0.4% Indices Triad — TradingView — Mozilla Firefox')).toEqual({ symbol: 'MNQ1!', price: 21512.25 })
    expect(tabFromWindowTitle('(1) MNQZ2026 27,477.50 ▲ +1.39% Unnamed — TradingView')).toEqual({ symbol: 'MNQZ2026', price: 27477.5 })
    expect(tabFromWindowTitle('(12) ES1! 6.012,25 ▲ +0,10% Mi layout')).toEqual({ symbol: 'ES1!', price: 6012.25 })
  })
  it('el porcentaje no es el precio y los miles con espacio', () => {
    expect(tabFromWindowTitle('NQ1! −0.4% 21512.25')?.price).toBe(21512.25)
    expect(tabFromWindowTitle('NQZ2026 27 477,50 ▲ +1,39% Unnamed')?.price).toBe(27477.5)
  })
  it('lo que no es un gráfico de futuros, null', () => {
    for (const t of ['', 'TradingView', 'Google Chrome', 'AAPL 231.50 ▲ +0.4% Unnamed — TradingView', 'Indices Triad',
      'MNQZ2026 ▲ +1.39% Unnamed', 'Tradovate Trader - Google Chrome', 'YouTube - Mozilla Firefox', '(3) Inbox - Gmail']) {
      expect(tabFromWindowTitle(t), t).toBeNull()
    }
  })
})

describe('qué ventana es', () => {
  it('TradingView', () => {
    expect(isTradingViewTitle('MNQ1! 21512.25 ▼ −0.4% Indices Triad — TradingView')).toBe(true)
    expect(isTradingViewTitle('MNQZ2026 27,477.50 ▲ +1.39% Unnamed')).toBe(true)
    expect(isTradingViewTitle('TradingView')).toBe(true)
    expect(isTradingViewTitle('YouTube - Google Chrome')).toBe(false)
    expect(isTradingViewTitle('Notes about MNQ 21500')).toBe(false)
  })
  it('Tradovate', () => {
    expect(isTradovateTitle('Tradovate Trader - Google Chrome')).toBe(true)
    expect(isTradovateTitle('Tradovate')).toBe(true)
    expect(isTradovateTitle('YouTube - Google Chrome')).toBe(false)
  })
})
