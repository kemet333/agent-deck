import { describe, expect, it } from 'vitest'
import { noteNeedsNotification } from '../src/core/notes'

const copied = 'El texto está copiado, pégalo con Ctrl+V.'

describe('avisos con la barra plegada', () => {
  it('desplegada: la nota se ve en la barra, sin notificación', () => {
    expect(noteNeedsNotification(copied, false)).toBe(false)
    expect(noteNeedsNotification(copied, false, true)).toBe(false)
  })

  it('plegada: sale como notificación', () => {
    expect(noteNeedsNotification(copied, true)).toBe(true)
  })

  it('vacía: nunca', () => {
    expect(noteNeedsNotification('', true)).toBe(false)
    expect(noteNeedsNotification('   ', true)).toBe(false)
    expect(noteNeedsNotification('', false)).toBe(false)
  })

  it('alerta que ya notifica: no sale dos veces', () => {
    expect(noteNeedsNotification('Kemet · alerta', true, true)).toBe(false)
  })
})
