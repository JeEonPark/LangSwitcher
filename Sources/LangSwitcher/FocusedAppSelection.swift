// Adapted from macism's TSMUtils.swift (https://github.com/laishulu/macism, PR #35).
// MIT License, Copyright (c) 2023 https://github.com/laishulu
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this
// software and associated documentation files (the "Software"), to deal in the Software
// without restriction, including without limitation the rights to use, copy, modify, merge,
// publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
// to whom the Software is furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in all copies or
// substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
// INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
// PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
// FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
// DEALINGS IN THE SOFTWARE.

import AppKit
import Carbon

/// Selects an input source the way the Input menu does: the app that has keyboard focus is
/// asked to switch, through its Text Services Manager port (message 7).
///
/// Switching from a background process first commits the new source system-wide and only
/// then tells the focused app; a CJK input method in that app is activated and dropped again
/// a moment later. The menu bar then shows 한 while the app (Safari, Yuri: WebKit text
/// fields) keeps typing English. Asked directly, the focused app switches for real.
///
/// The symbols are private and looked up at run time. When one is missing or the request
/// fails, `select` returns false and the caller uses the input-menu shortcut instead.
enum FocusedAppSelection {
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)

    private static func symbol<T>(_ name: String, _: T.Type) -> T? {
        dlsym(rtldDefault, name).map { unsafeBitCast($0, to: T.self) }
    }

    private typealias KeyFocusFunction = @convention(c) (
        UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<DarwinBoolean>
    ) -> Int32
    private typealias ProcessIDFunction = @convention(c) (
        UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>
    ) -> OSStatus
    private typealias RemotePortFunction = @convention(c) (
        CFAllocator?, CFString, pid_t
    ) -> Unmanaged<CFMessagePort>?
    private typealias FlattenFunction = @convention(c) (
        TISInputSource, UnsafeMutablePointer<Unmanaged<AnyObject>?>
    ) -> DarwinBoolean

    /// The process that receives key events (not always the frontmost app: a
    /// non-activating panel can have keyboard focus).
    private static func keyFocusPID() -> pid_t? {
        guard let keyFocus = symbol("CPSGetKeyFocusProcess", KeyFocusFunction.self),
              let processID = symbol("GetProcessPID", ProcessIDFunction.self) else { return nil }
        var psn = ProcessSerialNumber()
        var ignored: DarwinBoolean = false
        var pid: pid_t = -1
        guard keyFocus(&psn, &ignored) == 0, processID(&psn, &pid) == noErr, pid > 0 else { return nil }
        return pid
    }

    /// Asks the focused app to select `source`. True when it did.
    static func select(_ source: TISInputSource) -> Bool {
        guard let remotePort = symbol("CFMessagePortCreatePerProcessRemote", RemotePortFunction.self),
              let flatten = symbol("_CreateFlattenedInputSource", FlattenFunction.self),
              let pid = keyFocusPID() else {
            Log.write("  focused-app select: unavailable")
            return false
        }
        var flatReference: Unmanaged<AnyObject>?
        guard flatten(source, &flatReference).boolValue, let flat = flatReference?.takeRetainedValue() else {
            return false
        }
        let request = ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary
        guard let data = CFPropertyListCreateData(nil, request, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue(),
              let port = remotePort(nil, "com.apple.tsm.portname" as CFString, pid)?.takeRetainedValue() else {
            Log.write("  focused-app select: no input port in pid \(pid)")
            return false
        }
        // Synchronous, so the app has switched before the next key; bounded in case it hangs.
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(port, 7, data, 0.3, 0.3, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard status == kCFMessagePortSuccess else {
            Log.write("  focused-app select: request failed (\(status)) in pid \(pid)")
            return false
        }
        if let replyData = reply?.takeRetainedValue(),
           let answer = CFPropertyListCreateWithData(nil, replyData, 0, nil, nil)?.takeRetainedValue() as? [String: Any],
           let error = answer["tsmInputModeReplyToServerErrorKey"] as? Int, error != 0 {
            Log.write("  focused-app select: app refused (\(error)) in pid \(pid)")
            return false
        }
        Log.write("  focused-app select: ok in pid \(pid)")
        return true
    }
}
