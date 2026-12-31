import { globalShortcut } from 'electron'
import { T } from '../core/i18n'
import { NoTextError, VoiceError, type VoicePrefs, isAIApp, toneFor, trailingCommand, transcribe, transform } from '../core/voice'
import { sendText } from './sender'
import { getSettings, readSecret } from './store'
import * as win from './win32'

/**
 * El dictado en Windows: la barra graba (MediaRecorder, en memoria), aquí se transcribe con OpenAI y la clave del
 * usuario y el texto se pega en la ventana que estaba delante al empezar. Si al terminar esa ventana ya no existe, el
 * texto se queda en el portapapeles y se avisa: nunca se escribe en otra app por error. Si falla la transcripción, el
 * audio se queda en memoria para reintentarlo.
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
  /** Ha aparecido o desaparecido la grabación que se puede reintentar. */
  recordingChanged: () => void
}

/** Un audio que no se pudo transcribir, y si se dictaba en un chat de IA (para el estilo). */
interface Recording { audio: Uint8Array; mime: string; aiApp: boolean }

export class Dictation {
  private target: win.Foreground | null = null
  private phase: 'idle' | 'listening' | 'working' = 'idle'
  private startedAt = 0
  /**
   * El audio que se está transcribiendo: «asked» si se pidió parar; «lost» si llegó solo (micrófono desconectado);
   * «retry» si es la grabación guardada.
   */
  private heard: 'asked' | 'lost' | 'retry' | null = null
  /** Lo último dictado, por si no llegó a la ventana. Solo en memoria: ni disco ni registros. */
  private last = ''
  /** La del último fallo de transcripción, nada más. Solo en memoria: ni disco ni registros. */
  private recording: Recording | null = null
  constructor(private hooks: DictationHooks) {}

  get active() { return this.phase !== 'idle' }

  get lastText() { return this.last }

  get hasRecording() { return !!this.recording }

  private setRecording(next: Recording | null) {
    const changed = !this.recording !== !next
    this.recording = next
    if (changed) this.hooks.recordingChanged()
  }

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
    // Un reintento tampoco graba nada que cancelar.
    if (this.phase === 'idle' || this.heard === 'lost' || this.heard === 'retry') return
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
    let saved = false
    try {
      if (audio.byteLength < 2000 || peakDb < -50) {
        if (lost) this.hooks.note(T.s('The microphone disconnected. Nothing was sent.', 'El micrófono se ha desconectado. No se ha enviado nada.'), 5)
        else this.hooks.note(T.s('Nothing heard. Nothing was sent.', 'No se ha oído nada. No se ha enviado nada.'), 3)
        return
      }
      const key = readSecret('openai') ?? ''
      const p = getSettings().voice
      const aiApp = isAIApp(target?.exe ?? '', target?.title ?? '')
      let raw: string
      try { raw = await transcribe(audio, mime, key, p) }
      catch (e) {
        // sin «heard» es que se canceló mientras se transcribía
        if (!(e instanceof NoTextError) && this.heard) { this.setRecording({ audio, mime, aiApp }); saved = true }
        throw e
      }
      const { text, enter } = await this.polish(raw, key, p, aiApp)
      this.keep(text) // antes de pegar: si el pegado no llega a ningún sitio, se puede recuperar
      if (lost) {
        this.hooks.copy(text)
        this.hooks.note(T.s('The microphone disconnected. What was heard is copied, paste it with Ctrl+V.', 'El micrófono se ha desconectado. Lo que se oyó está copiado, pégalo con Ctrl+V.'), 6)
        return
      }
      const ok = target ? await sendText(text, enter, target.hwnd) : false
      if (!ok) {
        this.hooks.copy(text)
        this.hooks.note(T.s("The window you dictated into is gone: the text is copied, paste it with Ctrl+V.", 'La ventana donde dictabas ya no está: el texto está copiado, pégalo con Ctrl+V.'), 6)
      }
    } catch (e) {
      this.hooks.note(this.why(e, saved, lost), saved ? 8 : 5)
    } finally {
      this.phase = 'idle'; this.target = null; this.heard = null; this.hooks.state('idle')
    }
  }

  /**
   * Vuelve a transcribir la grabación guardada, con la clave y los ajustes de ahora. El texto se copia, nunca se pega
   * ni se pulsa Intro: la ventana de entonces puede que ya no sea la que está delante.
   */
  async retry() {
    const rec = this.recording
    if (this.phase !== 'idle' || !rec) return
    this.phase = 'working'; this.heard = 'retry'; this.hooks.state('working')
    try {
      const key = readSecret('openai') ?? ''
      const p = getSettings().voice
      const { text } = await this.polish(await transcribe(rec.audio, rec.mime, key, p), key, p, rec.aiApp)
      this.setRecording(null)
      this.keep(text)
      this.hooks.copy(text)
      this.hooks.note(T.s('Dictation recovered and copied: paste it with Ctrl+V.', 'Dictado recuperado y copiado: pégalo con Ctrl+V.'), 6)
    } catch (e) {
      if (e instanceof NoTextError) this.setRecording(null)
      this.hooks.note(this.why(e, this.hasRecording), this.hasRecording ? 8 : 5)
    } finally {
      this.phase = 'idle'; this.heard = null; this.hooks.state('idle')
    }
  }

  /** De lo transcrito a lo que se entrega (la orden final de enviar y el estilo), igual al dictar y al reintentar. */
  private async polish(raw: string, key: string, p: VoicePrefs, aiApp: boolean): Promise<{ text: string; enter: boolean }> {
    const cmd = trailingCommand(raw)
    let text = cmd.text
    const tone = toneFor(p, text, aiApp)
    try { text = await transform(text, key, p, tone) } catch (e) { if (!(e instanceof VoiceError)) throw e /* se queda la transcripción */ }
    return { text, enter: cmd.enter ?? p.autoEnter }
  }

  /**
   * El aviso de un fallo: si la grabación está guardada, primero eso y dónde se reintenta; después, si pasó, que se
   * desconectó el micrófono, y el motivo. En la barra caben dos líneas y lo que sobre se recorta por el final.
   */
  private why(e: unknown, saved: boolean, lost = false): string {
    return [
      saved ? T.s('Recording saved: retry in Settings → Voice.', 'Grabación guardada: reinténtala en Ajustes → Voz.') : '',
      lost ? T.s('The microphone disconnected.', 'El micrófono se ha desconectado.') : '',
      e instanceof VoiceError ? e.message : T.s('Dictation failed.', 'El dictado ha fallado.'),
    ].filter(Boolean).join(' ')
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
