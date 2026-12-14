import AppKit
import HexoKit
import SwiftUI

/// A plain snapshot of one forward. PortForward is not observable, so the page re-reads it every two seconds.
private struct ForwardRow: Identifiable, Equatable {
    let id: UUID
    let running: Bool
    let localPort: Int
    let remotePort: Int
    let target: String
    let namespace: String
    let cluster: String
    let lastLine: String
    let outputCount: Int
}

struct PortForwardsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var rows: [ForwardRow] = []
    @ViewState private var total = 0
    @ViewState private var revision = 0
    @ViewState private var filter = ""
    @ViewState private var selection: Set<UUID> = []
    @ViewState private var creating = false
    @ViewState private var stopTarget: [ForwardRow]?
    @ViewState private var buffer = LogBuffer(limit: 400)
    @ViewState private var bufferVersion = 0
    @ViewState private var shownOutput: [String] = []
    @ViewState private var shownID: UUID?

    private var connected: Bool { state.session?.state.isConnected == true }

    private var selectedRow: ForwardRow? {
        guard selection.count == 1 else { return nil }
        return rows.first { $0.id == selection.first }
    }

    var body: some View {
        Page("Port Forwards", subtitle: subtitle, symbol: "arrow.left.arrow.right") {
            SearchField(prompt: "Filter", text: $filter, width: 180)
            Button("New Port Forward…") { creating = true }
                .buttonStyle(.borderedProminent)
                .disabled(!connected)
                .help(connected ? "Choose a service or workload to forward" : "Connect to a cluster first")
        } content: {
            VStack(spacing: 0) {
                if !KubeCLI.kubectlAvailable {
                    ToolMissingBanner(tool: "kubectl", install: "brew install kubectl").padding(Metrics.pagePadding)
                    Hairline()
                }
                if total == 0 {
                    EmptyState(symbol: "arrow.left.arrow.right", title: "No active port forwards", message: connected ? "Forward a service, pod, deployment or stateful set to localhost. Forwards keep running until you stop them or quit the app." : "Connect to a cluster, then forward a service or workload to localhost.") {
                        if connected {
                            Button("New Port Forward…") { creating = true }
                        } else {
                            Button("Show Clusters") { state.navigation = .clusters }
                        }
                    }
                } else if rows.isEmpty {
                    EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No forward matches “\(filter)”.") {
                        Button("Clear Filter") { filter = "" }
                    }
                } else {
                    DataTable(
                        rows: rows,
                        revision: revision,
                        columns: columns,
                        selection: $selection,
                        autosaveName: "forwards",
                        onOpen: { row in open(row) },
                        menu: { targets in menu(targets) }
                    )
                    .background(theme.surface)
                    if let row = selectedRow {
                        Hairline()
                        outputPane(row).frame(height: 230)
                    } else if selection.count > 1 {
                        Hairline()
                        HStack(spacing: 10) {
                            Text("\(selection.count) selected").font(.system(size: 12, weight: .medium))
                            Spacer()
                            Button("Stop…", role: .destructive) { stopTarget = rows.filter { selection.contains($0.id) } }
                            Button("Clear") { selection = [] }
                        }
                        .controlSize(.small)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(theme.surface)
                    }
                }
            }
        }
        .onAppear {
            refresh()
            consumeRequest()
        }
        .onChange(of: state.requestNewPortForward) { consumeRequest() }
        .onChange(of: state.portForwards.map(\.id)) { refresh() }
        .onChange(of: filter) { refresh() }
        .onChange(of: selection) { refresh() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                refresh()
            }
        }
        .sheet(isPresented: $creating) {
            if let session = state.session { NewPortForwardSheet(session: session) }
        }
        .confirm($stopTarget, title: { $0.count == 1 ? "Stop forwarding localhost:\($0[0].localPort)?" : "Stop \($0.count) port forwards?" }, message: { $0.count == 1 ? "Connections to \($0[0].target) through localhost:\($0[0].localPort) are closed." : "Open connections through these local ports are closed." }, confirmTitle: "Stop") { targets in
            stop(targets)
        }
    }

    private var subtitle: String {
        let running = state.portForwards.filter(\.isRunning).count
        if total == 0 { return "kubectl port-forward to localhost" }
        return rows.count == total ? "\(running) running of \(total)" : "\(rows.count) of \(total) shown · \(running) running"
    }

    private var columns: [TableColumn<ForwardRow>] {
        [
            .status("Status", width: 100) { $0.running ? ("Running", .ok) : ("Stopped", .error) },
            TableColumn("Local", width: 130, compare: { $0.localPort < $1.localPort }) { .mono("localhost:\($0.localPort)") },
            .text("Target", width: 240, mono: true) { $0.target },
            .number("Port", width: 60) { Double($0.remotePort) },
            .text("Namespace", width: 140, secondary: true) { $0.namespace },
            .text("Cluster", width: 150, secondary: true) { $0.cluster },
            .text("Last output", width: 360, secondary: true) { $0.lastLine },
        ]
    }

    private func outputPane(_ row: ForwardRow) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                StatusBadge(text: row.running ? "Running" : "Stopped", tone: row.running ? .ok : .error)
                Text(verbatim: "localhost:\(row.localPort) → \(row.target):\(row.remotePort)")
                    .font(.hxMonoSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Open in Browser") { open(row) }.disabled(!row.running)
                Button("Copy URL") { state.copy("http://localhost:\(row.localPort)", message: "Copied http://localhost:\(row.localPort)") }
                if row.running {
                    Button("Stop…", role: .destructive) { stopTarget = [row] }
                } else {
                    Button("Remove") { stop([row]) }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(theme.surface)
            Hairline()
            if shownOutput.isEmpty {
                Text("kubectl has not printed anything yet.")
                    .font(.hxCaption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.code)
            } else {
                LogView(buffer: buffer, version: bufferVersion, follow: true, wrap: true)
                    .background(theme.code)
            }
        }
    }

    private func menu(_ targets: [ForwardRow]) -> [MenuEntry] {
        guard let row = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Copy URLs", symbol: "doc.on.doc") { state.copy(targets.map { "http://localhost:\($0.localPort)" }.joined(separator: "\n")) },
                .divider,
                .item("Stop \(targets.count) Forwards…", symbol: "stop.circle", destructive: true) { stopTarget = targets },
            ]
        }
        return [
            .item("Open in Browser", symbol: "safari", disabled: !row.running) { open(row) },
            .item("Copy URL", symbol: "doc.on.doc") { state.copy("http://localhost:\(row.localPort)") },
            .item("Copy kubectl Command") {
                state.copy("kubectl port-forward -n \(row.namespace) \(row.target) \(row.localPort):\(row.remotePort)")
            },
            .divider,
            row.running
                ? .item("Stop…", symbol: "stop.circle", destructive: true) { stopTarget = [row] }
                : .item("Remove", symbol: "xmark.circle") { stop([row]) },
        ]
    }

    private func open(_ row: ForwardRow) {
        if let url = URL(string: "http://localhost:\(row.localPort)") { NSWorkspace.shared.open(url) }
    }

    private func stop(_ targets: [ForwardRow]) {
        let ids = Set(targets.map(\.id))
        for forward in state.portForwards where ids.contains(forward.id) {
            state.stopPortForward(forward)
        }
        selection.subtract(ids)
        refresh()
    }

    /// Re-reads process state and output. Publishes only when something visible changed.
    private func refresh() {
        let forwards = state.portForwards
        let needle = filter.trimmingCharacters(in: .whitespaces)
        var next: [ForwardRow] = []
        var selectedOutput: [String] = []
        let selectedID = selection.count == 1 ? selection.first : nil
        for forward in forwards {
            let output = forward.output
            let row = ForwardRow(id: forward.id, running: forward.isRunning, localPort: forward.localPort, remotePort: forward.remotePort, target: forward.target, namespace: forward.namespace, cluster: forward.profileName, lastLine: output.last ?? "", outputCount: output.count)
            if forward.id == selectedID { selectedOutput = output }
            if needle.isEmpty || "\(row.localPort) \(row.target) \(row.namespace) \(row.cluster) \(row.running ? "running" : "stopped")".localizedCaseInsensitiveContains(needle) {
                next.append(row)
            }
        }
        if total != forwards.count { total = forwards.count }
        if next != rows {
            rows = next
            revision &+= 1
        }
        let live = Set(forwards.map(\.id))
        if !selection.isSubset(of: live) { selection.formIntersection(live) }
        if selectedID != shownID || selectedOutput != shownOutput {
            shownID = selectedID
            shownOutput = selectedOutput
            buffer.clear()
            buffer.append(selectedOutput)
            bufferVersion &+= 1
        }
    }

    private func consumeRequest() {
        guard state.requestNewPortForward else { return }
        state.requestNewPortForward = false
        if connected { creating = true }
    }
}

private enum ForwardPorts {
    /// Ports a service or workload exposes, with their names.
    static func exposed(_ object: KubeObject) -> [(port: Int, name: String)] {
        if object.kind == "Service" {
            return (object.spec["ports"]?.array ?? []).compactMap { port in port["port"]?.int.map { ($0, port["name"]?.string ?? "") } }
        }
        let containers = object.spec["containers"]?.array ?? object.spec.path("template", "spec", "containers")?.array ?? []
        return containers.flatMap { container in
            (container["ports"]?.array ?? []).compactMap { port in port["containerPort"]?.int.map { ($0, port["name"]?.string ?? container["name"]?.string ?? "") } }
        }
    }

    static func isFree(_ port: Int) -> Bool {
        guard (1...65_535).contains(port) else { return false }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func suggestLocal(for port: Int) -> Int {
        var candidate = port < 1024 ? port + 8000 : port
        while !isFree(candidate), candidate < 65_000 { candidate += 1 }
        return candidate
    }
}

/// Pick a namespace, a service or workload and the ports, then start kubectl port-forward.
struct NewPortForwardSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var namespace: String
    @ViewState private var kindIndex = 0
    @ViewState private var objects: [KubeObject] = []
    @ViewState private var revision = 0
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var loading = false
    @ViewState private var error: String?
    @ViewState private var remotePort = 80
    @ViewState private var localPort = 8080
    @ViewState private var localFree = true
    @ViewState private var openBrowser = true

    private static let kinds: [(ResourceKind, String)] = [(.service, "Services"), (.pod, "Pods"), (.deployment, "Deployments"), (.statefulSet, "StatefulSets")]

    init(session: ClusterSession) {
        self.session = session
        _namespace = ViewState(initialValue: session.namespace ?? session.profile.namespace)
    }

    private var kind: ResourceKind { Self.kinds[kindIndex].0 }
    private var chosen: KubeObject? { selection.first.flatMap { id in objects.first { $0.id == id } } }

    private var visible: [KubeObject] {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        return needle.isEmpty ? objects : objects.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    private var ready: Bool {
        chosen != nil && localFree && (1...65_535).contains(remotePort) && KubeCLI.kubectlAvailable
    }

    var body: some View {
        SheetScaffold("New port forward", subtitle: "Forward a service or workload in \(session.profile.displayName) to localhost.", primaryTitle: "Start Forwarding", primaryDisabled: !ready, width: 680, height: 600, onPrimary: start) {
            VStack(spacing: 0) {
                if !KubeCLI.kubectlAvailable {
                    ToolMissingBanner(tool: "kubectl", install: "brew install kubectl").padding(12)
                    Hairline()
                }
                HStack(spacing: 8) {
                    Picker("", selection: $namespace) {
                        ForEach(namespaceChoices, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    .help("Namespace")
                    Picker("", selection: $kindIndex) {
                        ForEach(Array(Self.kinds.enumerated()), id: \.offset) { index, item in Text(item.1).tag(index) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Spacer(minLength: 0)
                    SearchField(prompt: "Filter", text: $filter, width: 150)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                Hairline()
                table.background(theme.surface)
                Hairline()
                portForm
            }
        }
        .task(id: "\(namespace)|\(kindIndex)") { await load() }
        .onChange(of: selection) {
            if let first = chosen.map(ForwardPorts.exposed)?.first?.port { choose(first) }
        }
        .onChange(of: localPort) { localFree = ForwardPorts.isFree(localPort) }
        .onChange(of: filter) { revision &+= 1 }
    }

    private var namespaceChoices: [String] {
        session.namespaces.contains(namespace) ? session.namespaces : [namespace] + session.namespaces
    }

    @ViewBuilder
    private var table: some View {
        let rows = visible
        if let error {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not list \(Self.kinds[kindIndex].1.lowercased())", message: error) {
                Button("Retry") { Task { await load() } }
            }
        } else if loading, objects.isEmpty {
            LoadingView()
        } else if objects.isEmpty {
            EmptyState(symbol: kind.symbol, title: "No \(Self.kinds[kindIndex].1.lowercased()) in \(namespace)", message: "Pick another namespace or kind.")
        } else if rows.isEmpty {
            EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "Nothing matches “\(filter)”.") {
                Button("Clear Filter") { filter = "" }
            }
        } else {
            DataTable(
                rows: rows,
                revision: revision,
                columns: [
                    TableColumn("Name", width: 330, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .symbol(kind.symbol, $0.name, nil) },
                    .text("Ports", width: 240, mono: true) { object in
                        ForwardPorts.exposed(object).map { $0.name.isEmpty ? "\($0.port)" : "\($0.port) \($0.name)" }.joined(separator: ", ")
                    },
                ],
                selection: $selection,
                defaultSort: TableSort(column: "Name"),
                allowsMultipleSelection: false,
                onOpen: { object in
                    selection = [object.id]
                    if ready { start() }
                }
            )
        }
    }

    private var portForm: some View {
        let ports = chosen.map(ForwardPorts.exposed) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                FormField("Local port") {
                    TextField("8080", value: $localPort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 110)
                }
                .frame(width: 110)
                FormField(kind == .service ? "Service port" : "Container port") {
                    HStack(spacing: 6) {
                        TextField("80", value: $remotePort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 110)
                        Menu(ports.isEmpty ? "No exposed ports" : "Exposed ports") {
                            ForEach(Array(ports.enumerated()), id: \.offset) { _, item in
                                Button(item.name.isEmpty ? "\(item.port)" : "\(item.port) · \(item.name)") { choose(item.port) }
                            }
                        }
                        .fixedSize()
                        .disabled(ports.isEmpty)
                    }
                }
            }
            HStack(spacing: 14) {
                if let chosen {
                    StatusBadge(text: localFree ? "localhost:\(localPort) is free" : "localhost:\(localPort) is in use, pick another local port", tone: localFree ? .ok : .warning)
                    Text("\(chosen.kind.lowercased())/\(chosen.name)").font(.hxMonoSmall).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                } else {
                    Text("Select what to forward in the list above.").font(.hxCaption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Toggle("Open in the browser", isOn: $openBrowser).font(.hxBody)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func choose(_ port: Int) {
        remotePort = port
        localPort = ForwardPorts.suggestLocal(for: port)
        localFree = ForwardPorts.isFree(localPort)
    }

    private func load() async {
        let target = kind
        let scope = namespace
        let client = session.client
        loading = true
        error = nil
        selection = []
        objects = []
        revision &+= 1
        do {
            let items = try await client.list(target, namespace: scope).items
            guard !Task.isCancelled else { return }
            objects = items
            revision &+= 1
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func start() {
        guard let chosen else { return }
        let local = localPort
        let forward = state.startPortForward(namespace: chosen.namespace ?? namespace, target: "\(chosen.kind.lowercased())/\(chosen.name)", localPort: local, remotePort: remotePort)
        if openBrowser, let forward, let url = URL(string: "http://localhost:\(local)") {
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                // kubectl exits within that time when the forward could not be set up.
                if forward.isRunning { NSWorkspace.shared.open(url) }
            }
        }
        dismiss()
    }
}
