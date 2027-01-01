import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { enterDelay, sendText, userClipboard } from '../src/main/sender'
import * as win from '../src/main/win32'

// Todo con dobles: ni portapapeles real, ni ventanas, ni teclas.
const board = vi.hoisted(() => ({ text: '' }))
vi.mock('electron', () => ({ clipboard: { readText: () => board.text, writeText: (t: string) => { board.text = t } } }))
vi.mock('../src/main/win32', () => ({
  VK: { RETURN: 0x0d, V: 0x56 },
  chord: (vk: number) => [{ vk, up: false }],
  send: vi.fn(),
  foreground: vi.fn(),
  focus: vi.fn(),
  modifiersDown: () => false,
}))

const MINE = 'lo que tenía copiado'
const LONG = 'a'.repeat(1500)
/** Lo «pulsado», en orden; al pegar, con lo que había en el portapapeles. */
const keys: string[] = []
const front = (hwnd: bigint) => vi.mocked(win.foreground).mockReturnValue({ hwnd, title: '', exe: '', pid: 0 })
const wait = (ms: number) => vi.advanceTimersByTimeAsync(ms)

beforeEach(() => {
  vi.useFakeTimers()
  vi.clearAllMocks()
  keys.length = 0
  board.text = MINE
  front(1n)
  vi.mocked(win.send).mockImplementation(events => { keys.push(events[0].vk === win.VK.V ? `pegar ${board.text}` : 'intro'); return true })
})

afterEach(async () => {
  await vi.runAllTimersAsync()
  vi.useRealTimers()
})

describe('envío', () => {
  it('texto corto: Intro casi al momento', async () => {
    expect(enterDelay('continúa')).toBeLessThan(130)
    const sent = sendText('continúa', true)
    await wait(130)
    expect(keys).toEqual(['pegar continúa', 'intro'])
    await expect(sent).resolves.toBe(true)
  })

  it('texto largo: Intro a los 900 ms, no antes', async () => {
    expect(enterDelay(LONG)).toBe(900)
    const sent = sendText(LONG, true)
    await wait(899)
    expect(keys).toEqual([`pegar ${LONG}`])
    await wait(1)
    expect(keys).toEqual([`pegar ${LONG}`, 'intro'])
    await expect(sent).resolves.toBe(true)
  })

  it('cambia la ventana antes de Intro: se queda pegado, sin Intro', async () => {
    const sent = sendText(LONG, true)
    await wait(100)
    front(2n)
    await wait(800)
    expect(keys).toEqual([`pegar ${LONG}`])
    await expect(sent).resolves.toBe(true)
  })

  it('con ventana de destino: si ya no está delante, sin Intro', async () => {
    const sent = sendText(LONG, true, 1n)
    await wait(100)
    front(2n)
    await wait(900)
    expect(keys).toEqual([`pegar ${LONG}`])
    await expect(sent).resolves.toBe(true)
  })

  it('si no se sabe qué ventana había delante, pulsa Intro', async () => {
    vi.mocked(win.foreground).mockReturnValue(null)
    void sendText('hola', true)
    await wait(130)
    expect(keys).toEqual(['pegar hola', 'intro'])
  })

  it('sin Intro', async () => {
    const sent = sendText('hola', false)
    await wait(900)
    expect(keys).toEqual(['pegar hola'])
    await expect(sent).resolves.toBe(true)
  })
})

describe('portapapeles', () => {
  it('se devuelve 800 ms después de Intro, nunca antes', async () => {
    void sendText(LONG, true)
    await wait(900)
    await wait(799)
    expect(board.text).toBe(LONG)
    await expect(userClipboard()).resolves.toBe(MINE)
    await wait(1)
    expect(board.text).toBe(MINE)
  })

  it('si el usuario copia otra cosa, no se toca', async () => {
    void sendText(LONG, true)
    await wait(100)
    board.text = 'otra cosa'
    await expect(userClipboard()).resolves.toBe('otra cosa')
    await wait(2000)
    expect(board.text).toBe('otra cosa')
  })

  it('dos envíos seguidos: cada uno con su Intro y vuelve lo del usuario', async () => {
    const first = sendText(LONG, true)
    const second = sendText('dos', true)
    await wait(2000)
    expect(keys).toEqual([`pegar ${LONG}`, 'intro', 'pegar dos', 'intro'])
    expect(board.text).toBe(MINE)
    await expect(first).resolves.toBe(true)
    await expect(second).resolves.toBe(true)
  })
})
