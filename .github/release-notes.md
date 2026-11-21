Tuna for macOS: one borderless window showing https://tuna.tungo.org.

Download `Tuna-*-arm64.dmg` for Apple Silicon or `Tuna-*-x86_64.dmg` for Intel Macs,
open it and drag Tuna to Applications.

The app is not signed with an Apple Developer ID, so macOS blocks the first launch.
Either run

    xattr -dr com.apple.quarantine /Applications/Tuna.app

or try to open it once, then click "Open Anyway" in System Settings > Privacy & Security.
See the README for keys, moving and resizing the window, and what macOS keeps for itself.
