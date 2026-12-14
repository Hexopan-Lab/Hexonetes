import AppKit
import HexoKit
import SwiftUI

// MARK: - Line diff

/// A unified line diff built on a longest-common-subsequence table.
nonisolated enum DetailLineDiff {
    nonisolated enum Kind: Sendable, Equatable {
        case context, added, removed, hunk
    }

    nonisolated struct Line: Sendable, Equatable {
        let kind: Kind
        let text: String
    }

    nonisolated struct Result: Sendable, Equatable {
        var lines: [Line] = []
        var added = 0
        var removed = 0
        /// True when the input was too large for an exact diff and the changed region is shown as one block.
        var simplified = false

        var isEmpty: Bool { added == 0 && removed == 0 }
    }

    /// Cells allowed in the LCS table (about 16 MB of Int32). Larger inputs fall back to a block diff.
    private static let maxCells = 4_000_000

    static func unified(old: String, new: String, context: Int = 3) -> Result {
        let a = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // Trim what both sides share at the ends; edits to a manifest are usually local.
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let midA = Array(a[prefix..<(a.count - suffix)])
        let midB = Array(b[prefix..<(b.count - suffix)])

        var result = Result()
        var operations: [(Kind, String)] = a[..<prefix].map { (.context, $0) }
        if midA.isEmpty || midB.isEmpty || midA.count * midB.count > maxCells {
            result.simplified = !midA.isEmpty && !midB.isEmpty
            operations += midA.map { (.removed, $0) }
            operations += midB.map { (.added, $0) }
        } else {
            operations += lcs(midA, midB)
        }
        operations += a[(a.count - suffix)...].map { (.context, $0) }

        // Keep only changes and the context around them, with a header per hunk.
        var keep = [Bool](repeating: false, count: operations.count)
        for (index, operation) in operations.enumerated() where operation.0 != .context {
            for near in max(0, index - context)...min(operations.count - 1, index + context) { keep[near] = true }
        }
        var oldLine = 1
        var newLine = 1
        var inHunk = false
        for (index, operation) in operations.enumerated() {
            if keep[index] {
                if !inHunk {
                    result.lines.append(Line(kind: .hunk, text: "@@ -\(oldLine) +\(newLine) @@"))
                    inHunk = true
                }
                switch operation.0 {
                case .added:
                    result.added += 1
                    result.lines.append(Line(kind: .added, text: "+ " + operation.1))
                case .removed:
                    result.removed += 1
                    result.lines.append(Line(kind: .removed, text: "- " + operation.1))
                default:
                    result.lines.append(Line(kind: .context, text: "  " + operation.1))
                }
            } else {
                inHunk = false
            }
            if operation.0 != .added { oldLine += 1 }
            if operation.0 != .removed { newLine += 1 }
        }
        return result
    }

    private static func lcs(_ a: [String], _ b: [String]) -> [(Kind, String)] {
        let n = a.count
        let m = b.count
        let width = m + 1
        var table = [Int32](repeating: 0, count: (n + 1) * width)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j] ? table[(i + 1) * width + j + 1] + 1 : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var operations: [(Kind, String)] = []
        operations.reserveCapacity(n + m)
        var i = 0
        var j = 0
        while i < n, j < m {
            if a[i] == b[j] {
                operations.append((.context, a[i]))
                i += 1
                j += 1
            } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                operations.append((.removed, a[i]))
                i += 1
            } else {
                operations.append((.added, b[j]))
                j += 1
            }
        }
        while i < n {
            operations.append((.removed, a[i]))
            i += 1
        }
        while j < m {
            operations.append((.added, b[j]))
            j += 1
        }
        return operations
    }
}

/// A read-only monospaced view of a diff. Added lines use the ok colour, removed lines the error colour.
private struct DetailDiffView: NSViewRepresentable {
    let diff: DetailLineDiff.Result

    final class Coordinator {
        var shown: DetailLineDiff.Result?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.backgroundColor = Palette.codeNS
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: NSViewRepresentableContext<Self>) {
        guard context.coordinator.shown != diff, let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage else { return }
        context.coordinator.shown = diff
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let text = NSMutableAttributedString()
        for line in diff.lines {
            let color: NSColor = switch line.kind {
            case .added: Palette.okNS
            case .removed: Palette.errorNS
            case .hunk: Palette.infoNS
            case .context: .secondaryLabelColor
            }
            text.append(NSAttributedString(string: line.text + "\n", attributes: [.font: font, .foregroundColor: color]))
        }
        storage.setAttributedString(text)
        textView.scroll(.zero)
    }
}

// MARK: - YAML tab

/// Edit the live object as YAML, validate with a server-side dry run, review a diff, then save with PUT.
struct DetailYAMLTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @ViewState private var text = ""
    @ViewState private var original = ""
    @ViewState private var showStatus = false
    @ViewState private var message: Feedback?
    @ViewState private var busy = false
    @ViewState private var review: DetailLineDiff.Result?
    @ViewState private var serverChanged = false
    @ViewState private var loaded = false

    private struct Feedback: Equatable {
        let text: String
        let tone: StatusTone
    }

    private var dirty: Bool { text != original }

    var body: some View {
        VStack(spacing: 0) {
            if let review {
                reviewBar(review)
            } else {
                editBar
            }
            Hairline()
            banners
            if let review {
                if review.isEmpty {
                    EmptyState(symbol: "equal.circle", title: "No changes", message: "The edited YAML matches the live object.") {
                        Button("Back to Editor") { self.review = nil }
                    }
                } else {
                    DetailDiffView(diff: review).background(theme.code)
                }
            } else {
                CodeEditor(text: $text).background(theme.code)
            }
        }
        .onAppear {
            if !loaded {
                load()
                loaded = true
            }
        }
        .onChange(of: object.resourceVersion) {
            if dirty || review != nil {
                serverChanged = true
            } else {
                load()
            }
        }
    }

    private var editBar: some View {
        HStack(spacing: 8) {
            Toggle("Status", isOn: $showStatus)
                .toggleStyle(.checkbox)
                .help("Include the status block")
                .disabled(dirty)
                .onChange(of: showStatus) { load() }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small) }
            Button("Revert") {
                load()
            }
            .disabled(!dirty || busy)
            Button("Dry Run") { validate() }
                .disabled(busy)
                .help("Validate on the server without saving")
            Button("Review Changes") { startReview() }
                .buttonStyle(.borderedProminent)
                .disabled(!dirty || busy)
                .keyboardShortcut("s", modifiers: .command)
                .help("Show a diff against the live object before saving")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    private func reviewBar(_ diff: DetailLineDiff.Result) -> some View {
        HStack(spacing: 8) {
            Button("Back to Editor") { review = nil }
                .keyboardShortcut(.cancelAction)
            Tag("+\(diff.added)", color: theme.ok, mono: true)
            Tag("−\(diff.removed)", color: theme.error, mono: true)
            if diff.simplified {
                Tag("Large change, shown as one block")
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small) }
            Button("Apply") { save() }
                .buttonStyle(.borderedProminent)
                .disabled(busy || diff.isEmpty)
                .keyboardShortcut("s", modifiers: .command)
                .help("Replace the live object with the edited YAML")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    @ViewBuilder
    private var banners: some View {
        if serverChanged || message != nil {
            VStack(spacing: 6) {
                if serverChanged {
                    InlineBanner(tone: .warning, title: "This object changed on the server", message: "Saving your copy may be rejected as a conflict. Reload to start from the latest version.") {
                        Button("Reload") { load() }.controlSize(.small)
                    }
                }
                if let message {
                    InlineBanner(tone: message.tone, title: message.tone == .error ? "Rejected" : "Done", message: message.text) {
                        IconButton("xmark", help: "Dismiss") { self.message = nil }
                    }
                }
            }
            .padding(8)
            Hairline()
        }
    }

    private func liveYAML() -> String {
        let value = showStatus ? object.withoutManagedFields : object.withoutManagedFields.removing(["status"])
        return YAMLCoding.encode(value)
    }

    private func load() {
        text = liveYAML()
        original = text
        review = nil
        serverChanged = false
    }

    private func parsed() throws -> JSONValue {
        let documents = try YAMLCoding.decodeAll(text)
        guard documents.count == 1, let document = documents.first else { throw KubeError.decoding("Expected exactly one YAML document") }
        return document
    }

    private func startReview() {
        do {
            _ = try parsed()
        } catch {
            message = Feedback(text: "The YAML does not parse: \(error.localizedDescription)", tone: .error)
            return
        }
        message = nil
        let old = liveYAML()
        let new = text
        busy = true
        Task {
            let diff = await Task.detached(priority: .userInitiated) { DetailLineDiff.unified(old: old, new: new) }.value
            busy = false
            review = diff
        }
    }

    private func validate() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let body = try parsed().removing(["metadata", "resourceVersion"]).removing(["metadata", "managedFields"])
                _ = try await session.client.apply(body, kind: kind, namespace: object.namespace, dryRun: true)
                message = Feedback(text: "Server-side dry run passed. Nothing was saved.", tone: .ok)
            } catch {
                message = Feedback(text: error.localizedDescription, tone: .error)
            }
        }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let updated = try await session.client.replace(kind, object: try parsed())
                message = Feedback(text: "Saved. Resource version \(updated.resourceVersion ?? "unknown").", tone: .ok)
                state.show("Updated \(object.kind) \(object.name)")
                NotificationManager.shared.post(title: "Updated \(object.kind) \(object.name)", body: "Cluster: \(session.profile.displayName)", category: .operation)
                original = text
                review = nil
                serverChanged = false
            } catch {
                let conflict = (error as? KubeError)?.statusCode == 409
                message = Feedback(text: conflict ? "Conflict: the object was modified after you loaded it. Reload, then reapply your edits." : error.localizedDescription, tone: .error)
            }
        }
    }
}

// MARK: - Events tab

/// Events that involve one object, from a shared feed narrowed with a field selector.
struct DetailEventsTab: View {
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let object: KubeObject
    @ViewState private var selection: Set<String> = []

    private var feed: ResourceFeed {
        var selector = "involvedObject.name=\(object.name),involvedObject.kind=\(object.kind)"
        // Node events carry the node name as their uid, so only narrow by uid for other kinds.
        if object.kind != "Node", let uid = object.uid { selector += ",involvedObject.uid=\(uid)" }
        return session.store.feed(.event, namespace: object.namespace, fieldSelector: selector)
    }

    var body: some View {
        let feed = feed
        let events = feed.items
        VStack(spacing: 0) {
            if case .failed(let message) = feed.phase, events.isEmpty {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not load events", message: message) {
                    Button("Retry") { feed.refresh() }
                }
            } else if !feed.isLoaded {
                LoadingView(text: "Loading events…")
            } else if events.isEmpty {
                EmptyState(symbol: "list.bullet.rectangle", title: "No events", message: "Nothing has been recorded for this \(object.kind.lowercased()). Events expire after about an hour by default.")
            } else {
                DataTable(
                    rows: events,
                    revision: feed.version,
                    columns: Self.columns,
                    selection: $selection,
                    defaultSort: TableSort(column: "Last seen", ascending: true),
                    autosaveName: "detail.events",
                    allowsMultipleSelection: false
                )
                .background(theme.surface)
                if let id = selection.first, let event = feed.object(id: id) {
                    Hairline()
                    detail(EventInfo(event))
                }
            }
        }
        .keepsLive(feed)
    }

    private static let columns: [TableColumn<KubeObject>] = [
        TableColumn("Type", width: 78, compare: { EventInfo($0).type < EventInfo($1).type }) { object in
            let info = EventInfo(object)
            return .status(info.type, info.isWarning ? .warning : .info)
        },
        .text("Reason", width: 104) { EventInfo($0).reason },
        .text("Message", width: 160) { EventInfo($0).message },
        .number("Count", width: 42) { Double(EventInfo($0).count) },
        TableColumn("Last seen", width: 78, compare: { EventInfo($0).lastSeen > EventInfo($1).lastSeen }) { object in
            let seen = EventInfo(object).lastSeen
            return .secondary(seen == .distantPast ? "-" : KubeDate.age(seen))
        },
        .text("Source", width: 110, secondary: true) { EventInfo($0).source },
    ]

    private func detail(_ event: EventInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                StatusBadge(text: event.reason, tone: event.isWarning ? .warning : .info)
                if event.count > 1 { Tag("×\(event.count)", mono: true) }
                Spacer(minLength: 8)
                CopyButton(text: event.message, help: "Copy message")
            }
            ScrollView {
                Text(event.message)
                    .font(.hxBody)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 84)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.canvas)
    }
}
