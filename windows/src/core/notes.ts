/**
 * ¿La nota de la barra sale además como notificación de Windows? Plegada en el orbe no hay dónde leerla.
 * `callerNotifies`: quien la pide ya muestra la suya (las alertas del copiloto) y no puede salir dos veces.
 */
export function noteNeedsNotification(text: string, collapsed: boolean, callerNotifies = false): boolean {
  return text.trim() !== '' && collapsed && !callerNotifies
}
