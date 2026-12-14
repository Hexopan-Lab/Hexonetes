import AppKit
import HexoKit
import SwiftUI

struct TableSort: Equatable {
    var column: String
    var ascending: Bool = true
}

/// What a table cell shows. Cells are drawn by AppKit, so these stay plain values.
enum CellValue {
    case text(String)
    case secondary(String)
    case mono(String)
    /// Right-aligned, tabular digits.
    case number(String)
    /// Coloured dot followed by text.
    case status(String, StatusTone)
    /// SF Symbol followed by text; the tone colours the symbol.
    case symbol(String, String, StatusTone?)
    /// A 0...1 usage bar with a trailing label.
    case meter(Double, String)
}

struct TableColumn<Row> {
    let id: String
    let title: String
    var width: CGFloat
    var minWidth: CGFloat
    let value: (Row) -> CellValue
    /// Ascending comparison. Columns without one are not sortable.
    var compare: ((Row, Row) -> Bool)?

    init(_ title: String, id: String? = nil, width: CGFloat = 140, minWidth: CGFloat = 44, compare: ((Row, Row) -> Bool)? = nil, value: @escaping (Row) -> CellValue) {
        self.id = id ?? title
        self.title = title
        self.width = width
        self.minWidth = minWidth
        self.value = value
        self.compare = compare
    }

    /// A text column sorted the way Finder sorts names.
    static func text(_ title: String, width: CGFloat = 140, mono: Bool = false, secondary: Bool = false, _ get: @escaping (Row) -> String) -> TableColumn {
        TableColumn(title, width: width, compare: { get($0).localizedStandardCompare(get($1)) == .orderedAscending }) { row in
            let text = get(row)
            return mono ? .mono(text) : (secondary ? .secondary(text) : .text(text))
        }
    }

    /// A right-aligned numeric column sorted by its number.
    static func number(_ title: String, width: CGFloat = 80, format: @escaping (Double) -> String = { $0.rounded() == $0 ? String(Int($0)) : String(format: "%.2f", $0) }, _ get: @escaping (Row) -> Double) -> TableColumn {
        TableColumn(title, width: width, compare: { get($0) < get($1) }) { .number(format(get($0))) }
    }

    /// A status column: coloured dot plus text.
    static func status(_ title: String, width: CGFloat = 130, _ get: @escaping (Row) -> (String, StatusTone)) -> TableColumn {
        TableColumn(title, width: width, compare: { get($0).0.localizedStandardCompare(get($1).0) == .orderedAscending }) { row in
            let (text, tone) = get(row)
            return .status(text, tone)
        }
    }
}

indirect enum MenuEntry {
    case item(String, symbol: String? = nil, destructive: Bool = false, disabled: Bool = false, action: () -> Void)
    case divider
    case submenu(String, [MenuEntry])

    static func build(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .divider:
                if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
            case .submenu(let title, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = build(children)
                menu.addItem(item)
            case .item(let title, let symbol, let destructive, let disabled, let action):
                let target = MenuActionTarget(action)
                let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.fire), keyEquivalent: "")
                item.target = target
                item.representedObject = target
                item.isEnabled = !disabled
                if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
                if destructive {
                    item.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: Palette.errorNS])
                }
                menu.addItem(item)
            }
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
        return menu
    }
}

final class MenuActionTarget: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func fire() { handler() }
}

/// A native table. It reuses cells, so it stays smooth with tens of thousands of rows.
///
/// Pass a revision that changes whenever rows change to skip work on unrelated view updates.
/// With sort bound, the caller sorts the rows; otherwise the table sorts with each column's compare.
struct DataTable<Row: Identifiable>: NSViewRepresentable {
    var rows: [Row]
    var revision: Int?
    var columns: [TableColumn<Row>]
    @Binding var selection: Set<Row.ID>
    var sort: Binding<TableSort?>?
    var defaultSort: TableSort?
    var autosaveName: String?
    var rowHeight: CGFloat = Metrics.rowHeight
    var allowsMultipleSelection = true
    var onOpen: ((Row) -> Void)?
    var menu: (([Row]) -> [MenuEntry])?

    init(
        rows: [Row],
        revision: Int? = nil,
        columns: [TableColumn<Row>],
        selection: Binding<Set<Row.ID>>,
        sort: Binding<TableSort?>? = nil,
        defaultSort: TableSort? = nil,
        autosaveName: String? = nil,
        rowHeight: CGFloat = Metrics.rowHeight,
        allowsMultipleSelection: Bool = true,
        onOpen: ((Row) -> Void)? = nil,
        menu: (([Row]) -> [MenuEntry])? = nil
    ) {
        self.rows = rows
        self.revision = revision
        self.columns = columns
        _selection = selection
        self.sort = sort
        self.defaultSort = defaultSort
        self.autosaveName = autosaveName
        self.rowHeight = rowHeight
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onOpen = onOpen
        self.menu = menu
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSScrollView {
        let tableView = HXTableView()
        tableView.style = .inset
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.intercellSpacing = NSSize(width: 12, height: 0)
        tableView.gridStyleMask = []
        tableView.allowsEmptySelection = true
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.doubleClicked(_:))
        tableView.coordinator = context.coordinator

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        context.coordinator.tableView = tableView
        context.coordinator.apply(self)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: NSViewRepresentableContext<Self>) {
        context.coordinator.apply(self)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, TableCoordinating {
        var parent: DataTable
        weak var tableView: HXTableView?
        private var display: [Row] = []
        private var columnIDs: [String] = []
        private var lastRevision: Int?
        private var appliedSort: TableSort?
        private var internalSort: TableSort?
        private var hasData = false
        private var syncing = false
        private var ageTimer: Timer?

        init(_ parent: DataTable) {
            self.parent = parent
            internalSort = parent.defaultSort
        }

        private var currentSort: TableSort? {
            if let binding = parent.sort { return binding.wrappedValue }
            return internalSort
        }

        func apply(_ parent: DataTable) {
            self.parent = parent
            guard let tableView else { return }
            tableView.rowHeight = parent.rowHeight
            tableView.allowsMultipleSelection = parent.allowsMultipleSelection

            let ids = parent.columns.map(\.id)
            let columnsChanged = ids != columnIDs
            if columnsChanged {
                syncing = true
                rebuildColumns(tableView)
                syncing = false
                columnIDs = ids
            }

            let sort = currentSort
            let dataChanged = !hasData || parent.revision == nil || parent.revision != lastRevision || sort != appliedSort
            syncing = true
            if dataChanged || columnsChanged {
                var next = parent.rows
                if parent.sort == nil, let sort, let column = parent.columns.first(where: { $0.id == sort.column }), let compare = column.compare {
                    next.sort { sort.ascending ? compare($0, $1) : compare($1, $0) }
                }
                let sameOrder = next.count == display.count && zip(next, display).allSatisfy { $0.id == $1.id }
                display = next
                lastRevision = parent.revision
                appliedSort = sort
                hasData = true
                if sameOrder, !columnsChanged {
                    reloadVisible()
                } else {
                    tableView.reloadData()
                }
                syncSortIndicator(tableView, sort: sort)
            }
            restoreSelection(tableView)
            syncing = false

            if ageTimer == nil {
                // Relative times ("5m", "2h") go stale; refresh what is on screen without touching the data.
                ageTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reloadVisible() }
                }
            }
        }

        func teardown() {
            ageTimer?.invalidate()
            ageTimer = nil
        }

        private func reloadVisible() {
            guard let tableView else { return }
            let visible = tableView.rows(in: tableView.visibleRect)
            guard visible.length > 0, tableView.numberOfColumns > 0 else { return }
            tableView.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)), columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
        }

        private var widthsKey: String? { parent.autosaveName.map { "table.widths." + $0 } }

        private func rebuildColumns(_ tableView: NSTableView) {
            // Widths are remembered per table by column id. AppKit's own autosave also restores column
            // order, which goes wrong when a table's column set changes, so it is not used.
            let saved = widthsKey.flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: Double] } ?? [:]
            for column in tableView.tableColumns { tableView.removeTableColumn(column) }
            for column in parent.columns {
                let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                tableColumn.title = column.title
                tableColumn.width = saved[column.id].map { CGFloat($0) } ?? column.width
                tableColumn.minWidth = column.minWidth
                tableColumn.maxWidth = 4000
                if column.compare != nil || parent.sort != nil {
                    tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.id, ascending: true)
                }
                tableView.addTableColumn(tableColumn)
            }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard !syncing, let key = widthsKey, let tableView else { return }
            var widths = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
            for column in tableView.tableColumns { widths[column.identifier.rawValue] = Double(column.width) }
            UserDefaults.standard.set(widths, forKey: key)
        }

        private func syncSortIndicator(_ tableView: NSTableView, sort: TableSort?) {
            let wanted = sort.map { [NSSortDescriptor(key: $0.column, ascending: $0.ascending)] } ?? []
            let current = tableView.sortDescriptors.first
            if current?.key != wanted.first?.key || current?.ascending != wanted.first?.ascending {
                tableView.sortDescriptors = wanted
            }
        }

        private func restoreSelection(_ tableView: NSTableView) {
            let wanted = parent.selection
            var indexes = IndexSet()
            if !wanted.isEmpty {
                for (index, row) in display.enumerated() where wanted.contains(row.id) { indexes.insert(index) }
            }
            if tableView.selectedRowIndexes != indexes {
                tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            }
        }

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { display.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, row < display.count, let column = parent.columns.first(where: { $0.id == tableColumn.identifier.rawValue }) else { return nil }
            let cell = (tableView.makeView(withIdentifier: HXCellView.reuseID, owner: nil) as? HXCellView) ?? HXCellView()
            cell.identifier = HXCellView.reuseID
            cell.configure(column.value(display[row]))
            return cell
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !syncing else { return }
            let next = tableView.sortDescriptors.first.flatMap { descriptor in descriptor.key.map { TableSort(column: $0, ascending: descriptor.ascending) } }
            if let binding = parent.sort {
                binding.wrappedValue = next
            } else {
                internalSort = next
                apply(parent)
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let tableView else { return }
            let ids = Set(tableView.selectedRowIndexes.compactMap { $0 < display.count ? display[$0].id : nil })
            if ids != parent.selection { parent.selection = ids }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0, row < display.count else { return }
            parent.onOpen?(display[row])
        }

        // MARK: TableCoordinating

        func openSelection() {
            guard let tableView, let row = tableView.selectedRowIndexes.first, row < display.count else { return }
            parent.onOpen?(display[row])
        }

        func contextMenu(forRow row: Int) -> NSMenu? {
            guard let tableView, let provider = parent.menu, row >= 0, row < display.count else { return nil }
            if !tableView.selectedRowIndexes.contains(row) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            let targets = tableView.selectedRowIndexes.compactMap { $0 < display.count ? display[$0] : nil }
            let entries = provider(targets)
            return entries.isEmpty ? nil : MenuEntry.build(entries)
        }

        func copySelection() -> Bool {
            guard let tableView, !tableView.selectedRowIndexes.isEmpty else { return false }
            let lines = tableView.selectedRowIndexes.compactMap { index -> String? in
                guard index < display.count else { return nil }
                return parent.columns.map { HXCellView.plainText($0.value(display[index])) }.joined(separator: "\t")
            }
            Clipboard.copy(lines.joined(separator: "\n"))
            return true
        }
    }
}

protocol TableCoordinating: AnyObject {
    func openSelection()
    func contextMenu(forRow row: Int) -> NSMenu?
    func copySelection() -> Bool
}

final class HXTableView: NSTableView {
    weak var coordinator: (any TableCoordinating)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return coordinator?.contextMenu(forRow: row(at: point))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            coordinator?.openSelection()
        } else {
            super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) {
        if coordinator?.copySelection() != true { NSSound.beep() }
    }
}

final class HXCellView: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("hx.cell")
    private static let textFont = NSFont.systemFont(ofSize: 12)
    private static let monoFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private static let digitFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let icon = NSImageView()
    private let track = NSView()
    private let fill = NSView()
    private var baseColor: NSColor = .labelColor
    private var leading: Leading = .none
    private var fraction: Double = 0

    private enum Leading { case none, dot, icon, meter }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        label.drawsBackground = false
        label.isBordered = false
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        track.wantsLayer = true
        track.layer?.cornerRadius = 2.5
        fill.wantsLayer = true
        fill.layer?.cornerRadius = 2.5
        icon.imageScaling = .scaleProportionallyDown
        for view in [track, fill, dot, icon, label] { addSubview(view) }
        textField = label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func plainText(_ value: CellValue) -> String {
        switch value {
        case .text(let text), .secondary(let text), .mono(let text), .number(let text): text
        case .status(let text, _): text
        case .symbol(_, let text, _): text
        case .meter(_, let text): text
        }
    }

    func configure(_ value: CellValue) {
        leading = .none
        label.alignment = .left
        label.font = Self.textFont
        baseColor = .labelColor
        var tint: NSColor = .secondaryLabelColor
        switch value {
        case .text(let text):
            label.stringValue = text
            if text == "-" || text.isEmpty { baseColor = .tertiaryLabelColor }
        case .secondary(let text):
            label.stringValue = text
            baseColor = .secondaryLabelColor
        case .mono(let text):
            label.stringValue = text
            label.font = Self.monoFont
        case .number(let text):
            label.stringValue = text
            label.font = Self.digitFont
            label.alignment = .right
        case .status(let text, let tone):
            label.stringValue = text
            leading = .dot
            tint = Palette.ns(tone)
            baseColor = tone == .neutral ? .secondaryLabelColor : .labelColor
        case .symbol(let name, let text, let tone):
            label.stringValue = text
            leading = .icon
            tint = tone.map { Palette.ns($0) } ?? .secondaryLabelColor
            icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        case .meter(let value, let text):
            label.stringValue = text
            label.font = Self.digitFont
            label.alignment = .right
            leading = .meter
            fraction = max(0, min(1, value))
            tint = fraction > 0.9 ? Palette.errorNS : (fraction > 0.75 ? Palette.warningNS : Palette.infoNS)
        }
        dot.isHidden = leading != .dot
        icon.isHidden = leading != .icon
        track.isHidden = leading != .meter
        fill.isHidden = leading != .meter
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = tint.cgColor
            fill.layer?.backgroundColor = tint.cgColor
            track.layer?.backgroundColor = Palette.strokeNS.cgColor
        }
        icon.contentTintColor = tint
        toolTip = label.stringValue.count > 18 ? label.stringValue : nil
        applyTextColor()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTextColor() }
    }

    private func applyTextColor() {
        label.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : baseColor
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let textHeight = ceil(label.intrinsicContentSize.height)
        let y = floor((height - textHeight) / 2)
        var x: CGFloat = 0
        switch leading {
        case .none:
            break
        case .dot:
            dot.frame = NSRect(x: 1, y: floor((height - 7) / 2), width: 7, height: 7)
            x = 14
        case .icon:
            icon.frame = NSRect(x: 0, y: floor((height - 14) / 2), width: 14, height: 14)
            x = 20
        case .meter:
            let labelWidth = min(64, max(34, bounds.width * 0.45))
            let barWidth = max(0, bounds.width - labelWidth - 8)
            track.frame = NSRect(x: 0, y: floor((height - 5) / 2), width: barWidth, height: 5)
            fill.frame = NSRect(x: 0, y: track.frame.minY, width: barWidth * fraction, height: 5)
            x = barWidth + 8
        }
        label.frame = NSRect(x: x, y: y, width: max(0, bounds.width - x), height: textHeight)
    }
}
