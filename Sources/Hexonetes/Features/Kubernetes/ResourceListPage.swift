import AppKit
import HexoKit
import SwiftUI

/// Filters and sorts a feed off the main thread, so typing in the filter never stalls scrolling.
@Observable
final class ResourceListModel {
    let session: ClusterSession
    let kind: ResourceKind
    let columns: [ResourceColumn]
    var search = ""
    var labelSelector = ""
    private(set) var appliedSelector = ""
    var sort: TableSort?
    private(set) var total = 0
    @ObservationIgnored private let arranged = Derived<[KubeObject]>([])

    var rows: [KubeObject] { arranged.value }
    var revision: Int { arranged.revision }

    init(session: ClusterSession, kind: ResourceKind) {
        self.session = session
        self.kind = kind
        columns = ResourceColumns.columns(for: kind)
        sort = TableSort(column: kind.plural == "events" && columns.contains { $0.id == "Last Seen" } ? "Last Seen" : "Name", ascending: true)
    }

    var feed: ResourceFeed {
        session.store.feed(kind, namespace: session.namespace, labelSelector: appliedSelector.isEmpty ? nil : appliedSelector)
    }

    var showsNamespace: Bool { kind.namespaced && session.namespace == nil }

    func applySelector() {
        appliedSelector = labelSelector.trimmingCharacters(in: .whitespaces)
    }

    /// Re-filters and re-sorts. With immediate false (data churn), big lists refresh at a lower rate.
    func recompute(immediate: Bool = true) {
        let items = Array(feed.snapshot.values)
        let columns = columns
        let search = search
        let sort = sort
        if total != items.count { total = items.count }
        let interval: TimeInterval = immediate ? 0 : (items.count > 2_000 ? 1.0 : (items.count > 400 ? 0.5 : 0.2))
        arranged.update(minInterval: interval) {
            ResourceListModel.arrange(items, columns: columns, search: search, sort: sort)
        }
    }

    nonisolated static func arrange(_ items: [KubeObject], columns: [ResourceColumn], search: String, sort: TableSort?) -> [KubeObject] {
        var items = items
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !needle.isEmpty {
            items = items.filter { object in
                if object.name.lowercased().contains(needle) { return true }
                if object.namespace?.lowercased().contains(needle) == true { return true }
                if columns.contains(where: { $0.value(object).lowercased().contains(needle) }) { return true }
                return object.labels.contains { "\($0.key)=\($0.value)".lowercased().contains(needle) }
            }
        }
        guard let sort else { return items }
        let key: (KubeObject) -> ResourceColumn.SortKey
        switch sort.column {
        case "Name": key = { .text($0.name) }
        case "Namespace": key = { .text($0.namespace ?? "") }
        default:
            guard let column = columns.first(where: { $0.id == sort.column }) else { return items }
            key = column.sortKey
        }
        var keyed = items.map { (key($0), $0) }
        keyed.sort { lhs, rhs in
            if lhs.0 == rhs.0 { return lhs.1.name < rhs.1.name }
            return sort.ascending ? lhs.0 < rhs.0 : rhs.0 < lhs.0
        }
        return keyed.map(\.1)
    }
}

struct ResourceListPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let kind: ResourceKind
    @ViewState private var model: ResourceListModel
    @ViewState private var selection: Set<String> = []
    @ViewState private var showInspector = true
    @ViewState private var inspectorTab: ResourceDetailView.Tab = .overview
    @ViewState private var deleteRequest: DeleteRequest?
    @ViewState private var scaleTarget: KubeObject?
    @ViewState private var forwardTarget: KubeObject?
    @ViewState private var drainTarget: KubeObject?
    @ViewState private var creating = false
    @AppStorage("inspector.width") private var inspectorWidth = 540.0

    struct DeleteRequest {
        let objects: [KubeObject]
    }

    init(session: ClusterSession, kind: ResourceKind) {
        self.session = session
        self.kind = kind
        _model = ViewState(initialValue: ResourceListModel(session: session, kind: kind))
    }

    private var selectedObject: KubeObject? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return model.feed.object(id: id)
    }

    var body: some View {
        @Bindable var model = model
        let feed = model.feed
        Page(kind.pluralTitle, subtitle: subtitle, symbol: kind.symbol) {
            phaseIndicator(feed)
            SearchField(prompt: "Label selector", text: $model.labelSelector, symbol: "tag", width: 150) { model.applySelector() }
                .help("Server-side label selector, e.g. app=web,tier!=cache. Press Return to apply.")
            SearchField(prompt: "Filter", text: $model.search, width: 180)
            IconButton("plus", help: "Create \(kind.kind) from YAML") { creating = true }
            IconButton("arrow.clockwise", help: "Reload") { feed.refresh() }
            IconButton("sidebar.right", help: showInspector ? "Hide details" : "Show details", tint: showInspector ? theme.accent : nil) { showInspector.toggle() }
        } content: {
            ResizableSplit(sideWidth: $inspectorWidth, showSide: showInspector && selectedObject != nil) {
                VStack(spacing: 0) {
                    tableArea(feed)
                    if selection.count > 1 { bulkBar }
                }
                .background(theme.surface)
            } side: {
                if let object = selectedObject {
                    ResourceDetailView(session: session, kind: kind, object: object, tab: $inspectorTab)
                        .id(object.id)
                }
            }
        }
        .keepsLive(feed)
        .onAppear {
            model.recompute()
            consumeReveal()
        }
        .onChange(of: feed.version) { model.recompute(immediate: !feed.isLoaded || model.revision == 0) }
        .onChange(of: ObjectIdentifier(feed)) {
            selection = []
            model.recompute()
        }
        .onChange(of: model.search) { model.recompute() }
        .onChange(of: model.sort) { model.recompute() }
        .onChange(of: state.reveal) { consumeReveal() }
        .confirm($deleteRequest, title: { request in
            request.objects.count == 1 ? "Delete \(kind.kind) \(request.objects[0].name)?" : "Delete \(request.objects.count) \(kind.pluralTitle.lowercased())?"
        }, message: { request in
            request.objects.count == 1 ? "\(request.objects[0].namespace.map { "Namespace \($0). " } ?? "")This cannot be undone." : request.objects.prefix(8).map(\.name).joined(separator: ", ") + (request.objects.count > 8 ? "…" : "")
        }) { request in
            delete(request.objects)
        }
        .sheet(item: $scaleTarget) { object in ScaleSheet(session: session, kind: kind, object: object) }
        .sheet(item: $forwardTarget) { object in PortForwardSheet(object: object) }
        .sheet(item: $drainTarget) { object in DrainSheet(session: session, node: object) }
        .sheet(isPresented: $creating) { CreateResourceView(initialYAML: skeletonYAML) }
    }

    private var subtitle: String {
        let scope = kind.namespaced ? (session.namespace ?? "all namespaces") : "cluster-scoped"
        let count = model.rows.count == model.total ? "\(model.total)" : "\(model.rows.count) of \(model.total)"
        return "\(count) · \(kind.apiVersion) · \(scope)"
    }

    @ViewBuilder
    private func phaseIndicator(_ feed: ResourceFeed) -> some View {
        switch feed.phase {
        case .live: StatusBadge(text: "Live", tone: .ok).help("Watching for changes")
        case .polling: StatusBadge(text: "Polling", tone: .info).help("This kind cannot be watched; refreshing every 10 s")
        case .loading: ProgressView().controlSize(.small)
        case .failed(let message): StatusBadge(text: "Error", tone: .error).help(message)
        case .idle: EmptyView()
        }
    }

    @ViewBuilder
    private func tableArea(_ feed: ResourceFeed) -> some View {
        if case .failed(let message) = feed.phase, model.rows.isEmpty {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not list \(kind.pluralTitle.lowercased())", message: message) {
                Button("Retry") { feed.refresh() }
            }
        } else if !feed.isLoaded {
            LoadingView(text: "Loading \(kind.pluralTitle.lowercased())…")
        } else if model.rows.isEmpty, model.revision > 0 {
            if model.total > 0 {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "Nothing matches “\(model.search)”.") {
                    Button("Clear Filter") { model.search = "" }
                }
            } else {
                EmptyState(symbol: kind.symbol, title: "No \(kind.pluralTitle.lowercased())", message: kind.namespaced ? "Nothing in \(session.namespace ?? "any namespace")\(model.appliedSelector.isEmpty ? "" : " matches \(model.appliedSelector)")." : "This cluster has none.") {
                    Button("Create…") { creating = true }
                }
            }
        } else {
            DataTable(
                rows: model.rows,
                revision: model.revision,
                columns: tableColumns,
                selection: $selection,
                sort: Binding(get: { model.sort }, set: { model.sort = $0 }),
                autosaveName: "resources.\(kind.id)",
                onOpen: { object in
                    selection = [object.id]
                    showInspector = true
                },
                menu: { targets in menu(for: targets) }
            )
        }
    }

    private var tableColumns: [TableColumn<KubeObject>] {
        var result: [TableColumn<KubeObject>] = [
            TableColumn("Name", width: 260, minWidth: 120) { object in
                object.deletionTimestamp != nil ? .symbol("trash", object.name, .warning) : .text(object.name)
            },
        ]
        if model.showsNamespace {
            result.append(TableColumn("Namespace", width: 140) { .secondary($0.namespace ?? "") })
        }
        for column in model.columns {
            let width = CGFloat(column.width ?? 220)
            if let tone = column.tone {
                result.append(TableColumn(column.title, width: width) { .status(column.value($0), tone($0)) })
            } else {
                result.append(TableColumn(column.title, width: width) { .text(column.value($0)) })
            }
        }
        return result
    }

    private var bulkBar: some View {
        let targets = selection.compactMap { model.feed.object(id: $0) }
        return VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 10) {
                Text("\(targets.count) selected").font(.system(size: 12, weight: .medium))
                Spacer()
                if isRestartable {
                    Button("Restart") { restart(targets) }
                }
                Button("Copy Names") { state.copy(targets.map(\.name).joined(separator: "\n")) }
                Button("Delete…", role: .destructive) { deleteRequest = DeleteRequest(objects: targets) }
                Button("Clear") { selection = [] }
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 36)
        }
    }

    private var isRestartable: Bool { ["deployments", "statefulsets", "daemonsets"].contains(kind.plural) && kind.group == "apps" }

    private var skeletonYAML: String {
        var lines = ["apiVersion: \(kind.apiVersion)", "kind: \(kind.kind)", "metadata:", "  name: new-\(kind.kind.lowercased())"]
        if kind.namespaced { lines.append("  namespace: \(session.namespace ?? "default")") }
        lines.append("spec: {}")
        return lines.joined(separator: "\n") + "\n"
    }

    private func consumeReveal() {
        guard let target = state.reveal, target.kindID == kind.id else { return }
        state.reveal = nil
        if model.search.isEmpty == false { model.search = "" }
        selection = [target.objectID]
        if let raw = target.tab, let tab = ResourceDetailView.Tab(rawValue: raw) { inspectorTab = tab }
        showInspector = true
    }

    private func open(_ object: KubeObject, _ tab: ResourceDetailView.Tab) {
        selection = [object.id]
        inspectorTab = tab
        showInspector = true
    }

    private func delete(_ objects: [KubeObject]) {
        let client = session.client
        let kind = kind
        state.perform(objects.count == 1 ? "Deleted \(kind.kind) \(objects[0].name)" : "Deleted \(objects.count) \(kind.pluralTitle.lowercased())") {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for object in objects {
                    group.addTask { try await client.delete(kind, name: object.name, namespace: object.namespace) }
                }
                try await group.waitForAll()
            }
        }
        selection = []
    }

    private func restart(_ objects: [KubeObject]) {
        let client = session.client
        let kind = kind
        state.perform(objects.count == 1 ? "Restarted \(objects[0].name)" : "Restarted \(objects.count) \(kind.pluralTitle.lowercased())") {
            for object in objects {
                try await client.restartRollout(kind, name: object.name, namespace: object.namespace)
            }
        }
    }

    private func menu(for targets: [KubeObject]) -> [MenuEntry] {
        guard let object = targets.first else { return [] }
        if targets.count > 1 {
            var entries: [MenuEntry] = []
            if isRestartable { entries.append(.item("Restart \(targets.count) Rollouts", symbol: "arrow.clockwise") { restart(targets) }) }
            entries.append(.item("Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) })
            entries.append(.divider)
            entries.append(.item("Delete \(targets.count) \(kind.pluralTitle)…", symbol: "trash", destructive: true) { deleteRequest = DeleteRequest(objects: targets) })
            return entries
        }
        let client = session.client
        let cli = session.cli
        let namespace = object.namespace
        var entries: [MenuEntry] = [
            .item("Details", symbol: "info.circle") { open(object, .overview) },
            .item("Edit YAML", symbol: "curlybraces") { open(object, .yaml) },
            .item("Events", symbol: "list.bullet.rectangle") { open(object, .events) },
            .item("Related", symbol: "point.3.connected.trianglepath.dotted") { open(object, .related) },
        ]
        if kind == .pod {
            entries += [
                .divider,
                .item("Logs", symbol: "text.alignleft") { open(object, .logs) },
                .item("Shell", symbol: "terminal") { open(object, .shell) },
                .item("Shell in Terminal") {
                    let container = PodInfo(object).containers.first ?? ""
                    state.openInTerminal(cli.terminalCommand(["exec", "-it", "-n", namespace ?? "default", object.name, "-c", container, "--", "sh", "-c", "command -v bash >/dev/null && exec bash || exec sh"]))
                },
                .item("Port Forward…", symbol: "arrow.left.arrow.right") { forwardTarget = object },
            ]
        }
        if ["deployments", "statefulsets", "replicasets", "daemonsets", "jobs"].contains(kind.plural) {
            entries += [.divider, .item("Logs (all pods)", symbol: "text.alignleft") { open(object, .logs) }]
        }
        if ["deployments", "statefulsets", "replicasets"].contains(kind.plural) {
            entries.append(.item("Port Forward…", symbol: "arrow.left.arrow.right") { forwardTarget = object })
            entries.append(.item("Scale…", symbol: "arrow.up.and.down") { scaleTarget = object })
        }
        if isRestartable {
            entries.append(.item("Restart Rollout", symbol: "arrow.clockwise") { restart([object]) })
        }
        if kind == .deployment {
            let paused = object.spec["paused"]?.bool == true
            entries.append(.item(paused ? "Resume Rollout" : "Pause Rollout", symbol: paused ? "play" : "pause") {
                state.perform(paused ? "Resumed \(object.name)" : "Paused \(object.name)") { try await client.setPaused(object.name, namespace: namespace, paused: !paused) }
            })
        }
        if kind == .service {
            entries += [.divider, .item("Port Forward…", symbol: "arrow.left.arrow.right") { forwardTarget = object }]
        }
        if kind == .cronJob {
            let suspended = object.spec["suspend"]?.bool == true
            entries += [
                .divider,
                .item("Trigger Now", symbol: "play") {
                    state.perform("Triggered \(object.name)") { _ = try await client.triggerCronJob(object.name, namespace: namespace ?? "default") }
                },
                .item(suspended ? "Resume Schedule" : "Suspend Schedule", symbol: suspended ? "play" : "pause") {
                    state.perform(suspended ? "Resumed \(object.name)" : "Suspended \(object.name)") { try await client.setSuspended(.cronJob, name: object.name, namespace: namespace, suspended: !suspended) }
                },
            ]
        }
        if kind == .node {
            let unschedulable = NodeInfo(object).unschedulable
            entries += [
                .divider,
                .item(unschedulable ? "Uncordon" : "Cordon", symbol: unschedulable ? "checkmark.circle" : "nosign") {
                    state.perform(unschedulable ? "Uncordoned \(object.name)" : "Cordoned \(object.name)") { try await client.cordon(object.name, unschedulable: !unschedulable) }
                },
                .item("Drain…", symbol: "arrow.down.to.line") { drainTarget = object },
                .item("Debug Shell in Terminal") {
                    state.openInTerminal(cli.terminalCommand(["debug", "node/\(object.name)", "-it", "--image=busybox:1.36"]))
                },
            ]
        }
        if kind == .namespace {
            entries += [.divider, .item("Switch to Namespace", symbol: "square.dashed") { session.namespace = object.name }]
        }
        entries += [
            .divider,
            .submenu("Copy", [
                .item("Name") { state.copy(object.name) },
                .item("YAML") { state.copy(YAMLCoding.encode(object.withoutManagedFields)) },
                .item("kubectl get") {
                    state.copy(cli.terminalCommand(["get", kind.plural + (kind.group.isEmpty ? "" : ".\(kind.group)"), object.name] + (namespace.map { ["-n", $0] } ?? []) + ["-o", "yaml"]))
                },
            ]),
            .divider,
            .item("Delete…", symbol: "trash", destructive: true) { deleteRequest = DeleteRequest(objects: [object]) },
        ]
        return entries
    }
}
