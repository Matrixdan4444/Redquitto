<img src="docs/images/icon.png" width="80" alt="Redquitto app icon">

# Redquitto

[По-русски](README.ru.md)

Redquitto quits an app when you click the red button on its last window. It runs in the background without a Dock or menu bar icon.

<img src="docs/images/settings-en.png" width="534" alt="Redquitto settings in English">

## Install

1. [Download Redquitto](https://github.com/Matrixdan4444/Redquitto/releases/latest/download/Redquitto-macOS-arm64.zip), unzip it, and move it to Applications. Requires Apple Silicon and macOS 13 or later.
2. Open Redquitto and allow it under **System Settings → Privacy & Security → Accessibility**.
3. Turn on **Open at login** if you want it to start automatically, then close Settings.

The download is signed ad hoc. If macOS blocks the first launch, see [Apple’s instructions](https://support.apple.com/en-us/102445).

Double-click Redquitto in Finder to reopen Settings. You can add exceptions or switch to quitting on any window close.

Build from source with `./Scripts/build.sh`. [MIT license](LICENSE). Inspired by [RedQuits](https://www.carsten-mielke.com/redquits.html).
