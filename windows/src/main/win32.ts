// Lo poco de Win32 que hace falta (por koffi, sin compilar nada): la ventana de delante (título, programa, marco),
// devolverle el foco y pulsar teclas con SendInput. Fuera de Windows todo es un stub inofensivo (pruebas en el Mac).

export interface Rect { x: number; y: number; width: number; height: number }
export interface Foreground { hwnd: bigint; title: string; exe: string; pid: number }

const isWin = process.platform === 'win32'

type Native = {
  GetForegroundWindow: () => unknown
  GetWindowTextW: (h: unknown, buf: Buffer, n: number) => number
  GetWindowThreadProcessId: (h: unknown, pid: Buffer) => number
  OpenProcess: (access: number, inherit: boolean, pid: number) => unknown
  QueryFullProcessImageNameW: (h: unknown, flags: number, buf: Buffer, size: Buffer) => boolean
  CloseHandle: (h: unknown) => boolean
  GetWindowRect: (h: unknown, r: Buffer) => boolean
  SetForegroundWindow: (h: unknown) => boolean
  IsWindow: (h: unknown) => boolean
  IsIconic: (h: unknown) => boolean
  SendInput: (n: number, inputs: Buffer, size: number) => number
  GetAsyncKeyState: (vk: number) => number
  address: (h: unknown) => bigint
}

let native: Native | null = null
function load(): Native | null {
  if (!isWin) return null
  if (native) return native
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  const koffi = require('koffi')
  const user32 = koffi.load('user32.dll'), kernel32 = koffi.load('kernel32.dll')
  const HANDLE = koffi.pointer('HANDLE', koffi.opaque())
  koffi.alias('HWND', HANDLE)
  native = {
    GetForegroundWindow: user32.func('HWND __stdcall GetForegroundWindow()'),
    GetWindowTextW: user32.func('int __stdcall GetWindowTextW(HWND hWnd, void *lpString, int nMaxCount)'),
    GetWindowThreadProcessId: user32.func('uint32_t __stdcall GetWindowThreadProcessId(HWND hWnd, void *lpdwProcessId)'),
    OpenProcess: kernel32.func('HANDLE __stdcall OpenProcess(uint32_t dwDesiredAccess, bool bInheritHandle, uint32_t dwProcessId)'),
    QueryFullProcessImageNameW: kernel32.func('bool __stdcall QueryFullProcessImageNameW(HANDLE hProcess, uint32_t dwFlags, void *lpExeName, void *lpdwSize)'),
    CloseHandle: kernel32.func('bool __stdcall CloseHandle(HANDLE hObject)'),
    GetWindowRect: user32.func('bool __stdcall GetWindowRect(HWND hWnd, void *lpRect)'),
    SetForegroundWindow: user32.func('bool __stdcall SetForegroundWindow(HWND hWnd)'),
    IsWindow: user32.func('bool __stdcall IsWindow(HWND hWnd)'),
    IsIconic: user32.func('bool __stdcall IsIconic(HWND hWnd)'),
    SendInput: user32.func('uint32_t __stdcall SendInput(uint32_t cInputs, void *pInputs, int cbSize)'),
    GetAsyncKeyState: user32.func('int16_t __stdcall GetAsyncKeyState(int vKey)'),
    address: (h: unknown) => (h ? BigInt(koffi.address(h)) : 0n),
  }
  // Para volver a una ventana se guarda el HWND que dio Windows junto a su dirección (map `seen`).
  return native
}

/** ¿Carga user32 por koffi? (la prueba de humo lo comprueba en el instalador de Windows; aquí sí lanza el error). */
export function available(): boolean { native = null; return load() !== null }

/** HWND vivos que hemos visto, por dirección (para devolver el foco a una ventana concreta). */
const seen = new Map<bigint, unknown>()

export function foreground(): Foreground | null {
  const n = load()
  if (!n) return null
  try {
    const h = n.GetForegroundWindow()
    if (!h) return null
    const hwnd = n.address(h)
    seen.set(hwnd, h); if (seen.size > 64) seen.delete(seen.keys().next().value as bigint)
    const buf = Buffer.alloc(1024)
    const len = n.GetWindowTextW(h, buf, 512)
    const title = buf.toString('utf16le', 0, Math.max(0, len) * 2)
    const pidBuf = Buffer.alloc(4)
    n.GetWindowThreadProcessId(h, pidBuf)
    const pid = pidBuf.readUInt32LE(0)
    let exe = ''
    const ph = n.OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid)
    if (ph) {
      const nb = Buffer.alloc(2048), size = Buffer.alloc(4); size.writeUInt32LE(1024, 0)
      if (n.QueryFullProcessImageNameW(ph, 0, nb, size)) exe = nb.toString('utf16le', 0, size.readUInt32LE(0) * 2)
      n.CloseHandle(ph)
    }
    return { hwnd, title, exe, pid }
  } catch { return null }
}

/** El marco de una ventana en píxeles físicos de pantalla (null si ya no existe o está minimizada). */
export function windowRect(hwnd: bigint): Rect | null {
  const n = load(); const h = seen.get(hwnd)
  if (!n || !h) return null
  try {
    if (!n.IsWindow(h) || n.IsIconic(h)) return null
    const r = Buffer.alloc(16)
    if (!n.GetWindowRect(h, r)) return null
    const l = r.readInt32LE(0), t = r.readInt32LE(4), rr = r.readInt32LE(8), b = r.readInt32LE(12)
    return { x: l, y: t, width: rr - l, height: b - t }
  } catch { return null }
}

export function focus(hwnd: bigint): boolean {
  const n = load(); const h = seen.get(hwnd)
  if (!n || !h) return false
  try { return n.IsWindow(h) && n.SetForegroundWindow(h) } catch { return false }
}

// MARK: teclado

export const VK = { BACK: 0x08, TAB: 0x09, RETURN: 0x0d, SHIFT: 0x10, CONTROL: 0x11, MENU: 0x12, ESCAPE: 0x1b, SPACE: 0x20,
  LEFT: 0x25, UP: 0x26, RIGHT: 0x27, DOWN: 0x28, LWIN: 0x5b, RWIN: 0x5c, V: 0x56, C: 0x43, A: 0x41 } as const
const EXTENDED = new Set<number>([VK.LEFT, VK.UP, VK.RIGHT, VK.DOWN])
const INPUT_SIZE = 40 // sizeof(INPUT) en x64

export interface KeyEvent { vk: number; up: boolean }

/** INPUT[] de teclado para SendInput (x64: type@0, wVk@8, wScan@10, dwFlags@12, time@16, dwExtraInfo@24). */
export function packInputs(events: KeyEvent[]): Buffer {
  const b = Buffer.alloc(events.length * INPUT_SIZE)
  events.forEach((e, i) => {
    const o = i * INPUT_SIZE
    b.writeUInt32LE(1 /* INPUT_KEYBOARD */, o)
    b.writeUInt16LE(e.vk, o + 8)
    b.writeUInt32LE((e.up ? 0x2 : 0) | (EXTENDED.has(e.vk) ? 0x1 : 0), o + 12)
  })
  return b
}

/** Pulsa una combinación: baja las modificadoras, la tecla, y lo suelta todo al revés. */
export function chord(vk: number, mods: { ctrl?: boolean; alt?: boolean; shift?: boolean } = {}): KeyEvent[] {
  const m: number[] = []
  if (mods.ctrl) m.push(VK.CONTROL); if (mods.alt) m.push(VK.MENU); if (mods.shift) m.push(VK.SHIFT)
  return [...m.map(vk => ({ vk, up: false })), { vk, up: false }, { vk, up: true }, ...m.reverse().map(vk => ({ vk, up: true }))]
}

export function send(events: KeyEvent[]): boolean {
  const n = load()
  if (!n || !events.length) return false
  try { return n.SendInput(events.length, packInputs(events), INPUT_SIZE) === events.length } catch { return false }
}

/** ¿Sigue pulsada alguna modificadora? (el atajo que lanzó la tecla: Ctrl+Mayús+1 aún abajo). */
export function modifiersDown(): boolean {
  const n = load()
  if (!n) return false
  try { return [VK.CONTROL, VK.MENU, VK.SHIFT, VK.LWIN, VK.RWIN].some(vk => (n.GetAsyncKeyState(vk) & 0x8000) !== 0) } catch { return false }
}
