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
let restoring: { previous: string; ours: string; timer?: NodeJS.Timeout } | null = null

/** Los envíos van de uno en uno: el siguiente no pega hasta que el anterior ha pulsado su Intro. */
let queue: Promise<unknown> = Promise.resolve()

/** Como en el Mac: un texto largo tarda más en entrar en el chat, así que el Intro espera en proporción (ms). */
export function enterDelay(text: string): number {
  return Math.min(900, 120 + text.length / 1500 * 1000)
}

/**
 * Escribe en la ventana de delante como en el Mac: pega (Ctrl+V), pulsa Intro si toca (`enterDelay`) y devuelve el
 * portapapeles 0,8 s después. `target`: si se da, primero se le devuelve el foco (el dictado vuelve a su chat).
 * Si al ir a pulsar Intro hay otra ventana delante, no se pulsa (el texto ya está pegado: devuelve true).
 */
export async function sendText(text: string, enter: boolean, target?: bigint): Promise<boolean> {
  if (!text) return false
  const turn = queue.then(() => deliver(text, enter, target))
  queue = turn.catch(() => {})
  return turn
}

async function deliver(text: string, enter: boolean, target?: bigint): Promise<boolean> {
  if (target !== undefined) {
    const fg = win.foreground()
    if (fg?.hwnd !== target && !win.focus(target)) return false
    await sleep(60)
  }
  await modifiersUp()
  const previous = await userClipboard()
  clearTimeout(restoring?.timer)
  await clipboard.writeText(text)
  const pending: NonNullable<typeof restoring> = { previous, ours: text }
  restoring = pending
  const front = target ?? win.foreground()?.hwnd
  if (!win.send(win.chord(win.VK.V, { ctrl: true }))) { restoring = null; return false }
  if (enter) {
    await sleep(enterDelay(text))
    if (front === undefined || win.foreground()?.hwnd === front) win.send(win.chord(win.VK.RETURN))
  }
  pending.timer = setTimeout(async () => {
    restoring = null
    if ((await clipboard.readText()) === text) await clipboard.writeText(previous)
  }, 800)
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

/** Lo que el usuario tiene copiado: si aún está nuestro texto, lo de antes; si ha copiado otra cosa, eso. */
export async function userClipboard(): Promise<string> {
  const now = await clipboard.readText()
  return restoring && now === restoring.ours ? restoring.previous : now
}
