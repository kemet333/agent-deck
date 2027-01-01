import { afterEach, describe, expect, it, vi } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import { defaultVoicePrefs, testKey } from '../src/core/voice'

// Todo con un fetch falso: ni OpenAI, ni internet, ni una clave real.
const KEY = 'sk-de-prueba-000000000000000000'
const prefs = { ...defaultVoicePrefs, transcriptionModel: 'modelo-voz', textModel: 'modelo-texto' }

type Answer = 'offline' | { status: number; code?: string; type?: string }
/** Contesta en orden; el mensaje de error repite la clave, para comprobar que no llega a la persona. */
function fake(...answers: Answer[]) {
  return vi.fn(async (_url: string | URL | Request, _init?: RequestInit): Promise<Response> => {
    const a = answers.shift()
    if (!a || a === 'offline') throw new TypeError(`fetch failed ${KEY}`)
    return new Response(JSON.stringify({ error: { code: a.code, type: a.type, message: `Incorrect API key: ${KEY}` } }), { status: a.status })
  })
}

const good: Answer = { status: 200 }
const cases: [string, Answer[], string][] = [
  ['sin conexión', ['offline'], "Couldn't reach OpenAI"],
  ['sin conexión en la segunda llamada', [good, 'offline'], "Couldn't reach OpenAI"],
  ['clave incorrecta', [{ status: 401 }], 'the key is wrong'],
  ['clave incorrecta en la segunda llamada', [good, { status: 401 }], 'the key is wrong'],
  ['sin acceso al modelo de transcripción (403)', [{ status: 403 }], 'no access to modelo-voz'],
  ['sin acceso al modelo de transcripción (404)', [{ status: 404 }], 'no access to modelo-voz'],
  ['sin saldo, en error.code', [good, { status: 429, code: 'insufficient_quota' }], 'has no credit'],
  ['sin saldo, en error.type', [good, { status: 429, type: 'insufficient_quota' }], 'has no credit'],
  ['demasiadas peticiones', [good, { status: 429, code: 'rate_limit_exceeded' }], 'rate limit'],
  ['sin acceso al modelo de texto (400)', [good, { status: 400 }], 'not for modelo-texto'],
  ['sin acceso al modelo de texto (403)', [good, { status: 403 }], 'not for modelo-texto'],
  ['sin acceso al modelo de texto (404)', [good, { status: 404 }], 'not for modelo-texto'],
  ['otro error', [good, { status: 500 }], 'error 500'],
  ['otro error en la primera llamada', [{ status: 503 }], 'error 503'],
]

afterEach(() => setLanguage('en'))

describe('probar la clave', () => {
  it.each(cases)('%s', async (_name, answers, expected) => {
    const r = await testKey(KEY, prefs, fake(...answers))
    expect(r.ok).toBe(false)
    expect(r.message).toContain(expected)
    expect(r.message).not.toContain(KEY)
  })

  it('funciona: mira el modelo de transcripción y hace una llamada mínima al de texto', async () => {
    const f = fake(good, good)
    const r = await testKey(KEY, prefs, f)
    expect(r).toEqual({ ok: true, message: '✓ Key works, with credit, for modelo-voz and modelo-texto.' })
    expect(r.message).not.toContain(KEY)
    expect(f.mock.calls.map(c => c[0])).toEqual(['https://api.openai.com/v1/models/modelo-voz', 'https://api.openai.com/v1/responses'])
    expect(JSON.parse(String(f.mock.calls[1][1]?.body))).toEqual({ model: 'modelo-texto', input: 'ok', max_output_tokens: 16, store: false })
  })

  it('en español', async () => {
    setLanguage('es')
    expect((await testKey(KEY, prefs, fake(good, good))).message).toContain('✓ La clave funciona, con saldo')
    expect((await testKey(KEY, prefs, fake({ status: 401 }))).message).toContain('la clave no es correcta')
  })

  it('con 401 en la primera llamada no se hace la segunda', async () => {
    const f = fake({ status: 401 }, good)
    await testKey(KEY, prefs, f)
    expect(f).toHaveBeenCalledTimes(1)
  })

  it('el mensaje nunca contiene la clave', async () => {
    for (const [, answers] of cases) expect((await testKey(KEY, prefs, fake(...answers))).message).not.toContain(KEY)
  })
})
