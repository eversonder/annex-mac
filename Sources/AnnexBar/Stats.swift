import Charts
import SwiftUI

/// The workspace at a glance: four figures, spend a day, and where it went.
struct StatsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Usage").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $store.days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            let t = store.usage?.totals
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                Tile(label: "Running now", value: "\(store.running.count)",
                     note: store.running.isEmpty ? "costs nothing" : "\(usd(store.ratePerHour, rate: true)) an hour")
                Tile(label: "Spent", value: t.map { usd($0.spend_micros) } ?? "–", note: "last \(store.days) days")
                Tile(label: "Sandbox hours", value: t.map { String(format: "%.1f", $0.sandbox_hours ?? 0) } ?? "–",
                     note: t.map { "\($0.started ?? 0) started" } ?? " ")
                Tile(label: "Start-up", value: t.map { startup($0.median_startup_ms) } ?? "–",
                     note: t.map { ($0.failovers ?? 0) == 1 ? "1 failover" : "\($0.failovers ?? 0) failovers" } ?? " ")
            }
            if let daily = store.usage?.daily, daily.contains(where: { ($0.spend_micros ?? 0) > 0 }) {
                Chart(daily) { d in
                    BarMark(x: .value("Day", day(d.date), unit: .day),
                            y: .value("Spent", Double(d.spend_micros ?? 0) / 1_000_000))
                        .foregroundStyle(Color.accentColor.gradient)
                }
                .chartYAxis { AxisMarks(position: .trailing) { v in
                    AxisGridLine()
                    AxisValueLabel { if let x = v.as(Double.self) { Text(x < 1 ? String(format: "$%.2f", x) : String(format: "$%.0f", x)) } }
                } }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 70)
            }
            if let providers = store.usage?.providers?.filter({ ($0.spend_micros ?? 0) > 0 || ($0.started ?? 0) > 0 }), !providers.isEmpty {
                let top = providers.sorted { ($0.spend_micros ?? 0) > ($1.spend_micros ?? 0) }.prefix(4)
                let most = max(top.first?.spend_micros ?? 1, 1)
                VStack(spacing: 4) {
                    ForEach(Array(top)) { p in
                        HStack(spacing: 8) {
                            Text(p.provider).font(.caption).frame(width: 90, alignment: .leading).lineLimit(1)
                            GeometryReader { g in
                                Capsule().fill(Color.accentColor.opacity(0.7))
                                    .frame(width: max(2, g.size.width * Double(p.spend_micros ?? 0) / Double(most)))
                            }
                            .frame(height: 6)
                            Text(usd(p.spend_micros)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private func startup(_ ms: Int?) -> String {
        guard let ms, ms > 0 else { return "–" }
        return ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }

    private func day(_ s: String) -> Date {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.date(from: s) ?? .now
    }
}

struct Tile: View {
    let label: String, value: String, note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit()).lineLimit(1)
            Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
}

/// CPU, memory and disk as three thin bars under a running sandbox.
struct Gauges: View {
    let reading: Reading
    var body: some View {
        HStack(spacing: 10) {
            gauge("CPU", reading.cpu_pct)
            gauge("MEM", reading.memory_pct)
            gauge("DISK", reading.disk_pct)
        }
    }

    private func gauge(_ name: String, _ pct: Double?) -> some View {
        let v = min(max((pct ?? 0) / 100, 0), 1)
        let tint: Color = v >= 0.9 ? .red : v >= 0.7 ? .orange : .green
        return HStack(spacing: 4) {
            Text(name).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).fixedSize()
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                GeometryReader { g in Capsule().fill(tint).frame(width: g.size.width * v) }
            }
            .frame(width: 34, height: 4)
            Text(pct.map { String(format: "%.0f%%", $0) } ?? "–").font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
        }
    }
}
