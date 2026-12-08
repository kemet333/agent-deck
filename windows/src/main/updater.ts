/** ¿Hay una Agent Bar para Windows más nueva? La última versión publicada en GitHub con un instalador .exe. */
export function newer(a: string, b: string): boolean {
  const pa = a.replace(/^v/, '').split('.').map(Number), pb = b.replace(/^v/, '').split('.').map(Number)
  for (let i = 0; i < 3; i++) { const x = pa[i] || 0, y = pb[i] || 0; if (x !== y) return x > y }
  return false
}

export async function checkForUpdate(current: string, f: typeof fetch = fetch): Promise<{ version: string; url: string } | null> {
  try {
    const r = await f('https://api.github.com/repos/kemet333/agent-deck/releases/latest', { headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'AgentBar-Windows' }, signal: AbortSignal.timeout(15_000) })
    if (!r.ok) return null
    const j: any = await r.json()
    const version = String(j?.tag_name ?? '').replace(/^v/, '')
    const exe = (Array.isArray(j?.assets) ? j.assets : []).find((a: any) => /\.exe$/i.test(String(a?.name)))
    if (!version || !exe || !newer(version, current)) return null
    return { version, url: String(j.html_url ?? 'https://getagentbar.com') }
  } catch { return null }
}
