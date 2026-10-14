import CoreGraphics
import Foundation

// Probe: print keycode + raw flags for every flagsChanged event so we can confirm
// the per-side device flag bits (left vs right command/option/control) actually arrive.
let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)

let cb: CGEventTapCallBack = { _, type, event, _ in
    if type == .flagsChanged {
        let kc = event.getIntegerValueField(.keyboardEventKeycode)
        let raw = event.flags.rawValue
        FileHandle.standardError.write("keycode=0x\(String(kc, radix: 16))  flags=0x\(String(raw, radix: 16))\n".data(using: .utf8)!)
    }
    return Unmanaged.passUnretained(event)
}

guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                  options: .listenOnly, eventsOfInterest: mask,
                                  callback: cb, userInfo: nil) else {
    FileHandle.standardError.write("FAILED to create tap (need Accessibility permission)\n".data(using: .utf8)!)
    exit(1)
}
let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
FileHandle.standardError.write("Probe running. Tap each modifier key. Ctrl-C to stop.\n".data(using: .utf8)!)
CFRunLoopRun()
