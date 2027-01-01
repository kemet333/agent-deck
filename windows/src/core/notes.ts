import { T } from './i18n'

/** `copied`: no se pudo escribir y el texto quedó copiado. `empty`: no había texto. `error`: fallo inesperado. */
export type WriteFailure = 'copied' | 'empty' | 'error'

/** El aviso de una tecla que no ha escrito. Hasta 100 caracteres, para que quepa en las dos líneas de la barra. */
export function writeFailureNote(failure: WriteFailure): string {
  switch (failure) {
    case 'copied': return T.s("Couldn't type in this window. The text is copied: paste it with Ctrl+V.", 'No se ha podido escribir en esta ventana. El texto está copiado: pégalo con Ctrl+V.')
    case 'empty': return T.s('There is nothing copied or selected to type.', 'No hay nada copiado o seleccionado que escribir.')
    case 'error': return T.s("The key couldn't type. Try again.", 'La tecla no ha podido escribir. Vuelve a intentarlo.')
  }
}

/**
 * ¿La nota de la barra sale además como notificación de Windows? Plegada en el orbe no hay dónde leerla.
 * `callerNotifies`: quien la pide ya muestra la suya (las alertas del copiloto) y no puede salir dos veces.
 */
export function noteNeedsNotification(text: string, collapsed: boolean, callerNotifies = false): boolean {
  return text.trim() !== '' && collapsed && !callerNotifies
}
