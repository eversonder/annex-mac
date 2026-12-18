import AppKit
import Foundation
import ServiceManagement

struct Sandbox: Decodable, Identifiable, Equatable {
    let id: String
    let status: String
    let provider: String
    let region: String?
    let vcpu: Int?
    let memory_gib: Int?
    let rate_per_hour_micros: Int?
    let cost_micros: Int?
    let created_at: String?

    var running: Bool { status == "running" }
    var paused: Bool { status == "paused" }
    var busy: Bool { status == "pausing" || status == "resuming" }
    var size: String { "\(vcpu ?? 0) vCPU · \(memory_gib ?? 0) GiB" }
}

/// Dollars from micro-dollars: an hourly rate to the hundredth of a cent ($0.1656),
/// money spent to the cent ($7.13), and under a cent as "<$0.01".
func usd(_ micros: Int?, rate: Bool = false) -> String {
    let d = Double(micros ?? 0) / 1_000_000
    if rate { return d >= 1 ? String(format: "$%.2f", d) : String(format: "$%.4f", d) }
    return d > 0 && d < 0.005 ? "<$0.01" : String(format: "$%.2f", d)
}

/// Why a sandbox is running away, in words.
func runawayWords(_ why: String) -> String {
    ["cpu": "CPU at 95%+", "memory": "memory at 95%+", "out_of_memory": "out of memory", "restarted": "restarted"][why] ?? why
}

/// GET …/usage, through annex usage.
struct Usage: Decodable {
    struct Totals: Decodable {
        let running: Int?
        let started: Int?
        let sandbox_hours: Double?
        let spend_micros: Int?
        let median_startup_ms: Int?
        let failovers: Int?
    }
    struct Day: Decodable, Identifiable {
        let date: String
        let spend_micros: Int?
        let sandbox_hours: Double?
        var id: String { date }
    }
    struct Provider: Decodable, Identifiable {
        let provider: String
        let started: Int?
        let sandbox_hours: Double?
        let spend_micros: Int?
        var id: String { provider }
    }
    let days: Int?
    let totals: Totals
    let daily: [Day]?
    let providers: [Provider]?
}

/// A sandbox's newest reading, through annex metrics.
struct Reading: Decodable {
    let cpu_pct: Double?
    let memory_pct: Double?
    let memory_bytes: Int?
    let disk_pct: Double?
    let processes: Int?
}

struct Tunnel {
    let port: Int // in the sandbox
    let local: Int // on this computer
    let process: Process
    var url: URL { URL(string: "http://127.0.0.1:\(local)")! }
}

/// What the menu shows, refreshed from the CLI.
@MainActor
final class Store: ObservableObject {
    @Published var sandboxes: [Sandbox] = []
    @Published var config = CLI.config()
    @Published var error: String?
    @Published var loading = false
    @Published var working: Set<String> = [] // sandbox ids with an action in flight
    @Published var tunnels: [String: [Tunnel]] = [:]
    @Published var signIn: SignIn?
    @Published var usage: Usage?
    @Published var readings: [String: Reading] = [:]
    @Published var runaway: [String: String] = [:]
    @Published var days = UserDefaults.standard.object(forKey: "days") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(days, forKey: "days"); usage = nil; loadStats(force: true) }
    }
    @Published var open = false { didSet { if open { refresh() } } }

    @Published var showCount = UserDefaults.standard.object(forKey: "showCount") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCount, forKey: "showCount") }
    }
    @Published var shellApp = ShellApp(rawValue: UserDefaults.standard.string(forKey: "shellApp") ?? "") ?? ShellApp.available.first ?? .terminal {
        didSet { UserDefaults.standard.set(shellApp.rawValue, forKey: "shellApp") }
    }

    var signedIn: Bool { !(config?.api_key ?? "").isEmpty }
    var running: [Sandbox] { sandboxes.filter(\.running) }
    var ratePerHour: Int { running.reduce(0) { $0 + ($1.rate_per_hour_micros ?? 0) } }
    var dashboard: URL { URL(string: (config?.url ?? "https://annex.eversonder.com") + "/dashboard/w/\(config?.workspace ?? "")")! }

    private var timer: Timer?

    init() {
        refresh()
        // Every 5 s while the menu is open, every minute otherwise (for the count in the menu bar).
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tick += 1
                if self.open || self.tick % 12 == 0 { self.refresh() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tunnels.values.flatMap { $0 }.forEach { $0.process.terminate() } }
        }
    }

    private var tick = 0
    private var statsAt = Date.distantPast
    private var usageAt = Date.distantPast

    func refresh() {
        config = CLI.config()
        if Preview.demo { Preview.fill(self); return }
        guard signedIn, !loading else {
            if !signedIn { sandboxes = [] }
            return
        }
        loading = true
        Task {
            defer { loading = false }
            do {
                // Running ones, then the paused and the half-way ones from everything recent.
                // ponytail: 50 of each; a 51st running sandbox is left out, add paging when someone has that many.
                let live = try await list(["ls", "--json"])
                let recent = try await list(["ls", "-a", "--json"]).filter { $0.paused || $0.busy }
                var seen = Set<String>()
                sandboxes = (live + recent).filter { seen.insert($0.id).inserted }
                error = nil
                if open { loadStats() }
                // A tunnel to a sandbox that is no longer running goes with it.
                for (id, ts) in tunnels where !live.contains(where: { $0.id == id }) {
                    ts.forEach { $0.process.terminate() }
                    tunnels[id] = nil
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The workspace's usage and each running sandbox's newest reading; only while the menu is open.
    func loadStats(force: Bool = false) {
        guard signedIn, !Preview.demo else { return }
        // ponytail: readings every 15 s and usage every minute at most, however often the list refreshes.
        let now = Date()
        guard force || now.timeIntervalSince(statsAt) >= 15 else { return }
        statsAt = now
        if force || usage == nil || now.timeIntervalSince(usageAt) >= 60 { usageAt = now; Task {
            struct U: Decodable { let usage: Usage }
            if let d = try? await CLI.run(["usage", "--json", "--days", String(days)]),
               let u = try? JSONDecoder().decode(U.self, from: d) { usage = u.usage }
        } }
        for s in running {
            Task {
                struct M: Decodable {
                    struct Inner: Decodable { let latest: [String: Reading]?; let runaway: String? }
                    let metrics: Inner
                }
                guard let d = try? await CLI.run(["metrics", s.id, "--json"]),
                      let m = try? JSONDecoder().decode(M.self, from: d).metrics else { return }
                readings[s.id] = m.latest?["self"] ?? m.latest?.values.first
                runaway[s.id] = m.runaway
            }
        }
    }

    private func list(_ args: [String]) async throws -> [Sandbox] {
        struct Page: Decodable { let sandboxes: [Sandbox] }
        return try JSONDecoder().decode(Page.self, from: await CLI.run(args)).sandboxes
    }

    /// stop, pause or resume.
    func act(_ verb: String, _ s: Sandbox) {
        working.insert(s.id)
        Task {
            defer { working.remove(s.id) }
            do { _ = try await CLI.run([verb, s.id, "--json"]) } catch { self.error = error.localizedDescription }
            loading = false
            refresh()
        }
    }

    func start(route: String, vcpu: Int, memory: Int, template: String) async -> Bool {
        var args = ["start", "--json", "--route", route]
        if vcpu > 0 { args += ["--vcpu", String(vcpu)] }
        if memory > 0 { args += ["--memory", String(memory)] }
        if !template.isEmpty { args += ["--template", template] }
        do {
            _ = try await CLI.run(args)
            error = nil
            refresh()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// Reaches a port in the sandbox from this computer and opens it in the browser.
    func openWebsite(_ s: Sandbox, port: Int) {
        if let t = tunnels[s.id]?.first(where: { $0.port == port }), t.process.isRunning {
            NSWorkspace.shared.open(t.url)
            return
        }
        guard let local = freeLocalPort() else { error = "No free port on this Mac."; return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CLI.path)
        p.arguments = ["tunnel", s.id, String(port), "--local", String(local)]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let t = Tunnel(port: port, local: local, process: p)
        out.fileHandleForReading.readabilityHandler = { h in
            let said = String(decoding: h.availableData, as: UTF8.self)
            if said.contains("Forwarding") {
                h.readabilityHandler = nil
                DispatchQueue.main.async { NSWorkspace.shared.open(t.url) }
            }
        }
        var lastError = ""
        err.fileHandleForReading.readabilityHandler = { h in
            let said = String(decoding: h.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty { lastError = said.replacingOccurrences(of: "annex: ", with: "") }
        }
        p.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let code = p.terminationStatus, said = lastError
            Task { @MainActor in
                self?.tunnels[s.id]?.removeAll { $0.process === p }
                if code != 0 && code != 15, !said.isEmpty { self?.error = said } // 15: we stopped it
            }
        }
        do {
            try p.run()
            tunnels[s.id, default: []].append(t)
        } catch {
            self.error = "Couldn't open a tunnel: \(error.localizedDescription)"
        }
    }

    func closeTunnel(_ s: Sandbox, _ t: Tunnel) {
        t.process.terminate()
        tunnels[s.id]?.removeAll { $0.process === t.process }
    }

    // MARK: signing in and out

    struct SignIn {
        var code = ""
        var url: URL?
        let process: Process
    }

    /// annex login, shown in the menu: the code to approve and the page to approve it on
    /// (the CLI opens that page itself).
    func startSignIn() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CLI.path)
        p.arguments = ["login"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        var said = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            said += String(decoding: h.availableData, as: UTF8.self)
            let code = said.range(of: #"approve the code (\S+?):"#, options: .regularExpression).map {
                String(said[$0]).replacingOccurrences(of: "approve the code ", with: "").dropLast()
            }
            let url = said.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("http") }
            DispatchQueue.main.async {
                guard let self, self.signIn?.process === p else { return }
                if let code { self.signIn?.code = String(code) }
                if let url { self.signIn?.url = URL(string: url.trimmingCharacters(in: .whitespaces)) }
            }
        }
        var errSaid = ""
        err.fileHandleForReading.readabilityHandler = { h in errSaid += String(decoding: h.availableData, as: UTF8.self) }
        p.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let code = p.terminationStatus, why = errSaid
            Task { @MainActor in
                guard let self, self.signIn?.process === p else { return }
                self.signIn = nil
                if code != 0 && code != 15 {
                    self.error = why.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "annex: ", with: "")
                }
                self.refresh()
            }
        }
        do {
            try p.run()
            signIn = SignIn(process: p)
            error = nil
        } catch {
            self.error = "Couldn't run annex: \(error.localizedDescription)"
        }
    }

    func cancelSignIn() {
        signIn?.process.terminate()
        signIn = nil
    }

    /// annex logout: signs out the CLI on this Mac too, as they share one key.
    func signOut() {
        tunnels.values.flatMap { $0 }.forEach { $0.process.terminate() }
        tunnels = [:]
        Task {
            _ = try? await CLI.run(["logout"])
            refresh()
        }
    }

    // MARK: launch at login

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { self.error = error.localizedDescription }
            objectWillChange.send()
        }
    }
}
