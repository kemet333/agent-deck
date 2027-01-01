import { ReactNode, useEffect, useMemo, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { ArrowDown, ArrowUp, BadgeCheck, Bot, Info, Keyboard, Mic, Plus, Settings as Gear, Sparkles, Trash2, TrendingUp } from 'lucide-react'
import { Check, MARKS } from '../core/doctor'
import { setLanguage, T } from '../core/i18n'
import { DeskKey, makeKey, defaults } from '../core/keys'
import * as Tr from '../core/trading'
import { welcomeSteps } from '../core/welcome'
import { AppState, api } from './api'
import { ICONS, KeyIcon } from './icons'
import './settings.css'

type Pane = 'welcome' | 'keys' | 'voice' | 'trading' | 'agents' | 'pro' | 'general' | 'about'

function Section({ title, footer, children }: { title: string; footer?: ReactNode; children: ReactNode }) {
  return <section><h3>{title}</h3><div className="card">{children}</div>{footer && <p className="foot">{footer}</p>}</section>
}
function Row({ title, detail, children }: { title: string; detail?: ReactNode; children?: ReactNode }) {
  return <div className="row"><div className="txt"><b>{title}</b>{detail && <span>{detail}</span>}</div><div className="ctl">{children}</div></div>
}
function Toggle({ on, set }: { on: boolean; set: (v: boolean) => void }) {
  return <button role="switch" aria-checked={on} className={`toggle ${on ? 'on' : ''}`} onClick={() => set(!on)}><i /></button>
}
function Num({ value, set, step = 1, min = 0, width = 90 }: { value: number; set: (v: number) => void; step?: number; min?: number; width?: number }) {
  return <input type="number" style={{ width }} value={value} step={step} min={min} onChange={e => { const v = Number(e.target.value); if (isFinite(v)) set(v) }} />
}

const busyText = () => T.s('Another program already uses this shortcut. Pick another one.', 'Otro programa ya usa este atajo. Elige otro.')

// MARK: bienvenida

function Welcome({ s, go }: { s: AppState; go: (p: Pane) => void }) {
  const { holdKey, dictate, keyModifier } = s.settings
  const steps = welcomeSteps({ hasOpenAIKey: s.hasOpenAIKey, holdKey, dictate, keyModifier, pro: s.license.pro, holdListening: s.holdListening, dictateBusy: s.busyShortcuts.includes('dictate') })
  const language = s.settings.language
  return <>
    <div className="welcomehead">
      <h1>{T.s('Welcome to Agent Bar', 'Bienvenido a Agent Bar')}</h1>
      <div className="langs" role="group" aria-label="Language / Idioma">
        {([['en', 'English'], ['es', 'Español']] as const).map(([id, name]) => <button key={id} lang={id} aria-pressed={language === id} onClick={() => { if (language !== id) void api.setSettings({ language: id }) }}>{name}</button>)}
      </div>
    </div>
    <p className="lead">{T.s('A bar of keys that types what you always type to your AI, and your voice when you would rather talk.', 'Una barra de teclas que escribe lo que siempre le escribes a tu IA, y tu voz cuando prefieres hablar.')}</p>
    <div className="steps">{steps.map((x, i) => <button key={x.pane} className="step" onClick={() => go(x.pane)}><em>{x.done ? '✓' : i + 1}</em><b>{x.title}</b><span>{x.text}</span></button>)}</div>
  </>
}

// MARK: teclas

function Keys({ s }: { s: AppState }) {
  const [sel, setSel] = useState<string | null>(s.keys[0]?.id ?? null)
  const k = s.keys.find(k => k.id === sel) ?? null
  const save = (keys: DeskKey[]) => void api.setKeys(keys)
  const patch = (p: Partial<DeskKey>) => { if (k) save(s.keys.map(x => x.id === k.id ? { ...x, ...p } : x)) }
  const move = (d: number) => {
    if (!k) return
    const i = s.keys.indexOf(k), j = i + d
    if (j < 0 || j >= s.keys.length) return
    const next = [...s.keys]; next.splice(i, 1); next.splice(j, 0, k); save(next)
  }
  const add = () => {
    const used = new Set(s.keys.map(x => x.hotkey))
    const n = [1, 2, 3, 4, 5, 6, 7, 8, 9].find(n => !used.has(n)) ?? null
    const nk = makeKey({ label: T.s('New key', 'Tecla nueva'), text: '', hotkey: n, icon: 'sparkles', group: 'mías' })
    save([...s.keys, nk]); setSel(nk.id)
  }
  const mod = s.settings.keyModifier.replace('Control', 'Ctrl')
  return <>
    <h1>{T.s('Keys', 'Teclas')}</h1>
    <div className="keys">
      <div className="list">
        {s.keys.map(x => <button key={x.id} className={`item ${x.id === sel ? 'sel' : ''}`} onClick={() => setSel(x.id)}>
          <KeyIcon name={x.icon} /><span><b>{x.label}</b><small>{s.previews[x.id] ?? x.text}</small></span>{x.hotkey ? <kbd>{x.hotkey}</kbd> : null}
        </button>)}
        <div className="listbar">
          <button title={T.s('Add a key', 'Añadir una tecla')} onClick={add}><Plus size={15} /></button>
          <button title={T.s('Delete', 'Borrar')} disabled={!k} onClick={() => { if (k) { save(s.keys.filter(x => x.id !== k.id)); setSel(null) } }}><Trash2 size={15} /></button>
          <button title={T.s('Move up', 'Subir')} disabled={!k} onClick={() => move(-1)}><ArrowUp size={15} /></button>
          <button title={T.s('Move down', 'Bajar')} disabled={!k} onClick={() => move(1)}><ArrowDown size={15} /></button>
          <span className="grow" />
          <button className="text" onClick={() => { if (confirm(T.s('Replace all your keys with the original ones?', '¿Cambiar todas tus teclas por las de fábrica?'))) save(defaults()) }}>{T.s('Restore', 'Restaurar')}</button>
        </div>
      </div>
      {k ? <div className="edit">
        <label>{T.s('Name', 'Nombre')}<input value={k.label} maxLength={24} onChange={e => patch({ label: e.target.value })} /></label>
        <label>{T.s('What it types', 'Lo que escribe')}<textarea rows={5} value={k.text} onChange={e => patch({ text: e.target.value })} /></label>
        <p className="hint">{T.s('Variables: {selection} {clipboard} {app} {file} {date} {time}. A line with --- starts the next step; {wait 5} waits; {press shift+b} presses keys instead of typing.',
          'Variables: {selección} {portapapeles} {app} {archivo} {fecha} {hora}. Una línea con --- empieza el siguiente paso; {espera 5} espera; {pulsa mayús+b} pulsa teclas en vez de escribir.')}</p>
        <div className="inline">
          <label>{T.s('Shortcut', 'Atajo')}<select value={k.hotkey ?? 0} onChange={e => { const n = Number(e.target.value) || null; save(s.keys.map(x => x.id === k.id ? { ...x, hotkey: n } : x.hotkey === n ? { ...x, hotkey: null } : x)) }}>
            <option value={0}>{T.s('None', 'Ninguno')}</option>{[1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => <option key={n} value={n}>{mod}+{n}</option>)}</select></label>
          <label>{T.s('Icon', 'Icono')}<select value={k.icon} onChange={e => patch({ icon: e.target.value })}>{Object.keys(ICONS).map(n => <option key={n} value={n}>{n}</option>)}</select></label>
          <label className="check"><Toggle on={k.sendEnter} set={v => patch({ sendEnter: v })} />{T.s('Press Enter after', 'Pulsar Intro después')}</label>
        </div>
        <label>{T.s('When held, it types (optional)', 'Al mantenerla, escribe (opcional)')}<input value={k.hold} onChange={e => patch({ hold: e.target.value })} /></label>
        <label>{T.s('Only with these apps in front (optional, comma separated: tradingview, web:tradovate, Code.exe…)', 'Solo con estas apps delante (opcional, separadas por comas: tradingview, web:tradovate, Code.exe…)')}
          <input value={k.apps.join(', ')} onChange={e => patch({ apps: e.target.value.split(',').map(x => x.trim()).filter(Boolean) })} /></label>
      </div> : <div className="edit empty">{T.s('Pick a key to edit it.', 'Elige una tecla para editarla.')}</div>}
    </div>
  </>
}

// MARK: voz

function Voice({ s }: { s: AppState }) {
  const [key, setKey] = useState(''), [msg, setMsg] = useState('')
  const [testing, setTesting] = useState(false)
  // si se quita la clave mientras se prueba, esa respuesta ya no cuenta
  const run = useRef(0)
  const test = async () => {
    const n = ++run.current
    setTesting(true); setMsg('')
    const r = await api.testOpenAIKey()
    if (n === run.current) { setMsg(r.message); setTesting(false) }
  }
  const remove = () => { run.current++; setTesting(false); setMsg(''); void api.setOpenAIKey(null) }
  const v = s.settings.voice
  const set = (p: Partial<typeof v>) => void api.setSettings({ voice: { ...v, ...p } })
  return <>
    <h1>{T.s('Voice', 'Voz')}</h1>
    <Section title={T.s('Dictation', 'Dictado')} footer={T.s('Audio stays in memory and goes only to OpenAI, with your own key, which is stored encrypted by Windows on this computer. Windows also has its own dictation with Win+H.', 'El audio se queda en memoria y solo va a OpenAI, con tu propia clave, que Windows guarda cifrada en este ordenador. Windows también tiene su dictado con Win+H.')}>
      <Row title={T.s('OpenAI key', 'Clave de OpenAI')} detail={s.hasOpenAIKey ? T.s('Saved on this computer', 'Guardada en este ordenador') : T.s('Needed to dictate', 'Hace falta para dictar')}>
        {s.hasOpenAIKey ? <>
            <button disabled={testing} onClick={() => void test()}>{testing ? T.s('Testing…', 'Probando…') : T.s('Test key', 'Probar clave')}</button>
            <button onClick={remove}>{T.s('Remove', 'Quitar')}</button></>
          : <><input type="password" placeholder="sk-…" value={key} onChange={e => setKey(e.target.value)} style={{ width: 220 }} />
            <button className="primary" onClick={async () => { const r = await api.setOpenAIKey(key); setMsg(r.message); if (r.ok) setKey('') }}>{T.s('Save', 'Guardar')}</button>
            <button onClick={() => void api.openURL('https://platform.openai.com/api-keys')}>{T.s('Create a key', 'Crear una clave')}</button></>}
      </Row>
      {msg && <p className="msg">{msg}</p>}
      <Row title={T.s('Hold to talk', 'Mantener para hablar')} detail={T.s('Hold, speak, release: it types where your cursor was', 'Mantén, habla y suelta: escribe donde estaba el cursor')}>
        <select value={s.settings.holdKey} onChange={e => void api.setSettings({ holdKey: e.target.value })}>
          <option value="RightControl">{T.s('Right Ctrl', 'Ctrl derecho')}</option><option value="RightAlt">{T.s('Right Alt (not AltGr layouts)', 'Alt derecho (no con AltGr)')}</option><option value="off">{T.s('Off', 'Apagado')}</option>
        </select>
      </Row>
      <Row title={T.s('Start / stop', 'Empezar / parar')} detail={s.busyShortcuts.includes('dictate') ? busyText() : T.s('Hands-free; Esc cancels', 'Manos libres; Esc cancela')}><Accel value={s.settings.dictate} set={a => void api.setSettings({ dictate: a })} /></Row>
      <Row title={T.s('Last dictation', 'Lo último dictado')} detail={T.s('Kept only until you quit Agent Bar', 'Se guarda solo hasta cerrar Agent Bar')}>
        <button disabled={!s.hasLastDictation} onClick={() => void api.copyLastDictation()}>{T.s('Copy', 'Copiar')}</button></Row>
      {s.hasRecording && <Row title={T.s('Saved recording', 'Grabación guardada')} detail={T.s('The text is copied, not pasted. The recording is deleted when you quit Agent Bar', 'El texto se copia, no se pega. La grabación se borra al cerrar Agent Bar')}>
        <button disabled={s.voiceState !== 'idle'} onClick={() => void api.retryDictation()}>{T.s('Retry', 'Reintentar')}</button></Row>}
      <Row title={T.s('Press Enter after dictating', 'Pulsar Intro al terminar')} detail={T.s('Say «don\'t send» at the end to skip it once', 'Di «no lo envíes» al final para no enviarlo esa vez')}><Toggle on={v.autoEnter} set={x => set({ autoEnter: x })} /></Row>
      <Row title={T.s('Style', 'Estilo')}><select value={v.tone} onChange={e => set({ tone: e.target.value as any })}>
        {(['clean', 'verbatim', 'formal', 'casual', 'prompt'] as const).map(t => <option key={t} value={t}>{{ clean: T.s('Clean', 'Limpio'), verbatim: T.s('Verbatim', 'Literal'), formal: 'Formal', casual: T.s('Casual', 'Informal'), prompt: T.s('Prompt for an AI', 'Prompt para una IA') }[t]}</option>)}</select></Row>
      <Row title={T.s('Voice → prompt in AI chats', 'Voz → prompt en chats de IA')} detail={T.s('Long dictations in Claude, ChatGPT, Cursor… become a clear prompt', 'Lo largo que dictas en Claude, ChatGPT, Cursor… se convierte en un prompt claro')}><Toggle on={v.promptInAIApps} set={x => set({ promptInAIApps: x })} /></Row>
      <Row title={T.s('Language', 'Idioma')}><select value={v.language} onChange={e => set({ language: e.target.value })}>
        <option value="">{T.s('Automatic', 'Automático')}</option><option value="es">Español</option><option value="en">English</option><option value="pt">Português</option><option value="fr">Français</option><option value="de">Deutsch</option><option value="it">Italiano</option></select></Row>
      <Row title={T.s('Models', 'Modelos')} detail={T.s('Transcription · text', 'Transcripción · texto')}>
        <input value={v.transcriptionModel} onChange={e => set({ transcriptionModel: e.target.value })} style={{ width: 150 }} />
        <input value={v.textModel} onChange={e => set({ textModel: e.target.value })} style={{ width: 110 }} />
      </Row>
    </Section>
  </>
}

function Accel({ value, set }: { value: string; set: (a: string) => void }) {
  const [rec, setRec] = useState(false)
  return <button className="accel" onClick={() => setRec(true)} onBlur={() => setRec(false)} onKeyDown={e => {
    if (!rec) return
    e.preventDefault()
    if (e.key === 'Escape') { setRec(false); return }
    if (['Control', 'Shift', 'Alt', 'Meta'].includes(e.key)) return
    const mods = [e.ctrlKey && 'Control', e.altKey && 'Alt', e.shiftKey && 'Shift'].filter(Boolean)
    if (!mods.length) return
    const k = e.code.startsWith('Key') ? e.code.slice(3) : e.code.startsWith('Digit') ? e.code.slice(5) : e.key.length === 1 ? e.key.toUpperCase() : e.key
    set([...mods, k].join('+')); setRec(false)
  }}>{rec ? T.s('Press the keys…', 'Pulsa las teclas…') : value.replace('Control', 'Ctrl')}</button>
}

// MARK: trading

function Trading({ s }: { s: AppState }) {
  const st = s.settings
  const set = (p: Partial<typeof st>) => void api.setSettings(p)
  const inst = Tr.instruments.find(i => i.symbol === st.tradeSymbol) ?? Tr.instruments[0]
  const risk = st.tradeRiskInPercent ? Tr.riskFromPercent(st.tradePercent, st.tradeBalance) : st.tradeRisk
  const plan = Tr.orderPlan(risk, st.tradeStop, st.tradeRR, inst)
  const [kemet, setKemet] = useState(''), [kmsg, setKmsg] = useState('')
  const c = s.copilot
  const status = c.problem ?? (c.symbol ? T.s(`Gamma for ${c.markets.join(', ') || '—'}; chart ${c.symbol}`, `Gamma de ${c.markets.join(', ') || '—'}; gráfico ${c.symbol}`)
    : c.markets.length ? T.s(`Gamma for ${c.markets.join(', ')}; open TradingView`, `Gamma de ${c.markets.join(', ')}; abre TradingView`) : T.s('Waiting for the first data', 'Esperando los primeros datos'))
  return <>
    <h1>{T.s('Trading', 'Trading')}</h1>
    <Section title={T.s('Kemet copilot', 'Copiloto de Kemet')} footer={T.s('Context, not signals: it never buys or sells. Gamma comes from Kemet Intelligence (delayed option chains) and the price from the title of your TradingView window.', 'Contexto, no señales: nunca compra ni vende. El gamma viene de Kemet Intelligence (cadenas de opciones con retraso) y el precio, del título de tu ventana de TradingView.')}>
      {c.connected ? <>
        <Row title={T.s('Connected to Kemet', 'Conectado a Kemet')} detail={status}><Toggle on={st.copilotOn} set={v => set({ copilotOn: v })} /></Row>
        <Row title={T.s('Gamma rail', 'Riel de gamma')} detail={T.s("Over TradingView's chart while it's in front", 'Sobre el gráfico de TradingView mientras está delante')}>
          <select value={st.copilotRailRight ? 'r' : 'l'} onChange={e => set({ copilotRailRight: e.target.value === 'r' })}><option value="l">{T.s('Left', 'Izquierda')}</option><option value="r">{T.s('Right', 'Derecha')}</option></select>
          <Toggle on={st.copilotRail} set={v => set({ copilotRail: v })} /></Row>
        <Row title={T.s('Level alerts', 'Avisos de niveles')} detail={T.s('Walls, 0DTE and pivot, once per approach', 'Muros, 0DTE y pivote, una vez por acercamiento')}><Toggle on={st.copilotLevelAlerts} set={v => set({ copilotLevelAlerts: v })} /></Row>
        <Row title={T.s('News alerts', 'Avisos de noticias')} detail={T.s('10 and 2 minutes before high-impact news, and the number when it comes out', 'A 10 y 2 minutos de las noticias de alto impacto, y el dato al salir')}><Toggle on={st.copilotNewsAlerts} set={v => set({ copilotNewsAlerts: v })} /></Row>
        <Row title={T.s('Disconnect', 'Desconectar')}><button onClick={() => void api.disconnectKemet()}>{T.s('Disconnect', 'Desconectar')}</button></Row>
      </> : <>
        <Row title={T.s('Connect with your Kemet key', 'Conecta con tu clave de Kemet')} detail={T.s('In the Kemet app: Agent Bar → copy the key (kab_…), or press its Agent Bar button', 'En la app de Kemet: Agent Bar → copia la clave (kab_…), o pulsa su botón Agent Bar')}>
          <input type="password" placeholder="kab_…" value={kemet} onChange={e => setKemet(e.target.value)} style={{ width: 200 }} />
          <button className="primary" onClick={async () => { setKmsg(await api.connectKemet(kemet)); setKemet('') }}>{T.s('Connect', 'Conectar')}</button>
        </Row>
        {kmsg && <p className="msg">{kmsg}</p>}
      </>}
    </Section>
    <Section title={T.s('Contracts by risk', 'Contratos por riesgo')} footer={T.s('Rounded down: never more risk than you said.', 'Redondeado hacia abajo: nunca más riesgo del que dices.')}>
      <Row title={T.s('Instrument', 'Instrumento')}><select value={inst.symbol} onChange={e => set({ tradeSymbol: e.target.value })}>{Tr.instruments.map(i => <option key={i.symbol} value={i.symbol}>{i.symbol} · {i.name}</option>)}</select></Row>
      <Row title={T.s('Risk', 'Riesgo')}>
        <select value={st.tradeRiskInPercent ? '%' : '$'} onChange={e => set({ tradeRiskInPercent: e.target.value === '%' })}><option value="$">$</option><option value="%">%</option></select>
        {st.tradeRiskInPercent ? <><Num value={st.tradePercent} step={0.1} set={v => set({ tradePercent: v })} width={70} /><span className="dim">{T.s('of', 'de')}</span><Num value={st.tradeBalance} step={1000} set={v => set({ tradeBalance: v })} width={100} /></>
          : <Num value={st.tradeRisk} step={10} set={v => set({ tradeRisk: v })} />}
      </Row>
      <Row title={T.s('Stop (points)', 'Stop (puntos)')}><Num value={st.tradeStop} step={0.25} set={v => set({ tradeStop: v })} /></Row>
      <Row title={T.s('Target (× risk)', 'Objetivo (× riesgo)')}><Num value={st.tradeRR} step={0.5} set={v => set({ tradeRR: v })} /></Row>
      <div className="result">{plan
        ? T.s(`${plan.contracts} ${inst.symbol} · stop ${plan.stopTicks} ticks · target ${plan.targetTicks || '—'} ticks · risk ${Tr.money(plan.risk)}`, `${plan.contracts} ${inst.symbol} · stop ${plan.stopTicks} ticks · objetivo ${plan.targetTicks || '—'} ticks · riesgo ${Tr.money(plan.risk)}`)
        : T.s('Not even one contract fits that risk with that stop.', 'Con ese stop no cabe ni un contrato en ese riesgo.')}</div>
    </Section>
    <Section title={T.s('The Brake', 'El Freno')} footer={T.s('Counts each entry from the trader keys (Shift+B, Shift+S, Shift+R). Closing and cancelling are never braked. The trading day starts at 18:00 New York.', 'Cuenta cada entrada de las teclas de trader (Mayús+B, Mayús+S, Mayús+R). Cerrar y cancelar nunca se frenan. El día de trading empieza a las 18:00 de Nueva York.')}>
      <Row title={T.s('Brake against overtrading', 'Freno contra el sobretrading')} detail={s.guard ? (s.guard.closed ? T.s(`Day closed; back at ${s.guard.reopens}`, `Día cerrado; vuelve a las ${s.guard.reopens}`) : T.s(`${s.guard.count} entries today`, `${s.guard.count} entradas hoy`)) : ''}><Toggle on={st.guardOn} set={v => set({ guardOn: v })} /></Row>
      <Row title={T.s('Max entries a day', 'Máximo de entradas al día')}><Num value={st.guardMax} set={v => set({ guardMax: Math.round(v) })} width={70} /></Row>
      <Row title={T.s('Pause between entries (min)', 'Pausa entre entradas (min)')}><Num value={st.guardPause} set={v => set({ guardPause: Math.round(v) })} width={70} /></Row>
      <Row title={T.s("I'm done for today", 'He terminado por hoy')} detail={T.s('Entries stay closed until the next session', 'Las entradas quedan cerradas hasta la próxima sesión')}>
        <button onClick={() => void api.guardDone()}>{T.s('Close the day', 'Cerrar el día')}</button></Row>
    </Section>
    <Section title={T.s('Trader keys', 'Teclas de trader')} footer={T.s('They only show with TradingView or Tradovate in front, and press their trading shortcuts. In TradingView turn on Settings → Trading → «Enable trading hotkeys»; in Tradovate set the same hotkeys once.', 'Solo salen con TradingView o Tradovate delante y pulsan sus atajos de trading. En TradingView enciende Ajustes → Trading → «Activar atajos de trading»; en Tradovate pon una vez los mismos atajos.')}>
      {s.packs.map(p => <Row key={p.id} title={p.name} detail={p.about}>{p.installed ? <span className="ok">✓ {T.s('Added', 'Añadido')}</span> : <button className="primary" onClick={() => void api.installPack(p.id)}>{T.s('Add', 'Añadir')}</button>}</Row>)}
    </Section>
  </>
}

// MARK: agentes, Pro, general, acerca de

function Agents({ s }: { s: AppState }) {
  return <>
    <h1>{T.s('Agents', 'Agentes')}</h1>
    <Section title={T.s('Agents board', 'Tablero de agentes')} footer={T.s('Each console is a real terminal (Windows ConPTY) running Claude Code, Codex, Gemini or any command inside PowerShell, in the folder you choose. Install those CLIs first; Agent Bar never runs them on its own.', 'Cada consola es una terminal de verdad (ConPTY de Windows) con Claude Code, Codex, Gemini o cualquier orden dentro de PowerShell, en la carpeta que elijas. Instala antes esas CLI; Agent Bar nunca las lanza sola.')}>
      <Row title={T.s('A crew of agents on one board', 'Un equipo de agentes en un tablero')} detail={T.s('Orders by name (@name: task), loops, teams and handoffs', 'Órdenes por nombre (@nombre: tarea), bucles, equipos y traspasos')}>
        <button className="primary" onClick={() => void api.openBoard()}>{T.s('Open the board', 'Abrir el tablero')} ({s.settings.board.replace('Control', 'Ctrl')})</button></Row>
    </Section>
  </>
}

function Pro({ s }: { s: AppState }) {
  const [code, setCode] = useState(''), [msg, setMsg] = useState('')
  const l = s.license
  return <>
    <h1>Agent Bar Pro</h1>
    <Section title={T.s('Your license', 'Tu licencia')} footer={T.s('Kemet Automate founders: your KEMET- code is at kemet-capital.com/welcome. It is checked on this computer, with no account and no connection, and it is the same code as on the Mac.', 'Fundadores de Kemet Automate: tu código KEMET- está en kemet-capital.com/welcome. Se comprueba en este ordenador, sin cuenta ni conexión, y es el mismo código que en el Mac.')}>
      {l.pro ? <>
        <Row title={l.kind === 'founder' ? T.s('Founder Pro · Kemet Automate', 'Pro de fundador · Kemet Automate') : 'Agent Bar Pro'}
          detail={[l.email, l.founderUntil && T.s(`until ${l.founderUntil}`, `hasta el ${l.founderUntil}`)].filter(Boolean).join(' · ')}><span className="ok">✓ {T.s('Active', 'Activa')}</span></Row>
        <Row title={T.s('Remove from this computer', 'Quitar de este ordenador')}><button onClick={() => void api.deactivateLicense()}>{T.s('Remove', 'Quitar')}</button></Row>
      </> : <>
        <Row title={T.s('Activate', 'Activar')} detail={T.s('KEMET-… code or your Agent Bar Pro key', 'Código KEMET-… o tu clave de Agent Bar Pro')}>
          <input value={code} placeholder="KEMET-…" onChange={e => setCode(e.target.value)} style={{ width: 260 }} />
          <button className="primary" onClick={async () => { setMsg(await api.activateLicense(code)); setCode('') }}>{T.s('Activate', 'Activar')}</button>
        </Row>
      </>}
      {msg && <p className="msg">{msg}</p>}
    </Section>
    {!l.pro && <p className="foot"><a onClick={() => void api.openURL('https://kemet-capital.com/welcome')}>kemet-capital.com/welcome</a> · <a onClick={() => void api.openURL('https://getagentbar.com/#pricing')}>getagentbar.com</a></p>}
  </>
}

function General({ s }: { s: AppState }) {
  const [login, setLogin] = useState(false)
  useEffect(() => { void api.loginGet().then(setLogin) }, [])
  const busy = (id: string) => s.busyShortcuts.includes(id) ? busyText() : undefined
  const mod = s.settings.keyModifier.replace('Control', 'Ctrl')
  const busyKeys = s.busyShortcuts.filter(id => /^[1-9]$/.test(id)).map(n => `${mod}+${n}`)
  return <>
    <h1>{T.s('General', 'General')}</h1>
    <Section title={T.s('Agent Bar', 'Agent Bar')}>
      <Row title={T.s('Language', 'Idioma')}><select value={s.settings.language} onChange={e => void api.setSettings({ language: e.target.value as any })}><option value="en">English</option><option value="es">Español</option></select></Row>
      <Row title={T.s('Open at login', 'Abrir al iniciar sesión')}><Toggle on={login} set={v => void api.loginSet(v).then(setLogin)} /></Row>
    </Section>
    <Section title={T.s('Shortcuts', 'Atajos')} footer={T.s('Ctrl+Alt+number is AltGr+number on many keyboards (@, #, |), so keys use Ctrl+Shift by default.', 'Ctrl+Alt+número es AltGr+número en muchos teclados (@, #, |): por eso las teclas usan Ctrl+Mayús por defecto.')}>
      <Row title={T.s('Keys 1–9', 'Teclas 1–9')} detail={busyKeys.length ? `${busyKeys.join(', ')}: ${busyText()}` : undefined}><select value={s.settings.keyModifier} onChange={e => void api.setSettings({ keyModifier: e.target.value })}>
        {['Control+Shift', 'Control+Alt', 'Alt+Shift', 'Control+Alt+Shift'].map(m => <option key={m} value={m}>{m.replace('Control', 'Ctrl')}+1…9</option>)}</select></Row>
      <Row title={T.s('Show or hide the bar', 'Mostrar u ocultar la barra')} detail={busy('toggleBar')}><Accel value={s.settings.toggleBar} set={a => void api.setSettings({ toggleBar: a })} /></Row>
      <Row title={T.s('Agents board', 'Tablero de agentes')} detail={busy('board')}><Accel value={s.settings.board} set={a => void api.setSettings({ board: a })} /></Row>
    </Section>
  </>
}

function Diagnostics() {
  const [checks, setChecks] = useState<Check[]>([]), [msg, setMsg] = useState('')
  const read = () => { setMsg(''); void api.doctor().then(setChecks) }
  useEffect(read, [])
  const copy = () => void api.copyDoctorReport().then(() => setMsg(T.s('Report copied.', 'Informe copiado.')), () => setMsg(T.s("Couldn't copy the report.", 'No se ha podido copiar el informe.')))
  // «Acerca de» es este mismo panel: subir hasta la fila de actualizar
  const open = (pane: string) => { document.querySelector('main')?.scrollTo(0, 0); void api.openSettings(pane) }
  return <Section title={T.s('Diagnostics', 'Diagnóstico')} footer={T.s('The report has the version, Windows, the date and these checks. Nothing is sent.', 'El informe lleva la versión, Windows, la fecha y estas comprobaciones. No se envía nada.')}>
    {checks.map(c => <Row key={c.id} title={`${MARKS[c.level]} ${c.title}`} detail={c.detail}>{c.pane && <button onClick={() => open(c.pane!)}>{T.s('Open', 'Abrir')}</button>}</Row>)}
    <Row title={T.s('Report', 'Informe')} detail={msg || undefined}>
      <button onClick={read}>{T.s('Check again', 'Volver a comprobar')}</button>
      <button className="primary" onClick={copy}>{T.s('Copy report', 'Copiar informe')}</button>
    </Row>
  </Section>
}

function About({ s }: { s: AppState }) {
  return <>
    <h1>{T.s('About', 'Acerca de')}</h1>
    <Section title={`Agent Bar ${s.version} · Windows`}>
      <Row title={s.update ? T.s(`Agent Bar ${s.update.version} is available`, `Hay una Agent Bar nueva: ${s.update.version}`) : T.s('Updates', 'Actualizaciones')}
        detail={s.updateStatus || (s.update ? s.update.notes || T.s('It installs over this one and reopens. Your keys and settings stay.', 'Se instala encima y se vuelve a abrir. Tus teclas y ajustes se quedan.') : T.s('Agent Bar checks once a day.', 'Agent Bar lo mira una vez al día.'))}>
        {s.update
          ? <button className="primary" disabled={s.updating} onClick={() => void api.installUpdate()}>{T.s('Update', 'Actualizar')}</button>
          : <button disabled={s.updating} onClick={() => void api.checkUpdate()}>{T.s('Check now', 'Comprobar ahora')}</button>}</Row>
      {s.update && <Row title={T.s('What’s new', 'Novedades')}><button onClick={() => void api.openURL(s.update!.url)}>{T.s('Open', 'Abrir')}</button></Row>}
      <Row title="getagentbar.com"><button onClick={() => void api.openURL('https://getagentbar.com')}>{T.s('Open', 'Abrir')}</button></Row>
    </Section>
    <Diagnostics />
    <Section title={T.s('Still Mac-only', 'Todavía solo en el Mac')}>
      <ul className="missing">
        <li>{T.s('Order by risk in the TradingView ticket ({order buy}), voice orders and armed orders: they read TradingView through macOS Accessibility.', 'La orden por riesgo en el ticket de TradingView ({orden compra}), las órdenes por voz y las armadas: leen TradingView por la Accesibilidad de macOS.')}</li>
        <li>{T.s('TradingView alert cards (trader mode), and Claude Code alerts, permissions and Autopilot from the bar.', 'Las tarjetas de alertas de TradingView (modo trader), y los avisos, permisos y Autopilot de Claude Code desde la barra.')}</li>
        <li>{T.s('On-device dictation, live transcription while you talk, message flows for Codex, team keys and pack sharing.', 'El dictado en el propio equipo, la transcripción en directo mientras hablas, los flujos de mensajes de Codex, las teclas de equipo y compartir packs.')}</li>
      </ul>
    </Section>
  </>
}

// MARK: la ventana

const PANES: [Pane, string, string, typeof Gear][] = [
  ['welcome', 'Welcome', 'Bienvenida', Sparkles], ['keys', 'Keys', 'Teclas', Keyboard], ['voice', 'Voice', 'Voz', Mic], ['trading', 'Trading', 'Trading', TrendingUp],
  ['agents', 'Agents', 'Agentes', Bot], ['pro', 'Pro', 'Pro', BadgeCheck], ['general', 'General', 'General', Gear], ['about', 'About', 'Acerca de', Info],
]

function App() {
  const [s, setS] = useState<AppState | null>(null)
  const [pane, setPane] = useState<Pane>(((location.hash.slice(1) || 'keys') as Pane))
  useEffect(() => {
    void api.state().then(st => { setLanguage(st.settings.language); setS(st) })
    const a = api.onState((st: AppState) => { setLanguage(st.settings.language); setS(st) })
    const b = api.onPane((p: string) => setPane(p as Pane))
    return () => { a(); b() }
  }, [])
  const body = useMemo(() => {
    if (!s) return null
    switch (pane) {
      case 'welcome': return <Welcome s={s} go={setPane} />
      case 'keys': return <Keys s={s} />
      case 'voice': return <Voice s={s} />
      case 'trading': return <Trading s={s} />
      case 'agents': return <Agents s={s} />
      case 'pro': return <Pro s={s} />
      case 'general': return <General s={s} />
      default: return <About s={s} />
    }
  }, [s, pane])
  if (!s) return null
  return <div className="app">
    <nav>{PANES.map(([id, en, es, I]) => <button key={id} className={pane === id ? 'sel' : ''} onClick={() => setPane(id)}><I size={16} strokeWidth={1.8} />{T.es ? es : en}{id === 'about' && s.update ? <b className="dot" /> : null}</button>)}</nav>
    <main>{body}</main>
  </div>
}

createRoot(document.getElementById('root')!).render(<App />)
