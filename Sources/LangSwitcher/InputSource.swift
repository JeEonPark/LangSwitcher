import Carbon
import CoreGraphics
import Foundation

/// Switches the active keyboard input source by cycling through the input menu with the
/// "Select next source in Input menu" shortcut (rebound to F18), rather than calling
/// `TISSelectInputSource` directly.
///
/// Why cycle instead of select directly:
/// `TISSelectInputSource` has a long-standing macOS bug (worse on macOS 26 Tahoe) where
/// switching to a CJKV source updates the menu-bar indicator but leaves the input engine
/// in the previous state, so the first typed character comes out in the old language.
/// Triggering the *system* shortcut goes through macOS's normal activation path, which
/// fully wakes the input engine — no bounce/temporary-window hacks needed.
///
/// Requirement: System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Input Sources ▸
/// "Select next source in Input menu" must be bound to F18 (keycode 79).
enum InputSource {
    /// Keycode of the key bound to "Select next source in Input menu".
    private static let cycleKeyCode: CGKeyCode = 79   // F18

    /// Returns the currently-enabled, selectable keyboard input source IDs in menu order.
    /// Read fresh on each switch so reordering/adding/removing sources never desyncs us.
    private static func currentOrder() -> [String] {
        guard let cfList = TISCreateInputSourceList(nil, false)?.takeRetainedValue() else { return [] }
        let list = cfList as! [TISInputSource]
        var ids: [String] = []
        for src in list {
            guard category(src) == (kTISCategoryKeyboardInputSource as String),
                  isSelectable(src),
                  let id = stringProperty(src, kTISPropertyInputSourceID)
            else { continue }
            ids.append(id)
        }
        return ids
    }

    private static func stringProperty(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private static func category(_ src: TISInputSource) -> String {
        stringProperty(src, kTISPropertyInputSourceCategory) ?? ""
    }

    private static func isSelectable(_ src: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsSelectCapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue())
    }

    /// Returns the input source ID currently in use.
    static func current() -> String? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return stringProperty(src, kTISPropertyInputSourceID)
    }

    /// Switches to the input source with the given ID by pressing the cycle key exactly
    /// the number of times needed to walk from the current source to the target in menu
    /// order.
    ///
    /// We deliberately do NOT poll `current()` between presses: right after the cycle
    /// shortcut fires, `TISCopyCurrentKeyboardInputSource()` keeps returning the *old*
    /// value for a while, so a poll-until-target loop overshoots and cycles all the way
    /// around. Instead we read the position once at the start (which is reliable, since
    /// nothing has moved yet) and press a fixed number of times.
    @discardableResult
    static func select(_ id: String) -> Bool {
        guard let from = current() else { return false }
        if from == id { return true }

        // Read the live menu order every time. TISCreateInputSourceList is cheap
        // (microseconds) and switches only happen on a keypress, so there's no reason to
        // cache — and reading fresh means adding/removing/reordering input sources in
        // System Settings while the app runs never desyncs the step count.
        let order = currentOrder()
        guard let fromIdx = order.firstIndex(of: from),
              let toIdx = order.firstIndex(of: id) else {
            Log.write("  cycle abort: from=\(from) target=\(id) not both in list \(order)")
            return false
        }

        let n = order.count
        let steps = (toIdx - fromIdx + n) % n     // forward distance in menu order
        Log.write("  cycle from=\(from)[\(fromIdx)] -> \(id)[\(toIdx)] steps=\(steps)")

        for _ in 0..<steps {
            pressCycleKey()
            // Small gap so macOS processes each shortcut before the next one.
            Thread.sleep(forTimeInterval: 0.010)
        }
        return true
    }

    /// Synthesizes a press+release of the cycle key (F18).
    ///
    /// macOS stores F-key symbolic hotkeys with the Fn modifier bit set (0x800000), so
    /// the synthesized event must carry `.maskSecondaryFn` to match the registered
    /// shortcut — otherwise the system ignores it.
    private static func pressCycleKey() {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: cycleKeyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: cycleKeyCode, keyDown: false)
        down?.flags = .maskSecondaryFn
        up?.flags = .maskSecondaryFn
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
