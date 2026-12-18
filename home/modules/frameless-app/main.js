// One site in a window without any frame (frameless-app <url>, browsers.nix):
// no title bar, no window controls, no menu. The page drags the window from
// its `app-region: drag` parts; Super+drag moves it anyway. Each site keeps its
// own profile (cookies, IndexedDB, its service worker) and one window: opened
// again, the window comes forward. A window the page opens (a page of the
// site, or a popup it asks for with window.open's features, e.g. Flow's
// preview and Review windows) is frameless too, and is dressed as the main
// one. Every other window or page off the site goes to the OS (xdg-open:
// on gondor the dispatcher, browsers.nix, which sends another humane.tools
// app's link to its own window and the rest to the browser), except Flow's
// Review pop-out and the sign-in below.
// `frameless-app <url of the site>` while it runs hands the url to the page:
// the window comes forward and the page gets a cancelable `humane:open`
// event; if no listener takes it, the window loads the url (ht's ADR-013).
// `--frameless-window=<url>` opens that page in a window of its own beside
// the main one (run-or-raise's keys for Flow's preview and Review windows,
// when there is none). Reload and zoom keep their usual keys, devtools only
// F12 (Ctrl+Shift+I, a slip from Flow's Ctrl+I, is the page's); every other
// key is the page's. A page whose renderer dies loads again. Electron's spellchecker is off: no red underlines (Flow's
// and Mail's Writegood marks are the pages' own). A download (the page's or
// one of its frames') goes straight to the Downloads folder, as in Chrome, and
// a notification says so; a click on it shows the file. Electron's own way, a save dialog, never showed.
//
// Sign-in at humane.tools accounts happens in the system browser (ht's
// ADR-010): the window never shows the provider's authorize page, it opens
// <accounts>/desktop?scheme=humane-desktop&continue=<authorize url> there
// instead. The browser hands the answer back as
// humane-desktop://open?url=<the site's callback>: the system starts
// frameless-app with it, and the site's window loads the callback, where its
// pending sign-in waits.
//
// A page of the site may ask for Chromium's trace (preload.js): from its
// first ask, tracing runs in a ring buffer (renderer, GPU, display); on a
// freeze the page gets the buffer's last seconds, gzipped, at most one in
// TRACE_EVERY_MS. Flow does, to tell a starved main thread from its own work.
const { app, BrowserWindow, Menu, Notification, contentTracing, ipcMain, session, shell } = require("electron")
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const zlib = require("node:zlib")
const { pipeline } = require("node:stream/promises")

const TRACE = {
  recording_mode: "record-continuously",
  trace_buffer_size_in_kb: 64 * 1024,
  included_categories: [
    "toplevel",
    "input",
    "benchmark",
    "devtools.timeline",
    "disabled-by-default-devtools.timeline",
    "disabled-by-default-devtools.timeline.frame",
    "blink",
    "cc",
    "gpu",
    "viz",
    "ui",
    "v8.execute",
    "renderer.scheduler",
  ],
}
const TRACE_EVERY_MS = 4 * 60 * 1000
const HEAP_EVERY_MS = 6 * 60 * 60 * 1000

const ACCOUNTS = new URL(process.env.FRAMELESS_ACCOUNTS_URL || "https://accounts.humane.tools").origin
const AUTHORIZE_PATH = "/api/auth/oauth2/authorize"
const SCHEME = "humane-desktop"
// The one other site that opens in a frameless window: Flow's Review, as a popup it asks for.
const REVIEW = new URL(process.env.FRAMELESS_REVIEW_URL || "https://review.humane.tools").origin
const APPS_DOMAIN = process.env.FRAMELESS_APPS_DOMAIN || "humane.tools"

// A sign-in coming back: the callback url, if it is one (http(s), with a state).
const handOffOf = (arg) => {
  try {
    const url = new URL(arg)
    if (url.protocol !== SCHEME + ":" || url.host !== "open") return null
    const target = new URL(url.searchParams.get("url"))
    if (!/^https?:$/.test(target.protocol) || !target.searchParams.get("state")) return null
    return target
  } catch {
    return null
  }
}
const handOffIn = (argv) => argv.map(handOffOf).find(Boolean) ?? null

// A page for a window of its own: --frameless-window=<http(s) url>.
const pageIn = (argv) => {
  const arg = argv.find((a) => a.startsWith("--frameless-window="))
  try {
    const url = new URL(arg.slice("--frameless-window=".length))
    return /^https?:$/.test(url.protocol) ? url : null
  } catch {
    return null
  }
}

const linkIn = (argv) => {
  try {
    return new URL(argv.find((a) => /^https?:\/\//.test(a)))
  } catch {
    return null
  }
}

const launchedWith = handOffIn(process.argv)
const siteArg = linkIn(process.argv)?.href
const site = siteArg ? new URL(siteArg) : launchedWith
if (!site) process.exit(1)
// The window's color before the page paints, the site's own: --frameless-background=rrggbb.
const backgroundArg = process.argv.find((a) => /^--frameless-background=[0-9a-f]{6}$/i.test(a))
const background = backgroundArg ? "#" + backgroundArg.split("=")[1] : "#24201d"

// The window's class (X11) and app_id (Wayland) is the name in the
// package.json frameless-app writes for the site: its host, dots as dashes.
const userData = path.join(app.getPath("appData"), "frameless-apps", site.host)
// A hand-off opens only a site already used here: a link can't make a window
// of any site. Out before Electron makes a profile for it.
if (!siteArg && !fs.existsSync(userData)) process.exit(0)
app.setPath("userData", userData)
Menu.setApplicationMenu(null)
// Redraw the whole window on every change: parts of Flow's window went blank on
// gondor (Wayland, Mesa on a Radeon 780M) while the page was complete, which
// looks like partial swaps losing the parts they didn't redraw. Unproven.
app.commandLine.appendSwitch("ui-disable-partial-swap")

const isAuthorize = (u) => {
  try {
    const url = new URL(u)
    return url.origin === ACCOUNTS && url.pathname === AUTHORIZE_PATH
  } catch {
    return false
  }
}
// Where a download goes: Downloads/<name>, or <name> (1), (2), … beside a file of that name.
const savePathFor = (name) => {
  const dir = app.getPath("downloads")
  const { name: stem, ext } = path.parse(path.basename(name) || "download")
  for (let n = 0; ; n++) {
    const candidate = path.join(dir, n === 0 ? stem + ext : `${stem} (${n})${ext}`)
    if (!fs.existsSync(candidate)) return candidate
  }
}
const saveDownloads = (ses) =>
  ses.on("will-download", (_event, item) => {
    const file = savePathFor(item.getFilename())
    fs.mkdirSync(path.dirname(file), { recursive: true })
    item.setSavePath(file)
    item.once("done", (_e, state) => {
      if (!Notification.isSupported()) return
      const note = new Notification(
        state === "completed"
          ? { title: "Downloaded", body: `${path.basename(file)} is in ${path.dirname(file)}` }
          : { title: "Download failed", body: `${path.basename(file)}: ${state}` },
      )
      if (state === "completed") note.on("click", () => shell.showItemInFolder(file))
      note.show()
    })
  })

const signInInBrowser = (authorize) =>
  shell.openExternal(`${ACCOUNTS}/desktop?${new URLSearchParams({ scheme: SCHEME, continue: authorize })}`)

if (!app.requestSingleInstanceLock()) app.quit()
else {
  let win
  let openPage = null
  // A link of the site for the page: it may show it in place, else the window loads it.
  const handOff = async (url) => {
    const ask = `!window.dispatchEvent(new CustomEvent("humane:open", {cancelable: true, detail: {url: ${JSON.stringify(url.href)}}}))`
    const taken = await Promise.race([
      win.webContents.executeJavaScript(ask, true).catch(() => false),
      new Promise((resolve) => setTimeout(() => resolve(false), 2000)),
    ])
    if (!taken && !win.isDestroyed()) win.loadURL(url.href)
  }
  app.on("second-instance", (_event, argv) => {
    if (!win || win.isDestroyed()) return
    const page = pageIn(argv)
    if (page && openPage) return openPage(page)
    const back = handOffIn(argv)
    const link = linkIn(argv)
    if (back && back.origin === site.origin) win.loadURL(back.href)
    // The bare site (a key, the menu entry) only brings the window forward.
    else if (link?.origin === site.origin && (link.pathname !== "/" || link.search || link.hash)) handOff(link)
    if (win.isMinimized()) win.restore()
    win.show()
    win.focus()
  })
  app.whenReady().then(() => {
    const own = (u) => {
      try { return new URL(u).origin === site.origin } catch { return false }
    }
    // The microphone (dictation), notifications, the clipboard: the site's own pages may.
    session.defaultSession.setPermissionRequestHandler((_wc, _perm, done, details) => done(own(details.requestingUrl)))
    session.defaultSession.setPermissionCheckHandler((_wc, _perm, origin) => own(origin))
    // Screen capture: the site's own pages may capture their own window, with no picker (Flow's preview clips).
    session.defaultSession.setDisplayMediaRequestHandler((request, done) => {
      try {
        done(request.frame && own(request.frame.url) ? { video: request.frame } : {})
      } catch {}
    })
    saveDownloads(session.defaultSession)
    const frameless = { frame: false, backgroundColor: background, webPreferences: { preload: path.join(__dirname, "preload.js"), spellcheck: false } }
    win = new BrowserWindow({ width: 1600, height: 1000, ...frameless })
    let tracing = null
    let tracedAt = 0
    const startTracing = () =>
      (tracing = contentTracing.startRecording(TRACE).then(
        () => true,
        () => ((tracing = null), false),
      ))
    ipcMain.handle("frameless:watch-freezes", (event) => (own(event.senderFrame?.url) ? (tracing ?? startTracing()) : false))
    ipcMain.handle("frameless:freeze-trace", async (event) => {
      if (!own(event.senderFrame?.url) || !tracing || Date.now() - tracedAt < TRACE_EVERY_MS) return null
      tracedAt = Date.now()
      if (!(await tracing)) return null
      const file = path.join(os.tmpdir(), `frameless-trace-${process.pid}-${tracedAt}.json`)
      try {
        await contentTracing.stopRecording(file)
      } finally {
        startTracing()
      }
      try {
        const json = await fs.promises.readFile(file)
        return await new Promise((resolve, reject) => zlib.gzip(json, (e, gz) => (e ? reject(e) : resolve(gz))))
      } finally {
        fs.rmSync(file, { force: true })
      }
    })
    // A heap snapshot of the asking page, gzipped, at most one in HEAP_EVERY_MS: Flow asks when
    // a version it swapped out stays alive (flow: client/extensions/stalls.ts), for what holds it.
    let heapAt = 0
    ipcMain.handle("frameless:heap-snapshot", async (event) => {
      if (!own(event.senderFrame?.url) || Date.now() - heapAt < HEAP_EVERY_MS) return null
      heapAt = Date.now()
      const file = path.join(os.tmpdir(), `frameless-heap-${process.pid}-${heapAt}.heapsnapshot`)
      try {
        await event.sender.takeHeapSnapshot(file)
        const parts = []
        await pipeline(fs.createReadStream(file), zlib.createGzip(), async function* (gz) {
          for await (const part of gz) parts.push(part)
        })
        return Buffer.concat(parts)
      } finally {
        fs.rmSync(file, { force: true })
      }
    })
    // A page's window.focus() only focuses its contents (Electron's ActivateContents); its
    // window comes forward here (flow: the preview's own window, preview-window.ts).
    ipcMain.handle("frameless:raise", (event) => {
      const w = BrowserWindow.fromWebContents(event.sender)
      if (!own(event.senderFrame?.url) || !w) return false
      if (w.isMinimized()) w.restore()
      w.show()
      w.focus()
      return true
    })
    const originOf = (u) => {
      try { return new URL(u).origin } catch { return null }
    }
    // The page going to the sign-in (a link, a script, its server's redirect): the browser signs in.
    const toBrowser = (event) => {
      if (!event.isMainFrame || !isAuthorize(event.url)) return
      event.preventDefault()
      signInInBrowser(event.url)
    }
    // A page of the window's own site leaving it (a link, a script) goes to the OS,
    // the accounts' pages (sign-out) and its server's redirects (an OAuth connect) stay.
    const leaving = (wc, home) => (event) => {
      if (!event.isMainFrame) return
      if (isAuthorize(event.url)) return toBrowser(event)
      const to = originOf(event.url)
      if (!/^https?:/.test(to ?? "") || to === home || to === ACCOUNTS) return
      if (originOf(wc.getURL()) !== home) return
      event.preventDefault()
      shell.openExternal(event.url)
    }
    // A server's redirect follows in the window (an OAuth connect), but one to another of
    // the apps (a consent's answer, e.g. Todos to Time's callback) goes to that app's window.
    const redirected = (home) => (event) => {
      if (!event.isMainFrame) return
      if (isAuthorize(event.url)) return toBrowser(event)
      let to
      try { to = new URL(event.url) } catch { return }
      if (to.origin === home || to.origin === ACCOUNTS || !/^https?:$/.test(to.protocol)) return
      if (to.hostname !== APPS_DOMAIN && !to.hostname.endsWith("." + APPS_DOMAIN)) return
      event.preventDefault()
      shell.openExternal(event.url)
    }
    // The main window and each one opened from it: what it may open, the
    // sign-in, the keys. home: the site its pages are of (the Review window's is Review).
    const dress = (w, home = site.origin) => {
      w.webContents.setWindowOpenHandler(({ url, disposition }) => {
        const to = originOf(url)
        if (isAuthorize(url)) signInInBrowser(url)
        // Flow looking for its preview window by name (open("", name)): none, so no window.
        else if (url === "" || url === "about:blank") {}
        // From the Review window, a link of the site goes to the main window.
        else if (to === site.origin && home !== site.origin) app.emit("second-instance", null, [url])
        else if (to === home || (to === REVIEW && disposition === "new-window"))
          return { action: "allow", overrideBrowserWindowOptions: frameless }
        else shell.openExternal(url)
        return { action: "deny" }
      })
      w.webContents.on("did-create-window", (child, { url }) => dress(child, originOf(url) === REVIEW ? REVIEW : site.origin))
      w.webContents.on("will-navigate", leaving(w.webContents, home))
      w.webContents.on("will-redirect", redirected(home))
      // A renderer that died (out of memory: Flow's, Dec 18) leaves the window black, its keys
      // with it (Ctrl+R reaches no page): the page loads again, at most once a minute.
      let goneAt = 0
      w.webContents.on("render-process-gone", (_event, { reason, exitCode }) => {
        console.error(`frameless-app: the renderer of ${w.webContents.getURL()} is gone (${reason}, exit ${exitCode})`)
        if (reason === "clean-exit") return
        const wait = Math.max(500, goneAt + 60_000 - Date.now())
        goneAt = Date.now() + wait
        setTimeout(() => w.isDestroyed() || w.webContents.reload(), wait)
      })
      w.webContents.on("before-input-event", (event, input) => {
        if (input.type !== "keyDown") return
        const mod = input.control || input.meta
        const key = input.key.toLowerCase()
        const wc = w.webContents
        if (key === "f12") wc.toggleDevTools()
        else if (key === "f5" || (mod && key === "r")) input.shift ? wc.reloadIgnoringCache() : wc.reload()
        else if (mod && (key === "=" || key === "+")) wc.setZoomLevel(wc.getZoomLevel() + 0.5)
        else if (mod && key === "-") wc.setZoomLevel(wc.getZoomLevel() - 0.5)
        else if (mod && key === "0") wc.setZoomLevel(0)
        else return
        event.preventDefault()
      })
    }
    dress(win)
    win.loadURL(launchedWith && launchedWith.origin === site.origin ? launchedWith.href : site.href)
    openPage = (url) => {
      const w = new BrowserWindow({ width: 1000, height: 900, ...frameless })
      dress(w, url.origin === REVIEW ? REVIEW : site.origin)
      w.loadURL(url.href)
      w.focus()
    }
    const page = pageIn(process.argv)
    if (page) openPage(page)
  })
  app.on("window-all-closed", () => app.quit())
}
