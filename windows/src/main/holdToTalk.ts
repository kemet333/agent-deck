import type { Dictation } from './dictation'

/**
 * Mantener pulsada una tecla para hablar (en el Mac, Fn): Ctrl derecho por defecto. Se empieza a grabar al bajar, para
 * no perder el principio; al soltar se envía. Un toque corto (menos de 0,3 s) o usarla para un atajo (Ctrl+C mientras
 * está abajo) tira lo grabado sin enviar nada. La tecla nunca se traga: las demás apps la siguen viendo.
 */
const CODES: Record<string, number> = { RightControl: 3613, RightAlt: 3640 }

/** Devuelve cómo cambiar de tecla, o null si el módulo no carga o no arranca (lo cuenta el Diagnóstico). */
export function installHoldToTalk(dictation: Dictation, initial: string): ((key: string) => void) | null {
  let hook: any = null
  try { hook = require('uiohook-napi').uIOhook } catch { return null }
  let code = CODES[initial] ?? 0
  let down = false, mine = false, spoiled = false
  hook.on('keydown', (e: { keycode: number }) => {
    if (!code) return
    if (e.keycode === code) {
      if (down) return // repetición automática
      down = true; spoiled = false
      mine = dictation.start()
    } else if (down && mine && !spoiled) {
      spoiled = true // un atajo con la tecla de hablar: no es dictado
      dictation.cancel()
    }
  })
  hook.on('keyup', (e: { keycode: number }) => {
    if (!code || e.keycode !== code || !down) return
    down = false
    if (!mine || spoiled) { mine = false; return }
    mine = false
    if (dictation.heldFor() < 300) dictation.cancel(); else dictation.stop()
  })
  try { hook.start() } catch { return null }
  return key => { code = CODES[key] ?? 0 }
}
