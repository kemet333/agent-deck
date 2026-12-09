import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { describe, expect, it } from 'vitest'
import { ASSET, INSTALL_ARGS, Release, UpdateError, checkForUpdate, download, newer, tagVersion } from '../src/main/updater'

const say = (en: string) => en
const dl = (v = '0.27.0') => `https://github.com/kemet333/agent-deck/releases/download/v${v}/${ASSET}`
const api = (j: unknown, ok = true) => (async () => new Response(JSON.stringify(Array.isArray(j) || !ok ? j : [j]), { status: ok ? 200 : 500 })) as unknown as typeof fetch
const release = (o: Partial<Record<string, unknown>> = {}) => ({
  tag_name: 'v0.27.0', html_url: 'https://github.com/kemet333/agent-deck/releases/tag/v0.27.0', body: '## Agent Bar 0.27\n\n**Novedad**: actualiza sola.',
  assets: [{ name: 'AgentBar.dmg', browser_download_url: 'https://github.com/x.dmg', size: 1 },
    { name: ASSET, browser_download_url: dl(), size: 10, digest: 'sha256:' + 'AB'.repeat(32) }], ...o,
})

describe('newer', () => {
  it('compara número a número', () => {
    expect(newer('0.26.10', '0.26.9')).toBe(true)
    expect(newer('v1.0', '0.99.99')).toBe(true)
    expect(newer('0.26.1', '0.26.1')).toBe(false)
    expect(newer('0.26.0', '0.26.1')).toBe(false)
    expect(newer('0.26.1.1', '0.26.1')).toBe(true)
  })
})

describe('tagVersion', () => {
  it('acepta windows-v…, v… y el número solo', () => {
    expect(tagVersion('windows-v0.26.2')).toBe('0.26.2')
    expect(tagVersion('v0.27.0')).toBe('0.27.0')
    expect(tagVersion('0.27')).toBe('0.27')
    expect(tagVersion('nightly')).toBeNull()
    expect(tagVersion('mac-v1.0')).toBeNull()
  })
})

describe('checkForUpdate', () => {
  it('elige el release de Windows más alto aunque el latest sea del Mac', async () => {
    const mac = { tag_name: 'v0.27.0', html_url: 'm', body: '', assets: [{ name: 'AgentBar.dmg', browser_download_url: 'https://github.com/x.dmg', size: 1 }] }
    const w = (v: string, extra = {}) => release({ tag_name: `windows-v${v}`, assets: [{ name: ASSET, browser_download_url: dl(v), size: 10 }], ...extra })
    const r = await checkForUpdate('0.26.1', api([mac, w('0.26.3', { prerelease: true }), w('0.26.2'), w('0.26.4', { draft: true }), w('0.26.1')]))
    expect(r?.version).toBe('0.26.2')
    expect(r?.exe).toBe(dl('0.26.2'))
  })
  it('devuelve el instalador de Windows con su tamaño y SHA-256', async () => {
    const r = await checkForUpdate('0.26.1', api(release()))
    expect(r).toEqual({ version: '0.27.0', exe: dl(), size: 10, sha256: 'ab'.repeat(32), page: 'https://github.com/kemet333/agent-deck/releases/tag/v0.27.0', notes: 'Novedad: actualiza sola.' })
  })
  it('nada si ya es la última, si no hay .exe o si falla la red', async () => {
    expect(await checkForUpdate('0.27.0', api(release()))).toBeNull()
    expect(await checkForUpdate('0.26.1', api(release({ assets: [] })))).toBeNull()
    expect(await checkForUpdate('0.26.1', api({}, false))).toBeNull()
    expect(await checkForUpdate('0.26.1', (async () => { throw new Error('offline') }) as unknown as typeof fetch)).toBeNull()
  })
  it('rechaza un instalador que no venga de los releases del repositorio', async () => {
    const bad = release({ assets: [{ name: ASSET, browser_download_url: 'https://evil.example/AgentBar-Setup.exe', size: 10 }] })
    expect(await checkForUpdate('0.26.1', api(bad))).toBeNull()
  })
  it('sin digest sigue, pero sin SHA-256', async () => {
    const r = await checkForUpdate('0.26.1', api(release({ assets: [{ name: ASSET, browser_download_url: dl(), size: 10 }] })))
    expect(r?.sha256).toBeNull()
  })
})

describe('download', () => {
  const body = Buffer.concat([Buffer.from('MZ'), Buffer.alloc(5000, 7)])
  const sha = createHash('sha256').update(body).digest('hex')
  const serve = (b: Buffer) => (async () => new Response(new Uint8Array(b))) as unknown as typeof fetch
  const rel = (o: Partial<Release> = {}): Release => ({ version: '0.27.0', page: '', exe: dl(), size: body.length, sha256: sha, notes: '', ...o })
  const tmp = () => path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'ab-upd-')), 'setup.exe')

  it('guarda el instalador si cuadran tamaño, SHA-256 y cabecera', async () => {
    const dest = tmp(); const seen: number[] = []
    await download(rel(), dest, say, f => seen.push(f), serve(body))
    expect(fs.readFileSync(dest).equals(body)).toBe(true)
    expect(seen.at(-1)).toBe(1)
  })
  it('borra y falla si el SHA-256 no coincide', async () => {
    const dest = tmp()
    await expect(download(rel({ sha256: '0'.repeat(64) }), dest, say, undefined, serve(body))).rejects.toThrow(UpdateError)
    expect(fs.existsSync(dest)).toBe(false)
  })
  it('falla si está incompleta o no es un ejecutable', async () => {
    await expect(download(rel(), tmp(), say, undefined, serve(body.subarray(0, 100)))).rejects.toThrow('incomplete')
    const notExe = Buffer.alloc(body.length, 1)
    await expect(download(rel({ sha256: null }), tmp(), say, undefined, serve(notExe))).rejects.toThrow("isn't an installer")
  })
  it('falla si el servidor responde con error', async () => {
    const f = (async () => new Response('no', { status: 404 })) as unknown as typeof fetch
    await expect(download(rel(), tmp(), say, undefined, f)).rejects.toThrow('download failed')
  })
})

it('el instalador se lanza en silencio, como actualización, y abre la app al terminar', () => {
  expect(INSTALL_ARGS).toEqual(['/S', '--updated', '--force-run'])
})
