import AppKit
import Foundation

/// "Install the annex command": a link to the app's own copy where the CLI's
/// installer would put it, /usr/local/bin (asking for the Mac's password when
/// that can't be written) or else ~/.local/bin. A link, so the command is
/// always the app's version and updates with it.
enum CommandInstall {
    static let system = "/usr/local/bin/annex"
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/annex").path

    enum State: Equatable {
        case none
        case ours(String) // a link to this app's copy, at that path
        case other(String) // an annex the CLI installer (or someone) put there
    }

    static var state: State {
        for path in [system, home] where FileManager.default.fileExists(atPath: path) {
            let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path)
            return target == CLI.path ? .ours(path) : .other(path)
        }
        return .none
    }

    /// Returns where it was installed, or throws why not.
    static func install() throws -> String {
        let source = CLI.path
        if Bundle.main.bundlePath.hasPrefix("/Volumes/") {
            throw CLI.Failure(message: "Drag Annex into Applications first: the command would stop working when the disk image is ejected.")
        }
        let fm = FileManager.default
        let dir = "/usr/local/bin"
        if fm.isWritableFile(atPath: dir) {
            try link(source, system)
            return system
        }
        // Ask macOS for the password, the way an installer does.
        let quote = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let shell = "mkdir -p \(dir) && ln -sfn \(quote(source)) \(quote(system))"
        let script = "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with prompt \"Annex wants to install the annex command in /usr/local/bin.\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if err == nil { return system }
        // Cancelled or refused: this user's own folder needs no password.
        try fm.createDirectory(atPath: (home as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try link(source, home)
        return home
    }

    private static func link(_ source: String, _ at: String) throws {
        let fm = FileManager.default
        if (try? fm.attributesOfItem(atPath: at)) != nil { try fm.removeItem(atPath: at) }
        try fm.createSymbolicLink(atPath: at, withDestinationPath: source)
    }
}
