import { contextBridge, ipcRenderer } from 'electron'

// Lo único que ven las páginas de la barra, los ajustes y el riel: llamadas con nombre al proceso principal.
const on = (channel: string) => (fn: (...a: any[]) => void) => {
  const l = (_e: unknown, ...a: any[]) => fn(...a)
  ipcRenderer.on(channel, l)
  return () => { ipcRenderer.removeListener(channel, l) }
}

contextBridge.exposeInMainWorld('agentbar', {
  state: () => ipcRenderer.invoke('state'),
  onState: on('state'),
  onPane: on('pane'),
  onVoice: on('voice'),
  onFront: on('front'),
  onRail: on('rail'),
  press: (id: string, hold = false) => ipcRenderer.invoke('key:press', id, hold),
  collapse: () => ipcRenderer.invoke('bar:collapse'),
  barWidth: (w: number) => ipcRenderer.invoke('bar:width', w),
  openSettings: (pane?: string) => ipcRenderer.invoke('open:settings', pane),
  openBoard: () => ipcRenderer.invoke('open:board'),
  openURL: (url: string) => ipcRenderer.invoke('open:url', url),
  checkUpdate: () => ipcRenderer.invoke('update:check'),
  installUpdate: () => ipcRenderer.invoke('update:install'),
  setKeys: (keys: unknown) => ipcRenderer.invoke('keys:set', keys),
  installPack: (id: string, replace = false) => ipcRenderer.invoke('keys:pack', id, replace),
  setSettings: (patch: unknown) => ipcRenderer.invoke('settings:set', patch),
  loginGet: () => ipcRenderer.invoke('login:get'),
  loginSet: (on: boolean) => ipcRenderer.invoke('login:set', on),
  setOpenAIKey: (key: string | null) => ipcRenderer.invoke('voice:key', key),
  testOpenAIKey: () => ipcRenderer.invoke('voice:test'),
  toggleDictation: () => ipcRenderer.invoke('voice:toggle'),
  copyLastDictation: () => ipcRenderer.invoke('voice:copyLast'),
  retryDictation: () => ipcRenderer.invoke('voice:retry'),
  doctor: () => ipcRenderer.invoke('doctor'),
  copyDoctorReport: () => ipcRenderer.invoke('doctor:copy'),
  sendAudio: (audio: Uint8Array, mime: string, peakDb: number) => ipcRenderer.send('voice:audio', audio, mime, peakDb),
  voiceFailed: (reason: string) => ipcRenderer.send('voice:failed', reason),
  activateLicense: (code: string) => ipcRenderer.invoke('license:activate', code),
  deactivateLicense: () => ipcRenderer.invoke('license:deactivate'),
  connectKemet: (key: string) => ipcRenderer.invoke('copilot:connect', key),
  disconnectKemet: () => ipcRenderer.invoke('copilot:disconnect'),
  guardDone: () => ipcRenderer.invoke('guard:done'),
  guardReset: () => ipcRenderer.invoke('guard:reset'),
})
