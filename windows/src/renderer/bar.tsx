import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { LayoutGrid, Mic, Minus, Settings as Gear, Loader } from 'lucide-react'
import { allows } from '../core/keys'
import { setLanguage, T } from '../core/i18n'
import { AppState, api } from './api'
import { KeyIcon } from './icons'
import { createRecorder } from './recording'
import './bar.css'

// MARK: el micrófono (MediaRecorder, en memoria; el audio solo sale hacia OpenAI con la clave del usuario)

function record(stream: MediaStream, onLevel: (v: number) => void, ended: () => void) {
  const mime = MediaRecorder.isTypeSupported('audio/webm;codecs=opus') ? 'audio/webm;codecs=opus' : 'audio/webm'
  const mr = new MediaRecorder(stream, { mimeType: mime })
  const ctx = new AudioContext()
  const chunks: Blob[] = []
  let peak = -100, raf = 0, discard = false
  let an: AnalyserNode
  try {
    const src = ctx.createMediaStreamSource(stream)
    an = ctx.createAnalyser()
    an.fftSize = 1024; src.connect(an)
    mr.ondataavailable = e => { if (e.data.size) chunks.push(e.data) }
    mr.onstop = async () => {
      cancelAnimationFrame(raf); stream.getTracks().forEach(t => t.stop()); void ctx.close(); onLevel(0)
      if (discard) return
      const blob = new Blob(chunks, { type: mime })
      const audio = new Uint8Array(await blob.arrayBuffer())
      if (discard) return // cancelado mientras se preparaba
      api.sendAudio(audio, mime, peak)
      ended()
    }
    mr.start(250)
  } catch (e) { void ctx.close(); throw e }
  const buf = new Float32Array(an.fftSize)
  const loop = () => {
    an.getFloatTimeDomainData(buf)
    let sum = 0; for (const v of buf) sum += v * v
    const rms = Math.sqrt(sum / buf.length), db = 20 * Math.log10(rms || 1e-6)
    peak = Math.max(peak, db); onLevel(Math.min(1, Math.max(0, (db + 60) / 50)))
    raf = requestAnimationFrame(loop)
  }
  loop()
  return (drop: boolean) => {
    discard = drop
    if (mr.state !== 'inactive') mr.stop()
  }
}

// MARK: la barra

function Bar() {
  const [s, setS] = useState<AppState | null>(null)
  const [front, setFront] = useState<{ exe: string; title: string } | null>(null)
  const [level, setLevel] = useState(0)
  const [pressed, setPressed] = useState<string | null>(null)
  const pill = useRef<HTMLDivElement>(null)
  const holdTimer = useRef<number | null>(null), held = useRef(false)

  useEffect(() => {
    void api.state().then(st => { setLanguage(st.settings.language); setS(st) })
    const recorder = createRecorder<MediaStream>({
      open: () => navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } }),
      record: (stream, ended) => record(stream, setLevel, ended),
      empty: () => api.sendAudio(new Uint8Array(), 'audio/webm', -100),
      failed: reason => api.voiceFailed(reason),
    })
    const offs = [
      api.onState((st: AppState) => { setLanguage(st.settings.language); setS(st) }),
      api.onFront(setFront),
      api.onVoice(c => { if (c === 'start') void recorder.start(); else recorder.stop(c === 'cancel') }),
    ]
    return () => offs.forEach(o => o())
  }, [])

  const visible = useMemo(() => (s?.keys ?? []).filter(k => !front || allows(k.apps, front.exe, front.title)), [s?.keys, front])
  const groups = useMemo(() => {
    const out: { g: string; keys: typeof visible }[] = []
    for (const k of visible) { const last = out[out.length - 1]; if (last && last.g === k.group) last.keys.push(k); else out.push({ g: k.group, keys: [k] }) }
    return out
  }, [visible])

  useLayoutEffect(() => {
    if (!pill.current || s?.settings.collapsed) return
    const ro = new ResizeObserver(() => { if (pill.current) void api.barWidth(pill.current.scrollWidth + 16) })
    ro.observe(pill.current)
    return () => ro.disconnect()
  }, [s?.settings.collapsed, groups.length])

  if (!s) return null
  const voice = s.voiceState
  const mod = s.settings.keyModifier.replace('Control', 'Ctrl').replace('Shift', T.s('Shift', 'Mayús'))

  if (s.settings.collapsed) {
    return <div className="orb-wrap">
      <button className={`orb ${voice}`} title={s.note || T.s('Show the bar', 'Mostrar la barra')} onClick={() => void api.collapse()}
        style={{ ['--lvl' as any]: level }}>
        {voice === 'working' ? <Loader size={20} className="spin" /> : voice === 'listening' ? <Mic size={20} /> : <span className="mark" />}
        {s.note && <b className="orb-dot" />}
      </button>
    </div>
  }

  const down = (id: string, hasHold: boolean) => {
    setPressed(id); held.current = false
    if (hasHold) holdTimer.current = window.setTimeout(() => { held.current = true; void api.press(id, true) }, 550)
  }
  const up = (id: string) => {
    setPressed(null)
    if (holdTimer.current) { clearTimeout(holdTimer.current); holdTimer.current = null }
    if (!held.current) void api.press(id, false)
  }

  return <div className="wrap">
    <div className="pill" ref={pill}>
      <div className="grip" title={T.s('Drag', 'Arrastrar')}><span /><span /><span /></div>
      <button className={`mic ${voice}`} style={{ ['--lvl' as any]: level }} onClick={() => void api.toggleDictation()}
        title={voice === 'idle' ? T.s(`Dictate (hold ${s.settings.holdKey === 'off' ? '' : s.settings.holdKey.replace('Right', 'Right ')} or ${s.settings.dictate})`, `Dictar (mantén ${s.settings.holdKey === 'off' ? '' : s.settings.holdKey.replace('RightControl', 'Ctrl derecho').replace('RightAlt', 'Alt derecho')} o ${s.settings.dictate})`) : T.s('Stop and send', 'Parar y enviar')}>
        {voice === 'working' ? <Loader size={17} className="spin" /> : <Mic size={17} />}
      </button>
      {s.note
        ? <div className="note">{s.note}</div>
        : groups.length === 0
          ? <div className="note dim">{T.s('No keys for this window', 'No hay teclas para esta ventana')}</div>
          : groups.map((g, gi) => <div className="group" key={g.g + gi}>
            {gi > 0 && <i className="sep" />}
            {g.keys.map(k => <button key={k.id} className={`key ${pressed === k.id ? 'down' : ''}`}
              title={`${s.previews[k.id] ?? k.text}${k.hotkey ? `  ·  ${mod}+${k.hotkey}` : ''}`}
              onMouseDown={() => down(k.id, !!k.hold)} onMouseUp={() => up(k.id)} onMouseLeave={() => { if (pressed === k.id) { setPressed(null); if (holdTimer.current) clearTimeout(holdTimer.current) } }}>
              <KeyIcon name={k.icon} size={15} /><span>{k.label}</span>{k.hotkey ? <kbd>{k.hotkey}</kbd> : null}
            </button>)}
          </div>)}
      <i className="sep" />
      <button className="tool" title={T.s('Agents board', 'Tablero de agentes')} onClick={() => void api.openBoard()}><LayoutGrid size={15} /></button>
      <button className="tool" title={T.s('Settings', 'Ajustes')} onClick={() => void api.openSettings()}><Gear size={15} />{s.update && <b className="dot" />}</button>
      <button className="tool" title={T.s(`Fold into the orb (${s.settings.toggleBar})`, `Plegar en el orbe (${s.settings.toggleBar})`)} onClick={() => void api.collapse()}><Minus size={15} /></button>
    </div>
  </div>
}

createRoot(document.getElementById('root')!).render(<Bar />)
