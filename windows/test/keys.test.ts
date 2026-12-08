import { describe, expect, it } from 'vitest'
import { setLanguage } from '../src/core/i18n'
import * as KT from '../src/core/keyText'
import { allows, defaults, installPack, parseKeys, traderPacks } from '../src/core/keys'
import { chord, packInputs, VK } from '../src/main/win32'
import { newer } from '../src/main/updater'
import { isAIApp, toneFor, trailingCommand, defaultVoicePrefs } from '../src/core/voice'

describe('lo que escribe una tecla', () => {
  it('variables', () => {
    expect([...KT.uses('{selección} y {Portapapeles} {nada}')].sort()).toEqual(['clipboard', 'selection'])
    expect(KT.fill('explica {selection} en {app} {x}', { selection: 'esto', app: 'Code' })).toBe('explica esto en Code {x}')
  })
  it('pasos, esperas, combinaciones y órdenes', () => {
    const s = KT.steps('uno\n---\n{espera 2}\ndos\n{pulsa ⇧B}\n{orden compra}')
    expect(s.map(x => x.text)).toEqual(['uno', 'dos', '', ''])
    expect(s[1].wait).toBe(2)
    expect(s[2].press).toMatchObject({ vk: 0x42, shift: true, ctrl: false, alt: false })
    expect(s[3].order).toBe('buy')
  })
  it('combinaciones de Windows: ⌥ es Alt y ⌘ es Ctrl', () => {
    expect(KT.combo('⇧⌥S')).toMatchObject({ vk: 0x53, shift: true, alt: true, ctrl: false })
    expect(KT.combo('ctrl+enter')).toMatchObject({ vk: 0x0d, ctrl: true })
    expect(KT.combo('mayús+alt+b')).toMatchObject({ vk: 0x42, shift: true, alt: true })
    expect(KT.combo('hyper+b')).toBeNull(); expect(KT.combo('shift+€')).toBeNull()
    setLanguage('en'); expect(KT.combo('⇧⌥B')!.label).toBe('Alt+Shift+B')
  })
  it('resumen', () => { setLanguage('es'); expect(KT.preview('{pulsa ⇧B}')).toBe('Pulsa Mayús+B'); expect(KT.preview('a\n---\nb')).toBe('2 pasos: a → b') })
})

describe('teclas y reglas de apps', () => {
  it('keys.json del Mac se lee tal cual', () => {
    const mac = JSON.stringify([{ id: 'A1', label: 'Sigue', text: 'continúa', hotkey: 1, sendEnter: true, icon: 'arrow.right.circle', group: 'flujo', apps: ['com.tradingview.tradingviewapp.desktop'] }])
    const k = parseKeys(mac)[0]
    expect(k).toMatchObject({ id: 'A1', label: 'Sigue', hotkey: 1, hold: '', team: '' })
    expect(parseKeys('basura').length).toBe(defaults().length)
  })
  it('TradingView, Tradovate y programas', () => {
    const tv = ['com.tradingview.tradingviewapp.desktop']
    expect(allows(tv, 'C:\\Program Files\\TradingView\\TradingView.exe', 'MNQZ2026 27,477.50')).toBe(true)
    expect(allows(tv, 'C:\\x\\chrome.exe', 'MNQ1! 21512 — TradingView - Google Chrome')).toBe(true)
    expect(allows(tv, 'C:\\x\\chrome.exe', 'Gmail - Google Chrome')).toBe(false)
    expect(allows(['web:tradovate'], 'msedge.exe', 'Tradovate - Microsoft Edge')).toBe(true)
    expect(allows(['web:tradovate'], 'Code.exe', 'Tradovate notes')).toBe(false)
    expect(allows(['Code.exe'], 'C:\\a\\code.exe', '')).toBe(true)
    expect(allows([], 'x.exe', '')).toBe(true)
  })
  it('los packs de trader se añaden una vez, con atajos libres', () => {
    const p = traderPacks()[0]
    const once = installPack(defaults(), p), twice = installPack(once, p)
    expect(twice.length).toBe(once.length)
    expect(once.filter(k => k.group === p.id).length).toBe(p.keys.length)
  })
})

describe('Windows', () => {
  it('SendInput: INPUT de 40 bytes, flechas extendidas', () => {
    const ev = chord(VK.V, { ctrl: true })
    expect(ev.map(e => [e.vk, e.up])).toEqual([[VK.CONTROL, false], [VK.V, false], [VK.V, true], [VK.CONTROL, true]])
    const b = packInputs([{ vk: VK.LEFT, up: true }])
    expect(b.length).toBe(40); expect(b.readUInt32LE(0)).toBe(1); expect(b.readUInt16LE(8)).toBe(VK.LEFT); expect(b.readUInt32LE(12)).toBe(3)
  })
  it('versiones', () => { expect(newer('0.27.0', '0.26.1')).toBe(true); expect(newer('v0.26.1', '0.26.1')).toBe(false); expect(newer('0.26.0', '0.26.1')).toBe(false) })
})

describe('voz', () => {
  it('«envía» y «no lo envíes» al final', () => {
    expect(trailingCommand('hola qué tal, envíalo.')).toEqual({ text: 'hola qué tal', enter: true })
    expect(trailingCommand("fix the tests, don't send")).toEqual({ text: 'fix the tests', enter: false })
    expect(trailingCommand('envía')).toEqual({ text: 'envía', enter: null })
    expect(trailingCommand('solo esto')).toEqual({ text: 'solo esto', enter: null })
  })
  it('prompt en chats de IA si es largo', () => {
    const long = 'quiero que revises el archivo de configuración y que me digas qué falla en los tests de hoy'
    expect(toneFor(defaultVoicePrefs, long, isAIApp('C:\\Claude\\Claude.exe', 'Claude'))).toBe('prompt')
    expect(toneFor(defaultVoicePrefs, long, isAIApp('notepad.exe', 'Sin título'))).toBe('clean')
    expect(toneFor(defaultVoicePrefs, 'sigue', true)).toBe('clean')
  })
})
