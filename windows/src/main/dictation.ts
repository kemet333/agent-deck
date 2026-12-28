import { globalShortcut } from 'electron'
import { T } from '../core/i18n'
import { VoiceError, isAIApp, toneFor, trailingCommand, transcribe, transform } from '../core/voice'
import { sendText } from './sender'
import { getSettings, readSecret } from './store'
import * as win from './win32'

/**
 * El dictado en Windows: la barra graba (MediaRecorder, en memoria), aquí se transcribe con OpenAI y la clave del
 * usuario y el texto se pega en la ventana que estaba delante al empezar. Si al terminar esa ventana ya no existe, el
 * texto se queda en el portapapeles y se avisa: nunca se escribe en otra app por error.
 */
export interface DictationHooks {
  /** Manda una orden a la barra: «start» (grabar), «stop» (parar y entregar el audio), «cancel» (tirarlo). */
  command: (c: 'start' | 'stop' | 'cancel') => void
  note: (text: string, seconds?: number) => void
  state: (s: 'idle' | 'listening' | 'working') => void
  openVoiceSettings: () => void
  copy: (text: string) => void
  /** Ya hay un dictado que recuperar: solo se llama la primera vez. */
  firstKept: () => void
}

export class Dictation {
  private target: win.Foreground | null = null
  private phase: 'idle' | 'listening' | 'working' = 'idle'
  private startedAt = 0
  /** El audio que se está transcribiendo: «asked» si se pidió parar; «lost» si llegó solo (micrófono desconectado). */
  private heard: 'asked' | 'lost' | null = null
  /** Lo último dictado, por si no llegó a la ventana. Solo en memoria: ni disco ni registros. */
  private last = ''
  constructor(private hooks: DictationHooks) {}

  get active() { return this.phase !== 'idle' }

  get lastText() { return this.last }

  private keep(text: string) {
    if (!text) return
    const first = !this.last
    this.last = text
    if (first) this.hooks.firstKept()
  }

  start(): boolean {
    if (this.phase !== 'idle') return false
    if (!readSecret('openai')) {
      this.hooks.note(T.s('Add your OpenAI key in Settings → Voice to dictate.', 'Añade tu clave de OpenAI en Ajustes → Voz para dictar.'), 5)
      this.hooks.openVoiceSettings()
      return false
    }
    this.target = win.foreground()
    this.phase = 'listening'; this.startedAt = Date.now()
    this.hooks.state('listening')
    this.hooks.command('start')
    try { globalShortcut.register('Escape', () => this.cancel()) } catch { /* otra app la tiene */ }
    return true
  }

  toggle() { if (this.phase === 'listening') this.stop(); else if (this.phase === 'idle') this.start() }

  stop() {
    if (this.phase !== 'listening') return
    this.releaseEscape()
    this.phase = 'working'; this.hooks.state('working')
    this.hooks.command('stop')
  }

  cancel() {
    // Con el micrófono perdido ya no se graba: soltar la tecla (o usarla en un atajo) no tira lo que se oyó.
    if (this.phase === 'idle' || this.heard === 'lost') return
    this.releaseEscape()
    this.hooks.command('cancel')
    this.phase = 'idle'; this.target = null; this.heard = null
    this.hooks.state('idle')
  }

  /** Lo que tarda desde que empezó, para descartar los toques cortos de la tecla de hablar. */
  heldFor() { return Date.now() - this.startedAt }

  private releaseEscape() { try { globalShortcut.unregister('Escape') } catch { /* nada */ } }

  /** El audio que manda la barra al parar, o ella sola si se pierde el micrófono. */
  async deliver(audio: Uint8Array, mime: string, peakDb: number) {
    if (this.phase === 'idle' || this.heard) return
    // Sin haber pedido parar: el texto puede estar cortado y la tecla seguir abajo, así que no se pega, se copia.
    const lost = this.phase === 'listening'
    this.heard = lost ? 'lost' : 'asked'
    if (lost) { this.releaseEscape(); this.phase = 'working'; this.hooks.state('working') }
    const target = this.target
    try {
      if (audio.byteLength < 2000 || peakDb < -50) {
        if (lost) this.hooks.note(T.s('The microphone disconnected. Nothing was sent.', 'El micrófono se ha desconectado. No se ha enviado nada.'), 5)
        else this.hooks.note(T.s('Nothing heard. Nothing was sent.', 'No se ha oído nada. No se ha enviado nada.'), 3)
        return
      }
      const key = readSecret('openai') ?? ''
      const p = getSettings().voice
      let text = await transcribe(audio, mime, key, p)
      const cmd = trailingCommand(text); text = cmd.text
      const tone = toneFor(p, text, isAIApp(target?.exe ?? '', target?.title ?? ''))
      try { text = await transform(text, key, p, tone) } catch (e) { if (!(e instanceof VoiceError)) throw e /* se queda la transcripción */ }
      this.keep(text) // antes de pegar: si el pegado no llega a ningún sitio, se puede recuperar
      if (lost) {
        this.hooks.copy(text)
        this.hooks.note(T.s('The microphone disconnected. What was heard is copied, paste it with Ctrl+V.', 'El micrófono se ha desconectado. Lo que se oyó está copiado, pégalo con Ctrl+V.'), 6)
        return
      }
      const enter = cmd.enter ?? p.autoEnter
      const ok = target ? await sendText(text, enter, target.hwnd) : false
      if (!ok) {
        this.hooks.copy(text)
        this.hooks.note(T.s("The window you dictated into is gone: the text is copied, paste it with Ctrl+V.", 'La ventana donde dictabas ya no está: el texto está copiado, pégalo con Ctrl+V.'), 6)
      }
    } catch (e: any) {
      const why = e instanceof VoiceError ? e.message : T.s('Dictation failed.', 'El dictado ha fallado.')
      this.hooks.note(lost ? `${T.s('The microphone disconnected.', 'El micrófono se ha desconectado.')} ${why}` : why, 5)
    } finally {
      this.phase = 'idle'; this.target = null; this.heard = null; this.hooks.state('idle')
    }
  }

  /** La barra no pudo grabar (micrófono sin permiso o sin micrófono). */
  failed(reason: string) {
    this.releaseEscape()
    this.phase = 'idle'; this.target = null; this.hooks.state('idle')
    this.hooks.note(reason === 'denied'
      ? T.s('Windows blocks the microphone: Settings → Privacy & security → Microphone → let desktop apps use it.', 'Windows bloquea el micrófono: Configuración → Privacidad y seguridad → Micrófono → deja que lo usen las aplicaciones de escritorio.')
      : T.s('No microphone found.', 'No se ha encontrado ningún micrófono.'), 7)
  }
}
