// Bienvenida: los cuatro pasos, qué falta para poder hablar y cuáles están hechos. Sin Electron ni React.
import { T } from './i18n'

export interface WelcomeInput {
  hasOpenAIKey: boolean
  /** «RightControl», «RightAlt» u «off». */
  holdKey: string
  /** El atajo de dictar, como «Control+Alt+M». */
  dictate: string
  /** La tecla de mantener para hablar está escuchando (aunque esté en «off»). */
  holdListening: boolean
  /** Otro programa ya usa el atajo de dictar. */
  dictateBusy: boolean
  /** Las modificadoras de las teclas, como «Control+Shift». */
  keyModifier: string
  pro: boolean
}
export interface WelcomeStep { title: string; text: string; pane: 'keys' | 'voice' | 'pro' | 'trading'; done: boolean }

const keysName = (accel: string) => accel.replace('Control', 'Ctrl').replace('Shift', T.s('Shift', 'Mayús'))

const holdWorks = (i: WelcomeInput) => i.holdKey !== 'off' && i.holdListening

function voiceText(i: WelcomeInput): string {
  if (!i.hasOpenAIKey) return T.s('Your OpenAI key is missing. Create it at platform.openai.com → API keys (that account needs credit) and paste it in Voice.',
    'Falta tu clave de OpenAI. Créala en platform.openai.com → API keys (esa cuenta necesita saldo) y pégala en Voz.')
  const saved = T.s('Key saved.', 'Clave guardada.')
  const shortcut = keysName(i.dictate)
  if (!holdWorks(i)) {
    if (i.dictateBusy) return `${saved} ${T.s(`Another program already uses the ${shortcut} shortcut. Pick another one in Voice so you can talk.`, `Otro programa ya usa el atajo ${shortcut}. Elige otro en Voz para poder hablar.`)}`
    return `${saved} ${T.s(`Press ${shortcut}, speak and press it again.`, `Pulsa ${shortcut}, habla y vuelve a pulsarlo.`)}`
  }
  if (i.holdKey === 'RightAlt') return `${saved} ${T.s('Hold Right Alt, speak and release.', 'Mantén Alt derecho, habla y suelta.')}`
  if (i.dictateBusy) return `${saved} ${T.s("Hold Right Ctrl, speak and release. If your keyboard doesn't have that key, pick another one in Voice.", 'Mantén Ctrl derecho, habla y suelta. Si tu teclado no tiene esa tecla, elige otra en Voz.')}`
  return `${saved} ${T.s(`Hold Right Ctrl, speak and release. If your keyboard doesn't have that key, you can use ${shortcut}.`, `Mantén Ctrl derecho, habla y suelta. Si tu teclado no tiene esa tecla, puedes usar ${shortcut}.`)}`
}

export function welcomeSteps(i: WelcomeInput): WelcomeStep[] {
  const mod = keysName(i.keyModifier)
  return [
    { pane: 'keys', done: false, title: T.s('Click in your chat, then a key', 'Haz clic en tu chat y luego en una tecla'),
      text: T.s(`The bar types into the window in front: Claude, ChatGPT, Cursor, a terminal. Keys 1–9 also work with ${mod}+1…9.`, `La barra escribe en la ventana de delante: Claude, ChatGPT, Cursor, una terminal. Las teclas 1–9 también van con ${mod}+1…9.`) },
    { pane: 'voice', done: i.hasOpenAIKey && (holdWorks(i) || !i.dictateBusy), title: T.s('Talk instead of typing', 'Habla en vez de escribir'), text: voiceText(i) },
    { pane: 'pro', done: i.pro, title: T.s('Kemet Automate founders', 'Fundadores de Kemet Automate'),
      text: i.pro ? T.s('Pro is active on this computer.', 'Pro está activo en este ordenador.') : T.s('Paste your KEMET- code from kemet-capital.com/welcome to turn on a year of Pro.', 'Pega tu código KEMET- de kemet-capital.com/welcome para activar un año de Pro.') },
    { pane: 'trading', done: false, title: T.s('Traders', 'Traders'),
      text: T.s('Trader keys for TradingView and Tradovate, the risk calculator, the Brake and the Kemet copilot.', 'Teclas de trader para TradingView y Tradovate, la calculadora por riesgo, el Freno y el copiloto de Kemet.') },
  ]
}
