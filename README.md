<p align="center">
  <img src="icon_1024.png" width="128" alt="LangSwitcher icon">
</p>

<h1 align="center">LangSwitcher</h1>

<p align="center">
  Switch your macOS input source by tapping a single modifier key.<br>
  English · 한국어 · 日本語 — instant and reliable, with no first-character leak.
</p>

---

LangSwitcher is a tiny menu-bar app for macOS. Tap **Left ⌘** for English, **Right ⌘** for
Korean, or **Right ⌥** for Japanese. When you hold the modifier for a shortcut like ⌘C,
it works as a normal modifier.

I built it to replace a Karabiner-Elements setup that sometimes switched slowly or missed
switches. It also works around a long-standing macOS bug: after you switch to a CJK input
source, the first character you type can still come out in the previous language.

## Features

- **One-tap switching:** tap a modifier key to go straight to a specific language, with no cycling.
- **Chord-safe:** ⌘C, ⌘-click, ⌥-drag and other combos keep working as usual.
- **⌘Space toggle:** jumps between English and the non-English source you used last.
- **No first-character leak:** switches go through the system's own input-source shortcut, not `TISSelectInputSource` (see [How it works](#how-it-works)).
- **Picks up input-source changes on its own:** it reads the input-source order fresh on every switch, so you can add, remove or reorder sources in System Settings without restarting.
- **Lightweight:** a single native Swift binary with no dependencies, and no Dock icon.
- **Launch at Login** from the menu bar.

## Key bindings

| Key | Action |
|-----|--------|
| Left ⌘ (tap) | English (ABC) |
| Right ⌘ (tap) | Korean (2-Set) |
| Left ⌃ (tap) | Korean (2-Set) |
| Right ⌥ (tap) | Japanese (Romaji) |
| Right ⌃ (tap) | Japanese (Romaji) |
| ⌘Space | Toggle English ↔ last used non-English source |
| ⌘C, ⌘-click, … | No switch. The modifier behaves normally |

A **tap** means the key is pressed and released within **200 ms**, with no other key or
mouse button pressed in between.

## Requirements

- macOS 13 Ventura or later. Tested on macOS 26 Tahoe.
- Swift 5.9+ toolchain (Xcode or the Command Line Tools: `xcode-select --install`)
- These input sources enabled in **System Settings ▸ Keyboard ▸ Text Input ▸ Input Sources**:
  - ABC
  - Korean – 2-Set Korean
  - Japanese – Romaji

  To use different ones, see [Customization](#customization).

## Installation

### 1. Bind "Select next source in Input menu" to F18

LangSwitcher switches languages by pressing the system's input-source shortcut for you,
so that shortcut must be set to **F18**. Most keyboards don't have an F18 key, so the
easiest way to set it is from the terminal:

```sh
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 61 "<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>65535</integer><integer>79</integer><integer>8388608</integer></array><key>type</key><string>standard</string></dict></dict>"
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
```

This sets system hotkey #61 to F18 (keycode 79, with the Fn bit that macOS adds to F-keys).
If the change doesn't take effect right away, log out and back in.

> [!TIP]
> If your keyboard has an F18 key, you can set it in the GUI instead:
> **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Input Sources ▸ Select next source in Input menu**.

### 2. Build and install

```sh
git clone https://github.com/JeEonPark/LangSwitcher.git
cd LangSwitcher
./build_app.sh
```

The script:

1. builds a release binary with SwiftPM,
2. renders the app icon,
3. puts together `LangSwitcher.app` and installs it to `/Applications` (any existing copy is replaced),
4. signs it ad-hoc, which keeps the Accessibility permission across rebuilds, and
5. puts an alias on your Desktop.

### 3. Launch and grant Accessibility permission

```sh
open /Applications/LangSwitcher.app
```

LangSwitcher needs **Accessibility** permission to watch keyboard events. On first launch,
macOS asks for it. Turn LangSwitcher on in
**System Settings ▸ Privacy & Security ▸ Accessibility**.

You don't need to relaunch. The app checks every 2 seconds and starts working as soon as
you grant the permission. The menu bar shows **あ** while it's working and **⚠️あ** while
it's still waiting for permission.

### 4. (Optional) Launch at Login

Click the menu bar icon and choose **Launch at Login**.

## ⌘Space and Spotlight

LangSwitcher takes over **⌘Space** (⌘ only, with no other modifiers), so Spotlight won't
see it. If you use Spotlight, move it to another shortcut, for example **⌘⌥Space**:
**System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Spotlight**.

⌘⇧Space, ⌘⌥Space and ⌘⌃Space are not intercepted.

## Customization

The key mappings and input source IDs are defined in
[`Sources/LangSwitcher/main.swift`](Sources/LangSwitcher/main.swift):

```swift
private let kEnglish  = "com.apple.keylayout.ABC"
private let kKorean   = "com.apple.inputmethod.Korean.2SetKorean"
private let kJapanese = "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"
```

```swift
ModifierMapping(keyCode: kVK_LeftCommand,  inputSourceID: kEnglish,
                label: "Left ⌘ → EN", flag: .maskCommand),
// ...
```

To list the IDs of the input sources enabled on your Mac:

```sh
swift -e 'import Carbon
func str(_ s: TISInputSource, _ k: CFString) -> String? { TISGetInputSourceProperty(s, k).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } }
for s in TISCreateInputSourceList(nil, false).takeRetainedValue() as! [TISInputSource]
where str(s, kTISPropertyInputSourceCategory) == kTISCategoryKeyboardInputSource as String
   && CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(TISGetInputSourceProperty(s, kTISPropertyInputSourceIsSelectCapable)).takeUnretainedValue()) {
    print(str(s, kTISPropertyInputSourceID)!)
}'
```

After editing, run `./build_app.sh` again.

## How it works

### Switching: the F18 cycle

The obvious API, `TISSelectInputSource`, has a long-standing bug that got worse on
macOS 26 Tahoe. The menu bar indicator changes to the new CJK source, but the input engine
stays in the old one, so **the first character you type comes out in the previous
language** ([Karabiner-Elements#1602](https://github.com/pqrs-org/Karabiner-Elements/issues/1602)).

LangSwitcher doesn't use that API. It:

1. reads the current input-source order (fresh on every switch),
2. counts how many steps forward the target is from the current source, and
3. sends that many **F18** presses, which macOS treats as "Select next source in Input menu".

Because this goes through macOS's normal input-source shortcut, the input engine fully
switches over and nothing leaks. Presses are 10 ms apart, so a switch usually takes about
20 ms.

### Tap detection

A `CGEventTap` watches `flagsChanged`, key-down and mouse-down events. A modifier counts as
a tap only if it's released within 200 ms and nothing else happened while it was held. The
hardware keycode tells left and right keys apart. Except for ⌘Space, every event passes
through unchanged.

See [`NOTES.md`](NOTES.md) for the full design notes, including the approaches that
didn't work and why.

## Troubleshooting

**The menu bar shows ⚠️あ after a rebuild.**
macOS can drop the Accessibility permission when the binary changes. Toggle LangSwitcher
off and on in the Accessibility settings. If it still doesn't work:

```sh
tccutil reset Accessibility com.jeeon.langswitcher
```

Then remove any leftover LangSwitcher entry from the Accessibility list, relaunch the app
and grant the permission again.

**Tapping a key does nothing, or switches to the wrong language.**
- Check that hotkey #61 is set to F18 ([Installation step 1](#1-bind-select-next-source-in-input-menu-to-f18)).
- Check that the target input source is enabled. If it isn't, the switch is cancelled.

**Debug log**

Quit LangSwitcher from the menu bar first. Then run:

```sh
open --env LANGSWITCHER_DEBUG=1 /Applications/LangSwitcher.app
tail -f ~/Library/Logs/LangSwitcher.log
```

**Inspect raw modifier events**

`probe.swift` prints the keycode and flags of every modifier key event:

```sh
swiftc probe.swift -o probe && ./probe
```

## Uninstall

1. Turn off **Launch at Login** in the menu, then choose **Quit**.
2. Delete `/Applications/LangSwitcher.app` and the Desktop alias.
3. Reset the permission: `tccutil reset Accessibility com.jeeon.langswitcher`
4. Restore the input-source shortcut. In **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Input Sources**,
   set **Select next source in Input menu** back to the shortcut you had before.
5. If you moved Spotlight off ⌘Space, move it back.

## Project structure

```
Sources/LangSwitcher/
├── main.swift          # App delegate, key mappings, menu bar, ⌘Space toggle, permission watchdog
├── KeyMonitor.swift    # CGEventTap + modifier tap detection
├── InputSource.swift   # Input source lookup and F18-cycle switching
└── Log.swift           # Opt-in debug logger
build_app.sh            # Build → .app bundle → /Applications, ad-hoc signing
make_icon.swift         # Renders the app icon
probe.swift             # Diagnostic tool for modifier key events
NOTES.md                # Design notes
```
