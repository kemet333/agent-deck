import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { parseKeys } from '../src/core/keys'

// Todo con dobles: ni Electron ni DPAPI, y cada prueba con su carpeta temporal.
const data = vi.hoisted(() => ({ dir: '' }))
vi.mock('electron', () => ({
  app: { getPath: () => data.dir, getLocale: () => 'es-ES' },
  safeStorage: {
    isEncryptionAvailable: () => true,
    encryptString: (s: string) => Buffer.from('cifrado:' + s),
    decryptString: (b: Buffer) => b.toString().replace('cifrado:', ''),
  },
}))

let store: typeof import('../src/main/store')

const at = (n: string) => path.join(data.dir, n)
const read = (n: string) => fs.readFileSync(at(n), 'utf8')
const failure = (code: string) => Object.assign(new Error(`${code}: ${data.dir}`), { code })
const myKeys = () => parseKeys(JSON.stringify([{ label: 'mía', text: 'sigue' }]))
const labels = (keys: { label: string }[]) => keys.map(k => k.label)
const blockRename = (code = 'EPERM') => vi.spyOn(fs, 'renameSync').mockImplementation(() => { throw failure(code) })

beforeEach(async () => {
  data.dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agentbar-store-'))
  vi.resetModules() // los ajustes se quedan en memoria: cada prueba empieza de cero
  store = await import('../src/main/store')
})
afterEach(() => {
  vi.restoreAllMocks()
  fs.rmSync(data.dir, { recursive: true, force: true })
})

describe('guardar', () => {
  it('normal: ajustes, teclas y clave quedan en disco y sin temporales', () => {
    store.setSettings({ barX: 12 })
    expect(store.saveKeys(myKeys())).toBe(true)
    expect(store.writeSecret('openai', 'sk-de-prueba')).toBe(true)
    expect(JSON.parse(read('settings.json')).barX).toBe(12)
    expect(labels(store.loadKeys())).toEqual(['mía'])
    expect(store.readSecret('openai')).toBe('sk-de-prueba')
    expect(fs.readdirSync(data.dir).sort()).toEqual(['keys.json', 'openai.key', 'settings.json'])
  })

  it.each(['EPERM', 'EACCES', 'EBUSY'])('%s una vez y luego bien: reintenta y guarda', code => {
    const rename = vi.spyOn(fs, 'renameSync').mockImplementationOnce(() => { throw failure(code) })
    expect(store.saveKeys(myKeys())).toBe(true)
    expect(rename).toHaveBeenCalledTimes(2)
    expect(labels(store.loadKeys())).toEqual(['mía'])
    expect(fs.existsSync(at('keys.json.tmp'))).toBe(false)
  })

  it('ajustes sin poder escribir: no lanza, conserva el cambio y avisa sin datos del usuario', () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const rename = blockRename()
    expect(store.setSettings({ barX: 34 }).barX).toBe(34)
    expect(store.getSettings().barX).toBe(34)
    expect(rename).toHaveBeenCalledTimes(4) // el intento y 3 reintentos
    expect(warn).toHaveBeenCalledExactlyOnceWith('settings not saved', 'EPERM')
    expect(fs.readdirSync(data.dir)).toEqual([])
  })

  it('teclas sin poder escribir: false y el archivo de antes sigue igual', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    store.saveKeys(myKeys())
    const before = read('keys.json')
    blockRename('EBUSY')
    expect(store.saveKeys(parseKeys(null))).toBe(false)
    expect(read('keys.json')).toBe(before)
    expect(fs.existsSync(at('keys.json.tmp'))).toBe(false)
  })

  it('clave sin poder escribir: false y sin temporal', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    blockRename('EACCES')
    expect(store.writeSecret('kemet', 'clave-de-prueba')).toBe(false)
    expect(fs.readdirSync(data.dir)).toEqual([])
  })

  it('otro error (disco lleno): no reintenta', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    const rename = blockRename('ENOSPC')
    expect(store.saveKeys(myKeys())).toBe(false)
    expect(rename).toHaveBeenCalledTimes(1)
  })
})

describe('leer las teclas', () => {
  it.each([['no es JSON', '[{"label": "mía",\r\n'], ['no es una lista', '{"label": "mía"}'], ['está vacío', '']])('el archivo %s: copia idéntica y las de fábrica', (_caso, broken) => {
    fs.writeFileSync(at('keys.json'), broken)
    expect(labels(store.loadKeys())).toEqual(labels(parseKeys(null)))
    expect(fs.readFileSync(at('keys.json.bak')).equals(Buffer.from(broken))).toBe(true)
  })

  it('si la copia falla, arranca igual', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    vi.spyOn(fs, 'copyFileSync').mockImplementation(() => { throw failure('EPERM') })
    fs.writeFileSync(at('keys.json'), 'roto')
    expect(labels(store.loadKeys())).toEqual(labels(parseKeys(null)))
  })

  it('sin archivo: las de fábrica y sin copia', () => {
    expect(labels(store.loadKeys())).toEqual(labels(parseKeys(null)))
    expect(fs.existsSync(at('keys.json.bak'))).toBe(false)
  })
})
