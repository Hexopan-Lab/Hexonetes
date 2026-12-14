import HexoKit
import SwiftUI

/// Rows plus a text filter, derived once per change so table bodies stay cheap.
@Observable
final class HRFilteredList<Row: Identifiable> {
    private(set) var all: [Row] = []
    private(set) var rows: [Row] = []
    private(set) var revision = 0
    var filter = "" {
        didSet { if filter != oldValue { recompute() } }
    }
    @ObservationIgnored private let text: (Row) -> String

    init(text: @escaping (Row) -> String) {
        self.text = text
    }

    var isFiltering: Bool { !filter.trimmingCharacters(in: .whitespaces).isEmpty }

    /// "12" or "3 of 12" while a filter is active.
    var countText: String { rows.count == all.count ? "\(all.count)" : "\(rows.count) of \(all.count)" }

    func set(_ items: [Row]) {
        all = items
        recompute()
    }

    func row(id: Row.ID?) -> Row? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    private func recompute() {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        rows = needle.isEmpty ? all : all.filter { text($0).localizedCaseInsensitiveContains(needle) }
        revision &+= 1
    }
}

/// The title row above a table inside a split page: label, count and a filter field.
struct HRPaneHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SectionLabel(title).fixedSize()
                if let detail, !detail.isEmpty {
                    Text(detail).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 34)
            Hairline()
        }
    }
}

/// The header of a side pane: a title, a caption and a close button.
struct HRSideHeader<Trailing: View>: View {
    let title: String
    var caption: String?
    var mono = false
    let onClose: () -> Void
    @ViewBuilder var trailing: Trailing

    init(_ title: String, caption: String? = nil, mono: Bool = false, onClose: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.caption = caption
        self.mono = mono
        self.onClose = onClose
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(mono ? .system(size: 13, weight: .semibold, design: .monospaced) : .system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if let caption, !caption.isEmpty {
                        Text(caption).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                trailing
                IconButton("xmark", help: "Close", action: onClose)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 46)
            Hairline()
        }
    }
}

extension HRSideHeader where Trailing == EmptyView {
    init(_ title: String, caption: String? = nil, mono: Bool = false, onClose: @escaping () -> Void) {
        self.init(title, caption: caption, mono: mono, onClose: onClose) { EmptyView() }
    }
}

/// Bridges an optional single selection to the set a DataTable wants.
func hrSingle<ID: Hashable>(_ get: @escaping () -> ID?, _ set: @escaping (ID?) -> Void) -> Binding<Set<ID>> {
    Binding<Set<ID>>(
        get: { get().map { [$0] } ?? [] },
        set: { set($0.first) }
    )
}

/// A relative-age column ("5m", "3d") that sorts by the date behind it.
func hrAgeColumn<Row>(_ title: String, width: CGFloat = 70, _ date: @escaping (Row) -> Date?) -> TableColumn<Row> {
    TableColumn(title, width: width, compare: { (date($0) ?? .distantPast) < (date($1) ?? .distantPast) }) { row in
        date(row).map { .secondary(KubeDate.age($0)) } ?? .text("-")
    }
}

/// The result line under a "Test connection" button.
struct HRTestResult: View {
    let message: String
    let succeeded: Bool

    var body: some View {
        InlineBanner(tone: succeeded ? .ok : .error, title: succeeded ? "Connected" : "Connection failed", message: message)
    }
}
