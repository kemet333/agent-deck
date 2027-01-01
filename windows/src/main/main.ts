import { BrowserWindow, Menu, Notification, Tray, app, clipboard, globalShortcut, ipcMain, nativeImage, screen, session, shell, systemPreferences } from 'electron'
import { spawn } from 'node:child_process'
import os from 'node:os'
import path from 'node:path'
import { T, setLanguage } from '../core/i18n'
import { DoctorInput, checks, report } from '../core/doctor'
import * as KT from '../core/keyText'
import { DeskKey, allows, exeBase, installPack, ruleName, traderPacks } from '../core/keys'
import { activate, founderUntil, isPro, lemonPost, longDay } from '../core/license'
import { noteNeedsNotification, writeFailureNote } from '../core/notes'
import { Shortcut, registerShortcutList } from '../core/shortcuts'
import { testKey, validKey } from '../core/voice'
import { BoardEngine } from './boardEngine'
import { CopilotLive } from './copilotLive'
import { Dictation } from './dictation'
import { installHoldToTalk } from './holdToTalk'
import { pressCombo, selection, sendText, userClipboard } from './sender'
import * as store from './store'
import { TraderGuard } from './traderGuard'
import { INSTALL_ARGS, Release, UpdateError, checkForUpdate, download } from './updater'
import * as win from './win32'

const ROOT = path.join(__dirname, '..')
const asset = (...p: string[]) => path.join(ROOT, ...p)

let bar: BrowserWindow | null = null
let settingsWin: BrowserWindow | null = null
let boardWin: BrowserWindow | null = null
let tray: Tray | null = null
let keys: DeskKey[] = []
let note = ''
let noteTimer: NodeJS.Timeout | null = null
let voiceState: 'idle' | 'listening' | 'working' = 'idle'
let update: Release | null = null
let updateStatus = ''
let updating = false
let board: BoardEngine | null = null
let copilot: CopilotLive | null = null
let guard: TraderGuard
let dictation: Dictation
let busyShortcuts: string[] = []

// MARK: una sola copia, y agentdeck:// (el botón «Activar en Agent Bar» de kemet-capital.com/welcome)

// AGENTBAR_USER_DATA: otra carpeta de datos (pruebas, y para no tocar nada al probar en un Mac)
if (process.env.AGENTBAR_USER_DATA) app.setPath('userData', process.env.AGENTBAR_USER_DATA)
if (!app.requestSingleInstanceLock()) app.quit()
// solo en Windows: en un Mac de desarrollo agentdeck:// es de la Agent Bar de verdad
if (process.platform === 'win32') {
  if (process.defaultApp) app.setAsDefaultProtocolClient('agentdeck', process.execPath, [path.resolve(process.argv[1] ?? '.')])
  else app.setAsDefaultProtocolClient('agentdeck')
}
app.on('second-instance', (_e, argv) => {
  const url = argv.find(a => a.startsWith('agentdeck://'))
  if (url) openURL(url); else showBar()
})

/** `callerNotifies`: quien llama ya muestra su propia notificación de Windows. */
function flashNote(text: string, seconds = 4, callerNotifies = false) {
  note = text
  if (noteTimer) clearTimeout(noteTimer)
  noteTimer = setTimeout(() => { note = ''; pushState() }, seconds * 1000)
  pushState()
  // con la barra plegada el orbe no tiene sitio para el texto: sale también como notificación
  try {
    if (noteNeedsNotification(text, store.getSettings().collapsed, callerNotifies) && Notification.isSupported()) {
      new Notification({ title: 'Agent Bar', body: text, silent: true }).show()
    }
  } catch (e) { console.warn('note notification failed', e) } // el dictado y las teclas siguen
}

function pushState() {
  const s = state()
  for (const w of [bar, settingsWin]) if (w && !w.isDestroyed()) w.webContents.send('state', s)
}

function state() {
  const s = store.getSettings()
  const lic = store.loadLicense()
  return {
    version: app.getVersion(), keys, note, voiceState, busyShortcuts, holdListening: holdToTalk !== null,
    update: update && { version: update.version, url: update.page, notes: update.notes }, updateStatus, updating,
    settings: s,
    hasOpenAIKey: !!store.readSecret('openai'),
    hasLastDictation: !!dictation?.lastText, // el texto no sale del proceso principal
    hasRecording: !!dictation?.hasRecording, // ni el audio: solo si lo hay
    license: { pro: isPro(lic), email: lic?.email ?? '', founderUntil: founderUntil(lic) ? longDay(founderUntil(lic)!) : null, kind: lic ? (lic.instance === 'kemet' ? 'founder' : 'pro') : null },
    copilot: copilot?.status() ?? { connected: false, problem: null, markets: [], symbol: null },
    guard: guard?.summary() ?? null,
    packs: traderPacks().map(p => ({ id: p.id, name: p.name, about: p.about, installed: p.keys.every(k => keys.some(x => x.text === k.text && JSON.stringify(x.apps) === JSON.stringify(k.apps))) })),
    rules: Object.fromEntries(keys.flatMap(k => k.apps).map(r => [r, ruleName(r)])),
    previews: Object.fromEntries(keys.map(k => [k.id, KT.preview(k.text)])),
  }
}

/** Los datos del Diagnóstico (la lógica está en core/doctor.ts). Ni abre el micrófono ni llama a OpenAI. */
function doctorInput(): DoctorInput {
  let mic: DoctorInput['mic'] = 'unknown'
  try { mic = systemPreferences.getMediaAccessStatus('microphone') } catch (e) { console.warn('mic status failed', e) }
  const s = store.getSettings()
  return {
    version: app.getVersion(), windows: os.release(), hasOpenAIKey: !!store.readSecret('openai'), mic,
    holdKey: s.holdKey, holdListening: holdToTalk !== null, busyShortcuts, update: update?.version ?? null,
  }
}

// MARK: ventanas

function webPrefs(preload: string) {
  return { preload: asset('dist', preload), contextIsolation: true, nodeIntegration: false, sandbox: true, spellcheck: false }
}

function barBounds(collapsed: boolean, width = 620) {
  const s = store.getSettings()
  const wa = screen.getPrimaryDisplay().workArea
  const w = collapsed ? 64 : Math.min(width, wa.width - 32), h = collapsed ? 64 : 72
  const x = s.barX ?? Math.round(wa.x + (wa.width - w) / 2)
  const y = s.barY ?? (wa.y + wa.height - h - 18)
  // si la pantalla cambió y quedó fuera, vuelve abajo al centro
  const inside = screen.getAllDisplays().some(d => x >= d.workArea.x - 20 && y >= d.workArea.y - 20 && x + 40 <= d.workArea.x + d.workArea.width && y + 40 <= d.workArea.y + d.workArea.height)
  return inside ? { x, y, width: w, height: h } : { x: Math.round(wa.x + (wa.width - w) / 2), y: wa.y + wa.height - h - 18, width: w, height: h }
}

function createBar() {
  const s = store.getSettings()
  bar = new BrowserWindow({
    ...barBounds(s.collapsed), frame: false, transparent: true, resizable: false, movable: true, minimizable: false, maximizable: false,
    alwaysOnTop: true, skipTaskbar: true, focusable: false, hasShadow: false, show: false, title: 'Agent Bar', backgroundColor: '#00000000',
    webPreferences: webPrefs('preload.js'),
  })
  bar.setAlwaysOnTop(true, 'screen-saver')
  bar.setVisibleOnAllWorkspaces(true)
  bar.loadFile(asset('dist', 'renderer', 'bar.html'))
  bar.once('ready-to-show', () => bar?.showInactive())
  bar.on('moved', () => { if (!bar) return; const b = bar.getBounds(); store.setSettings({ barX: b.x, barY: b.y }) })
  bar.on('closed', () => { bar = null })
}

function showBar() {
  if (!bar) createBar()
  bar?.showInactive()
  if (store.getSettings().collapsed) setCollapsed(false)
}

function setCollapsed(collapsed: boolean) {
  store.setSettings({ collapsed })
  if (bar) {
    const before = bar.getBounds(), next = barBounds(collapsed, before.width)
    // al plegar, el orbe queda donde estaba el centro de la barra
    const cx = before.x + before.width / 2
    bar.setBounds({ ...next, x: Math.round(cx - next.width / 2), y: before.y + before.height - next.height })
  }
  pushState()
}

function toggleBar() {
  if (!bar || !bar.isVisible()) { showBar(); return }
  setCollapsed(!store.getSettings().collapsed)
}

function openSettings(pane = 'keys') {
  if (settingsWin && !settingsWin.isDestroyed()) { settingsWin.show(); settingsWin.focus(); settingsWin.webContents.send('pane', pane); return }
  settingsWin = new BrowserWindow({
    width: 900, height: 680, minWidth: 760, minHeight: 540, title: T.s('Agent Bar Settings', 'Ajustes de Agent Bar'), show: false,
    autoHideMenuBar: true, backgroundMaterial: 'mica', backgroundColor: '#00000000', icon: asset('build', 'icon.png'),
    webPreferences: webPrefs('preload.js'),
  })
  settingsWin.removeMenu()
  settingsWin.loadFile(asset('dist', 'renderer', 'settings.html'), { hash: pane })
  settingsWin.once('ready-to-show', () => settingsWin?.show())
  settingsWin.on('closed', () => { settingsWin = null })
}

function openBoard() {
  if (boardWin && !boardWin.isDestroyed()) { boardWin.show(); boardWin.focus(); return }
  if (!board) {
    board = new BoardEngine({ dataDir: store.dir(), emit: (ev, data) => queueBoard(ev, data), activityFile: () => null })
    board.start()
  }
  boardWin = new BrowserWindow({
    width: 1280, height: 820, minWidth: 820, minHeight: 520, title: T.s('Agents', 'Agentes'), show: false, autoHideMenuBar: true,
    backgroundColor: '#100f0e', icon: asset('build', 'icon.png'), titleBarStyle: 'hidden',
    titleBarOverlay: { color: '#100f0e', symbolColor: '#ece6df', height: 46 },
    webPreferences: webPrefs('boardPreload.js'),
  })
  boardWin.removeMenu()
  boardWin.loadFile(asset('dist', 'board', 'index.html'))
  boardWin.once('ready-to-show', () => boardWin?.show())
  boardWin.on('closed', () => { boardWin = null })
}

let boardBatch: [string, string][] = []
let boardTimer: NodeJS.Timeout | null = null
function queueBoard(ev: string, data: string) {
  boardBatch.push([ev, data])
  if (boardTimer) return
  boardTimer = setTimeout(() => {
    boardTimer = null
    const batch = boardBatch; boardBatch = []
    if (boardWin && !boardWin.isDestroyed()) boardWin.webContents.executeJavaScript(`window.__boardEvents && window.__boardEvents(${JSON.stringify(batch)})`).catch(() => {})
  }, 30)
}

// MARK: las teclas

/** ¿Es una de nuestras ventanas la de delante? Entonces no hay chat al que escribir. */
function isOurs(fg: win.Foreground | null) { return !!fg && (fg.pid === process.pid || exeBase(fg.exe) === exeBase(process.execPath)) }

/** Escribe en la ventana de delante y, si no puede, lo dice en la barra. false: no seguir con la tecla. */
async function typeText(text: string, enter: boolean): Promise<boolean> {
  try {
    if (await sendText(text, enter)) return true
    flashNote(writeFailureNote(text ? 'copied' : 'empty'), 6)
  } catch (e) {
    console.warn('type failed', e)
    flashNote(writeFailureNote('error'), 6)
  }
  return false
}

async function runKey(k: DeskKey, text = k.text) {
  const fg = win.foreground()
  if (process.platform !== 'win32') { flashNote('Windows only'); return }
  if (!fg || isOurs(fg)) { flashNote(T.s('Click in your chat first, then the key.', 'Haz clic antes en tu chat y luego en la tecla.')); return }
  if (!allows(k.apps, fg.exe, fg.title)) {
    flashNote(T.s(`«${k.label}» only works with ${k.apps.map(ruleName).join(', ')} in front.`, `«${k.label}» solo funciona con ${k.apps.map(ruleName).join(', ')} delante.`)); return
  }
  const vars = KT.uses(text)
  const now = new Date()
  const values: Partial<Record<KT.Var, string>> = {
    clipboard: vars.has('clipboard') ? await userClipboard() : '',
    selection: vars.has('selection') ? await selection() : '',
    app: path.basename(fg.exe, '.exe'), file: fg.title,
    date: now.toLocaleDateString(T.es ? 'es-ES' : 'en-US'), time: now.toLocaleTimeString(T.es ? 'es-ES' : 'en-US', { hour: '2-digit', minute: '2-digit' }),
  }
  const steps = KT.steps(KT.fill(text, values))
  if (!steps.length) { flashNote(writeFailureNote('empty'), 6); return }
  for (const [i, st] of steps.entries()) {
    if (st.wait > 0) await new Promise(r => setTimeout(r, st.wait * 1000))
    else if (i > 0) await new Promise(r => setTimeout(r, 500))
    if (st.order) { flashNote(T.s('Orders by risk in the ticket are Mac-only for now: use the risk calculator in Settings → Trading.', 'La orden por riesgo en el ticket es solo del Mac por ahora: usa la calculadora de Ajustes → Trading.'), 6); return }
    if (st.press) {
      const verdict = guard.check(st.press)
      if (!verdict.ok) { flashNote(verdict.message, 6); return }
      await pressCombo(st.press)
      if (verdict.message) flashNote(verdict.message, 4)
      continue
    }
    if (!await typeText(st.text, k.sendEnter)) return
  }
}

function pressHotkey(n: number) {
  const fg = win.foreground()
  const k = keys.find(k => k.hotkey === n && (!fg || allows(k.apps, fg.exe, fg.title))) ?? keys.find(k => k.hotkey === n)
  if (k) void runKey(k)
}

function registerShortcuts() {
  globalShortcut.unregisterAll()
  const s = store.getSettings()
  const list: Shortcut[] = []
  for (let n = 1; n <= 9; n++) if (keys.some(k => k.hotkey === n)) list.push({ id: String(n), accelerator: `${s.keyModifier}+${n}`, run: () => pressHotkey(n) })
  list.push(
    { id: 'toggleBar', accelerator: s.toggleBar, run: toggleBar },
    { id: 'dictate', accelerator: s.dictate, run: () => dictation.toggle() },
    { id: 'board', accelerator: s.board, run: openBoard },
  )
  busyShortcuts = registerShortcutList(list, (acc, run) => globalShortcut.register(acc, run))
  if (busyShortcuts.length) console.warn('shortcut busy', busyShortcuts.join(', '))
}

/** Solo al arrancar: después, el aviso está en la fila de cada atajo en Ajustes. */
function noteBusyShortcuts() {
  if (!busyShortcuts.length) return
  const voice = busyShortcuts.includes('dictate'), general = busyShortcuts.some(id => id !== 'dictate')
  const where = [general && T.s('Settings → General', 'Ajustes → General'), voice && T.s('Settings → Voice', 'Ajustes → Voz')].filter(Boolean).join(T.s(' and ', ' y '))
  flashNote(T.s(`Another program already uses one of your shortcuts: ${where}`, `Otro programa ya usa uno de tus atajos: ${where}`), 6)
}

function setKeys(next: DeskKey[]) {
  keys = next
  const saved = store.saveKeys(keys)
  registerShortcuts()
  pushState()
  if (!saved) flashNote(T.s("Couldn't save your keys. Change them again before closing Agent Bar.", 'No se han podido guardar las teclas. Vuelve a cambiarlas antes de cerrar Agent Bar.'), 8)
}

// MARK: agentdeck://

function openURL(raw: string) {
  let u: URL
  try { u = new URL(raw) } catch { return }
  const q = (n: string) => u.searchParams.get(n) ?? ''
  switch (u.hostname) {
    case 'toggle': toggleBar(); break
    case 'show': showBar(); break
    case 'board': case 'agents': openBoard(); break
    case 'trader': case 'trading': openSettings('trading'); break
    case 'settings': openSettings(q('pane') || 'keys'); break
    case 'dictate': dictation.toggle(); break
    case 'press': { const n = Number(q('n')); if (n >= 1 && n <= 9) pressHotkey(n); break }
    case 'send': if (q('text')) void typeText(q('text'), q('enter') !== '0'); break
    case 'license': if (q('key')) void activateLicense(q('key')).then(() => openSettings('pro')); break
    case 'copilot':
      if (q('key') && copilot) {
        const ok = copilot.connect(q('key'))
        showBar() // antes de la nota: ya desplegada, no hace falta notificación
        flashNote(ok ? T.s('Kemet copilot connected: open TradingView', 'Copiloto de Kemet conectado: abre TradingView') : (copilot.status().problem ?? T.s("That key didn't work", 'Esa clave no ha valido')), 5)
      } else openSettings('trading')
      break
  }
}

async function activateLicense(code: string) {
  const r = await activate(code, os.hostname())
  if (r.keep) store.saveLicense(r.saved)
  flashNote(r.message, 6)
  return r
}

/** Desde la bandeja o desde Ajustes → Voz. */
async function copyLastDictation() {
  const text = dictation.lastText
  if (!text) return
  await clipboard.writeText(text)
  flashNote(T.s('Last dictation copied.', 'Lo último dictado, copiado.'), 3)
}

// MARK: IPC

function ipc() {
  ipcMain.handle('state', () => state())
  ipcMain.handle('key:press', async (e, id: string, hold: boolean) => {
    const k = keys.find(k => k.id === id); if (!k) return
    await runKey(k, hold && k.hold ? k.hold : k.text)
  })
  ipcMain.handle('bar:collapse', () => setCollapsed(!store.getSettings().collapsed))
  ipcMain.handle('bar:width', (_e, w: number) => {
    if (!bar || store.getSettings().collapsed) return
    const b = bar.getBounds(), wa = screen.getDisplayMatching(b).workArea
    const width = Math.max(240, Math.min(Math.round(w), wa.width - 32))
    if (Math.abs(width - b.width) > 1) bar.setBounds({ ...b, x: Math.round(b.x + (b.width - width) / 2), width })
  })
  ipcMain.handle('open:settings', (_e, pane?: string) => openSettings(pane))
  ipcMain.handle('open:board', () => openBoard())
  ipcMain.handle('update:check', () => checkUpdate(false))
  ipcMain.handle('update:install', () => installUpdate())
  ipcMain.handle('open:url', (_e, url: string) => { if (/^https:\/\//.test(url)) void shell.openExternal(url) })
  ipcMain.handle('keys:set', (_e, next: DeskKey[]) => setKeys(next))
  ipcMain.handle('keys:pack', (_e, id: string, replace: boolean) => {
    const p = traderPacks().find(p => p.id === id); if (p) setKeys(installPack(keys, p, replace))
  })
  ipcMain.handle('settings:set', (_e, patch: Partial<store.Settings>) => {
    const before = store.getSettings()
    const s = store.setSettings(patch)
    if (patch.language && patch.language !== before.language) { setLanguage(s.language); buildTray() }
    if (['keyModifier', 'toggleBar', 'dictate', 'board'].some(k => k in patch)) registerShortcuts()
    if ('holdKey' in patch) holdToTalk?.(s.holdKey)
    if (Object.keys(patch).some(k => k.startsWith('copilot'))) copilot?.restart()
    if ('openAtLogin' in (patch as any)) app.setLoginItemSettings({ openAtLogin: !!(patch as any).openAtLogin })
    pushState()
    return s
  })
  ipcMain.handle('login:get', () => app.getLoginItemSettings().openAtLogin)
  ipcMain.handle('login:set', (_e, on: boolean) => { app.setLoginItemSettings({ openAtLogin: on }); return on })
  ipcMain.handle('voice:key', (_e, key: string | null) => {
    if (key !== null && !validKey(key)) return { ok: false, message: T.s("That doesn't look like an OpenAI key (sk-…).", 'Eso no parece una clave de OpenAI (sk-…).') }
    const ok = store.writeSecret('openai', key === null ? null : key.trim())
    pushState()
    return { ok, message: ok ? '' : T.s("Windows couldn't store the key securely.", 'Windows no ha podido guardar la clave de forma segura.') }
  })
  // la clave se lee aquí y no vuelve a la ventana: solo el resultado
  ipcMain.handle('voice:test', () => testKey(store.readSecret('openai') ?? '', store.getSettings().voice))
  ipcMain.handle('voice:toggle', () => dictation.toggle())
  ipcMain.handle('voice:copyLast', () => copyLastDictation())
  ipcMain.handle('voice:retry', () => dictation.retry())
  ipcMain.handle('doctor', () => checks(doctorInput()))
  // se copia aquí: la página de Ajustes no tiene permiso de portapapeles
  ipcMain.handle('doctor:copy', async () => { await clipboard.writeText(report(doctorInput(), new Date())) })
  ipcMain.on('voice:audio', (_e, audio: Uint8Array, mime: string, peakDb: number) => { void dictation.deliver(audio, mime, peakDb) })
  ipcMain.on('voice:failed', (_e, reason: string) => dictation.failed(reason))
  ipcMain.handle('license:activate', async (_e, code: string) => { const r = await activateLicense(code); pushState(); return r.message })
  ipcMain.handle('license:deactivate', async () => {
    const s = store.loadLicense()
    if (s && s.instance !== 'kemet') await lemonPost('deactivate', { license_key: s.key, instance_id: s.instance })
    store.saveLicense(null)
    flashNote(T.s('Pro removed from this computer.', 'Pro quitado de este ordenador.'))
  })
  ipcMain.handle('copilot:connect', (_e, key: string) => { const ok = copilot?.connect(key) ?? false; pushState(); return ok ? '' : (copilot?.status().problem ?? '') })
  ipcMain.handle('copilot:disconnect', () => { copilot?.disconnect(); pushState() })
  ipcMain.handle('guard:done', () => { guard.doneForToday(); pushState() })
  ipcMain.handle('guard:reset', () => { guard.reset(); pushState() })
  ipcMain.handle('board', async (_e, m: { path: string; body: unknown }) => {
    if (!board) throw new Error('No board')
    return board.handle(m.path, m.body ?? {})
  })
}

// MARK: bandeja (la barra de menús de Windows)

function trayImage() {
  const img = nativeImage.createFromPath(asset('build', 'tray.png'))
  return img.isEmpty() ? nativeImage.createFromPath(asset('build', 'icon.png')).resize({ width: 16, height: 16 }) : img
}

function buildTray() {
  if (!tray) { tray = new Tray(trayImage()); tray.setToolTip('Agent Bar'); tray.on('click', () => toggleBar()) }
  const s = store.getSettings()
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: T.s('Settings…', 'Ajustes…'), click: () => openSettings('keys') },
    { label: T.s('Agents board…', 'Tablero de agentes…'), accelerator: s.board, click: openBoard },
    { label: T.s('Trader mode…', 'Modo trader…'), click: () => openSettings('trading') },
    { type: 'separator' },
    { label: T.s('Show or hide the bar', 'Mostrar u ocultar la barra'), accelerator: s.toggleBar, click: toggleBar },
    { label: T.s('Dictate', 'Dictar'), accelerator: s.dictate, click: () => dictation.toggle() },
    { label: T.s('Copy last dictation', 'Copiar lo último dictado'), enabled: !!dictation.lastText, click: () => void copyLastDictation() },
    { label: T.s('Retry the last dictation', 'Reintentar el último dictado'), enabled: dictation.hasRecording, click: () => void dictation.retry() },
    { type: 'separator' },
    ...(update ? [{ label: T.s(`Update to ${update.version}`, `Actualizar a la ${update.version}`), enabled: !updating, click: () => void installUpdate() }, { type: 'separator' as const }] : []),
    { label: T.s('Quit Agent Bar', 'Salir de Agent Bar'), click: () => app.quit() },
  ]))
}

let holdToTalk: ((key: string) => void) | null = null

app.whenReady().then(() => {
  app.setAppUserModelId('com.kemetcapital.agentbar')
  setLanguage(store.getSettings().language)
  keys = store.loadKeys()
  guard = new TraderGuard(() => store.getSettings(), patch => store.setSettings(patch))
  // el micrófono solo para la barra (el dictado); nada más pide permisos
  session.defaultSession.setPermissionRequestHandler((wc, perm, cb) => cb(perm === 'media' && !!bar && wc.id === bar.webContents.id))
  session.defaultSession.setPermissionCheckHandler((wc, perm) => perm === 'media' && !!bar && wc?.id === bar.webContents.id)
  dictation = new Dictation({
    command: c => bar?.webContents.send('voice', c),
    note: flashNote,
    state: s => { voiceState = s; pushState() },
    openVoiceSettings: () => openSettings('voice'),
    copy: t => { void clipboard.writeText(t) },
    firstKept: () => { buildTray(); pushState() },
    recordingChanged: () => { buildTray(); pushState() },
  })
  ipc()
  createBar()
  buildTray()
  registerShortcuts()
  // tras una actualización, espera a que se vaya la nota de «actualizada» para no taparla
  setTimeout(noteBusyShortcuts, process.argv.includes('--updated') ? 7500 : 1500)
  holdToTalk = installHoldToTalk(dictation, store.getSettings().holdKey)
  copilot = new CopilotLive({
    settings: () => store.getSettings(), readKey: () => store.readSecret('kemet'), writeKey: k => store.writeSecret('kemet', k),
    alert: (title, body) => {
      flashNote(`${title} · ${body}`, 8, true)
      if (Notification.isSupported()) new Notification({ title, body, silent: false }).show()
    },
    changed: pushState,
    preload: asset('dist', 'preload.js'), page: asset('dist', 'renderer', 'rail.html'),
  })
  copilot.start()
  // la ventana de delante, para que la barra enseñe solo las teclas que valen ahí (las de TradingView con TradingView…)
  let front = ''
  setInterval(() => {
    const fg = win.foreground()
    if (!fg || isOurs(fg) || !bar) return
    const k = fg.exe + '\n' + fg.title
    if (k !== front) { front = k; bar.webContents.send('front', { exe: fg.exe, title: fg.title }) }
  }, 700)
  const url = process.argv.find(a => a.startsWith('agentdeck://'))
  if (url) setTimeout(() => openURL(url), 800)
  if (!store.getSettings().tutorialDone) { store.setSettings({ tutorialDone: true }); setTimeout(() => openSettings('welcome'), 900) }
  // el instalador de una actualización vuelve a abrir la app con --updated
  if (process.argv.includes('--updated')) setTimeout(() => flashNote(T.s(`Agent Bar is up to date: ${app.getVersion()}`, `Agent Bar actualizada a la ${app.getVersion()}`), 6), 1200)
  setTimeout(() => void checkUpdate(true), 10_000); setInterval(() => void checkUpdate(true), 24 * 3600_000)
  if (process.env.AGENTBAR_SMOKE) void smoke(process.env.AGENTBAR_SMOKE)
})

// MARK: actualizaciones (updater.ts)

/** `quiet`: la comprobación automática, sin mensajes si no hay nada. */
async function checkUpdate(quiet: boolean) {
  if (updating) return
  if (!quiet) { updateStatus = T.s('Checking…', 'Comprobando…'); pushState() }
  const u = await checkForUpdate(app.getVersion())
  const isNew = !!u && u.version !== update?.version
  update = u
  updateStatus = quiet || u ? '' : T.s(`You have the latest version (${app.getVersion()}).`, `Tienes la última versión (${app.getVersion()}).`)
  if (isNew) flashNote(T.s(`Agent Bar ${u!.version} is available: Settings → About`, `Hay una Agent Bar nueva (${u!.version}): Ajustes → Acerca de`), 6)
  buildTray(); pushState()
}

/** Descarga, comprueba e instala encima en silencio; el instalador cierra esta copia y abre la nueva. */
async function installUpdate() {
  const u = update
  if (!u || updating) return
  // solo la app instalada se cambia sola; en desarrollo (o fuera de Windows) se abre la descarga
  if (!app.isPackaged || process.platform !== 'win32') { void shell.openExternal(u.page); return }
  updating = true; updateStatus = T.s(`Downloading ${u.version}…`, `Descargando la ${u.version}…`); buildTray(); pushState()
  const dest = path.join(os.tmpdir(), `AgentBar-Setup-${u.version}-${Date.now()}.exe`)
  try {
    await download(u, dest, T.s, f => { updateStatus = T.s(`Downloading ${u.version}… ${Math.round(f * 100)} %`, `Descargando la ${u.version}… ${Math.round(f * 100)} %`); pushState() })
    updateStatus = T.s('Installing… Agent Bar will reopen in a moment.', 'Instalando… Agent Bar se vuelve a abrir en un momento.'); pushState()
    const child = spawn(dest, INSTALL_ARGS, { detached: true, stdio: 'ignore', windowsHide: true })
    await new Promise<void>((ok, ko) => { child.once('spawn', () => ok()); child.once('error', ko) })
    child.unref()
    setTimeout(() => app.quit(), 400)
  } catch (e) {
    updating = false
    updateStatus = (e instanceof UpdateError ? e.message : T.s("Couldn't start the installer.", 'No se ha podido abrir el instalador.')) + ' ' + T.s('Opening the download instead.', 'Abro la descarga en su lugar.')
    buildTray(); pushState()
    void shell.openExternal(u.exe)
  }
}

/** Prueba de humo (CI y desarrollo): abre cada ventana, guarda capturas en esa carpeta y sale; código 1 si algo falla. */
async function smoke(out: string) {
  const fs = await import('node:fs')
  fs.mkdirSync(out, { recursive: true })
  const errors: string[] = []
  // cada paso queda escrito al momento, y si algo se cuelga, a los 90 s se dice dónde y se sale
  let step = 'start'
  const mark = (s: string) => { step = s; fs.appendFileSync(path.join(out, 'steps.txt'), s + '\n') }
  setTimeout(() => { fs.writeFileSync(path.join(out, 'smoke.txt'), 'TIMEOUT at ' + step + '\n' + errors.join('\n')); app.exit(1) }, 90_000)
  const watch = (w: BrowserWindow | null, name: string) => w?.webContents.on('console-message', (e: any) => { if (e.level === 'error') errors.push(`${name}: ${e.message}`) })
  const shot = async (w: BrowserWindow | null, name: string) => { if (!w) { errors.push(name + ': no window'); return } fs.writeFileSync(path.join(out, name + '.png'), (await w.webContents.capturePage()).toPNG()) }
  const wait = (ms: number) => new Promise(r => setTimeout(r, ms))
  watch(bar, 'bar'); await wait(1500); await shot(bar, 'bar')
  for (const pane of ['welcome', 'keys', 'voice', 'trading', 'pro', 'about']) { openSettings(pane); watch(settingsWin, pane); await wait(1200); await shot(settingsWin, 'settings-' + pane) }
  openBoard(); watch(boardWin, 'board'); await wait(2500); await shot(boardWin, 'board')
  const text = await boardWin?.webContents.executeJavaScript('document.body.innerText.length') ?? 0
  if (!text) errors.push('board: empty page')
  mark('license')
  const r = await activate('KEMET-abc', 'smoke'); if (r.keep) errors.push('license: junk accepted')
  if (process.platform === 'win32') {
    // los módulos nativos dentro del instalador: koffi (Win32) y node-pty (ConPTY)
    mark('koffi')
    try { if (!win.available()) errors.push('koffi: not loaded') } catch (e: any) { errors.push('koffi: ' + e.message) }
    try { void win.foreground() } catch (e: any) { errors.push('foreground: ' + e.message) }
    mark('node-pty')
    try {
      const pty = require('@lydell/node-pty')
      const out = await new Promise<string>(res => { let o = ''; const p = pty.spawn('cmd.exe', ['/c', 'echo pty-ok'], { cols: 80, rows: 10 }); p.onData((d: string) => { o += d }); p.onExit(() => res(o)); setTimeout(() => res(o), 8000) })
      if (!out.includes('pty-ok')) errors.push('node-pty: no output')
    } catch (e: any) { errors.push('node-pty: ' + e.message) }
    mark('uiohook')
    try { require('uiohook-napi') } catch (e: any) { errors.push('uiohook: ' + e.message) }
  }
  mark('done')
  fs.writeFileSync(path.join(out, 'smoke.txt'), errors.length ? errors.join('\n') : 'SMOKE_OK')
  console.log(errors.length ? 'SMOKE_FAIL\n' + errors.join('\n') : 'SMOKE_OK')
  app.exit(errors.length ? 1 : 0)
}

app.on('window-all-closed', () => { /* vive en la bandeja */ })
app.on('will-quit', () => { globalShortcut.unregisterAll(); board?.dispose(); copilot?.stop() })
