import { generateKeyPairSync, sign } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import { activateFounder, isPro, founderUntil, verifyFounder } from '../src/core/license'

// Los mismos códigos que Tests/LicenseChecks.swift: firmados con Node como el servidor de Kemet (clave de usar y tirar).
const pub = 'Dq4dnhgJUKKGseLdn8N6JrqJtFTI1q/7MEW2/lQd07U='
const valid = 'KEMET-eyJ2IjoxLCJlIjoiYW5nZWxvQGV4YW1wbGUudGVzdCIsIm4iOiLDgW5nZWxvIiwieCI6MTgyNzk5MzYwMCwicCI6ImZvdW5kZXIifQ.dxkzOi0hQu-9uorUZzYSR1uORWZGV18joscZxp29MPEfiY4hHsu1rYJCY1A_7Ok2744oz4B31FbdZhTkScQbAw'
const old = 'KEMET-eyJ2IjoxLCJlIjoiYW5nZWxvQGV4YW1wbGUudGVzdCIsIm4iOiLDgW5nZWxvIiwieCI6MTcwMDAwMDAwMCwicCI6ImZvdW5kZXIifQ.G-ROR6KwFrwgLaqx4Q10X4dkigX43E67f2-f8Igof5goCp3x4lX12UGHE71cpSOnpxwFevtDRYoUqXFFtu2uCA'

/** signLicense de kemet-capital.com (lib/automate-onboarding.js), copiada tal cual. */
function signLicense({ email, name, expires }: { email: string; name: string; expires: number }, key: any) {
  const body = Buffer.from(JSON.stringify({ v: 1, e: email, n: name, x: Math.floor(expires / 1000), p: 'founder' })).toString('base64url')
  return 'KEMET-' + body + '.' + sign(null, Buffer.from(body), key).toString('base64url')
}

describe('licencia de fundador (igual que FounderLicense.swift)', () => {
  it('lee una firmada por Kemet', () => {
    const g = verifyFounder(valid, pub)!
    expect(g.email).toBe('angelo@example.test'); expect(g.name).toBe('Ángelo'); expect(g.plan).toBe('founder')
    expect(g.expires.getTime()).toBe(1827993600 * 1000)
  })
  it('una caducada se lee, y quien llama ve que caducó', () => { expect(verifyFounder(old, pub)!.expires.getTime()).toBeLessThan(Date.now()) })
  it('con la clave de producción, una firma de otra clave no vale', () => { expect(verifyFounder(valid)).toBeNull() })
  it('firma tocada', () => { expect(verifyFounder(valid.slice(0, -1) + (valid.endsWith('A') ? 'B' : 'A'), pub)).toBeNull() })
  it('datos cambiados con la firma de otros', () => {
    const sig = valid.slice(6).split('.')[1]
    const forged = 'KEMET-' + Buffer.from('{"v":1,"e":"x@y.z","x":4102444800}').toString('base64').replace(/=/g, '') + '.' + sig
    expect(verifyFounder(forged, pub)).toBeNull()
  })
  it('basura', () => { for (const j of ['', 'KEMET-', 'KEMET-abc', 'lemon-1234-5678', 'KEMET-a.b.c', 'KEMET-a!b.c']) expect(verifyFounder(j, pub)).toBeNull() })
  it('con espacios al pegar', () => { expect(verifyFounder('  ' + valid + '\n', pub)).not.toBeNull() })
  it('un código recién firmado con signLicense de Kemet vale aquí', () => {
    const { publicKey, privateKey } = generateKeyPairSync('ed25519')
    const raw = Buffer.from(publicKey.export({ format: 'jwk' }).x!, 'base64url').toString('base64')
    const code = signLicense({ email: 'a@b.c', name: 'Ana', expires: Date.now() + 365 * 86400_000 }, privateKey)
    expect(verifyFounder(code, raw)?.email).toBe('a@b.c')
    const r = activateFounder(code, new Date(), raw)
    expect(r.keep).toBe(true); expect(isPro(r.saved)).toBe(true); expect(founderUntil(r.saved)).not.toBeNull()
    expect(activateFounder(code, new Date(Date.now() + 400 * 86400_000), raw).keep).toBe(false)
  })
  it('la clave pública de producción es la del Mac', async () => {
    const fs = await import('node:fs')
    const swift = fs.readFileSync(new URL('../../Sources/FounderLicense.swift', import.meta.url), 'utf8')
    const { FOUNDER_PUBLIC_KEY } = await import('../src/core/license')
    expect(swift).toContain(`publicKey = "${FOUNDER_PUBLIC_KEY}"`)
  })
})
