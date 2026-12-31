import { app, safeStorage } from 'electron'
import fs from 'node:fs'
import path from 'node:path'
import { DeskKey, parseKeys } from '../core/keys'
import { SavedLicense } from '../core/license'
import { VoicePrefs, defaultVoicePrefs } from '../core/voice'

/** Todo lo de Agent Bar vive en %APPDATA%\Agent Bar: settings.json, keys.json (el mismo formato que en el Mac), license.json. */
export const dir = () => app.getPath('userData')
const file = (n: string) => path.join(dir(), n)

export interface Settings {
  language: 'en' | 'es'
  /** Modificadoras de los atajos de las teclas 1…9 (Ctrl+Alt choca con AltGr: en el teclado español AltGr+2 es @). */
  keyModifier: string
  toggleBar: string
  dictate: string
  board: string
  /** Mantener pulsada para hablar: «RightControl», «RightAlt» u «off». */
  holdKey: string
  collapsed: boolean
  barX: number | null
  barY: number | null
  voice: VoicePrefs
  // trading
  tradeSymbol: string
  tradeRiskInPercent: boolean
  tradeRisk: number
  tradeBalance: number
  tradePercent: number
  tradeStop: number
  tradeRR: number
  guardOn: boolean
  guardMax: number
  guardPause: number
  guardState: unknown
  copilotOn: boolean
  copilotRail: boolean
  copilotRailRight: boolean
  copilotLevelAlerts: boolean
  copilotNewsAlerts: boolean
  copilotBaseURL: string
  tutorialDone: boolean
}

export const defaultSettings = (): Settings => ({
  language: app.getLocale().startsWith('es') ? 'es' : 'en',
  keyModifier: 'Control+Shift', toggleBar: 'Control+Alt+D', dictate: 'Control+Alt+M', board: 'Control+Alt+A', holdKey: 'RightControl',
  collapsed: false, barX: null, barY: null, voice: { ...defaultVoicePrefs },
  tradeSymbol: 'MNQ', tradeRiskInPercent: false, tradeRisk: 200, tradeBalance: 50_000, tradePercent: 0.5, tradeStop: 20, tradeRR: 2,
  guardOn: false, guardMax: 3, guardPause: 5, guardState: null,
  copilotOn: true, copilotRail: true, copilotRailRight: false, copilotLevelAlerts: true, copilotNewsAlerts: true, copilotBaseURL: '',
  tutorialDone: false,
})

function readJSON<T>(n: string): T | null {
  try { return JSON.parse(fs.readFileSync(file(n), 'utf8')) as T } catch { return null }
}
/** Solo el código (EPERM, ENOSPC…): el mensaje de fs lleva la ruta, y la ruta lleva el nombre del usuario. */
const errorCode = (e: unknown) => (e as NodeJS.ErrnoException | null)?.code ?? 'unknown'

/** Un antivirus u otro programa puede tener el archivo cogido un instante: se reintenta el renombrado (100 ms en total). */
const RETRY_MS = [10, 30, 60]
const BUSY = ['EPERM', 'EACCES', 'EBUSY']
const pause = (ms: number) => { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms) }

function writeAtomic(n: string, data: string | Buffer) {
  fs.mkdirSync(dir(), { recursive: true })
  const tmp = file(n + '.tmp')
  try {
    fs.writeFileSync(tmp, data)
    for (let i = 0; ; i++) {
      try { fs.renameSync(tmp, file(n)); return } catch (e) {
        if (i >= RETRY_MS.length || !BUSY.includes(errorCode(e))) throw e
        pause(RETRY_MS[i])
      }
    }
  } catch (e) {
    try { fs.rmSync(tmp, { force: true }) } catch { /* sigue cogido */ }
    throw e
  }
}

let settings: Settings | null = null
export function getSettings(): Settings {
  if (!settings) {
    const saved = readJSON<Partial<Settings>>('settings.json') ?? {}
    const d = defaultSettings()
    settings = { ...d, ...saved, voice: { ...d.voice, ...(saved.voice ?? {}) } }
  }
  return settings
}
export function setSettings(patch: Partial<Settings>): Settings {
  const s = getSettings()
  settings = { ...s, ...patch, voice: { ...s.voice, ...(patch.voice ?? {}) } }
  // se llama desde eventos de ventana: si no se puede escribir, el cambio queda en memoria y va en el siguiente guardado
  try { writeAtomic('settings.json', JSON.stringify(settings, null, 2)) } catch (e) { console.warn('settings not saved', errorCode(e)) }
  return settings
}

export function loadKeys(): DeskKey[] {
  let raw: string | null = null
  try { raw = fs.readFileSync(file('keys.json'), 'utf8') } catch { /* primera vez */ }
  if (raw !== null && !isList(raw)) {
    // se van a usar las de fábrica y el siguiente guardado pisa el archivo: antes, una copia
    try { fs.copyFileSync(file('keys.json'), file('keys.json.bak')) } catch (e) { console.warn('keys backup failed', errorCode(e)) }
  }
  return parseKeys(raw)
}
function isList(json: string) {
  try { return Array.isArray(JSON.parse(json)) } catch { return false }
}
/** false si no se ha podido escribir. */
export function saveKeys(keys: DeskKey[]): boolean {
  try { writeAtomic('keys.json', JSON.stringify(keys, null, 2)); return true } catch (e) { console.warn('keys not saved', errorCode(e)); return false }
}

export function loadLicense(): SavedLicense | null { return readJSON<SavedLicense>('license.json') }
export function saveLicense(s: SavedLicense | null) {
  if (s) writeAtomic('license.json', JSON.stringify(s))
  else try { fs.rmSync(file('license.json')) } catch { /* no estaba */ }
}

/** Claves (OpenAI, Kemet): cifradas con DPAPI de Windows (safeStorage); nunca en settings.json. */
export function readSecret(name: 'openai' | 'kemet'): string | null {
  try {
    const b = fs.readFileSync(file(`${name}.key`))
    return safeStorage.isEncryptionAvailable() ? safeStorage.decryptString(b) : null
  } catch { return null }
}
export function writeSecret(name: 'openai' | 'kemet', value: string | null): boolean {
  if (value === null) { try { fs.rmSync(file(`${name}.key`)) } catch { /* no estaba */ } return true }
  if (!safeStorage.isEncryptionAvailable()) return false
  try { writeAtomic(`${name}.key`, safeStorage.encryptString(value)); return true } catch (e) { console.warn('secret not saved', errorCode(e)); return false }
}
