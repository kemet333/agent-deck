import { globalShortcut } from 'electron'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { VoiceError, transcribe, transform } from '../src/core/voice'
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
  const hooks = { command: vi.fn(), note: vi.fn(), state: vi.fn(), openVoiceSettings: vi.fn(), copy: vi.fn(), firstKept: vi.fn() }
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
    expect(t.hooks.note).toHaveBeenCalledExactlyOnceWith('The microphone disconnected. No connection with OpenAI.', 5)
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
