import { createHash } from 'node:crypto'
import fs from 'node:fs'

/**
 * Actualizaciones, como en el Mac (Updater.swift): al abrir y una vez al día mira en GitHub si hay una Agent Bar más nueva
 * con instalador de Windows. Con «Actualizar» descarga AgentBar-Setup.exe, comprueba que el archivo es exactamente el que
 * GitHub dice (tamaño y SHA-256 del release) y que es un ejecutable, lo instala en silencio sobre la copia actual y la vuelve
 * a abrir. Teclas, claves y ajustes no se tocan (viven en %APPDATA%\Agent Bar). Si algo falla, abre la descarga en la web.
 */

export const REPO = 'kemet333/agent-deck'
export const ASSET = 'AgentBar-Setup.exe'

export interface Release { version: string; page: string; exe: string; size: number; sha256: string | null; notes: string }

/** 0.26.10 > 0.26.9, número a número. */
export function newer(a: string, b: string): boolean {
  const pa = a.replace(/^v/, '').split('.').map(n => parseInt(n, 10) || 0), pb = b.replace(/^v/, '').split('.').map(n => parseInt(n, 10) || 0)
  for (let i = 0; i < Math.max(pa.length, pb.length, 3); i++) { const x = pa[i] ?? 0, y = pb[i] ?? 0; if (x !== y) return x > y }
  return false
}

/** La primera línea de texto de las notas del release (sin títulos ni negritas). */
export function firstLine(body: string): string {
  return (body.split('\n').map(l => l.trim()).find(l => l && !l.startsWith('#')) ?? '').replace(/\*\*/g, '')
}

/** El release más reciente si es más nuevo que `current` y trae el instalador de Windows; si no, null. */
export async function checkForUpdate(current: string, f: typeof fetch = fetch): Promise<Release | null> {
  try {
    const r = await f(`https://api.github.com/repos/${REPO}/releases/latest`, { headers: { Accept: 'application/vnd.github+json', 'User-Agent': `AgentBar-Windows/${current}` }, signal: AbortSignal.timeout(15_000) })
    if (!r.ok) return null
    const j: any = await r.json()
    const version = String(j?.tag_name ?? '').replace(/^v/, '')
    const a = (Array.isArray(j?.assets) ? j.assets : []).find((x: any) => x?.name === ASSET)
    const exe = String(a?.browser_download_url ?? '')
    if (!version || !a || !newer(version, current)) return null
    // solo de GitHub: el instalador que se ejecuta no puede venir de otro sitio
    if (!exe.startsWith(`https://github.com/${REPO}/releases/download/`)) return null
    const digest = /^sha256:([0-9a-f]{64})$/i.exec(String(a.digest ?? ''))
    return {
      version, exe, size: Number(a.size) || 0, sha256: digest ? digest[1].toLowerCase() : null,
      page: String(j.html_url ?? 'https://getagentbar.com'), notes: firstLine(String(j.body ?? '')),
    }
  } catch { return null }
}

export class UpdateError extends Error {}

/**
 * Descarga el instalador en `dest` y lo comprueba: tamaño y SHA-256 iguales a los del release, y cabecera de ejecutable (MZ).
 * Si no cuadra, borra el archivo y lanza UpdateError con el motivo en castellano o inglés según `T`.
 */
export async function download(rel: Release, dest: string, say: (en: string, es: string) => string,
  onProgress: (fraction: number) => void = () => {}, f: typeof fetch = fetch): Promise<void> {
  const fail = (en: string, es: string): never => { try { fs.rmSync(dest, { force: true }) } catch {} ; throw new UpdateError(say(en, es)) }
  let r: Response
  try { r = await f(rel.exe, { headers: { 'User-Agent': 'AgentBar-Windows' }, signal: AbortSignal.timeout(10 * 60_000) }) } catch { return fail('The download failed.', 'La descarga ha fallado.') }
  if (!r.ok || !r.body) return fail('The download failed.', 'La descarga ha fallado.')
  const total = rel.size || Number(r.headers.get('content-length')) || 0
  const hash = createHash('sha256')
  const out = fs.createWriteStream(dest)
  let got = 0, head: Buffer | null = null, last = -1
  try {
    const reader = r.body.getReader()
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      const chunk = Buffer.from(value)
      if (!head) head = chunk.subarray(0, 2)
      hash.update(chunk); got += chunk.length
      if (!out.write(chunk)) await new Promise<void>(ok => out.once('drain', () => ok()))
      const pct = total ? Math.floor((got / total) * 100) : 0
      if (pct !== last) { last = pct; onProgress(total ? got / total : 0) }
    }
    await new Promise<void>((ok, ko) => out.end((e?: Error | null) => e ? ko(e) : ok()))
  } catch {
    out.destroy()
    return fail('The download failed.', 'La descarga ha fallado.')
  }
  if (rel.size && got !== rel.size) return fail('The download is incomplete.', 'La descarga está incompleta.')
  if (rel.sha256 && hash.digest('hex') !== rel.sha256) return fail("The download doesn't match the release.", 'La descarga no coincide con la del release.')
  if (!head || head.toString('latin1') !== 'MZ') return fail("The download isn't an installer.", 'La descarga no es un instalador.')
}

/**
 * Argumentos del instalador NSIS de electron-builder para actualizar: en silencio (/S), como actualización (--updated:
 * conserva accesos directos y datos) y abriendo Agent Bar al terminar (--force-run).
 */
export const INSTALL_ARGS = ['/S', '--updated', '--force-run']
