// One site in a window without any frame (frameless-app <url>, browsers.nix):
// no title bar, no window controls, no menu. The page drags the window from
// its `app-region: drag` parts; Super+drag moves it anyway. Each site keeps its
// own profile (cookies, IndexedDB, its service worker) and one window: opened
// again, the window comes forward. Links off the site open in the default
// browser. Reload, devtools and zoom keep their usual keys; every other key is
// the page's.
//
// Sign-in at humane.tools accounts happens in the system browser (ht's
// ADR-010): the window never shows the provider's authorize page, it opens
// <accounts>/desktop?scheme=humane-desktop&continue=<authorize url> there
// instead. The browser hands the answer back as
// humane-desktop://open?url=<the site's callback>: the system starts
// frameless-app with it, and the site's window loads the callback, where its
// pending sign-in waits.
const { app, BrowserWindow, Menu, session, shell } = require("electron")
const fs = require("node:fs")
const path = require("node:path")

const ACCOUNTS = new URL(process.env.FRAMELESS_ACCOUNTS_URL || "https://accounts.humane.tools").origin
const AUTHORIZE_PATH = "/api/auth/oauth2/authorize"
const SCHEME = "humane-desktop"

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

const launchedWith = handOffIn(process.argv)
const siteArg = process.argv.find((a) => /^https?:\/\//.test(a))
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

const isAuthorize = (u) => {
  try {
    const url = new URL(u)
    return url.origin === ACCOUNTS && url.pathname === AUTHORIZE_PATH
  } catch {
    return false
  }
}
const signInInBrowser = (authorize) =>
  shell.openExternal(`${ACCOUNTS}/desktop?${new URLSearchParams({ scheme: SCHEME, continue: authorize })}`)

if (!app.requestSingleInstanceLock()) app.quit()
else {
  let win
  app.on("second-instance", (_event, argv) => {
    if (!win) return
    const back = handOffIn(argv)
    if (back && back.origin === site.origin) win.loadURL(back.href)
    if (win.isMinimized()) win.restore()
    win.focus()
  })
  app.whenReady().then(() => {
    const own = (u) => {
      try { return new URL(u).origin === site.origin } catch { return false }
    }
    // The microphone (dictation), notifications, the clipboard: the site's own pages may.
    session.defaultSession.setPermissionRequestHandler((_wc, _perm, done, details) => done(own(details.requestingUrl)))
    session.defaultSession.setPermissionCheckHandler((_wc, _perm, origin) => own(origin))
    win = new BrowserWindow({
      width: 1600,
      height: 1000,
      frame: false,
      backgroundColor: background,
      webPreferences: { preload: path.join(__dirname, "preload.js") },
    })
    win.webContents.setWindowOpenHandler(({ url }) => {
      if (own(url)) return { action: "allow" }
      if (isAuthorize(url)) signInInBrowser(url)
      else shell.openExternal(url)
      return { action: "deny" }
    })
    // The page going to the sign-in (a link, a script, its server's redirect): the browser signs in.
    const toBrowser = (event) => {
      if (!event.isMainFrame || !isAuthorize(event.url)) return
      event.preventDefault()
      signInInBrowser(event.url)
    }
    win.webContents.on("will-navigate", toBrowser)
    win.webContents.on("will-redirect", toBrowser)
    win.webContents.on("before-input-event", (event, input) => {
      if (input.type !== "keyDown") return
      const mod = input.control || input.meta
      const key = input.key.toLowerCase()
      const wc = win.webContents
      if (key === "f12" || (mod && input.shift && key === "i")) wc.toggleDevTools()
      else if (key === "f5" || (mod && key === "r")) input.shift ? wc.reloadIgnoringCache() : wc.reload()
      else if (mod && (key === "=" || key === "+")) wc.setZoomLevel(wc.getZoomLevel() + 0.5)
      else if (mod && key === "-") wc.setZoomLevel(wc.getZoomLevel() - 0.5)
      else if (mod && key === "0") wc.setZoomLevel(0)
      else return
      event.preventDefault()
    })
    win.loadURL(launchedWith && launchedWith.origin === site.origin ? launchedWith.href : site.href)
  })
  app.on("window-all-closed", () => app.quit())
}
