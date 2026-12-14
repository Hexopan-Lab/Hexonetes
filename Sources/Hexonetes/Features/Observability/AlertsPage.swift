import HexoKit
import SwiftUI

struct AlertsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var filter = ""
    @ViewState private var severity: StatusTone?
    @ViewState private var selection: Set<UUID> = []
    @AppStorage("alerts.paneWidth") private var paneWidth = 360.0

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let fullDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    init(session: ClusterSession) {
        self.session = session
    }

    var body: some View {
        let all = session.alerts.alerts
        let rows = visible(all)
        let selected = selection.count == 1 ? rows.first { selection.contains($0.id) } : nil
        Page("Alerts", subtitle: subtitle(all: all.count, shown: rows.count), symbol: "bell") {
            Picker("Severity", selection: $severity) {
                Text("All severities").tag(StatusTone?.none)
                Divider()
                ForEach([StatusTone.error, .warning, .info, .ok], id: \.self) { tone in
                    Text(Self.title(tone)).tag(StatusTone?.some(tone))
                }
            }
            .labelsHidden()
            .frame(width: 130)
            SearchField(prompt: "Filter alerts", text: $filter, width: 190)
            Button("Clear") {
                session.alerts.clear()
                selection = []
            }
            .disabled(all.isEmpty)
            .help("Remove every alert from this list")
        } content: {
            if all.isEmpty {
                EmptyState(symbol: "bell.slash", title: "No alerts", message: "Hexonetes is watching pods and nodes in \(session.profile.displayName). Crash loops, image pull errors, OOM kills, evictions and node health changes appear here and as macOS notifications. Problems that existed before you connected are listed in Insights.") {
                    Button("Open Insights") { state.navigation = .insights }
                }
            } else if rows.isEmpty {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No alert matches the current filter.") {
                    Button("Clear Filter") {
                        filter = ""
                        severity = nil
                    }
                }
            } else {
                ResizableSplit(sideWidth: $paneWidth, showSide: selected != nil, minSide: 300) {
                    DataTable(
                        rows: rows,
                        columns: columns,
                        selection: $selection,
                        autosaveName: "alerts",
                        onOpen: { open($0) },
                        menu: { targets in menu(targets) }
                    )
                    .background(theme.surface)
                } side: {
                    if let selected { detail(selected) }
                }
            }
        }
    }

    private func subtitle(all: Int, shown: Int) -> String {
        let count = all == shown ? "\(all) alert\(all == 1 ? "" : "s")" : "\(shown) of \(all) alerts"
        return "\(count) · live from pods and nodes in \(session.profile.displayName)"
    }

    private func visible(_ alerts: [AlertMonitor.Alert]) -> [AlertMonitor.Alert] {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        if needle.isEmpty, severity == nil { return alerts }
        return alerts.filter { alert in
            if let severity, alert.severity != severity { return false }
            if needle.isEmpty { return true }
            return alert.title.localizedCaseInsensitiveContains(needle)
                || alert.detail.localizedCaseInsensitiveContains(needle)
                || alert.objectName.localizedCaseInsensitiveContains(needle)
                || (alert.namespace?.localizedCaseInsensitiveContains(needle) ?? false)
        }
    }

    private static func title(_ tone: StatusTone) -> String {
        switch tone {
        case .error: "Error"
        case .warning: "Warning"
        case .info: "Info"
        case .ok: "Resolved"
        case .neutral: "Other"
        }
    }

    private static func rank(_ tone: StatusTone) -> Int {
        switch tone {
        case .error: 0
        case .warning: 1
        case .info: 2
        case .ok: 3
        case .neutral: 4
        }
    }

    private var columns: [TableColumn<AlertMonitor.Alert>] {
        [
            TableColumn("Time", width: 130, compare: { $0.date < $1.date }) { .secondary("\(Self.clock.string(from: $0.date))  ·  \(KubeDate.age($0.date))") },
            TableColumn("Severity", width: 100, compare: { Self.rank($0.severity) < Self.rank($1.severity) }) { .status(Self.title($0.severity), $0.severity) },
            .text("Title", width: 270) { $0.title },
            TableColumn("Object", width: 210, compare: { $0.objectName.localizedStandardCompare($1.objectName) == .orderedAscending }) { .symbol($0.kind == "Node" ? "server.rack" : "cube", $0.objectName, nil) },
            .text("Namespace", width: 110, secondary: true) { $0.namespace ?? "-" },
            .text("Detail", width: 520) { $0.detail },
        ]
    }

    private func open(_ alert: AlertMonitor.Alert) {
        if alert.kind == "Node" {
            ObsNavigation.revealNode(name: alert.objectName, session: session, state: state)
        } else {
            ObsNavigation.revealPod(namespace: alert.namespace, name: alert.objectName, session: session, state: state)
        }
    }

    private func menu(_ targets: [AlertMonitor.Alert]) -> [MenuEntry] {
        guard let alert = targets.first else { return [] }
        if targets.count > 1 {
            return [.item("Copy \(targets.count) Alerts", symbol: "doc.on.doc") { state.copy(targets.map { "\(Self.clock.string(from: $0.date))\t\($0.title)\t\($0.detail)" }.joined(separator: "\n")) }]
        }
        return [
            .item(alert.kind == "Node" ? "Show in Nodes" : "Show in Pods", symbol: alert.kind == "Node" ? "server.rack" : "cube") { open(alert) },
            .divider,
            .item("Copy Title", symbol: "doc.on.doc") { state.copy(alert.title) },
            .item("Copy Detail") { state.copy(alert.detail) },
        ]
    }

    private func detail(_ alert: AlertMonitor.Alert) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    StatusBadge(text: Self.title(alert.severity), tone: alert.severity)
                    Text(alert.title).font(.hxTitle).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                KeyValueList(pairs: [
                    ("Time", "\(Self.fullDate.string(from: alert.date)) (\(KubeDate.age(alert.date)) ago)"),
                    ("Kind", alert.kind),
                    ("Object", alert.objectName),
                    ("Namespace", alert.namespace ?? "-"),
                ])
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel("Detail")
                    Text(alert.detail).font(.hxBody).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(alert.kind == "Node" ? "Show in Nodes" : "Show in Pods") { open(alert) }
                        .buttonStyle(.borderedProminent)
                    Button("Copy") { state.copy("\(alert.title)\n\(alert.detail)") }
                }
                .controlSize(.small)
            }
            .padding(Metrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.canvas)
    }
}
