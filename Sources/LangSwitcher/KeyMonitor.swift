import Carbon
import CoreGraphics
import Foundation

/// Maps a modifier key (identified by its hardware keycode) to an input source ID.
struct ModifierMapping {
    let keyCode: CGKeyCode
    let inputSourceID: String
    let label: String
    /// The general (left+right combined) CGEventFlags mask for this key's modifier
    /// *kind* — e.g. `.maskCommand` for both ⌘ keys. We use the keycode to tell left
    /// from right, and this mask only to decide down vs up. Deliberately avoids the
    /// device-specific (per-side) flag bits, which are undocumented and version-fragile.
    let flag: CGEventFlags
}

/// Watches the global key event stream via a CGEventTap and fires a language switch
/// when a mapped modifier key is *tapped* — pressed and released quickly without any
/// other key being pressed in between. If the modifier is held while another key is
/// pressed (e.g. ⌘C), it behaves as a normal modifier and no switch happens.
///
/// Down/up of a modifier is determined by inspecting the modifier-flag bits on each
/// flagsChanged event (not by guessing), which stays correct even when modifiers
/// overlap (e.g. holding ⌘ and tapping ⌥).
final class KeyMonitor {
    /// Max time a modifier may be held and still count as a "tap" (seconds).
    /// Matches Karabiner's `to_if_alone_timeout_milliseconds: 200`.
    private let tapTimeout: TimeInterval = 0.2

    /// Mapping keyed by hardware keycode.
    private let mappings: [CGKeyCode: ModifierMapping]

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Per-key tracking state for a modifier that is currently held down and might
    /// still qualify as a tap.
    private struct PressState {
        let downTime: CFTimeInterval
        var disqualified: Bool
    }

    /// Keyed by keycode: modifiers we currently believe are held down.
    private var held: [CGKeyCode: PressState] = [:]

    var onSwitch: ((ModifierMapping) -> Void)?
    /// Fired when ⌘Space is pressed. The event is swallowed (not passed through).
    var onCommandSpace: (() -> Void)?

    /// Keycode for the spacebar.
    private let spaceKeyCode: CGKeyCode = 49

    init(mappings: [ModifierMapping]) {
        var dict: [CGKeyCode: ModifierMapping] = [:]
        for m in mappings { dict[m.keyCode] = m }
        self.mappings = dict
    }

    /// Starts the event tap. Returns false if it could not be created
    /// (usually means Accessibility permission is missing).
    func start() -> Bool {
        // flagsChanged tells us modifier up/down. keyDown / mouse-down tell us
        // "another key was pressed", which disqualifies any held modifier from being a tap.
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let monitor = Unmanaged<KeyMonitor>.fromOpaque(refcon!).takeUnretainedValue()
            // handle() returns true if the event should be swallowed (consumed).
            if monitor.handle(type: type, event: event) {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            // .defaultTap (not listenOnly) so we can swallow ⌘Space. All other events are
            // passed through untouched.
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    /// Re-enables the tap if macOS disabled it (can happen under heavy load / timeouts).
    func reEnableIfNeeded() {
        guard let tap = eventTap else { return }
        if !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    /// Returns true if the event should be swallowed (consumed), false to pass it through.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false

        case .flagsChanged:
            handleFlagsChanged(event)
            return false

        case .keyDown:
            // ⌘Space (and only ⌘ among modifiers) → toggle English ↔ last non-English.
            let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            if keyCode == spaceKeyCode, isCommandOnly(event.flags) {
                onCommandSpace?()
                disqualifyAllHeld()   // the ⌘ that was held is now consumed, not a tap
                return true           // swallow so Spotlight / apps don't also see it
            }
            // Any other real key press turns a held modifier into a chord.
            disqualifyAllHeld()
            return false

        default:
            // A mouse action: held modifiers become a chord (⌘-click, …).
            disqualifyAllHeld()
            return false
        }
    }

    /// True if Command is down and no other significant modifier (Shift/Option/Control)
    /// is — so ⌘Space matches but ⌘⇧Space / ⌘⌥Space do not.
    private func isCommandOnly(_ flags: CGEventFlags) -> Bool {
        guard flags.contains(.maskCommand) else { return false }
        return !flags.contains(.maskShift)
            && !flags.contains(.maskAlternate)
            && !flags.contains(.maskControl)
    }

    private func handleFlagsChanged(_ event: CGEvent) {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        guard let mapping = mappings[keyCode] else {
            // A non-mapped modifier changed (e.g. left ⌥, shift). If a mapped modifier
            // is being held, treat this as a chord and disqualify it.
            if Log.enabled, !held.isEmpty {
                Log.write("  disqualify by non-mapped modifier key=0x\(String(keyCode, radix: 16)) flags=0x\(String(flags.rawValue, radix: 16))")
            }
            disqualifyAllHeld()
            return
        }

        // Determine down vs up. A flagsChanged event toggles one physical key, so if we
        // already track this exact keycode as held, this event must be its release.
        // Otherwise fall back to the general flag bit to confirm it's a press. This is
        // robust even when both ⌘ keys are held at once (general mask stays set, but the
        // per-keycode `held` map still tells the two presses apart).
        let alreadyHeld = held[keyCode] != nil
        let isDown = !alreadyHeld && flags.contains(mapping.flag)

        if Log.enabled {
            Log.write("flagsChanged key=0x\(String(keyCode, radix: 16)) flags=0x\(String(flags.rawValue, radix: 16)) alreadyHeld=\(alreadyHeld) isDown=\(isDown) -> \(mapping.label)")
        }

        if isDown {
            // Modifier pressed. If another mapped modifier is already held, both are now
            // overlapping → that earlier one is no longer "alone".
            if !held.isEmpty {
                disqualifyAllHeld()
            }
            held[keyCode] = PressState(downTime: ProcessInfo.processInfo.systemUptime, disqualified: false)
        } else {
            // Modifier released.
            guard let state = held.removeValue(forKey: keyCode) else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - state.downTime
            if Log.enabled {
                Log.write("  release \(mapping.label) elapsed=\(String(format: "%.3f", elapsed))s disq=\(state.disqualified) fire=\(!state.disqualified && elapsed <= tapTimeout)")
            }
            if !state.disqualified, elapsed <= tapTimeout {
                onSwitch?(mapping)
            }
        }
    }

    private func disqualifyAllHeld() {
        guard !held.isEmpty else { return }
        for key in held.keys {
            held[key]?.disqualified = true
        }
    }
}
