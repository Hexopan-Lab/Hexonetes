import AppKit
import HexoKit
import SwiftUI

struct ActivityView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var search = ""
    @ViewState private var category: NotificationManager.Category?
    @ViewState private var selection: Set<UUID> = []

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private var rows: [NotificationManager.InAppNotice] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return NotificationManager.shared.history.filter { notice in
            (category == nil || notice.category == category)
                && (needle.isEmpty || notice.title.lowercased().contains(needle) || notice.body.lowercased().contains(needle))
        }
    }

    var body: some View {
        let total = NotificationManager.shared.history.count
        let rows = rows
        Page("Activity", subtitle: total == 0 ? "Nothing recorded this session" : "\(rows.count == total ? "\(total)" : "\(rows.count) of \(total)") \(total == 1 ? "entry" : "entries") this session", symbol: "clock.arrow.circlepath") {
            Picker("", selection: $category) {
                Text("All categories").tag(NotificationManager.Category?.none)
                ForEach(NotificationManager.Category.allCases, id: \.self) { item in
                    Text(Self.title(item)).tag(NotificationManager.Category?.some(item))
                }
            }
            .labelsHidden()
            .fixedSize()
            SearchField(prompt: "Filter", text: $search, width: 200)
        } content: {
            Group {
                if total == 0 {
                    EmptyState(symbol: "clock", title: "No activity yet", message: "Operations, cluster alerts and container events from this session are listed here. Apply a template or scale a deployment to see the first entry.")
                } else if rows.isEmpty {
                    EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No entry matches the current filter.") {
                        Button("Clear Filter") {
                            search = ""
                            category = nil
                        }
                    }
                } else {
                    DataTable(
                        rows: rows,
                        revision: total &* 31 &+ rows.count,
                        columns: columns,
                        selection: $selection,
                        defaultSort: TableSort(column: "Time", ascending: false),
                        autosaveName: "workspace.activity",
                        onOpen: { state.copy("\($0.title)\n\($0.body)", message: "Copied entry") },
                        menu: { picked in
                            [
                                .item(picked.count == 1 ? "Copy entry" : "Copy \(picked.count) entries", symbol: "doc.on.doc") {
                                    state.copy(picked.map { "\(Self.timeFormatter.string(from: $0.date))  \($0.title)  \($0.body)" }.joined(separator: "\n"), message: "Copied")
                                },
                            ]
                        }
                    )
                }
            }
            .background(theme.surface)
        }
    }

    private var columns: [TableColumn<NotificationManager.InAppNotice>] {
        [
            TableColumn("Time", width: 84, compare: { $0.date < $1.date }) { .mono(Self.timeFormatter.string(from: $0.date)) },
            TableColumn("Category", width: 130, compare: { Self.title($0.category) < Self.title($1.category) }) { .symbol(Self.symbol($0.category), Self.title($0.category), Self.tone($0)) },
            .text("Title", width: 300) { $0.title },
            .text("Detail", width: 440, secondary: true) { $0.body },
        ]
    }

    static func title(_ category: NotificationManager.Category) -> String {
        switch category {
        case .appearance: "Appearance"
        case .clusterAlert: "Cluster alert"
        case .operation: "Operation"
        case .container: "Containers"
        }
    }

    static func symbol(_ category: NotificationManager.Category) -> String {
        switch category {
        case .appearance: "paintpalette"
        case .clusterAlert: "bell.badge"
        case .operation: "gearshape.2"
        case .container: "shippingbox"
        }
    }

    private static func tone(_ notice: NotificationManager.InAppNotice) -> StatusTone? {
        if notice.title.hasPrefix("✖") { return .error }
        if notice.title.hasPrefix("✓") { return .ok }
        return notice.category == .clusterAlert ? .warning : nil
    }
}
