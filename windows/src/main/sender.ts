import { clipboard } from 'electron'
import { Combo } from '../core/keyText'
import * as win from './win32'

const sleep = (ms: number) => new Promise(r => setTimeout(r, ms))

/** Espera a que se suelten las modificadoras del atajo (Ctrl+Mayús+1 aún abajo convertiría Ctrl+V en otra cosa). */
async function modifiersUp(max = 900) {
  const end = Date.now() + max
  while (win.modifiersDown() && Date.now() < end) await sleep(15)
}

/** El portapapeles de antes, para devolverlo cuando el chat ya ha leído el texto (si nadie ha copiado otra cosa). */
let restoring: { previous: string; ours: string; timer: NodeJS.Timeout } | null = null

/**
 * Escribe en la ventana de delante como en el Mac: pega (Ctrl+V), pulsa Intro a los 0,12 s si toca y devuelve el
 * portapapeles a los 0,8 s. `target`: si se da, primero se le devuelve el foco (el dictado vuelve a su chat).
 */
export async function sendText(text: string, enter: boolean, target?: bigint): Promise<boolean> {
  if (!text) return false
  if (target !== undefined) {
    const fg = win.foreground()
    if (fg?.hwnd !== target && !win.focus(target)) return false
    await sleep(60)
  }
  await modifiersUp()
  const previous = restoring ? restoring.previous : await clipboard.readText()
  if (restoring) { clearTimeout(restoring.timer); restoring = null }
  await clipboard.writeText(text)
  if (!win.send(win.chord(win.VK.V, { ctrl: true }))) return false
  if (enter) { await sleep(120); win.send(win.chord(win.VK.RETURN)) }
  const ours = text
  restoring = { previous, ours, timer: setTimeout(async () => {
    restoring = null
    if ((await clipboard.readText()) === ours) await clipboard.writeText(previous)
  }, 800) }
  return true
}

export async function pressCombo(c: Combo): Promise<boolean> {
  await modifiersUp()
  return win.send(win.chord(c.vk, c))
}

/** Lo seleccionado en la app de delante ({selección}): Ctrl+C y se devuelve el portapapeles. */
export async function selection(): Promise<string> {
  await modifiersUp()
  const before = await clipboard.readText()
  await clipboard.writeText('')
  win.send(win.chord(win.VK.C, { ctrl: true }))
  let got = ''
  for (let i = 0; i < 20 && !got; i++) { await sleep(20); got = await clipboard.readText() }
  await clipboard.writeText(before)
  return got
}

export async function userClipboard(): Promise<string> { return restoring ? restoring.previous : await clipboard.readText() }
