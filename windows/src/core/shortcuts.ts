// Atajos globales: Windows no deja registrar el que ya tiene otro programa, y hay que saber cuál es para avisar.

/** `id`: '1'…'9' (las teclas), 'toggleBar', 'dictate' o 'board'. */
export interface Shortcut { id: string; accelerator: string; run: () => void }

/** Intenta registrarlos todos y devuelve los `id` de los que fallaron (register dice que no o lanza). Los vacíos se ignoran. */
export function registerShortcutList(list: Shortcut[], register: (accelerator: string, run: () => void) => boolean): string[] {
  const failed: string[] = []
  for (const { id, accelerator, run } of list) {
    if (!accelerator) continue
    let ok = false
    try { ok = register(accelerator, run) } catch { ok = false }
    if (!ok) failed.push(id)
  }
  return failed
}
