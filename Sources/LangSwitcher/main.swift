import AppKit
import ApplicationServices
import Carbon
import Foundation
import ServiceManagement

// Hardware keycodes for the modifier keys (stable across keyboards).
private let kVK_RightCommand: CGKeyCode = 0x36
private let kVK_RightOption: CGKeyCode  = 0x3D
private let kVK_RightControl: CGKeyCode = 0x3E
private let kVK_LeftCommand: CGKeyCode  = 0x37
private let kVK_LeftControl: CGKeyCode  = 0x3B

// General (left+right combined) modifier masks. The keycode distinguishes left from
// right; these masks are only used to confirm a press. We avoid the undocumented
// per-side device flag bits, which vary across macOS versions.

// Input source IDs (verified present on this machine).
private let kEnglish  = "com.apple.keylayout.ABC"
private let kKorean   = "com.apple.inputmethod.Korean.2SetKorean"
private let kJapanese = "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var monitor: KeyMonitor?
    private var watchdog: Timer?

    /// The most recently used non-English input source, for the ⌘Space toggle.
    /// Defaults to Korean until the user switches to a specific non-English language.
    private var lastNonEnglish = kKorean
    private var loginItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()

        // Accessibility permission is required for a CGEventTap to observe key events.
        // Prompt once on launch; if it's not granted yet the watchdog below keeps
        // retrying, so the user never has to quit/relaunch after flipping the toggle.
        _ = ensureAccessibilityPermission()
        attemptStart()

        // One timer drives everything: it (re)creates the tap once permission lands and
        // re-arms it if macOS ever disables it. This is what removes the need to relaunch
        // after granting Accessibility — the tap is built the moment the grant appears.
        watchdog = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Try to create the event tap if we don't have a live one yet. Safe to call
    /// repeatedly: it no-ops once a tap is running.
    private func attemptStart() {
        guard monitor == nil else { return }            // already running
        guard AXIsProcessTrusted() else {               // no permission yet
            updateStatus(enabled: false)
            return
        }
        startMonitor()
    }

    /// Watchdog tick: build the tap when permission arrives, and keep a live tap armed.
    private func tick() {
        if let monitor {
            monitor.reEnableIfNeeded()
        } else {
            attemptStart()
        }
    }

    // MARK: - Key mappings

    private var mappings: [ModifierMapping] {
        [
            ModifierMapping(keyCode: kVK_LeftCommand,  inputSourceID: kEnglish,
                            label: "Left ⌘ → EN", flag: .maskCommand),
            ModifierMapping(keyCode: kVK_RightCommand, inputSourceID: kKorean,
                            label: "Right ⌘ → 한", flag: .maskCommand),
            ModifierMapping(keyCode: kVK_LeftControl,  inputSourceID: kKorean,
                            label: "Left ⌃ → 한", flag: .maskControl),
            ModifierMapping(keyCode: kVK_RightOption,  inputSourceID: kJapanese,
                            label: "Right ⌥ → 日", flag: .maskAlternate),
            ModifierMapping(keyCode: kVK_RightControl, inputSourceID: kJapanese,
                            label: "Right ⌃ → 日", flag: .maskControl),
        ]
    }

    private func startMonitor() {
        let m = KeyMonitor(mappings: mappings)
        m.onSwitch = { [weak self] mapping in
            let ok = InputSource.select(mapping.inputSourceID)
            // Remember the last non-English target so ⌘Space can return to it.
            if mapping.inputSourceID != kEnglish {
                self?.lastNonEnglish = mapping.inputSourceID
            }
            Log.write("SWITCH \(mapping.label) -> \(mapping.inputSourceID) ok=\(ok) now=\(InputSource.current() ?? "?")")
        }
        m.onCommandSpace = { [weak self] in
            self?.handleCommandSpace()
        }

        if m.start() {
            monitor = m
            updateStatus(enabled: true)
        } else {
            // tapCreate failed (permission likely revoked between check and create).
            // Leave monitor nil so the watchdog retries.
            updateStatus(enabled: false)
        }
    }

    /// ⌘Space: toggle between English and the most recently used non-English source.
    /// English → last non-English; anything else → English (remembering it as "last").
    private func handleCommandSpace() {
        let now = InputSource.current()
        if now == kEnglish {
            InputSource.select(lastNonEnglish)
            Log.write("CMD-SPACE en -> \(lastNonEnglish)")
        } else {
            if let now, now != kEnglish { lastNonEnglish = now }
            InputSource.select(kEnglish)
            Log.write("CMD-SPACE \(now ?? "?") -> en")
        }
    }

    // MARK: - Accessibility

    private func ensureAccessibilityPermission() -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: - Menu bar UI

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "あ"
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "LangSwitcher", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        for m in mappings {
            menu.addItem(NSMenuItem(title: m.label, action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())

        loginItem = NSMenuItem(title: "Launch at Login",
                               action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)

        let perm = NSMenuItem(title: "Open Accessibility Settings…",
                              action: #selector(openAccessibility), keyEquivalent: "")
        perm.target = self
        menu.addItem(perm)

        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        refreshLoginItemState()
    }

    // MARK: - Launch at login

    /// Reflects the current SMAppService registration state as a checkmark.
    private func refreshLoginItemState() {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            // Registration can fail if the app isn't in /Applications or isn't signed;
            // surface it via the tooltip rather than crashing.
            statusItem.button?.toolTip = "Launch at Login failed: \(error.localizedDescription)"
        }
        refreshLoginItemState()
    }

    private func updateStatus(enabled: Bool) {
        guard let button = statusItem.button else { return }
        // Green circle when active, red when permission/tap is missing.
        button.title = enabled ? "あ" : "⚠️あ"
        button.toolTip = enabled
            ? "LangSwitcher active"
            : "LangSwitcher needs Accessibility permission — open Settings and relaunch"
    }

    @objc private func openAccessibility() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

// Entry point: an agent (menu-bar only, no Dock icon) app.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
