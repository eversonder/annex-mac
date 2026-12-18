import AppKit
import SwiftUI

/// For development only: ANNEX_PREVIEW=1 also shows the menu in an ordinary
/// window at the top left of the screen, so it can be screenshotted;
/// ANNEX_PREVIEW=demo fills it with made-up sandboxes and usage.
enum Preview {
    static let mode = ProcessInfo.processInfo.environment["ANNEX_PREVIEW"] ?? ""
    static var demo: Bool { mode == "demo" }
    static var window: NSWindow?

    @MainActor static func show(_ store: Store) {
        guard !mode.isEmpty else { return }
        let host = NSHostingController(rootView: MenuView().environmentObject(store))
        host.sizingOptions = .preferredContentSize
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.borderless]
        w.setFrameTopLeftPoint(NSPoint(x: 40, y: (NSScreen.main?.visibleFrame.maxY ?? 900) - 40))
        w.level = .floating
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    @MainActor static func fill(_ store: Store) {
        let now = ISO8601DateFormatter().string(from: .now)
        store.sandboxes = [
            Sandbox(id: "sbx_8f3k9a2b7c", status: "running", provider: "daytona", region: "eu-central", vcpu: 2, memory_gib: 4, rate_per_hour_micros: 165600, cost_micros: 412000, created_at: now),
            Sandbox(id: "sbx_q2m7x1c9d4", status: "running", provider: "zode", region: "eu-central", vcpu: 4, memory_gib: 8, rate_per_hour_micros: 45000, cost_micros: 90000, created_at: now),
            Sandbox(id: "sbx_p0w4n8e6r1", status: "paused", provider: "e2b", region: nil, vcpu: 2, memory_gib: 4, rate_per_hour_micros: 165600, cost_micros: 31000, created_at: now),
        ]
        store.readings = [
            "sbx_8f3k9a2b7c": Reading(cpu_pct: 34, memory_pct: 61, memory_bytes: nil, disk_pct: 12, processes: 48),
            "sbx_q2m7x1c9d4": Reading(cpu_pct: 96, memory_pct: 88, memory_bytes: nil, disk_pct: 40, processes: 210),
        ]
        store.runaway = ["sbx_q2m7x1c9d4": "cpu"]
        let spend = [0.42, 1.10, 0.0, 2.35, 1.80, 0.95, 0.51]
        let days = (0..<7).map { i -> Usage.Day in
            let d = Calendar.current.date(byAdding: .day, value: i - 6, to: .now)!
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            return Usage.Day(date: f.string(from: d), spend_micros: Int(spend[i] * 1_000_000), sandbox_hours: spend[i] * 6)
        }
        store.usage = Usage(days: 7,
            totals: .init(running: 2, started: 41, sandbox_hours: 42.8, spend_micros: 7_130_000, median_startup_ms: 1840, failovers: 3),
            daily: days,
            providers: [.init(provider: "daytona", started: 18, sandbox_hours: 20, spend_micros: 3_900_000),
                        .init(provider: "e2b", started: 11, sandbox_hours: 9, spend_micros: 1_600_000),
                        .init(provider: "zode", started: 9, sandbox_hours: 12, spend_micros: 1_100_000),
                        .init(provider: "aws", started: 3, sandbox_hours: 1.8, spend_micros: 530_000)])
    }
}
