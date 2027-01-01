import { describe, expect, it } from 'vitest'
import { registerShortcutList, type Shortcut } from '../src/core/shortcuts'

const shortcut = (id: string, accelerator: string): Shortcut => ({ id, accelerator, run: () => {} })
const list = [shortcut('1', 'Control+Shift+1'), shortcut('toggleBar', 'Control+Alt+D'), shortcut('dictate', 'Control+Alt+M')]

/** Un register falso: `taken` son los que ya tiene otro programa. */
function fake(taken: string[] = []) {
  const done: string[] = []
  const register = (acc: string) => { if (taken.includes(acc)) return false; done.push(acc); return true }
  return { done, register }
}

describe('atajos globales', () => {
  it('todos libres: ninguno falla', () => {
    const f = fake()
    expect(registerShortcutList(list, f.register)).toEqual([])
    expect(f.done).toEqual(['Control+Shift+1', 'Control+Alt+D', 'Control+Alt+M'])
  })

  it('uno ocupado sale en la lista y los demás se registran', () => {
    const f = fake(['Control+Alt+D'])
    expect(registerShortcutList(list, f.register)).toEqual(['toggleBar'])
    expect(f.done).toEqual(['Control+Shift+1', 'Control+Alt+M'])
  })

  it('uno que lanza error cuenta como ocupado y no corta a los demás', () => {
    const f = fake()
    const failed = registerShortcutList(list, acc => { if (acc === 'Control+Shift+1') throw new Error('bad accelerator'); return f.register(acc) })
    expect(failed).toEqual(['1'])
    expect(f.done).toEqual(['Control+Alt+D', 'Control+Alt+M'])
  })

  it('los vacíos se ignoran', () => {
    const f = fake([''])
    expect(registerShortcutList([shortcut('board', ''), shortcut('dictate', 'Control+Alt+M')], f.register)).toEqual([])
    expect(f.done).toEqual(['Control+Alt+M'])
  })

  it('al repetir con el atajo cambiado, la lista queda vacía', () => {
    const f = fake(['Control+Alt+D'])
    expect(registerShortcutList(list, f.register)).toEqual(['toggleBar'])
    const changed = list.map(x => x.id === 'toggleBar' ? { ...x, accelerator: 'Control+Alt+B' } : x)
    expect(registerShortcutList(changed, f.register)).toEqual([])
  })
})
