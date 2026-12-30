import { afterEach, describe, expect, it } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import { WelcomeInput, welcomeSteps } from '../src/core/welcome'

const base: WelcomeInput = { hasOpenAIKey: true, holdKey: 'RightControl', dictate: 'Control+Alt+M', keyModifier: 'Control+Shift', pro: false }
const run = (patch: Partial<WelcomeInput> = {}) => welcomeSteps({ ...base, ...patch })
const voice = (patch: Partial<WelcomeInput> = {}) => run(patch)[1]
const founders = (patch: Partial<WelcomeInput> = {}) => run(patch)[2]

afterEach(() => setLanguage('en'))

describe('bienvenida', () => {
  it('cuatro pasos en orden, con sus destinos; teclas y traders nunca hechos', () => {
    const list = run({ pro: true })
    expect(list.map(s => s.pane)).toEqual(['keys', 'voice', 'pro', 'trading'])
    expect([list[0].done, list[3].done]).toEqual([false, false])
    expect(list[0].text).toContain('Ctrl+Shift+1…9')
  })

  it('sin clave: dice qué falta y dónde crearla, sin marcarlo como hecho', () => {
    const v = voice({ hasOpenAIKey: false })
    expect(v.done).toBe(false)
    expect(v.text).toContain('OpenAI key is missing')
    expect(v.text).toContain('platform.openai.com → API keys')
    expect(v.text).toContain('needs credit')
    expect(v.text).toContain('paste it in Voice')
  })

  it('con clave y Ctrl derecho: hecho, con el atajo de dictar como alternativa', () => {
    const v = voice()
    expect(v.done).toBe(true)
    expect(v.text).toContain('Key saved')
    expect(v.text).toContain('Hold Right Ctrl')
    expect(v.text).toContain('Ctrl+Alt+M')
  })

  it('con clave y Alt derecho: nombra esa tecla', () => {
    const v = voice({ holdKey: 'RightAlt' })
    expect(v.done).toBe(true)
    expect(v.text).toContain('Hold Right Alt')
    expect(v.text).not.toContain('Right Ctrl')
  })

  it('con clave y la tecla apagada: indica el atajo de dictar', () => {
    const v = voice({ holdKey: 'off', dictate: 'Control+Shift+D' })
    expect(v.done).toBe(true)
    expect(v.text).toContain('Press Ctrl+Shift+D')
    expect(v.text).not.toContain('Hold')
  })

  it('fundadores: hecho solo con Pro activo', () => {
    expect(founders({ pro: true }).done).toBe(true)
    expect(founders().done).toBe(false)
    expect(founders().text).toContain('KEMET-')
  })

  it('en español', () => {
    setLanguage('es')
    expect(run()[0].text).toContain('Ctrl+Mayús+1…9')
    expect(voice({ hasOpenAIKey: false }).text).toContain('Falta tu clave de OpenAI')
    expect(voice({ hasOpenAIKey: false }).text).toContain('saldo')
    expect(voice().text).toContain('Clave guardada. Mantén Ctrl derecho')
    expect(voice({ holdKey: 'RightAlt' }).text).toContain('Mantén Alt derecho')
    expect(voice({ holdKey: 'off', dictate: 'Control+Shift+D' }).text).toContain('Pulsa Ctrl+Mayús+D')
    expect(founders().title).toBe('Fundadores de Kemet Automate')
  })
})
