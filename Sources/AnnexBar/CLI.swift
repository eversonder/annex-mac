import AppKit
import Foundation

/// The annex command bundled inside the app. The menu bar never holds a key of
/// its own: every call is the CLI, which signs in once (annex login) and keeps
/// its key in ~/.config/annex/config.json, so the terminal and the menu bar are
/// always the same person in the same workspace.
enum CLI {
    static var path: String {
        Bundle.main.path(forResource: "annex", ofType: nil)
            ?? ProcessInfo.processInfo.environment["ANNEX_BIN"] // swift run, during development
            ?? "/usr/local/bin/annex"
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs annex with args and returns its standard output, or throws what it said went wrong.
    static func run(_ args: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.currentDirectoryURL = FileManager.default.temporaryDirectory // never a folder's annex.yml
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.standardInput = FileHandle.nullDevice
            // Read while it runs: a pipe that fills up would stall the command.
            var outData = Data(), errData = Data()
            let reading = DispatchGroup()
            reading.enter(); reading.enter()
            DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); reading.leave() }
            DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); reading.leave() }
            p.terminationHandler = { p in
                reading.wait()
                if p.terminationStatus == 0 {
                    done.resume(returning: outData)
                } else {
                    let said = String(decoding: errData, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "annex: ", with: "")
                    done.resume(throwing: Failure(message: said.isEmpty ? "annex \(args.first ?? "") failed" : said))
                }
            }
            do { try p.run() } catch {
                done.resume(throwing: Failure(message: "Couldn't run annex: \(error.localizedDescription)"))
            }
        }
    }

    /// The CLI's own config: whether it is signed in, to which workspace, at which Annex.
    /// Read for those three things only; the key in it stays with the CLI.
    struct Config: Decodable {
        var url: String?
        var api_key: String?
        var workspace: String?
        var workspace_name: String?
    }

    static func config() -> Config? {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/annex/config.json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Config.self, from: data)
    }
}

// MARK: - Terminals

enum ShellApp: String, CaseIterable, Identifiable {
    case terminal = "Terminal", iterm = "iTerm", ghostty = "Ghostty"
    var id: String { rawValue }

    var bundleID: String {
        switch self {
        case .terminal: "com.apple.Terminal"
        case .iterm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        }
    }

    var installed: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    static var available: [ShellApp] { allCases.filter(\.installed) }

    /// Opens `annex shell <id>` in this terminal. A .command script is what every
    /// terminal can open without asking for permission to be scripted.
    func openShell(sandbox id: String) {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("annex-shell-\(id).command")
        let body = "#!/bin/sh\nclear\nexec '\(CLI.path.replacingOccurrences(of: "'", with: "'\\''"))' shell \(id)\n"
        try? body.write(to: script, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        switch self {
        case .ghostty: p.arguments = ["-na", "Ghostty", "--args", "-e", script.path]
        default: p.arguments = ["-a", rawValue, script.path]
        }
        try? p.run()
    }
}

/// A free port on this computer, for a tunnel's local end.
func freeLocalPort() -> Int? {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    addr.sin_port = 0
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0
        }
    }
    return bound ? Int(UInt16(bigEndian: addr.sin_port)) : nil
}
