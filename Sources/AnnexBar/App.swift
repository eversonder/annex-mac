import AppKit
import SwiftUI

@main
struct AnnexBar: App {
    @StateObject private var store = Store()

    init() {
        let s = Store()
        _store = StateObject(wrappedValue: s)
        DispatchQueue.main.async { Preview.show(s) }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(store)
        } label: {
            // The count of running sandboxes, next to the icon.
            let n = store.running.count
            Image(systemName: n > 0 ? "shippingbox.fill" : "shippingbox")
            if store.showCount && n > 0 { Text("\(n)") }
        }
        .menuBarExtraStyle(.window)
        .onChange(of: store.config?.workspace) { _ in } // keeps the scene observing the store
    }
}

// MARK: - The menu

struct MenuView: View {
    @EnvironmentObject var store: Store
    @State private var filter = ""
    @State private var confirming: Sandbox?
    @State private var creating = false
    @State private var settings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.signedIn {
                SignInView()
            } else if settings {
                SettingsView(done: { settings = false })
            } else if creating {
                NewSandboxView(done: { creating = false })
            } else {
                header
                Divider()
                StatsView()
                Divider()
                if let s = confirming { confirm(s) ; Divider() }
                list
            }
            if let e = store.error {
                Divider()
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(e).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { store.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .padding(10)
            }
            Divider()
            footer
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true) // the window hugs the content, no blank band above or below
        .noFocusRing()
        .onAppear { store.open = true }
        .onDisappear { store.open = false; confirming = nil }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.config?.workspace_name ?? "Annex").font(.headline)
                    Text(store.config?.url.flatMap { URL(string: $0)?.host } ?? "annex.eversonder.com")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.loading { ProgressView().controlSize(.small) }
                Button { store.loading = false; store.refresh(); store.loadStats(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            if store.sandboxes.count > 5 {
                TextField("Filter sandboxes", text: $filter).textFieldStyle(.roundedBorder)
            }
        }
        .padding(12)
    }

    private var shown: [Sandbox] {
        let q = filter.lowercased()
        return q.isEmpty ? store.sandboxes : store.sandboxes.filter {
            $0.id.lowercased().contains(q) || $0.provider.lowercased().contains(q) || ($0.region ?? "").lowercased().contains(q)
        }
    }

    @ViewBuilder private var list: some View {
        if store.sandboxes.isEmpty {
            VStack(spacing: 6) {
                Text(store.loading ? "Looking…" : "No sandboxes running").foregroundStyle(.secondary)
                if !store.loading {
                    Button("Start one") { creating = true }.buttonStyle(.link)
                }
            }
            .frame(maxWidth: .infinity).padding(24)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shown) { s in
                        SandboxRow(sandbox: s, confirmStop: { confirming = s })
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .frame(maxHeight: 420)
        }
    }

    private func confirm(_ s: Sandbox) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Stop \(s.id)?").font(.headline)
            Text("It is deleted at \(s.provider) with its files. A paused sandbox keeps them; this doesn't.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { confirming = nil }.keyboardShortcut(.cancelAction)
                Button("Stop", role: .destructive) { store.act("stop", s); confirming = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(Color.red.opacity(0.08))
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if store.signedIn && !creating && !settings {
                Button { creating = true } label: { Label("New sandbox", systemImage: "plus") }
                    .buttonStyle(.borderless)
            }
            Spacer()
            if store.signedIn {
                Button { NSWorkspace.shared.open(store.dashboard) } label: { Image(systemName: "safari") }
                    .buttonStyle(.borderless).help("Open the dashboard")
                Button { settings.toggle() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help("Settings")
            }
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(.borderless).help("Quit Annex")
        }
        .padding(10)
    }
}

// MARK: - One sandbox

struct SandboxRow: View {
    @EnvironmentObject var store: Store
    let sandbox: Sandbox
    let confirmStop: () -> Void
    @State private var hover = false
    @State private var askingPort = false
    @State private var port = "3000"

    private var s: Sandbox { sandbox }
    private var dot: Color { s.running ? .green : s.paused ? .yellow : .orange }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.id).font(.system(.body, design: .monospaced)).lineLimit(1)
                    Text("\(s.provider)\(s.region.map { " · \($0)" } ?? "") · \(s.size)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(s.running ? "\(usd(s.rate_per_hour_micros, rate: true))/h" : s.status.capitalized).font(.caption.monospacedDigit())
                    Text("\(usd(s.cost_micros)) so far").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if s.running, let r = store.readings[s.id] {
                VStack(alignment: .leading, spacing: 4) {
                    Gauges(reading: r)
                    if let why = store.runaway[s.id] {
                        Label(runawayWords(why), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9)).foregroundStyle(.orange).lineLimit(1)
                    }
                }
                .padding(.leading, 16)
            }
            controls.padding(.leading, 16)
            ForEach(store.tunnels[s.id] ?? [], id: \.local) { t in
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                    Button("Port \(t.port) → 127.0.0.1:\(t.local)") { NSWorkspace.shared.open(t.url) }.buttonStyle(.link)
                    Spacer()
                    Button { store.closeTunnel(s, t) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless).help("Close the tunnel")
                }
                .font(.caption).padding(.leading, 16)
            }
            if askingPort {
                HStack {
                    Text("Port in the sandbox").font(.caption)
                    TextField("3000", text: $port).textFieldStyle(.roundedBorder).frame(width: 70)
                        .onSubmit(openPort)
                    Button("Open", action: openPort).keyboardShortcut(.defaultAction)
                    Button("Cancel") { askingPort = false }
                }
                .padding(.leading, 16)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .background(hover ? Color.primary.opacity(0.05) : .clear)
        .onHover { hover = $0 }
        .contextMenu { more }
    }

    private func openPort() {
        guard let p = Int(port), (1...65535).contains(p) else { return }
        askingPort = false
        store.openWebsite(s, port: p)
    }

    /// Always on the row: a shell and a port while it runs, then pause or resume, and stop.
    private var controls: some View {
        HStack(spacing: 6) {
            if store.working.contains(s.id) || s.busy {
                ProgressView().controlSize(.small)
                Text(s.status == "resuming" ? "Resuming…" : s.status == "pausing" ? "Pausing…" : "Working…")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                if s.running {
                    pill("Shell", "terminal") { store.shellApp.openShell(sandbox: s.id) }
                        .help("Open a shell in \(store.shellApp.rawValue)")
                    pill("Open port", "globe") { askingPort = true }
                        .help("Reach a port in the sandbox from your browser")
                }
                Spacer()
                if s.running {
                    pill("Pause", "pause.fill") { store.act("pause", s) }.help("Pause it and keep its files")
                } else if s.paused {
                    pill("Resume", "play.fill") { store.act("resume", s) }.help("Start it again where it was")
                }
                pill("Stop", "stop.fill", tint: .red) { confirmStop() }.help("Stop and delete it")
            }
            Menu { more } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func pill(_ title: String, _ symbol: String, tint: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.caption.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill((tint ?? .primary).opacity(tint == nil ? 0.08 : 0.15)))
                .foregroundStyle(tint ?? .primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var more: some View {
        if s.running {
            Button("Open a shell in \(store.shellApp.rawValue)") { store.shellApp.openShell(sandbox: s.id) }
            Button("Open a port in the browser…") { askingPort = true }
            Button("Pause") { store.act("pause", s) }
        }
        if s.paused { Button("Resume") { store.act("resume", s) } }
        Button("Open in the dashboard") {
            NSWorkspace.shared.open(store.dashboard.appendingPathComponent("sandboxes/\(s.id)"))
        }
        Divider()
        Button("Copy ID") { copy(s.id) }
        Button("Copy shell command") { copy("annex shell \(s.id)") }
        Divider()
        Button("Stop…", role: .destructive) { confirmStop() }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - New sandbox

struct NewSandboxView: View {
    @EnvironmentObject var store: Store
    let done: () -> Void
    @State private var route = "cheapest"
    @State private var vcpu = 0
    @State private var memory = 0
    @State private var template = ""
    @State private var starting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New sandbox").font(.headline)
            Text("It starts on one of your accounts and costs money while it runs.")
                .font(.caption).foregroundStyle(.secondary)
            Form {
                Picker("Route", selection: $route) {
                    Text("Cheapest").tag("cheapest")
                    Text("Fastest to start").tag("fastest")
                }
                Picker("vCPUs", selection: $vcpu) {
                    Text("Workspace default").tag(0)
                    ForEach([1, 2, 4, 8, 16], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Memory", selection: $memory) {
                    Text("Workspace default").tag(0)
                    ForEach([1, 2, 4, 8, 16, 32], id: \.self) { Text("\($0) GiB").tag($0) }
                }
                TextField("Template", text: $template, prompt: Text("Workspace default"))
            }
            HStack {
                Spacer()
                if starting { ProgressView().controlSize(.small) }
                Button("Cancel", action: done).keyboardShortcut(.cancelAction).disabled(starting)
                Button("Start") {
                    starting = true
                    Task {
                        let ok = await store.start(route: route, vcpu: vcpu, memory: memory, template: template.trimmingCharacters(in: .whitespaces))
                        starting = false
                        if ok { done() }
                    }
                }
                .keyboardShortcut(.defaultAction).disabled(starting)
            }
        }
        .padding(12)
    }
}

// MARK: - Signing in

struct SignInView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Annex").font(.title2.bold())
            Text("Your sandboxes in the menu bar: what runs where and what it costs, a shell or a port in one click, and pause, resume or stop.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let s = store.signIn {
                if s.code.isEmpty {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Approve this code in your browser:").font(.callout)
                    Text(s.code).font(.system(.title, design: .monospaced).bold()).textSelection(.enabled)
                    HStack {
                        if let url = s.url { Button("Open the page again") { NSWorkspace.shared.open(url) } }
                        Spacer()
                        Button("Cancel") { store.cancelSignIn() }
                    }
                }
            } else {
                Button("Sign in") { store.startSignIn() }.keyboardShortcut(.defaultAction).controlSize(.large)
                Text("This also signs in the annex command on this Mac, and a Mac where you ran annex login is already signed in.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Settings").font(.headline)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            Form {
                Picker("Open shells in", selection: $store.shellApp) {
                    ForEach(ShellApp.available) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show how many are running", isOn: $store.showCount)
                Toggle("Open at login", isOn: Binding(get: { store.opensAtLogin }, set: { store.opensAtLogin = $0 }))
            }
            Divider()
            CommandLineRow()
            Divider()
            Text("Signed in to \(store.config?.workspace_name ?? "a workspace") at \(store.config?.url ?? "annex.eversonder.com")")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Annex for Mac \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Sign out") { store.signOut(); done() }
            }
            Text("Signing out here signs out the annex command on this Mac too.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

extension View {
    /// macOS draws a focus ring round the whole menu otherwise.
    @ViewBuilder func noFocusRing() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}

/// Settings' row for the annex command in a terminal.
struct CommandLineRow: View {
    @EnvironmentObject var store: Store
    @State private var state = CommandInstall.state
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("The annex command").font(.callout)
                    Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                switch state {
                case .none: Button("Install") { install() }
                case .other: Button("Use this app's") { install() }
                case .ours: EmptyView()
                }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var status: String {
        switch state {
        case .none: "Not installed. Install it to type annex in any terminal."
        case .ours(let path): "Installed at \(path); it updates with this app."
        case .other(let path): "An annex of its own is at \(path). This app's would replace it, and update with the app."
        }
    }

    private func install() {
        do {
            let path = try CommandInstall.install()
            note = path == CommandInstall.home
                ? "Installed at ~/.local/bin/annex. If a terminal can't find annex, add ~/.local/bin to your PATH."
                : FileManager.default.fileExists(atPath: CommandInstall.home)
                    ? "Installed. An older annex at ~/.local/bin may still come first in a terminal: delete it if annex version doesn't show this app's."
                    : "Installed. Open a new terminal and run annex help."
        } catch {
            note = error.localizedDescription
        }
        state = CommandInstall.state
    }
}
