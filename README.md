# Tuna for macOS

A tiny macOS app that shows <https://tuna.tungo.org> in one window and nothing
else: no title bar, no traffic-light buttons, no address bar, square corners.
It is built on the [Chromium Embedded Framework](https://github.com/chromiumembedded/cef)
(CEF) binary distribution and about 1,000 lines of Objective-C++.

## Install

1. Download the `.dmg` from the
   [latest release](https://github.com/jaybonthius/tuna-cef/releases/latest):
   `Tuna-<version>-arm64.dmg` for Apple Silicon, `Tuna-<version>-x86_64.dmg`
   for Intel Macs. Every push to `main` also leaves an arm64 `.dmg` on its
   [workflow run](https://github.com/jaybonthius/tuna-cef/actions).
2. Open it and drag **Tuna** to **Applications**.
3. The app is signed ad hoc, not with an Apple Developer ID, so macOS blocks
   the first launch ("Apple could not verify…"). Either run

   ```sh
   xattr -dr com.apple.quarantine /Applications/Tuna.app
   ```

   or open Tuna once, then go to **System Settings → Privacy & Security** and
   click **Open Anyway**. (On macOS 13 and 14, Control-click the app and choose
   **Open** also works; macOS 15 removed that shortcut.)

macOS 13 or newer is required.

## Using it

| To | Do |
| --- | --- |
| Move the window | Hold **Control-Command** and drag anywhere in it |
| Resize | Drag any edge or corner (5-point invisible strips), or hold **Control-Option-Command** and drag to resize from the nearest corner |
| Fill the screen, keeping the menu bar and Dock | **Window → Fill Screen** (again to restore) |
| Full screen | **Control-Command-F** or **View → Toggle Full Screen**; the menu bar and Dock auto-hide |
| Reload | **View → Reload** |
| Quit | **Command-Q** (always quits, even if the page uses the key) |
| Hide, minimize | **Tuna → Hide Tuna**, **Window → Minimize** (no shortcuts, see below) |

The window remembers its position and size. Popups and links that would open a
new tab open in your default browser. tuna.tungo.org resolves to a Tailscale
address, so the Mac must be on the tailnet; otherwise the window stays blank
until the connection times out and then shows an error page with a **Try
again** link. Cookies, localStorage and the cache are
kept in `~/Library/Application Support/tuna-cef`, so the Authelia login
survives restarts (session cookies included). Delete that folder to log out
and reset everything. Chromium encrypts the cookies with a key it keeps in your
login Keychain as "Tuna Safe Storage"; because each build has a new ad-hoc
signature, macOS may ask once after an update whether Tuna may use it. Click
**Always Allow**; denying it leaves Tuna unable to read its saved login.

### Keys

Tuna is an Emacs-like editor, so the page gets as many keys as possible:

- **Left Option is Meta.** Option-d reaches the page as `key: "d"` with
  `altKey: true` instead of `∂`, and Option-e, -u, -i, -n and -\` do not start
  accent composition. Control and Shift combine as expected (C-M-f arrives as
  `key: "f"`, `ctrlKey`, `altKey`).
- **Right Option types special characters** the normal macOS way (Option-d
  gives `∂`, Option-e then e gives `é`), for passwords and text.
- **Control** combinations all reach the page (`key: "a"`, `ctrlKey: true`).
- **Command** combinations reach the page first. Command-W, -H and -M have no
  menu item, so they only go to the page. If the page does not cancel
  (`preventDefault`) Command-C, -V, -X, -Z, Shift-Command-Z, -A or
  Control-Command-F, the menu then performs copy, paste, cut, undo, redo,
  select all or full screen. Command-Q always quits.

What macOS keeps for itself and the page can never see: Command-Tab,
Command-Space (Spotlight), Control-Space and Control-Option-Space (switch input
source, if you have more than one), Control-arrow keys (Spaces and Mission
Control), Command-Shift-3/4/5 (screenshots), Command-Option-Escape (Force Quit),
and anything else assigned in **System Settings → Keyboard → Keyboard
Shortcuts**. Turn those off there if you want them in Tuna.

## Build

Requirements: macOS 13+, Xcode or the Command Line Tools, CMake 3.21+.

```sh
# Download and verify the pinned CEF minimal distribution (about 140 MB).
CEF_ROOT=$(scripts/fetch-cef.sh macosarm64 "$PWD/cef")   # or macosx64 for Intel

cmake -S . -B build -DCEF_ROOT="$CEF_ROOT" -DPROJECT_ARCH=arm64 -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
open build/Release/Tuna.app

# Optional: sign ad hoc and make the disk image.
scripts/make-dmg.sh build/Release/Tuna.app "$CEF_ROOT" Tuna.dmg
```

The CEF version and checksums are pinned in [`cef-version.env`](cef-version.env);
to update CEF, change them there (values from
<https://cef-builds.spotifycdn.com/index.json>).

### Continuous integration

[`.github/workflows/build.yml`](.github/workflows/build.yml) runs on a GitHub
macOS runner:

- **Build** compiles the app, signs it ad hoc and uploads the `.dmg` as a
  workflow artifact (arm64 on every push; arm64 and x86_64 for tags and manual
  runs).
- **Smoke test** installs the app from the `.dmg`, launches it, and with real
  keyboard and mouse events checks the keys above, copy and paste, moving and
  resizing, full screen, Command-Q, and that cookies and localStorage survive a
  restart ([`tests/smoke`](tests/smoke)). Screenshots are uploaded as the
  `smoke-test-output` artifact.
- **Publish release**: pushing a tag `v*` (for example `git tag v0.2.0 && git
  push origin v0.2.0`) creates a GitHub release with both `.dmg` files.

## Source layout

- `src/main_mac.mm`: the borderless window, resize strips, menu bar, key
  handling (Option as Meta, Command-Q) and `main`.
- `src/tuna_client.*`: CEF callbacks (window title, popups, load errors,
  orderly close).
- `src/process_helper_mac.cc`: entry point for CEF's helper processes, from
  CEF's `cefsimple` sample.
- `mac/`: Info.plist templates for the app and its helpers.

## Licences

This repository has no licence of its own. CEF is BSD-licensed and Chromium
includes many third-party components; their notices ship with every build:
`Licenses/CEF-LICENSE.txt` and `Licenses/Chromium-CREDITS.html` in the disk
image, and `CEF-LICENSE.txt` and `CREDITS.html` in `Tuna.app/Contents/Resources`.
`src/process_helper_mac.cc` and the Info.plist templates are adapted from CEF's
samples (BSD, copyright The Chromium Embedded Framework Authors).
