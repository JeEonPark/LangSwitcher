# LangSwitcher — Notes

Menu-bar macOS app that switches keyboard input source by tapping a modifier key.
Replaces Karabiner (which had laggy/dropped switches).

## Key bindings

| Key | Action |
|-----|--------|
| Left ⌘ (tap) | English (ABC) |
| Right ⌘ (tap) | Korean (2SetKorean) |
| Left ⌃ (tap) | Korean (2SetKorean) |
| Right ⌥ (tap) | Japanese (Kotoeri Romaji) |
| Right ⌃ (tap) | Japanese |
| ⌘Space | Toggle English ↔ last non-English source |
| ⌘C etc. (chord) | No switch — modifier behaves normally |

"Tap" = pressed & released within 200ms with no other key in between
(mirrors Karabiner's `to_if_alone_timeout_milliseconds: 200`).

## How switching works — and WHY (this is the hard-won part)

We do **not** call `TISSelectInputSource` to switch. It has a long-standing macOS bug
(worse on macOS 26 Tahoe): switching to a CJKV source updates the menu-bar indicator but
leaves the input engine in the previous state, so **the first typed character comes out in
the old language**. See https://github.com/pqrs-org/Karabiner-Elements/issues/1602

Approaches tried, in order:
1. `TISSelectInputSource` direct — first char leaked (the bug).
2. Bounce through ABC then target — still flaky on Tahoe.
3. `TemporaryWindow` trick (like macism) — worked but flashes focus / adds latency.
4. **F18 cycle (final).** Rebind the system "Select next source in Input menu" shortcut
   to **F18**, then synthesize F18 keypresses. This goes through macOS's *normal*
   activation path, so the input engine fully wakes — no first-char leak, no hacks.

### F18 cycle details
- System hotkey **id 61** ("Select next source in Input menu") is set to **F18
  (keycode 79)**. Because it's an F-key, macOS stores it with the **Fn modifier bit
  (0x800000)** — so synthesized F18 events **must carry `.maskSecondaryFn`** or the
  system ignores them.
- Do **NOT** poll `current()` between presses: right after the shortcut fires,
  `TISCopyCurrentKeyboardInputSource()` keeps returning the *old* value for a while, so a
  poll-until-target loop overshoots and cycles all the way around (ends on English).
  Instead: read the position **once** at the start, compute
  `steps = (toIdx - fromIdx + n) % n`, press exactly that many times.
- The input source order is read **fresh on every switch** (`currentOrder()`), so
  adding/removing/reordering sources in System Settings never desyncs the step count.
- Gap between presses: **10ms** (`Thread.sleep`). Max switch ≈ 2 steps ≈ 20ms.

## Modifier tap detection (KeyMonitor.swift)

- CGEventTap in `.defaultTap` mode (needed so we can **swallow ⌘Space**; everything else
  passes through untouched).
- Timing uses `ProcessInfo.processInfo.systemUptime`, **not** `event.timestamp` —
  CGEvent timestamps came out wildly wrong (2–5s for a 0.1s tap) when converted via
  mach_timebase.
- Down/up of a modifier: if the keycode is already in `held`, this flagsChanged is its
  release; otherwise confirm press via the general flag bit. Robust to overlapping ⌘ keys.
- ⌘Space handled in the `.keyDown` branch: if space + Command-only flags → fire toggle,
  swallow event (return nil from tap callback).

## Permissions — the "works then doesn't" gotcha

- Needs **Accessibility** permission for the CGEventTap.
- Ad-hoc code signature means each rebuild can subtly change identity and drop the TCC
  grant. If it shows ⚠️ after a rebuild:
  - The app now **auto-recovers**: a 2s watchdog re-creates the tap the moment permission
    appears — **no need to quit/relaunch** after toggling the grant.
  - If still stuck: `tccutil reset Accessibility com.jeeon.langswitcher`, relaunch, grant
    again (remove any stale grey LangSwitcher entry in the list first).

## Build / run

```sh
./build_app.sh          # builds, makes icon, installs to /Applications, signs, desktop alias
```

- App bundle: `/Applications/LangSwitcher.app` (also has a Desktop alias)
- Launch at login: menu-bar ▸ "Launch at Login" (SMAppService, needs macOS 13+)
- Debug log: run with `LANGSWITCHER_DEBUG=1` → `~/Library/Logs/LangSwitcher.log`
- Min platform: macOS 13 (Package.swift + Info.plist), for SMAppService.

## System changes this app relies on (for reverting)

- **Hotkey 61** ("Select next source in Input menu") changed from **⌘Space → F18**.
  - Backup of original: `backup/symbolichotkeys.plist.bak`
  - Revert: System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Input Sources → set it back
    to ⌘Space.
- ⌘Space itself is now free at the system level; the app implements the ⌘Space toggle.

## Input sources on this machine (menu order)

```
0: en  com.apple.keylayout.ABC
1: ja  com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese
2: ko  com.apple.inputmethod.Korean.2SetKorean
```

If you add a language (e.g. Chinese), no code change needed — order is read live.
