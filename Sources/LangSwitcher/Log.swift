import Foundation

/// Lightweight debug logger. Writes to ~/Library/Logs/LangSwitcher.log when enabled
/// via the LANGSWITCHER_DEBUG environment variable. Off (and zero-cost) otherwise.
enum Log {
    static let enabled = ProcessInfo.processInfo.environment["LANGSWITCHER_DEBUG"] != nil

    private static let handle: FileHandle? = {
        guard enabled else { return nil }
        let path = ("~/Library/Logs/LangSwitcher.log" as NSString).expandingTildeInPath
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        let h = FileHandle(forWritingAtPath: path)
        h?.seekToEndOfFile()
        return h
    }()

    static func write(_ msg: String) {
        guard enabled, let h = handle else { return }
        h.write((msg + "\n").data(using: .utf8)!)
    }
}
