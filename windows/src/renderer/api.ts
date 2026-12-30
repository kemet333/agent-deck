import type { Check } from '../core/doctor'
import type { DeskKey } from '../core/keys'
import type { Settings } from '../main/store'

export interface AppState {
  version: string
  keys: DeskKey[]
  note: string
  voiceState: 'idle' | 'listening' | 'working'
  update: { version: string; url: string; notes: string } | null
  updateStatus: string
  updating: boolean
  settings: Settings
  /** Atajos que no se han podido registrar: '1'…'9', 'toggleBar', 'dictate', 'board'. */
  busyShortcuts: string[]
  /** La tecla de mantener para hablar está escuchando. */
  holdListening: boolean
  hasOpenAIKey: boolean
  /** Hay un dictado que copiar (el texto se queda en el proceso principal). */
  hasLastDictation: boolean
  /** Hay una grabación que no se pudo transcribir (el audio se queda en el proceso principal). */
  hasRecording: boolean
  license: { pro: boolean; email: string; founderUntil: string | null; kind: 'founder' | 'pro' | null }
  copilot: { connected: boolean; problem: string | null; markets: string[]; symbol: string | null; price?: number | null }
  guard: { count: number; closed: boolean; reopens: string } | null
  packs: { id: string; name: string; about: string; installed: boolean }[]
  rules: Record<string, string>
  previews: Record<string, string>
}

type Off = () => void
export interface AgentBarAPI {
  state(): Promise<AppState>
  onState(fn: (s: AppState) => void): Off
  onPane(fn: (p: string) => void): Off
  onVoice(fn: (c: 'start' | 'stop' | 'cancel') => void): Off
  onFront(fn: (f: { exe: string; title: string }) => void): Off
  onRail(fn: (r: any) => void): Off
  press(id: string, hold?: boolean): Promise<void>
  collapse(): Promise<void>
  barWidth(w: number): Promise<void>
  openSettings(pane?: string): Promise<void>
  openBoard(): Promise<void>
  openURL(url: string): Promise<void>
  checkUpdate(): Promise<void>
  installUpdate(): Promise<void>
  setKeys(keys: DeskKey[]): Promise<void>
  installPack(id: string, replace?: boolean): Promise<void>
  setSettings(patch: Partial<Settings>): Promise<Settings>
  loginGet(): Promise<boolean>
  loginSet(on: boolean): Promise<boolean>
  setOpenAIKey(key: string | null): Promise<{ ok: boolean; message: string }>
  testOpenAIKey(): Promise<{ ok: boolean; message: string }>
  toggleDictation(): Promise<void>
  copyLastDictation(): Promise<void>
  retryDictation(): Promise<void>
  doctor(): Promise<Check[]>
  copyDoctorReport(): Promise<void>
  sendAudio(audio: Uint8Array, mime: string, peakDb: number): void
  voiceFailed(reason: string): void
  activateLicense(code: string): Promise<string>
  deactivateLicense(): Promise<void>
  connectKemet(key: string): Promise<string>
  disconnectKemet(): Promise<void>
  guardDone(): Promise<void>
  guardReset(): Promise<void>
}

export const api: AgentBarAPI = (window as any).agentbar
