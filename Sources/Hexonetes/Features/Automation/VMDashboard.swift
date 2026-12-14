import Charts
import HexoKit
import SwiftUI

/// Live view of one connected VM. Redraws once per poll.
struct VMDashboard: View {
    @Environment(\.theme) private var theme
    let monitor: VMMonitor
    let snapshot: VMSnapshot
    @ViewState private var filesystemSelection: Set<String> = []
    @ViewState private var processSelection: Set<String> = []

    var body: some View {
        let frame = monitor.frame
        let history = frame.history
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                if case .failed(let message) = monitor.status {
                    InlineBanner(tone: .warning, title: "Last sample failed. Showing the most recent data.", message: message) {
                        Button("Retry") { monitor.refresh() }.controlSize(.small)
                    }
                }
                tiles(history)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Metrics.gap, alignment: .top)], spacing: Metrics.gap) {
                    cpuChart(history)
                    memoryChart(history)
                    networkChart(history)
                }
                if !snapshot.gpus.isEmpty { gpuPanel }
                HStack(alignment: .top, spacing: Metrics.gap) {
                    filesystemPanel(revision: frame.revision)
                    processPanel(revision: frame.revision)
                }
                systemPanel(connectedAt: frame.connectedAt)
            }
            .padding(Metrics.pagePadding)
        }
    }

    // MARK: Tiles

    private func tiles(_ history: [VMMonitor.Point]) -> some View {
        let last = history.last
        let failed = snapshot.failedUnits
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Metrics.gap)], spacing: Metrics.gap) {
            StatTile(title: "CPU", value: String(format: "%.0f%%", snapshot.cpuPercent), detail: "\(snapshot.cpus) core\(snapshot.cpus == 1 ? "" : "s")", symbol: "cpu", fraction: snapshot.cpuPercent / 100, trend: history.map(\.cpu))
            StatTile(title: "Memory", value: Quantity.formatBytes(snapshot.memoryUsed), detail: "of \(Quantity.formatBytes(snapshot.memoryTotal)) · \(Self.percent(snapshot.memoryFraction))", symbol: "memorychip", fraction: snapshot.memoryFraction, trend: history.map(\.memory))
            StatTile(title: "Disk /", value: Quantity.formatBytes(snapshot.diskUsed), detail: "of \(Quantity.formatBytes(snapshot.diskTotal)) · \(Self.percent(snapshot.diskFraction))", symbol: "internaldrive", fraction: snapshot.diskFraction)
            StatTile(title: "Swap", value: snapshot.swapTotal > 0 ? Quantity.formatBytes(snapshot.swapUsed) : "-", detail: snapshot.swapTotal > 0 ? "of \(Quantity.formatBytes(snapshot.swapTotal))" : "No swap configured", symbol: "arrow.left.arrow.right", fraction: snapshot.swapTotal > 0 ? snapshot.swapFraction : nil)
            StatTile(title: "Load", value: String(format: "%.2f", snapshot.load.first ?? 0), detail: snapshot.load.count >= 3 ? String(format: "5 min %.2f · 15 min %.2f", snapshot.load[1], snapshot.load[2]) : "1 minute average", symbol: "gauge.with.needle", tone: Self.loadTone(snapshot), trend: history.map(\.load))
            StatTile(title: "Network in", value: Self.rate(history.count > 1 ? last?.rxRate : nil), detail: "out \(Self.rate(history.count > 1 ? last?.txRate : nil))", symbol: "arrow.down.circle", trend: history.count > 2 ? history.dropFirst().map(\.rxRate) : nil)
            StatTile(title: "Processes", value: snapshot.processCount.map(String.init) ?? "-", detail: snapshot.users.map { "\($0) user\($0 == 1 ? "" : "s") logged in" }, symbol: "list.bullet")
            StatTile(title: "Failed units", value: failed.map(String.init) ?? "-", detail: failed == nil ? "systemd not found" : (failed == 0 ? "All systemd units healthy" : "Run: systemctl --failed"), symbol: "exclamationmark.octagon", tone: failed == nil ? .neutral : (failed == 0 ? .ok : .error))
            StatTile(title: "Containers", value: snapshot.containers.map(String.init) ?? "-", detail: snapshot.containers == nil ? "Docker not found" : "running in Docker", symbol: "shippingbox")
        }
    }

    private static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }

    private static func rate(_ value: Double?) -> String {
        guard let value else { return "-" }
        return Quantity.formatBytes(value) + "/s"
    }

    private static func loadTone(_ snapshot: VMSnapshot) -> StatusTone {
        guard snapshot.cpus > 0, let load = snapshot.load.first else { return .neutral }
        let perCore = load / Double(snapshot.cpus)
        return perCore > 1.5 ? .error : (perCore > 1 ? .warning : .neutral)
    }

    // MARK: Charts

    private func cpuChart(_ history: [VMMonitor.Point]) -> some View {
        chartPanel("CPU", symbol: "cpu", ready: history.count > 1) {
            Chart(history) { point in
                LineMark(x: .value("Time", point.date), y: .value("CPU", point.cpu))
                    .foregroundStyle(theme.chartColor(0))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { percentAxis }
            .chartXAxis { timeAxis }
        }
    }

    private func memoryChart(_ history: [VMMonitor.Point]) -> some View {
        chartPanel("Memory", symbol: "memorychip", ready: history.count > 1) {
            Chart(history) { point in
                LineMark(x: .value("Time", point.date), y: .value("Memory", point.memory))
                    .foregroundStyle(theme.chartColor(3))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { percentAxis }
            .chartXAxis { timeAxis }
        }
    }

    private func networkChart(_ history: [VMMonitor.Point]) -> some View {
        Panel("Network", symbol: "network") {
            HStack(spacing: 10) {
                legend("In", theme.chartColor(1))
                legend("Out", theme.chartColor(2))
            }
        } content: {
            if history.count > 2 {
                Chart(history.dropFirst()) { point in
                    LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.rxRate), series: .value("Direction", "In"))
                        .foregroundStyle(theme.chartColor(1))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.txRate), series: .value("Direction", "Out"))
                        .foregroundStyle(theme.chartColor(2))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel { Text(Quantity.formatBytes(value.as(Double.self) ?? 0) + "/s") }
                    }
                }
                .chartXAxis { timeAxis }
                .chartLegend(.hidden)
                .frame(height: 130)
            } else {
                collecting
            }
        }
    }

    private func chartPanel<Content: View>(_ title: String, symbol: String, ready: Bool, @ViewBuilder content: () -> Content) -> some View {
        Panel(title, symbol: symbol) {
            if ready {
                content().frame(height: 130)
            } else {
                collecting
            }
        }
    }

    private var collecting: some View {
        Text("Collecting samples…")
            .font(.hxCaption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, minHeight: 130)
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 10, height: 2)
            Text(title).font(.hxCaption).foregroundStyle(.secondary)
        }
    }

    private var percentAxis: some AxisContent {
        AxisMarks(values: [0, 50, 100]) { value in
            AxisGridLine()
            AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
        }
    }

    private var timeAxis: some AxisContent {
        AxisMarks(preset: .aligned, values: .automatic(desiredCount: 3)) { _ in
            AxisGridLine()
            AxisValueLabel(format: .dateTime.hour().minute())
        }
    }

    // MARK: Panels

    private var gpuPanel: some View {
        Panel("NVIDIA GPUs", symbol: "bolt") {
            Tag("\(snapshot.gpus.count)")
        } content: {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    SectionLabel("GPU")
                    SectionLabel("Model")
                    SectionLabel("Utilization")
                    SectionLabel("Memory")
                    SectionLabel("Temp")
                }
                ForEach(snapshot.gpus) { gpu in
                    let memoryFraction = gpu.memoryTotal > 0 ? gpu.memoryUsed / gpu.memoryTotal : 0
                    GridRow {
                        Text("\(gpu.index)").font(.hxMono)
                        Text(gpu.name).font(.hxBody).lineLimit(1)
                        HStack(spacing: 8) {
                            Meter(fraction: gpu.utilization / 100).frame(minWidth: 80)
                            Text("\(Int(gpu.utilization))%").font(.hxCaption).monospacedDigit().frame(width: 34, alignment: .trailing)
                        }
                        HStack(spacing: 8) {
                            Meter(fraction: memoryFraction).frame(minWidth: 80)
                            Text("\(Quantity.formatBytes(gpu.memoryUsed)) / \(Quantity.formatBytes(gpu.memoryTotal))").font(.hxCaption).monospacedDigit().fixedSize()
                        }
                        if let temperature = gpu.temperature {
                            Tag("\(Int(temperature)) °C", color: temperature > 85 ? theme.error : (temperature > 75 ? theme.warning : nil))
                        } else {
                            Text("-").foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    private func filesystemPanel(revision: Int) -> some View {
        let rows = snapshot.filesystems.isEmpty ? [VMFilesystem(device: "/", mount: "/", total: snapshot.diskTotal, used: snapshot.diskUsed)] : snapshot.filesystems
        return Panel("Filesystems", symbol: "internaldrive", padding: 0) {
            Tag("\(rows.count)")
        } content: {
            DataTable(rows: rows, revision: revision, columns: VMColumns.filesystems, selection: $filesystemSelection, defaultSort: TableSort(column: "Used", ascending: false))
                .frame(height: Self.tableHeight)
        }
    }

    private func processPanel(revision: Int) -> some View {
        Panel("Top processes", symbol: "list.number", padding: 0) {
            Text("by CPU").font(.hxCaption).foregroundStyle(.secondary)
        } content: {
            DataTable(rows: snapshot.processes, revision: revision, columns: VMColumns.processes, selection: $processSelection, defaultSort: TableSort(column: "CPU %", ascending: false))
                .frame(height: Self.tableHeight)
        }
    }

    private static let tableHeight: CGFloat = 8 * Metrics.rowHeight + 34

    private func systemPanel(connectedAt: Date?) -> some View {
        Panel("System", symbol: "info.circle") {
            HStack(alignment: .top, spacing: 24) {
                KeyValueList(pairs: [
                    ("OS", snapshot.os),
                    ("Kernel", snapshot.kernel),
                    ("Architecture", snapshot.arch),
                ])
                KeyValueList(pairs: [
                    ("CPUs", "\(snapshot.cpus)"),
                    ("Memory", Quantity.formatBytes(snapshot.memoryTotal)),
                    ("Cache and buffers", Quantity.formatBytes(snapshot.memoryCached)),
                ])
                KeyValueList(pairs: [
                    ("Uptime", KubeDate.duration(snapshot.uptime)),
                    ("Logged-in users", snapshot.users.map(String.init) ?? "-"),
                    ("Connected since", connectedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "-"),
                ])
            }
        }
    }
}
