import { createPublicKey, verify as edVerify } from 'node:crypto'
import { T } from './i18n'

/**
 * Licencia de fundador de Kemet Automate, igual que FounderLicense.swift: un año de Agent Bar Pro, con Agent Bar for
 * Traders, para quien entró en Kemet Automate. Kemet la firma (Ed25519) al terminar el onboarding en
 * kemet-capital.com/welcome (`signLicense` en lib/automate-onboarding.js) y Agent Bar la comprueba aquí, sin conexión:
 * «KEMET-<datos>.<firma>», los datos en base64url con {"v":1,"e":correo,"n":nombre,"x":caduca (s Unix),"p":"founder"}.
 * La firma es sobre el texto base64url tal cual. El mismo código vale en el Mac y en Windows.
 */
export const FOUNDER_PUBLIC_KEY = 'wiyMkBSfCov3nvp6AWXRdtHGm/G/hkrdCoI2ggYiiEw='
export const FOUNDER_PREFIX = 'KEMET-'

export interface Grant { email: string; name: string; expires: Date; plan: string }

const B64URL = /^[A-Za-z0-9_-]+$/

/** base64url estricto, como `Data(base64Encoded:)` en Swift: nada de caracteres sueltos ni longitudes imposibles. */
export function base64url(s: string): Buffer | null {
  if (!B64URL.test(s) || s.length % 4 === 1) return null
  return Buffer.from(s, 'base64url')
}

/** La licencia si la firma es de Kemet; caducada o no, eso lo decide quien llama con `expires`. */
export function verifyFounder(raw: string, publicKey: string = FOUNDER_PUBLIC_KEY): Grant | null {
  const key = raw.trim()
  if (!key.startsWith(FOUNDER_PREFIX) || key.length >= 2000) return null
  const parts = key.slice(FOUNDER_PREFIX.length).split('.')
  if (parts.length !== 2) return null
  const sig = base64url(parts[1]), body = base64url(parts[0])
  if (!sig || !body || sig.length !== 64) return null
  let ok = false
  try {
    const pk = Buffer.from(publicKey, 'base64')
    if (pk.length !== 32) return null
    const pub = createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: pk.toString('base64url') }, format: 'jwk' })
    ok = edVerify(null, Buffer.from(parts[0], 'utf8'), pub, sig)
  } catch { return null }
  if (!ok) return null
  let j: any
  try { j = JSON.parse(body.toString('utf8')) } catch { return null }
  if (!j || typeof j !== 'object' || j.v !== 1 || typeof j.x !== 'number' || !isFinite(j.x)) return null
  return {
    email: typeof j.e === 'string' ? j.e : '',
    name: typeof j.n === 'string' ? j.n : '',
    expires: new Date(j.x * 1000),
    plan: typeof j.p === 'string' ? j.p : 'founder',
  }
}

/** Lo que se guarda en license.json (los mismos campos que el Mac). */
export interface SavedLicense { key: string; instance: string; checked: number; valid: boolean; email: string; expires?: number | null }

export function isPro(s: SavedLicense | null | undefined, now = Date.now()): boolean {
  if (!s || !s.valid) return false
  return s.expires == null ? true : s.expires * 1000 > now
}

export function founderUntil(s: SavedLicense | null | undefined): Date | null {
  return s && s.instance === 'kemet' && s.expires != null ? new Date(s.expires * 1000) : null
}

export function longDay(d: Date): string {
  return d.toLocaleDateString(T.es ? 'es-ES' : 'en-US', { year: 'numeric', month: 'long', day: 'numeric' })
}

export type ActivateResult = { saved: SavedLicense | null; message: string; keep: boolean }

/** Activar un código de fundador, sin red. `keep` = false: el código no vale y no se toca lo guardado. */
export function activateFounder(raw: string, now = new Date(), publicKey = FOUNDER_PUBLIC_KEY): ActivateResult {
  const key = raw.trim()
  const g = verifyFounder(key, publicKey)
  if (!g) return { saved: null, keep: false, message: T.s("That Kemet code isn't valid. Copy it again from kemet-capital.com/welcome.", 'Ese código de Kemet no es válido. Cópialo otra vez de kemet-capital.com/welcome.') }
  if (g.expires <= now) return { saved: null, keep: false, message: T.s('That Kemet code has expired.', 'Ese código de Kemet ha caducado.') }
  return {
    keep: true,
    saved: { key, instance: 'kemet', checked: now.getTime() / 1000, valid: true, email: g.email, expires: g.expires.getTime() / 1000 },
    message: T.s(`Founder Pro is on until ${longDay(g.expires)}.`, `Pro de fundador activado hasta el ${longDay(g.expires)}.`),
  }
}

/** Agent Bar Pro de Lemon Squeezy (la API pública de licencias, sin clave secreta en la app). */
export const LEMON = { storeID: 0, productID: 0 }

export function lemonIsOurs(j: any): boolean {
  if (LEMON.storeID === 0) return true
  const meta = j?.meta ?? {}
  return meta.store_id === LEMON.storeID && (LEMON.productID === 0 || meta.product_id === LEMON.productID)
}

export async function lemonPost(path: 'activate' | 'validate' | 'deactivate', fields: Record<string, string>, f: typeof fetch = fetch): Promise<any | null> {
  try {
    const r = await f('https://api.lemonsqueezy.com/v1/licenses/' + path, {
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams(fields).toString(),
      signal: AbortSignal.timeout(15_000),
    })
    return await r.json()
  } catch { return null }
}

/** Cualquier clave: KEMET- se comprueba aquí mismo; las demás, con Lemon Squeezy. */
export async function activate(raw: string, machine: string, f: typeof fetch = fetch, now = new Date()): Promise<ActivateResult> {
  const key = raw.trim()
  if (key.startsWith(FOUNDER_PREFIX)) return activateFounder(key, now)
  if (key.length < 8 || key.length > 200) return { saved: null, keep: false, message: T.s('Paste the license key from your purchase email.', 'Pega la clave de licencia del correo de tu compra.') }
  const j = await lemonPost('activate', { license_key: key, instance_name: machine.slice(0, 60) }, f)
  if (!j) return { saved: null, keep: false, message: T.s("Couldn't reach Lemon Squeezy. Check your connection.", 'No se ha podido conectar con Lemon Squeezy. Revisa la conexión.') }
  const inst = j?.instance?.id
  if (j.activated !== true || !lemonIsOurs(j) || typeof inst !== 'string') {
    const err = String(j.error ?? '')
    return { saved: null, keep: false, message: err.includes('limit')
      ? T.s('This license is already active on 3 computers. Deactivate one first.', 'Esta licencia ya está activa en 3 ordenadores. Desactívala antes en uno.')
      : T.s("That license key isn't valid for Agent Bar Pro.", 'Esa clave no es válida para Agent Bar Pro.') }
  }
  return { keep: true, message: T.s('Pro is on. Thank you!', 'Pro activado. ¡Gracias!'),
    saved: { key, instance: inst, checked: now.getTime() / 1000, valid: true, email: String(j?.meta?.customer_email ?? '') } }
}
