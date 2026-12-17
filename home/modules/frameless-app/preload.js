// Tells the page it draws the whole window: it marks where the window is
// dragged from (flow: client/styles/layout.css, `.frameless .titlebar`).
document.addEventListener("DOMContentLoaded", () => document.documentElement.classList.add("frameless"))

// The browser's trace, for a page that finds its main thread starved
// (flow: client/extensions/stalls.ts): watchFreezes keeps it running in a ring
// buffer, freezeTrace answers its last seconds, gzipped (main.js).
const { contextBridge, ipcRenderer } = require("electron")
contextBridge.exposeInMainWorld("framelessShell", {
  watchFreezes: () => ipcRenderer.invoke("frameless:watch-freezes"),
  freezeTrace: () => ipcRenderer.invoke("frameless:freeze-trace"),
  // A heap snapshot of this page, gzipped (main.js), when a swapped-out version stays alive.
  heapSnapshot: () => ipcRenderer.invoke("frameless:heap-snapshot"),
  // Electron ignores a page's window.focus(): the window comes forward from main.js.
  raise: () => ipcRenderer.invoke("frameless:raise"),
})
