import { contextBridge, ipcRenderer } from 'electron'

// La página del tablero (board/src/Board.tsx) habla con el motor como en el Mac, por
// window.webkit.messageHandlers.board.postMessage({path, body}) con respuesta; aquí eso va por IPC al BoardEngine.
contextBridge.exposeInMainWorld('webkit', {
  messageHandlers: { board: { postMessage: (m: { path: string; body: unknown }) => ipcRenderer.invoke('board', m) } },
})

// En Windows los botones de la ventana están a la derecha (titleBarOverlay), no a la izquierda como en el Mac.
window.addEventListener('DOMContentLoaded', () => {
  const st = document.createElement('style')
  st.textContent = '.ab-top{padding-left:14px!important;padding-right:150px!important}'
  document.head.appendChild(st)
})
