// Diagnóstico: lo que hace falta para que Agent Bar funcione y dónde se arregla (como Doctor.swift del Mac). Sin Electron.
import { T } from './i18n'

export type Level = 'ok' | 'info' | 'warn' | 'fail'
export interface Check { id: string; level: Level; title: string; detail: string; pane?: 'voice' | 'general' | 'about' }
export interface DoctorInput {
  version: string
  windows: string
  hasOpenAIKey: boolean
  /** Lo que dice systemPreferences.getMediaAccessStatus('microphone'). */
  mic: 'not-determined' | 'granted' | 'denied' | 'restricted' | 'unknown'
  /** «RightControl», «RightAlt» u «off». */
  holdKey: string
  holdListening: boolean
  /** Como AppState.busyShortcuts: '1'…'9', 'toggleBar', 'dictate', 'board'. */
  busyShortcuts: string[]
  /** La versión nueva disponible. */
  update: string | null
}

export const MARKS: Record<Level, string> = { fail: '✗', warn: '!', info: '·', ok: '✓' }
const RANK: Record<Level, number> = { fail: 0, warn: 1, info: 2, ok: 3 }

const shortcutName = (id: string) => id === 'toggleBar' ? T.s('show or hide the bar', 'mostrar u ocultar la barra')
  : id === 'board' ? T.s('Agents board', 'tablero de agentes') : T.s(`key ${id}`, `tecla ${id}`)

/** Todas las comprobaciones, con lo que hay que arreglar primero (fallos, avisos, información y lo que va bien). */
export function checks(i: DoctorInput): Check[] {
  const out: Check[] = []

  out.push(i.hasOpenAIKey
    ? { id: 'key', level: 'ok', title: T.s('OpenAI key saved', 'Clave de OpenAI guardada'), detail: T.s('«Test key» in Settings → Voice tells you if it works.', '«Probar clave», en Ajustes → Voz, dice si funciona.') }
    : { id: 'key', level: 'warn', title: T.s('No OpenAI key', 'Falta la clave de OpenAI'), detail: T.s('Dictation needs it. Add it in Settings → Voice.', 'El dictado la necesita. Añádela en Ajustes → Voz.'), pane: 'voice' })

  if (i.mic === 'denied' || i.mic === 'restricted') {
    out.push({ id: 'mic', level: 'fail', title: T.s('The microphone is blocked', 'El micrófono está bloqueado'), detail: T.s('In Windows open Settings → Privacy & security → Microphone and turn on microphone access, also for desktop apps.', 'En Windows abre Configuración → Privacidad y seguridad → Micrófono y activa el acceso al micrófono, también para las aplicaciones de escritorio.') })
  } else if (i.mic === 'granted') {
    out.push({ id: 'mic', level: 'ok', title: T.s('Microphone allowed', 'Micrófono permitido'), detail: T.s('Windows lets apps use it.', 'Windows deja que las aplicaciones lo usen.') })
  } else {
    out.push({ id: 'mic', level: 'info', title: T.s('Microphone permission unknown', 'No se sabe el permiso del micrófono'), detail: T.s('If dictation can’t hear you, look in Windows Settings → Privacy & security → Microphone.', 'Si el dictado no te oye, míralo en Configuración de Windows → Privacidad y seguridad → Micrófono.') })
  }

  const key = i.holdKey === 'RightAlt' ? T.s('Right Alt', 'Alt derecho') : T.s('Right Ctrl', 'Ctrl derecho')
  if (i.holdKey === 'off') {
    out.push({ id: 'hold', level: 'info', title: T.s('Hold to talk is off', 'Mantener para hablar está apagado'), detail: T.s('You turned it off. Turn it on in Settings → Voice.', 'Lo has apagado. Se enciende en Ajustes → Voz.'), pane: 'voice' })
  } else if (!i.holdListening) {
    out.push({ id: 'hold', level: 'fail', title: T.s(`${key} isn't listening`, `${key} no escucha`), detail: T.s('Restart Agent Bar. Meanwhile, use the dictation shortcut (Settings → Voice → Start / stop).', 'Reinicia Agent Bar. Mientras, usa el atajo de dictar (Ajustes → Voz → Empezar / parar).') })
  } else {
    out.push({ id: 'hold', level: 'ok', title: T.s(`${key} is listening`, `${key} escucha`), detail: T.s('Hold it, speak and release.', 'Mantenla, habla y suelta.') })
  }

  const general = i.busyShortcuts.filter(id => id !== 'dictate').map(shortcutName).join(', ')
  if (i.busyShortcuts.includes('dictate')) {
    out.push({ id: 'dictate', level: 'warn', title: T.s('The dictation shortcut is taken', 'El atajo de dictar está ocupado'), detail: T.s('Another program already uses it. Pick another one in Settings → Voice.', 'Otro programa ya lo usa. Elige otro en Ajustes → Voz.'), pane: 'voice' })
  }
  if (general) {
    out.push({ id: 'shortcuts', level: 'warn', title: T.s('Some shortcuts are taken', 'Hay atajos ocupados'), detail: T.s(`Another program already uses: ${general}. Change them in Settings → General.`, `Otro programa ya usa: ${general}. Cámbialos en Ajustes → General.`), pane: 'general' })
  }
  if (!i.busyShortcuts.length) {
    out.push({ id: 'shortcuts', level: 'ok', title: T.s('Shortcuts registered', 'Atajos registrados'), detail: T.s('No other program is using them.', 'Ningún otro programa los está usando.') })
  }

  out.push(i.update
    ? { id: 'update', level: 'warn', title: T.s(`Version ${i.update} is available`, `Hay una versión nueva: ${i.update}`), detail: T.s('Update in Settings → About.', 'Actualiza en Ajustes → Acerca de.'), pane: 'about' }
    : { id: 'update', level: 'ok', title: T.s(`Version ${i.version}`, `Versión ${i.version}`), detail: T.s('Agent Bar checks for updates once a day.', 'Agent Bar busca actualizaciones una vez al día.') })

  return out.sort((a, b) => RANK[a.level] - RANK[b.level])
}

/** El texto de «Copiar informe»: solo versión, sistema, fecha y comprobaciones. */
export function report(i: DoctorInput, now: Date): string {
  return [
    `Agent Bar ${i.version} · Windows ${i.windows}`,
    now.toISOString().slice(0, 16).replace('T', ' ') + ' UTC',
    '',
    ...checks(i).map(c => `${MARKS[c.level]} ${c.title} — ${c.detail}`),
  ].join('\n')
}
