import AppKit
import HexoKit
import SwiftUI

// MARK: - Page scaffold

/// Every screen is a Page: a fixed header (title, subtitle, actions) above content that fills the rest.
struct Page<Actions: View, Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.pageLeadingInset) private var leadingInset
    let title: String
    var subtitle: String?
    var symbol: String?
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    init(_ title: String, subtitle: String? = nil, symbol: String? = nil, @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.actions = actions()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.hxTitle).lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .layoutPriority(0)
                Spacer(minLength: 12)
                HStack(spacing: 8) { actions }
                    .controlSize(.regular)
                    .layoutPriority(1)
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.leading, leadingInset)
            .frame(height: Metrics.headerHeight)
            .background(WindowDragArea())
            Hairline()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(theme.canvas)
    }
}

extension Page where Actions == EmptyView {
    init(_ title: String, subtitle: String? = nil, symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, symbol: symbol, actions: { EmptyView() }, content: content)
    }
}

private struct PageLeadingInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Extra leading space in page headers, used when the sidebar is hidden so titles clear the window buttons.
    var pageLeadingInset: CGFloat {
        get { self[PageLeadingInsetKey.self] }
        set { self[PageLeadingInsetKey.self] = newValue }
    }
}

/// Lets empty header space drag the window, since the title bar is hidden.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: NSViewRepresentableContext<Self>) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

struct Hairline: View {
    @Environment(\.theme) private var theme
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(theme.stroke)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

// MARK: - Surfaces

private struct CardModifier: ViewModifier {
    @Environment(\.theme) private var theme
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
    }
}

extension View {
    /// A flat surface with a hairline border. The only container style in the app.
    func card(padding: CGFloat = 14) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

/// A card with a title row.
struct Panel<Trailing: View, Content: View>: View {
    let title: String
    var symbol: String?
    var padding: CGFloat = 14
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, symbol: String? = nil, padding: CGFloat = 14, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.padding = padding
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
                Text(title).font(.hxSection)
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            Hairline()
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .card(padding: 0)
    }
}

extension Panel where Trailing == EmptyView {
    init(_ title: String, symbol: String? = nil, padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.init(title, symbol: symbol, padding: padding, trailing: { EmptyView() }, content: content)
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Status

struct StatusDot: View {
    @Environment(\.theme) private var theme
    let tone: StatusTone
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(theme.color(for: tone)).frame(width: size, height: size)
    }
}

struct StatusBadge: View {
    @Environment(\.theme) private var theme
    let text: String
    let tone: StatusTone

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(tone: tone)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(tone == .neutral ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }
}

/// A small quiet label: a count, an environment, a version.
struct Tag: View {
    @Environment(\.theme) private var theme
    let text: String
    var color: Color?
    var mono = false

    init(_ text: String, color: Color? = nil, mono: Bool = false) {
        self.text = text
        self.color = color
        self.mono = mono
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: mono ? .monospaced : .default))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color ?? .secondary)
            .background((color ?? Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct Meter: View {
    @Environment(\.theme) private var theme
    let fraction: Double
    var height: CGFloat = 5
    var color: Color?

    private var resolved: Color {
        if let color { return color }
        if fraction > 0.9 { return theme.error }
        if fraction > 0.75 { return theme.warning }
        return theme.accent
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.stroke)
                Capsule().fill(resolved).frame(width: max(0, min(1, fraction.isFinite ? fraction : 0)) * geometry.size.width)
            }
        }
        .frame(height: height)
    }
}

struct RingMeter: View {
    @Environment(\.theme) private var theme
    let fraction: Double
    var size: CGFloat = 44
    var lineWidth: CGFloat = 5
    var color: Color?

    var body: some View {
        let clamped = max(0, min(1, fraction.isFinite ? fraction : 0))
        let tint = color ?? (clamped > 0.9 ? theme.error : (clamped > 0.75 ? theme.warning : theme.accent))
        ZStack {
            Circle().stroke(theme.stroke, lineWidth: lineWidth)
            Circle().trim(from: 0, to: clamped).stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(Int((clamped * 100).rounded()))").font(.system(size: size * 0.28, weight: .semibold).monospacedDigit())
        }
        .frame(width: size, height: size)
    }
}

struct Sparkline: View {
    let values: [Double]
    var color: Color = .accentColor
    var fill = true

    var body: some View {
        GeometryReader { geometry in
            let points = Self.points(values, in: geometry.size)
            if points.count > 1 {
                ZStack {
                    if fill {
                        Path { path in
                            path.move(to: CGPoint(x: points[0].x, y: geometry.size.height))
                            for point in points { path.addLine(to: point) }
                            path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geometry.size.height))
                            path.closeSubpath()
                        }
                        .fill(color.opacity(0.12))
                    }
                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() { path.addLine(to: point) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let low = min(values.min() ?? 0, 0)
        let high = max(values.max() ?? 1, low + 0.0001)
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            CGPoint(x: CGFloat(index) * step, y: size.height - 1 - CGFloat((value - low) / (high - low)) * (size.height - 2))
        }
    }
}

/// One headline number with context. Used in rows of three to six at the top of dashboards.
struct StatTile: View {
    @Environment(\.theme) private var theme
    let title: String
    let value: String
    var detail: String?
    var symbol: String?
    var tone: StatusTone = .neutral
    var fraction: Double?
    var trend: [Double]?
    /// Overrides the usage colouring of the bar, for fractions where full is good.
    var meterColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 10.5, weight: .medium))
                }
                Text(title).font(.hxCaption)
                Spacer(minLength: 0)
                if tone != .neutral { StatusDot(tone: tone) }
            }
            .foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(value).font(.hxMetric).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if let trend, trend.count > 1 {
                    Sparkline(values: trend, color: theme.accent).frame(width: 64, height: 22)
                }
            }
            if let detail {
                Text(detail).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Meter(fraction: fraction ?? 0, color: meterColor).opacity(fraction == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: 78, maxHeight: 78, alignment: .topLeading)
        .card(padding: 12)
    }
}

// MARK: - Controls

struct SearchField: View {
    @Environment(\.theme) private var theme
    let prompt: String
    @Binding var text: String
    var symbol = "magnifyingglass"
    var width: CGFloat? = 200
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: 24)
        .background(theme.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
    }
}

/// A square, borderless toolbar button.
struct IconButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let help: String
    var tint: Color?
    let action: () -> Void
    @ViewState private var hovering = false

    init(_ symbol: String, help: String, tint: Color? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(tint ?? .primary.opacity(0.8))
                .frame(width: 26, height: 24)
                .background(hovering ? theme.raised : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Underlined tabs for switching panes inside a page or inspector.
struct TabBar<Value: Hashable>: View {
    @Environment(\.theme) private var theme
    let items: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(items, id: \.0) { value, title in
                    let selected = selection == value
                    Button {
                        selection = value
                    } label: {
                        Text(title)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 9)
                            .frame(height: 32)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(selected ? theme.accent : .clear).frame(height: 2)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 32)
    }
}

struct CopyButton: View {
    let text: String
    var help = "Copy"
    @ViewState private var copied = false

    var body: some View {
        IconButton(copied ? "checkmark" : "doc.on.doc", help: help) {
            Clipboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                copied = false
            }
        }
    }
}

// MARK: - Content helpers

struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    init(symbol: String, title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(message)
                .font(.hxBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .textSelection(.enabled)
            HStack(spacing: 8) { actions }.padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

struct LoadingView: View {
    var text = "Loading…"

    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).font(.hxCaption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct KeyValueList: View {
    let pairs: [(String, String)]
    var mono = false

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 5) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                GridRow {
                    Text(pair.0).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                    Text(pair.1.isEmpty ? "-" : pair.1)
                        .font(mono ? .hxMono : .hxBody)
                        .textSelection(.enabled)
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.hxBody)
    }
}

struct InlineBanner<Actions: View>: View {
    @Environment(\.theme) private var theme
    let tone: StatusTone
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    init(tone: StatusTone, title: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.tone = tone
        self.title = title
        self.message = message
        self.actions = actions()
    }

    private var symbol: String {
        switch tone {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .info, .neutral: "info.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(theme.color(for: tone)).font(.system(size: 13))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                if let message, !message.isEmpty {
                    Text(message).font(.hxCaption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(10)
        .background(theme.color(for: tone).opacity(0.08), in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.color(for: tone).opacity(0.25), lineWidth: 1))
    }
}

extension InlineBanner where Actions == EmptyView {
    init(tone: StatusTone, title: String, message: String? = nil) {
        self.init(tone: tone, title: title, message: message) { EmptyView() }
    }
}

struct ToolMissingBanner: View {
    let tool: String
    let install: String

    var body: some View {
        InlineBanner(tone: .warning, title: "\(tool) is not installed", message: "Install it and Hexonetes picks it up automatically:  \(install)") {
            Button("Copy Command") { Clipboard.copy(install) }.controlSize(.small)
        }
    }
}

struct LabelChips: View {
    let labels: [String: String]

    var body: some View {
        if labels.isEmpty {
            Text("none").foregroundStyle(.tertiary).font(.hxBody)
        } else {
            FlowLayout(spacing: 5) {
                ForEach(labels.sorted { $0.key < $1.key }, id: \.key) { key, value in
                    Tag(value.isEmpty ? key : "\(key)=\(value)", mono: true).textSelection(.enabled)
                }
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += min(size.width, width) + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            let width = min(size.width, bounds.width)
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: size.height))
            x += width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Master lists and split panes

/// A selectable source list shown beside a detail pane (projects, registries, hosts).
struct ListPane<Item: Identifiable, Row: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    let items: [Item]
    @Binding var selection: Item.ID?
    var onAdd: (() -> Void)?
    var menu: ((Item) -> [MenuEntry])?
    @ViewBuilder var row: (Item) -> Row

    init(title: String, items: [Item], selection: Binding<Item.ID?>, onAdd: (() -> Void)? = nil, menu: ((Item) -> [MenuEntry])? = nil, @ViewBuilder row: @escaping (Item) -> Row) {
        self.title = title
        self.items = items
        _selection = selection
        self.onAdd = onAdd
        self.menu = menu
        self.row = row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(title)
                Spacer()
                if let onAdd {
                    IconButton("plus", help: "Add", action: onAdd)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 34)
            Hairline()
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(items) { item in
                        let selected = selection == item.id
                        Button {
                            selection = item.id
                        } label: {
                            row(item)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(selected ? theme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let menu { MenuEntryViews(entries: menu(item)) }
                        }
                    }
                }
                .padding(6)
            }
        }
        .background(theme.surface)
    }
}

/// Renders MenuEntry values inside a SwiftUI menu or context menu.
struct MenuEntryViews: View {
    let entries: [MenuEntry]

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            switch entry {
            case .divider:
                Divider()
            case .submenu(let title, let children):
                Menu(title) { MenuEntryViews(entries: children) }
            case .item(let title, let symbol, let destructive, let disabled, let action):
                Button(role: destructive ? .destructive : nil, action: action) {
                    if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
                }
                .disabled(disabled)
            }
        }
    }
}

/// Main content with an optional side pane the user can resize by dragging the divider.
struct ResizableSplit<Main: View, Side: View>: View {
    @Environment(\.theme) private var theme
    @Binding var sideWidth: Double
    let showSide: Bool
    var minSide: Double = 340
    var minMain: Double = 320
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side
    @ViewState private var dragStart: Double?

    init(sideWidth: Binding<Double>, showSide: Bool, minSide: Double = 340, minMain: Double = 320, @ViewBuilder main: () -> Main, @ViewBuilder side: () -> Side) {
        _sideWidth = sideWidth
        self.showSide = showSide
        self.minSide = minSide
        self.minMain = minMain
        self.main = main()
        self.side = side()
    }

    var body: some View {
        GeometryReader { geometry in
            let limit = max(minSide, Double(geometry.size.width) - minMain)
            let width = min(max(sideWidth, minSide), limit)
            HStack(spacing: 0) {
                main.frame(maxWidth: .infinity, maxHeight: .infinity)
                if showSide {
                    Rectangle()
                        .fill(theme.stroke)
                        .frame(width: 1)
                        .overlay {
                            Color.clear
                                .frame(width: 9)
                                .contentShape(Rectangle())
                                .onHover { inside in
                                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                        .onChanged { value in
                                            let start = dragStart ?? width
                                            dragStart = start
                                            sideWidth = min(max(start - Double(value.translation.width), minSide), limit)
                                        }
                                        .onEnded { _ in dragStart = nil }
                                )
                        }
                        .zIndex(1)
                    side.frame(width: width).frame(maxHeight: .infinity)
                }
            }
        }
    }
}

// MARK: - Sheets and forms

/// The frame for every sheet: title, scrolling content, Cancel and one primary button.
struct SheetScaffold<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let title: String
    var subtitle: String?
    var primaryTitle: String?
    var primaryDisabled = false
    var destructive = false
    var busy = false
    var width: CGFloat = 520
    var height: CGFloat?
    var onPrimary: () -> Void = {}
    @ViewBuilder var content: Content

    init(_ title: String, subtitle: String? = nil, primaryTitle: String? = "Save", primaryDisabled: Bool = false, destructive: Bool = false, busy: Bool = false, width: CGFloat = 520, height: CGFloat? = nil, onPrimary: @escaping () -> Void = {}, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.primaryTitle = primaryTitle
        self.primaryDisabled = primaryDisabled
        self.destructive = destructive
        self.busy = busy
        self.width = width
        self.height = height
        self.onPrimary = onPrimary
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.hxTitle)
                if let subtitle {
                    Text(subtitle).font(.hxCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Hairline()
            content
                .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .topLeading)
            Hairline()
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(primaryTitle == nil ? "Close" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if let primaryTitle {
                    Button(primaryTitle, role: destructive ? .destructive : nil, action: onPrimary)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(primaryDisabled || busy)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: width, height: height)
        .background(theme.canvas)
    }
}

/// A labelled control stacked vertically, for sheet forms.
struct FormField<Content: View>: View {
    let label: String
    var help: String?
    @ViewBuilder var content: Content

    init(_ label: String, help: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.help = help
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            content
            if let help {
                Text(help).font(.hxCaption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A destructive confirmation driven by an optional item.
    func confirm<Item>(_ item: Binding<Item?>, title: @escaping (Item) -> String, message: @escaping (Item) -> String = { _ in "This cannot be undone." }, confirmTitle: String = "Delete", action: @escaping (Item) -> Void) -> some View {
        confirmationDialog(
            item.wrappedValue.map(title) ?? "",
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            presenting: item.wrappedValue
        ) { value in
            Button(confirmTitle, role: .destructive) { action(value) }
        } message: { value in
            Text(message(value))
        }
    }
}
