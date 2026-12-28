import { afterEach, describe, expect, it } from 'vitest'
import { Check, DoctorInput, checks, report } from '../src/core/doctor'
import { setLanguage } from '../src/core/i18n'

const good: DoctorInput = { version: '1.2.3', windows: '10.0.22631', hasOpenAIKey: true, mic: 'granted', holdKey: 'RightControl', holdListening: true, busyShortcuts: [], update: null }
const run = (patch: Partial<DoctorInput> = {}) => checks({ ...good, ...patch })
const problems = (list: Check[]) => list.filter(c => c.level === 'warn' || c.level === 'fail')
const find = (list: Check[], id: string) => list.find(c => c.id === id)

afterEach(() => setLanguage('en'))

describe('diagnóstico', () => {
  it('todo bien no da problemas', () => {
    expect(run().map(c => c.level)).toEqual(['ok', 'ok', 'ok', 'ok', 'ok'])
  })

  it('sin clave: aviso que lleva a Voz', () => {
    expect(find(run({ hasOpenAIKey: false }), 'key')).toMatchObject({ level: 'warn', pane: 'voice' })
  })

  it('micrófono denegado: fallo que dice dónde activarlo en Windows', () => {
    const c = find(run({ mic: 'denied' }), 'mic')
    expect(c?.level).toBe('fail')
    expect(c?.detail).toContain('Settings → Privacy & security → Microphone')
    setLanguage('es')
    expect(find(run({ mic: 'denied' }), 'mic')?.detail).toContain('Configuración → Privacidad y seguridad → Micrófono')
  })

  it('permiso desconocido: información y nunca fallo', () => {
    for (const mic of ['unknown', 'not-determined'] as const) expect(find(run({ mic }), 'mic')?.level).toBe('info')
  })

  it('tecla apagada a propósito: solo información', () => {
    const list = run({ holdKey: 'off', holdListening: false })
    expect(find(list, 'hold')?.level).toBe('info')
    expect(problems(list)).toEqual([])
  })

  it('tecla encendida sin escucha: fallo que aconseja reiniciar y usar el atajo', () => {
    const c = find(run({ holdKey: 'RightAlt', holdListening: false }), 'hold')
    expect(c).toMatchObject({ level: 'fail', title: "Right Alt isn't listening" })
    expect(c?.detail).toContain('Restart Agent Bar')
    expect(c?.detail).toContain('dictation shortcut')
  })

  it('atajo de dictar ocupado: aviso que lleva a Voz', () => {
    const list = run({ busyShortcuts: ['dictate'] })
    expect(problems(list)).toHaveLength(1)
    expect(problems(list)[0]).toMatchObject({ level: 'warn', pane: 'voice' })
  })

  it('otro atajo ocupado: aviso que lleva a General', () => {
    const list = run({ busyShortcuts: ['3', 'toggleBar'] })
    expect(problems(list)).toHaveLength(1)
    expect(problems(list)[0]).toMatchObject({ level: 'warn', pane: 'general' })
    expect(problems(list)[0]?.detail).toContain('key 3, show or hide the bar')
  })

  it('versión nueva: aviso que lleva a Acerca de', () => {
    expect(find(run({ update: '1.3.0' }), 'update')).toMatchObject({ level: 'warn', pane: 'about', title: 'Version 1.3.0 is available' })
  })

  it('orden: fallos, avisos, información y lo que va bien', () => {
    const list = run({ hasOpenAIKey: false, mic: 'unknown', holdListening: false, update: '1.3.0' })
    expect(list.map(c => c.level)).toEqual(['fail', 'warn', 'warn', 'info', 'ok'])
    expect(list.map(c => c.id)).toEqual(['hold', 'key', 'update', 'mic', 'shortcuts'])
  })

  it('el informe solo contiene los campos permitidos', () => {
    const extra = { key: 'sk-secreta-123456789', email: 'alguien@example.com', license: 'KEMET-abc', path: 'C:\\Users\\alguien', dictated: 'texto dictado' }
    const input = { ...good, ...extra }
    const text = report(input, new Date('2026-01-02T03:04:05Z'))
    expect(text.split('\n')).toEqual([
      'Agent Bar 1.2.3 · Windows 10.0.22631',
      '2026-01-02 03:04 UTC',
      '',
      ...checks(input).map(c => `✓ ${c.title} — ${c.detail}`),
    ])
    for (const value of Object.values(extra)) expect(text).not.toContain(value)
  })
})
