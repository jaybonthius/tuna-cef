# Report: Tuna for macOS (CEF)

## In short

- **Download:** <https://github.com/jaybonthius/tuna-cef/releases/tag/v0.1.0>,
  `Tuna-0.1.0-arm64.dmg` for Apple Silicon or `Tuna-0.1.0-x86_64.dmg` for Intel.
  Every push to `main` also produces an arm64 `.dmg` as a workflow artifact.
- **Open it:** drag Tuna to Applications, then either run
  `xattr -dr com.apple.quarantine /Applications/Tuna.app`, or open Tuna once and
  click **Open Anyway** in System Settings → Privacy & Security. On macOS 13
  and 14, Control-click → Open also works; macOS 15 removed that route.
- **Repository:** <https://github.com/jaybonthius/tuna-cef> (private), cloned at
  `/home/jay/Code/tuna-cef`.
- **CI:** the "Build" workflow is green. The v0.1.0 run built both
  architectures, ran the smoke test on Apple Silicon (32 checks passed, 0
  failed) and published the release.

## What is possible

**Square corners: yes.** The window is a borderless `NSWindow`
(`NSWindowStyleMaskBorderless`, plus the resizable and miniaturizable flags).
macOS rounds only windows that have a title bar, so the corners are square.
There is no title bar, no traffic-light buttons and no address bar. The CI
screenshots show a plain rectangle with sharp corners. What borderless costs,
and what replaces it:

- **Becoming the key window.** AppKit refuses keyboard focus to borderless
  windows by default. The `NSWindow` subclass overrides
  `canBecomeKeyWindow`/`canBecomeMainWindow`. In CI, focus and typing work
  after a click.
- **Moving.** There is no title bar to drag. Hold **Control-Command** and drag
  anywhere; this uses AppKit's own window drag (`performWindowDragWithEvent:`),
  which also snaps to screen edges. The page never sees those clicks.
- **Resizing.** AppKit gives borderless windows no resize edges, so Tuna puts
  invisible strips 5 points wide along the edges (12-point squares at the
  corners) above the page. They show resize cursors and resize the window.
  **Control-Option-Command-drag** also resizes from the nearest corner. The
  cost is that clicks in those few points at the edges go to the resize strips
  instead of the page.
- **Full screen.** Native full screen, with its own Space, needs a titled
  window. **Control-Command-F** (View → Toggle Full Screen) fills the whole
  screen instead and auto-hides the menu bar and Dock; it stays on the current
  Space. **Window → Fill Screen** fills the screen but keeps the menu bar and
  Dock.
- **Lost entirely:** double-clicking a title bar to zoom, the green button's
  tiling menu, and dragging a title bar to a screen edge to tile (macOS 15).
- **Mission Control and Command-Tab.** The window is marked as a managed,
  cycling window and has the page's title, so it should appear in Mission
  Control like any other window. CI did not check this.
- **Kept:** the window shadow, the Dock icon, and a reopened window when you
  click the Dock icon. The window also restores its position and size on the
  next launch (checked in CI).

**Menu bar: kept, but minimal.** The menu bar is global, not part of the
window, and Command-Q and copy/paste/undo need it. It has:

- **Tuna:** About, Hide, Hide Others, Show All, Quit (⌘Q).
- **Edit:** Undo ⌘Z, Redo ⇧⌘Z, Cut ⌘X, Copy ⌘C, Paste ⌘V, Select All ⌘A.
- **View:** Reload, Toggle Full Screen ⌃⌘F.
- **Window:** Minimize, Fill Screen, Center.

Hide and Minimize have no shortcuts, and there is no Close item, so ⌘H, ⌘M
and ⌘W belong to the page. Tuna also turns off the menu items AppKit adds by
itself: Emoji & Symbols (⌃⌘Space), Dictation, and window tabbing.

**Keys: what reaches the page.** All of the following was checked in CI with
real keyboard events through the macOS event system:

| Keys | What the page sees |
| --- | --- |
| Plain typing | Normal text input |
| **Left Option** + key | Meta: Option-d gives `key "d"` with `altKey`, not `∂`. Option-e (a dead key) gives `"e"` with no accent composition. Option-Shift-d gives `"D"` with `altKey` and `shiftKey`. Option-Space gives `" "` with `altKey`. |
| Control + left Option + key | C-M-f gives `key "f"` with `ctrlKey` and `altKey` |
| Control + key | Control-a gives `key "a"` with `ctrlKey` |
| **Right Option** + key | Normal macOS special characters (`∂`, and Option-e then e gives `é`), for passwords and text |
| ⌘W, ⌘H, ⌘M, ⌃⌘Space | Reach the page (`metaKey`); nothing else happens |
| ⌘C / ⌘V / ⌘Z | Reach the page first. If the page does not `preventDefault()`, the menu then copies, pastes or undoes (checked with the real clipboard) |
| ⌘Q | Always quits, even if the page wants the key. The quit is orderly; the exit code is 0 |

How it works: left Option key events go straight to the renderer through CEF
158's new `CefBrowserHost::SendKeyboardEvent`, with the unmodified character
as the key. This skips macOS text input, which is what turns Option into
special characters and dead keys. Return, Tab, Delete, the arrows and the
function keys stay on the normal path (they already arrive as `altKey` plus
the key name), so Option-Delete and Option-arrow still edit text in forms.

**Keys that cannot reach the page.** macOS takes these before any app sees
them: ⌘Tab, ⌘Space (Spotlight), ⌃Space and ⌃⌥Space (switch input source,
only if you have more than one), ⌃ plus the arrow keys (Mission Control and
Spaces), ⇧⌘3/4/5 (screenshots), ⌥⌘Esc (Force Quit), and anything else listed
in System Settings → Keyboard → Keyboard Shortcuts. Turn them off there to
free them for Tuna. Tuna has a single hard-coded choice: Meta is the left
Option key and right Option types special characters; this cannot be changed
in the app.

**Cookies and storage persist.** CEF keeps its profile in
`~/Library/Application Support/tuna-cef`, and session cookies are kept as
well, so the Authelia session survives restarts. CI checked that a persistent
cookie, a session cookie and localStorage survive a quit and relaunch, using
the real login Keychain. Chromium encrypts cookies with a key stored in the
Keychain item "Tuna Safe Storage". Because each build has a new ad-hoc
signature, macOS may ask once after an update whether Tuna may use that item;
click Always Allow.

## What I built

- **Base: the CEF binary distribution.** It is the "minimal" build, version
  158.0.3 (Chromium 158), pinned with SHA-1 checksums in `cef-version.env`. The
  app is my own small Objective-C++ program shaped like CEF's `cefsimple`
  sample: it creates its own `NSWindow` and hosts an "Alloy-style" CEF browser
  view inside it.
  - I chose it over CEF's Views framework, whose frameless windows still have
    rounded corners and give little control over the `NSWindow`.
  - I chose it over wrappers, which are not CEF (Electron, Tauri/WKWebView) or
    are much larger (JCEF, CefSharp). This way the borderless window, the
    event routing for Meta and ⌘Q, and the menu are all under direct control.
- **Code:** `src/main_mac.mm` (window, resize strips, menus, key routing,
  `main`), `src/tuna_client.*` (title, popups and new-tab links go to the
  default browser, load-error page with Try again, orderly close), and the
  helper entry point and Info.plist templates from `cefsimple`. That is about
  1,000 lines.
- **Packaging:** `scripts/make-dmg.sh` signs ad hoc from the inside out, checks
  the signature with `codesign --verify --deep --strict`, and builds a
  compressed `.dmg` containing Tuna.app, an Applications link and `Licenses/`.
- **Licences:** CEF's `LICENSE.txt` and Chromium's `CREDITS.html` ship in the
  `.dmg` (`Licenses/`) and inside the app (`Contents/Resources`). The repo has
  no licence of its own.
- **Workflow:** `.github/workflows/build.yml` has three jobs.
  - **Build:** arm64 on every push; arm64 and x86_64 on tags and manual runs.
  - **Smoke test:** installs the app from the arm64 `.dmg` and drives it with
    real HID events (`tests/smoke`). It uploads screenshots and app logs as
    the `smoke-test-output` artifact.
  - **Publish release:** runs on `v*` tags and attaches both `.dmg` files.
- **README:** what the app does, how to install, the keys, how to build, and CI.

## What did not work, or was not checked

- **The real site never rendered in CI.** tuna.tungo.org resolves to a
  Tailscale address (100.111.127.122), and the GitHub runner cannot reach it:
  `curl` timed out. The CI tests therefore point the app at a local test page
  through Chromium's remote-debugging protocol. Every check is about the app,
  not the site. On a Mac outside the tailnet, the window stays blank until the
  connection times out and then shows an error page with a Try again link.
- **Intel build: compiled and packaged, never launched.** The CI runner is
  Apple Silicon.
- **No universal build.** There are two `.dmg` files instead. A universal app
  would mean merging both CEF frameworks with `lipo`, which doubles the
  download (each `.dmg` is already about 170–185 MB).
- **Not signed with a Developer ID or notarized.** That needs a paid Apple
  developer account, so you get the Gatekeeper step above and the possible
  Keychain prompt after updates.
- **Not exercised in CI:** Mission Control, Minimize, Hide, Fill Screen,
  Center, the resize cursors (they need a person looking), and popups or
  new-tab links opening in the default browser.
- **Log noise:** Chromium logs one error line at startup, "Unable to derive
  validation category for current process … -67030". It comes from its
  code-signing self-check on ad-hoc builds. Nothing failed because of it.
- **When launched from a terminal,** macOS 14 and later do not bring the app to
  the front until you click it. Launching from Finder or the Dock activates it
  normally.
- **No app icon:** the Dock shows the generic app icon.
