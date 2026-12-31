import { globalShortcut } from 'electron'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import { NoTextError, VoiceError, transcribe, transform } from '../src/core/voice'
import { Dictation } from '../src/main/dictation'
import { sendText } from '../src/main/sender'

// Todo con dobles: ni Electron, ni Windows, ni la clave guardada, ni OpenAI.
vi.mock('electron', () => ({ globalShortcut: { register: vi.fn(), unregister: vi.fn() } }))
vi.mock('../src/main/win32', () => ({ foreground: () => ({ hwnd: 1n, exe: 'notepad.exe', title: 'Notas' }) }))
vi.mock('../src/main/sender', () => ({ sendText: vi.fn() }))
vi.mock('../src/main/store', () => ({
  readSecret: () => 'sk-de-prueba',
  getSettings: () => ({ voice: { tone: 'clean', promptInAIApps: false, autoEnter: true } }),
}))
vi.mock('../src/core/voice', async original => ({ ...(await original<object>()), transcribe: vi.fn(), transform: vi.fn() }))

function setup() {
  const hooks = { command: vi.fn(), note: vi.fn(), state: vi.fn(), openVoiceSettings: vi.fn(), copy: vi.fn(), firstKept: vi.fn(), recordingChanged: vi.fn() }
  return { d: new Dictation(hooks), hooks }
}
const states = (t: ReturnType<typeof setup>) => t.hooks.state.mock.calls.map(c => c[0])
const speech = () => new Uint8Array(4000)

/** La transcripción se queda pendiente hasta que la prueba la resuelve. */
function pending() {
  let resolve!: (text: string) => void
  vi.mocked(transcribe).mockImplementationOnce(() => new Promise<string>(r => { resolve = r }))
  return (text: string) => resolve(text)
}

beforeEach(() => {
  vi.clearAllMocks()
  vi.mocked(transcribe).mockResolvedValue('hola mundo')
  vi.mocked(transform).mockImplementation(async text => text)
  vi.mocked(sendText).mockResolvedValue(true)
})

describe('dictado', () => {
  it('normal: al parar, pega en la ventana de antes', async () => {
    const t = setup()
    t.d.start(); t.d.stop()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(sendText).toHaveBeenCalledExactlyOnceWith('hola mundo', true, 1n)
    expect(t.hooks.copy).not.toHaveBeenCalled()
    expect(t.hooks.note).not.toHaveBeenCalled()
    expect(states(t)).toEqual(['listening', 'working', 'idle'])
  })

  it('micrófono desconectado: copia lo oído sin pegarlo ni pulsar Intro', async () => {
    const t = setup()
    t.d.start()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(globalShortcut.unregister).toHaveBeenCalledWith('Escape')
    expect(t.hooks.copy).toHaveBeenCalledExactlyOnceWith('hola mundo')
    expect(sendText).not.toHaveBeenCalled()
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('The microphone disconnected. What was heard is copied, paste it with Ctrl+V.', 6)
    expect(states(t)).toEqual(['listening', 'working', 'idle'])
  })

  it('micrófono desconectado sin haber oído nada: avisa y no envía nada', async () => {
    const t = setup()
    t.d.start()
    await t.d.deliver(new Uint8Array(), 'audio/webm', -100)
    expect(transcribe).not.toHaveBeenCalled()
    expect(t.hooks.copy).not.toHaveBeenCalled()
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('The microphone disconnected. Nothing was sent.', 5)
    expect(t.d.active).toBe(false)
  })

  it('micrófono desconectado y falla la transcripción: avisa y queda libre', async () => {
    const t = setup()
    vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError('No connection with OpenAI.'))
    t.d.start()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(t.hooks.copy).not.toHaveBeenCalled()
    expect(sendText).not.toHaveBeenCalled()
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Recording saved: retry in Settings → Voice. The microphone disconnected. No connection with OpenAI.', 8)
    expect(t.d.hasRecording).toBe(true)
    expect(states(t)).toEqual(['listening', 'working', 'idle'])
  })

  it('soltar la tecla después de la desconexión no cambia nada', async () => {
    const t = setup(), done = pending()
    t.d.start()
    const p = t.d.deliver(speech(), 'audio/webm', -20)
    t.d.stop(); t.d.cancel()
    expect(t.d.active).toBe(true)
    done('hola mundo'); await p
    t.d.stop(); t.d.cancel()
    expect(t.hooks.command.mock.calls).toEqual([['start']])
    expect(t.hooks.copy).toHaveBeenCalledExactlyOnceWith('hola mundo')
    expect(states(t)).toEqual(['listening', 'working', 'idle'])
  })

  it('tras una desconexión se puede volver a dictar y pegar', async () => {
    const t = setup()
    t.d.start()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(t.d.start()).toBe(true)
    t.d.stop()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(sendText).toHaveBeenCalledExactlyOnceWith('hola mundo', true, 1n)
    expect(t.d.active).toBe(false)
  })

  it('un segundo audio mientras se transcribe se descarta', async () => {
    const t = setup(), done = pending()
    t.d.start(); t.d.stop()
    const p = t.d.deliver(speech(), 'audio/webm', -20)
    await t.d.deliver(new Uint8Array(), 'audio/webm', -100)
    expect(t.hooks.note).not.toHaveBeenCalled()
    expect(t.d.active).toBe(true)
    done('hola mundo'); await p
    expect(sendText).toHaveBeenCalledTimes(1)
  })

  it('el audio que llega sin dictado en marcha se descarta', async () => {
    const t = setup()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(transcribe).not.toHaveBeenCalled()
    expect(t.hooks.state).not.toHaveBeenCalled()
  })
})

describe('lo último dictado', () => {
  async function dictate(t: ReturnType<typeof setup>, audio = speech(), peakDb = -20) {
    t.d.start(); t.d.stop()
    await t.d.deliver(audio, 'audio/webm', peakDb)
  }

  it('se guarda antes de pegar, sin la orden final de enviar', async () => {
    const t = setup()
    let whenPasting = ''
    vi.mocked(transcribe).mockResolvedValueOnce('hola mundo, send it')
    vi.mocked(sendText).mockImplementationOnce(async () => { whenPasting = t.d.lastText; return true })
    await dictate(t)
    expect(whenPasting).toBe('hola mundo')
    expect(t.d.lastText).toBe('hola mundo')
  })

  it('avisa solo con el primero y se queda con el más reciente', async () => {
    const t = setup()
    expect(t.d.lastText).toBe('')
    await dictate(t)
    vi.mocked(transcribe).mockResolvedValueOnce('adiós')
    await dictate(t)
    expect(t.d.lastText).toBe('adiós')
    expect(t.hooks.firstKept).toHaveBeenCalledTimes(1)
  })

  it('se guarda si la ventana ya no está', async () => {
    const t = setup()
    vi.mocked(sendText).mockResolvedValueOnce(false)
    await dictate(t)
    expect(t.d.lastText).toBe('hola mundo')
  })

  it('se guarda si se desconecta el micrófono', async () => {
    const t = setup()
    t.d.start()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(t.d.lastText).toBe('hola mundo')
  })

  it('se guarda si el pegado lanza un error', async () => {
    const t = setup()
    vi.mocked(sendText).mockRejectedValueOnce(new Error('portapapeles ocupado'))
    await dictate(t)
    expect(t.d.lastText).toBe('hola mundo')
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Dictation failed.', 5)
  })

  it('se conserva el anterior tras una cancelación, un silencio o un fallo de transcripción', async () => {
    const t = setup()
    await dictate(t)
    t.d.start(); t.d.cancel()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(t.d.lastText).toBe('hola mundo')
    await dictate(t, speech(), -100)
    expect(t.d.lastText).toBe('hola mundo')
    vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError('No connection with OpenAI.'))
    await dictate(t)
    expect(t.d.lastText).toBe('hola mundo')
  })
})

describe('reintentar la grabación', () => {
  const offline = () => new VoiceError('No connection with OpenAI.')
  const nothing = () => new NoTextError('No speech was recognised. Nothing was inserted.')
  const failedNote = 'Recording saved: retry in Settings → Voice. No connection with OpenAI.'

  async function dictate(t: ReturnType<typeof setup>, audio = speech(), peakDb = -20) {
    t.d.start(); t.d.stop()
    await t.d.deliver(audio, 'audio/webm', peakDb)
  }
  async function fail(t: ReturnType<typeof setup>, audio = speech(), error: Error = offline()) {
    vi.mocked(transcribe).mockRejectedValueOnce(error)
    await dictate(t, audio)
  }

  it('fallo y reintento correcto: copia sin pegar ni pulsar Intro, y borra la grabación', async () => {
    const t = setup(), audio = speech()
    await fail(t, audio)
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith(failedNote, 8)
    expect(t.d.hasRecording).toBe(true)
    t.hooks.note.mockClear(); t.hooks.state.mockClear()
    vi.mocked(transcribe).mockResolvedValueOnce('hola mundo, send it')
    await t.d.retry()
    expect(transcribe).toHaveBeenLastCalledWith(audio, 'audio/webm', 'sk-de-prueba', expect.anything())
    expect(transform).toHaveBeenCalledExactlyOnceWith('hola mundo', 'sk-de-prueba', expect.anything(), 'clean')
    expect(t.hooks.copy).toHaveBeenCalledExactlyOnceWith('hola mundo')
    expect(sendText).not.toHaveBeenCalled()
    expect(t.d.lastText).toBe('hola mundo')
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Dictation recovered and copied: paste it with Ctrl+V.', 6)
    expect(states(t)).toEqual(['working', 'idle'])
    expect(t.d.hasRecording).toBe(false)
    expect(t.hooks.recordingChanged).toHaveBeenCalledTimes(2)
  })

  it('fallo y reintento fallido: se conserva y dice el motivo', async () => {
    const t = setup()
    await fail(t)
    t.hooks.note.mockClear()
    vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError('OpenAI rejected the key.'))
    await t.d.retry()
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Recording saved: retry in Settings → Voice. OpenAI rejected the key.', 8)
    expect(t.hooks.copy).not.toHaveBeenCalled()
    expect(t.d.hasRecording).toBe(true)
    expect(t.d.active).toBe(false)
    await t.d.retry()
    expect(t.hooks.copy).toHaveBeenCalledExactlyOnceWith('hola mundo')
    expect(t.d.hasRecording).toBe(false)
  })

  it('respuesta sin texto: no se guarda', async () => {
    const t = setup()
    await fail(t, speech(), nothing())
    expect(t.d.hasRecording).toBe(false)
    expect(t.hooks.recordingChanged).not.toHaveBeenCalled()
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('No speech was recognised. Nothing was inserted.', 5)
  })

  it('respuesta sin texto al reintentar: se borra', async () => {
    const t = setup()
    await fail(t)
    t.hooks.note.mockClear()
    vi.mocked(transcribe).mockRejectedValueOnce(nothing())
    await t.d.retry()
    expect(t.d.hasRecording).toBe(false)
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('No speech was recognised. Nothing was inserted.', 5)
  })

  it('cancelado o en silencio: no se guarda', async () => {
    const t = setup()
    t.d.start(); t.d.cancel()
    await t.d.deliver(speech(), 'audio/webm', -20)
    await dictate(t, speech(), -100)
    expect(t.d.hasRecording).toBe(false)
    let reject!: (e: Error) => void
    vi.mocked(transcribe).mockImplementationOnce(() => new Promise<string>((_, r) => { reject = r }))
    t.d.start(); t.d.stop()
    const p = t.d.deliver(speech(), 'audio/webm', -20)
    t.d.cancel()
    reject(offline()); await p
    expect(t.d.hasRecording).toBe(false)
  })

  it('un dictado nuevo que sale bien no la borra', async () => {
    const t = setup(), audio = speech()
    await fail(t, audio)
    await dictate(t)
    expect(sendText).toHaveBeenCalledTimes(1)
    expect(t.d.hasRecording).toBe(true)
    await t.d.retry()
    expect(vi.mocked(transcribe).mock.lastCall?.[0]).toBe(audio)
  })

  it('solo se guarda la del último fallo', async () => {
    const t = setup(), second = speech()
    await fail(t)
    await fail(t, second)
    expect(t.hooks.recordingChanged).toHaveBeenCalledTimes(1)
    await t.d.retry()
    expect(vi.mocked(transcribe).mock.lastCall?.[0]).toBe(second)
    expect(t.d.hasRecording).toBe(false)
  })

  it('se ignora mientras se dicta o se transcribe, y sin grabación', async () => {
    const t = setup()
    await t.d.retry()
    expect(transcribe).not.toHaveBeenCalled()
    expect(t.hooks.state).not.toHaveBeenCalled()
    await fail(t)
    vi.mocked(transcribe).mockClear()
    t.d.start()
    await t.d.retry()
    t.d.stop()
    await t.d.retry()
    expect(transcribe).not.toHaveBeenCalled()
    expect(t.hooks.copy).not.toHaveBeenCalled()
  })

  it('mientras se reintenta no empieza otro dictado ni se puede cancelar', async () => {
    const t = setup()
    await fail(t)
    t.hooks.command.mockClear()
    const done = pending()
    const p = t.d.retry()
    expect(t.d.start()).toBe(false)
    t.d.stop(); t.d.cancel(); await t.d.retry()
    await t.d.deliver(speech(), 'audio/webm', -20)
    expect(t.d.active).toBe(true)
    done('hola mundo'); await p
    expect(t.hooks.command).not.toHaveBeenCalled()
    expect(transcribe).toHaveBeenCalledTimes(2)
    expect(t.hooks.copy).toHaveBeenCalledExactlyOnceWith('hola mundo')
    expect(t.d.active).toBe(false)
  })

  it('solo una respuesta con el texto vacío cuenta como «sin texto»', async () => {
    const real = await vi.importActual<typeof import('../src/core/voice')>('../src/core/voice')
    const ask = (body: string) => real.transcribe(speech(), 'audio/webm', 'sk-' + 'a'.repeat(30), real.defaultVoicePrefs,
      (async () => new Response(body, { status: 200 })) as typeof fetch).catch(e => e)
    expect(await ask('{"text":"  "}')).toBeInstanceOf(real.NoTextError)
    const portal = await ask('<html></html>')
    expect(portal).toBeInstanceOf(real.VoiceError)
    expect(portal).not.toBeInstanceOf(real.NoTextError)
    const invalid = "The reply wasn't valid. If your wifi asks you to sign in, do that first."
    expect(portal.message).toBe(invalid)
    const long = await ask(JSON.stringify({ text: 'a'.repeat(100_001) }))
    expect(long).not.toBeInstanceOf(real.NoTextError)
    expect(long.message).toBe(invalid)
  })

  it('en español, al dictar y al reintentar: primero que la grabación está guardada', async () => {
    const t = setup()
    setLanguage('es')
    try {
      vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError('Sin conexión con OpenAI.'))
      t.d.start()
      await t.d.deliver(speech(), 'audio/webm', -20)
      expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Grabación guardada: reinténtala en Ajustes → Voz. El micrófono se ha desconectado. Sin conexión con OpenAI.', 8)
      t.hooks.note.mockClear()
      vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError('Sin conexión con OpenAI.'))
      await t.d.retry()
      expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('Grabación guardada: reinténtala en Ajustes → Voz. Sin conexión con OpenAI.', 8)
    } finally { setLanguage('en') }
  })

  it('en español, el aviso más largo cabe entero en las dos líneas de la barra', async () => {
    const real = await vi.importActual<typeof import('../src/core/voice')>('../src/core/voice')
    const t = setup()
    setLanguage('es')
    try {
      const portal = await real.transcribe(speech(), 'audio/webm', 'sk-' + 'a'.repeat(30), real.defaultVoicePrefs,
        (async () => new Response('<html></html>', { status: 200 })) as typeof fetch).catch(e => e)
      vi.mocked(transcribe).mockRejectedValueOnce(new VoiceError(portal.message))
      t.d.start()
      await t.d.deliver(speech(), 'audio/webm', -20) // sin parar: el micrófono se ha desconectado
      const note: string = t.hooks.note.mock.calls[0][0]
      expect(note).toBe('Grabación guardada: reinténtala en Ajustes → Voz. El micrófono se ha desconectado. La respuesta no es válida. Si tu wifi pide iniciar sesión, hazlo primero.')
      // Dos líneas de 640 px a 13 px.
      expect(note.length).toBeLessThanOrEqual(170)
    } finally { setLanguage('en') }
  })
})
