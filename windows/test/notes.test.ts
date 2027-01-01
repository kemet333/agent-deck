import { afterEach, describe, expect, it } from 'vitest'
import { T, setLanguage } from '../src/core/i18n'
import { WriteFailure, noteNeedsNotification, writeFailureNote } from '../src/core/notes'

const copied = 'El texto está copiado, pégalo con Ctrl+V.'

describe('avisos de una tecla que no ha escrito', () => {
  const before = T.es ? 'es' : 'en'
  afterEach(() => setLanguage(before))

  const expected: Record<WriteFailure, { en: string; es: string }> = {
    copied: { en: "Couldn't type in this window. The text is copied: paste it with Ctrl+V.", es: 'No se ha podido escribir en esta ventana. El texto está copiado: pégalo con Ctrl+V.' },
    empty: { en: 'There is nothing copied or selected to type.', es: 'No hay nada copiado o seleccionado que escribir.' },
    error: { en: "The key couldn't type. Try again.", es: 'La tecla no ha podido escribir. Vuelve a intentarlo.' },
  }

  for (const failure of Object.keys(expected) as WriteFailure[]) {
    it(`${failure}: en los dos idiomas y cabe en la barra`, () => {
      for (const lang of ['en', 'es'] as const) {
        setLanguage(lang)
        expect(writeFailureNote(failure)).toBe(expected[failure][lang])
        expect(writeFailureNote(failure).length).toBeLessThanOrEqual(100)
      }
    })
  }
})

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
