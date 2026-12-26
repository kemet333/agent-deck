/**
 * Cuándo empieza, para o se cancela una grabación. Abrir el micrófono tarda, y «stop» o «cancel» pueden llegar antes
 * de que esté abierto: ese micrófono se cierra en cuanto llega y no se graba. El micrófono, el grabador y los avisos
 * se pasan desde fuera, así se prueba sin ellos.
 */
export interface RecorderHooks<S> {
  open: () => Promise<S>
  /**
   * Empieza a grabar y devuelve cómo parar. Si falla, lanza tras soltar lo que haya creado (las pistas se cierran aquí).
   * Si la grabación termina sola (se pierde el micrófono), llama a `ended` después de entregar el audio.
   */
  record: (stream: S, ended: () => void) => (discard: boolean) => void
  /** Se ha parado antes de tener micrófono: se entrega el audio vacío. */
  empty: () => void
  failed: (reason: 'denied' | 'missing') => void
}

export function createRecorder<S extends { getTracks(): { stop(): void }[] }>(hooks: RecorderHooks<S>) {
  type Take = { cancelled: boolean; stop?: (discard: boolean) => void }
  let current: Take | null = null // la que se está abriendo o grabando
  let last: Take | null = null // la última que se pidió, aunque ya se haya parado

  const close = (stream: S) => stream.getTracks().forEach(t => t.stop())

  async function start() {
    if (current) return
    const take: Take = { cancelled: false }
    current = last = take
    let stream: S
    try { stream = await hooks.open() }
    catch (e: any) {
      if (current === take) current = null
      // Ni si se canceló ni si ya hay otra pedida: el aviso cortaría el dictado nuevo.
      if (!take.cancelled && last === take) hooks.failed(e?.name === 'NotAllowedError' ? 'denied' : 'missing')
      return
    }
    if (current !== take) { close(stream); return }
    // El aviso solo libera su propia grabación: el de una vieja no toca la que haya ahora.
    try { take.stop = hooks.record(stream, () => { if (current === take) current = null }) }
    catch { current = null; close(stream); hooks.failed('missing') }
  }

  function stop(discard: boolean) {
    const take = current; current = null
    if (discard && last) last.cancelled = true
    if (take?.stop) take.stop(discard)
    else if (!discard) hooks.empty()
  }

  return { start, stop }
}
