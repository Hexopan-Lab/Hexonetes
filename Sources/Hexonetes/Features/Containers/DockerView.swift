import AppKit
import HexoKit
import SwiftUI

struct DockerView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var store = DKStore()
    @ViewState private var nav = DKNavigation()
    @ViewState private var console = CTConsole()
    @ViewState private var customPath = ""
    @ViewState private var askingSocket = false
    @ViewState private var debugApplied = false

    var body: some View {
        Page("Docker", subtitle: subtitle, symbol: "shippingbox.fill") {
            statusBadge
            CTHostPicker(host: Binding(get: { store.remoteHost }, set: { host in Task { await store.connectRemote(host) } }))
            if store.remoteHost == nil {
                endpointMenu
            } else {
                TextField("/var/run/docker.sock", text: Binding(get: { store.remoteSocket }, set: { store.remoteSocket = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .font(.hxMonoSmall)
                    .frame(width: 180)
                    .onSubmit { Task { await store.connectRemote(store.remoteHost) } }
                    .help("Remote Docker socket. Rootless engines use /run/user/1000/docker.sock. Press Return to reconnect.")
            }
            CTConsoleButton(console: console)
            IconButton("arrow.clockwise", help: "Refresh") { reload() }
        } content: {
            VStack(spacing: 0) {
                switch store.phase {
                case .connecting(let name):
                    LoadingView(text: "Connecting to \(name)…")
                case .connected:
                    connected
                case .idle, .failed:
                    disconnected
                }
                if console.shown { CTConsoleDrawer(console: console) }
            }
        }
        .task { await store.start() }
        .onDisappear { store.shutdown() }
        .onChange(of: store.revision) { applyDebugSelection() }
        .sheet(isPresented: $askingSocket) {
            SheetScaffold("Connect to a socket", subtitle: "Any Docker-compatible API socket works, including Podman and remote sockets you forward yourself.", primaryTitle: "Connect", primaryDisabled: customPath.trimmingCharacters(in: .whitespaces).isEmpty, width: 460, onPrimary: {
                askingSocket = false
                Task { await store.connectCustom(path: customPath) }
            }) {
                FormField("Socket path") {
                    TextField("~/.docker/run/docker.sock", text: $customPath).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                .padding(18)
            }
        }
    }

    private var subtitle: String {
        switch store.phase {
        case .connecting: return "Connecting…"
        case .connected:
            var parts: [String] = []
            if let host = store.remoteHost { parts.append("\(host.name) over SSH") }
            parts.append(store.versionText)
            if let disk = store.disk {
                parts.append("\(Quantity.formatBytes(disk.total)) on disk, \(Quantity.formatBytes(disk.reclaimable)) reclaimable")
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        case .idle, .failed: return "Not connected"
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch store.phase {
        case .connected: StatusBadge(text: "\(store.runningCount) running", tone: .ok).help("Connected to \(store.endpoint?.path ?? "")")
        case .connecting: ProgressView().controlSize(.small)
        case .failed: StatusBadge(text: "Unreachable", tone: .error)
        case .idle: StatusBadge(text: "No engine", tone: .neutral)
        }
    }

    private var endpointMenu: some View {
        Menu {
            ForEach(store.endpoints) { endpoint in
                Button {
                    Task { await store.connect(endpoint) }
                } label: {
                    if endpoint == store.endpoint { Label(endpoint.name, systemImage: "checkmark") } else { Text(endpoint.name) }
                }
            }
            if !store.endpoints.isEmpty { Divider() }
            Button("Rescan sockets") { Task { await store.rescan() } }
            Button("Custom socket…") { askingSocket = true }
        } label: {
            Text(store.endpoint?.name ?? "No engine")
        }
        .fixedSize()
        .help(store.endpoint?.path ?? "Choose a Docker engine")
    }

    private var tabItems: [(DKNavigation.Tab, String)] {
        [
            (.containers, "Containers \(store.containers.count)"),
            (.compose, "Compose \(store.projects.count)"),
            (.images, "Images \(store.images.count)"),
            (.volumes, "Volumes \(store.volumes.count)"),
            (.networks, "Networks \(store.networks.count)"),
            (.system, "System"),
        ]
    }

    @ViewBuilder
    private var connected: some View {
        @Bindable var nav = nav
        TabBar(items: tabItems, selection: $nav.tab)
        Hairline()
        if let client = store.client {
            Group {
                switch nav.tab {
                case .containers: DKContainersSection(store: store, client: client, nav: nav, console: console)
                case .compose: DKComposeSection(store: store, client: client, nav: nav, console: console)
                case .images: DKImagesSection(store: store, client: client, console: console)
                case .volumes: DKVolumesSection(store: store, client: client)
                case .networks: DKNetworksSection(store: store, client: client)
                case .system: DKSystemSection(store: store, client: client)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var disconnected: some View {
        let message: String
        if case .failed(let text) = store.phase {
            message = text
        } else if store.remoteHost != nil {
            message = "Choose a host to open an SSH tunnel to its Docker socket."
        } else {
            message = "No Docker socket was found. Start Docker Desktop, OrbStack, Colima, Rancher Desktop or Podman, or connect to a socket path."
        }
        return EmptyState(symbol: "shippingbox", title: "No Docker engine connected", message: message) {
            TextField("/path/to/docker.sock", text: $customPath)
                .textFieldStyle(.roundedBorder)
                .font(.hxMono)
                .frame(width: 260)
                .onSubmit { Task { await store.connectCustom(path: customPath) } }
            Button("Connect") { Task { await store.connectCustom(path: customPath) } }
                .disabled(customPath.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Rescan") { reload() }
        }
    }

    private func reload() {
        Task {
            if store.isConnected {
                await store.refresh()
                await store.loadDiskUsage()
            } else if let host = store.remoteHost {
                await store.connectRemote(host)
            } else if let endpoint = store.endpoint {
                await store.connect(endpoint)
            } else {
                await store.rescan()
            }
        }
    }

    private func applyDebugSelection() {
        guard !debugApplied, !store.containers.isEmpty else { return }
        debugApplied = true
        if let raw = CTDebug.value("HEXONETES_CT_TAB"), let tab = DKNavigation.Tab(rawValue: raw) { nav.tab = tab }
        if let match = CTDebug.value("HEXONETES_CT_SELECT"), let container = store.containers.first(where: { $0.name.contains(match) }) ?? store.containers.first(where: \.isRunning) {
            nav.containerSelection = [container.id]
            if let raw = CTDebug.value("HEXONETES_CT_SIDE"), let tab = CTSideTab(rawValue: raw) { nav.containerTab = tab }
        }
    }
}

// MARK: - Containers

struct DKContainersSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    let nav: DKNavigation
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @AppStorage("docker.showStopped") private var showStopped = true
    @AppStorage("docker.liveStats") private var liveStats = true
    @AppStorage("docker.side.width") private var sideWidth = 540.0

    private var rows: [DockerContainer] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return store.containers.filter { container in
            guard showStopped || container.isRunning || container.isPaused else { return false }
            if needle.isEmpty { return true }
            return container.name.lowercased().contains(needle) || container.image.lowercased().contains(needle) || container.id.hasPrefix(needle)
                || container.state.contains(needle) || (container.composeProject?.lowercased().contains(needle) ?? false) || container.ports.contains(needle)
        }
    }

    private var selected: DockerContainer? {
        guard nav.containerSelection.count == 1, let id = nav.containerSelection.first else { return nil }
        return store.containers.first { $0.id == id }
    }

    var body: some View {
        @Bindable var nav = nav
        let rows = rows
        let selected = selected
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter containers", filter: $filter) {
                    Toggle("Show stopped", isOn: $showStopped).toggleStyle(.checkbox)
                    Toggle("Live stats", isOn: $liveStats).toggleStyle(.checkbox)
                        .help("Sample CPU and memory of running containers every three seconds while this tab is open")
                } trailing: {
                    Text(rows.count == store.containers.count ? ctCount(rows.count, "container") : "\(rows.count) of \(store.containers.count)")
                        .font(.hxCaption)
                        .foregroundStyle(.secondary)
                    Button { runRequest = CTRunRequest(image: "") } label: { Label("Run…", systemImage: "play") }
                }
                if rows.isEmpty {
                    if store.containers.isEmpty {
                        EmptyState(symbol: "shippingbox", title: "No containers", message: "This engine has no containers yet. Run one from an image.") {
                            Button("Run…") { runRequest = CTRunRequest(image: "") }
                        }
                    } else {
                        EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: filter.isEmpty ? "All containers are stopped. Turn on Show stopped to see them." : "Nothing matches “\(filter)”.") {
                            if !filter.isEmpty { Button("Clear Filter") { filter = "" } }
                            if !showStopped { Button("Show Stopped") { showStopped = true } }
                        }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, store.statsRevision, filter, showStopped, liveStats),
                        columns: columns(stats: liveStats ? store.stats : [:]),
                        selection: $nav.containerSelection,
                        defaultSort: TableSort(column: "Name"),
                        autosaveName: "docker.containers",
                        onOpen: { container in nav.open(container, .logs) },
                        menu: { targets in menu(for: targets) }
                    )
                }
                if nav.containerSelection.count > 1 { bulkBar }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                DKContainerPane(
                    client: client,
                    endpointPath: store.endpoint?.path ?? "/var/run/docker.sock",
                    container: selected,
                    tab: $nav.containerTab,
                    onAction: { verb in act([selected], verb) },
                    onRemove: { askRemove([selected]) },
                    onClose: { nav.containerSelection = [] }
                )
                .id(selected.id)
            }
        }
        .task(id: liveStats) {
            guard liveStats else { return }
            while !Task.isCancelled {
                await store.sampleStats()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .ctConfirm($confirmation)
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: "Docker", image: request.image, features: [.gpus, .autoRemove]) { spec in run(spec) }
        }
    }

    private func columns(stats: [String: DockerStats]) -> [TableColumn<DockerContainer>] {
        [
            .text("Name", width: 190) { $0.name },
            .status("State", width: 88) { ($0.state, $0.tone) },
            .text("Image", width: 190, mono: true) { $0.image },
            TableColumn("CPU", width: 104, minWidth: 80, compare: { (stats[$0.id]?.cpuPercent ?? -1) < (stats[$1.id]?.cpuPercent ?? -1) }) { container in
                guard let sample = stats[container.id] else { return .text("-") }
                return .meter(sample.cpuPercent / 100, DKText.percent(sample.cpuPercent))
            },
            TableColumn("Memory", width: 110, minWidth: 80, compare: { (stats[$0.id]?.memoryUsage ?? -1) < (stats[$1.id]?.memoryUsage ?? -1) }) { container in
                guard let sample = stats[container.id] else { return .text("-") }
                return .meter(sample.memoryLimit > 0 ? sample.memoryUsage / sample.memoryLimit : 0, Quantity.formatBytes(sample.memoryUsage))
            },
            .text("Ports", width: 160, mono: true) { $0.ports },
            .text("Status", width: 124, secondary: true) { $0.status },
            .text("Stack", width: 100, secondary: true) { $0.composeProject ?? "" },
            TableColumn("Created", width: 62, compare: { $0.created > $1.created }) { .secondary(KubeDate.age($0.created)) },
        ]
    }

    private var bulkBar: some View {
        let targets = store.containers.filter { nav.containerSelection.contains($0.id) }
        return CTBulkBar(count: targets.count, noun: "containers") {
            Button("Start") { act(targets.filter { !$0.isRunning && !$0.isPaused }, "start") }
            Button("Stop") { act(targets.filter(\.isRunning), "stop") }
            Button("Restart") { act(targets, "restart") }
            Button("Remove…", role: .destructive) { askRemove(targets) }
            Button("Clear") { nav.containerSelection = [] }
        }
    }

    private func menu(for targets: [DockerContainer]) -> [MenuEntry] {
        guard let container = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Start \(targets.count) Containers", symbol: "play") { act(targets.filter { !$0.isRunning && !$0.isPaused }, "start") },
                .item("Stop \(targets.count) Containers", symbol: "stop") { act(targets.filter(\.isRunning), "stop") },
                .item("Restart \(targets.count) Containers", symbol: "arrow.clockwise") { act(targets, "restart") },
                .divider,
                .item("Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                .divider,
                .item("Remove \(targets.count) Containers…", symbol: "trash", destructive: true) { askRemove(targets) },
            ]
        }
        var entries: [MenuEntry] = [
            .item("Details", symbol: "info.circle") { nav.open(container, .overview) },
            .item("Logs", symbol: "text.alignleft") { nav.open(container, .logs) },
            .item("Stats", symbol: "chart.xyaxis.line") { nav.open(container, .stats) },
            .item("Inspect", symbol: "curlybraces") { nav.open(container, .inspect) },
            .item("Exec Command", symbol: "terminal", disabled: !container.isRunning) { nav.open(container, .exec) },
            .item("Shell in Terminal", disabled: !container.isRunning) { state.openInTerminal(DKContainerPane.shellCommand(endpointPath: store.endpoint?.path ?? "/var/run/docker.sock", container: container)) },
            .divider,
        ]
        if container.isRunning {
            entries += [
                .item("Stop", symbol: "stop") { act([container], "stop") },
                .item("Restart", symbol: "arrow.clockwise") { act([container], "restart") },
                .item("Pause", symbol: "pause") { act([container], "pause") },
                .item("Kill", symbol: "xmark.octagon") { askKill(container) },
            ]
        } else if container.isPaused {
            entries.append(.item("Unpause", symbol: "play") { act([container], "unpause") })
        } else {
            entries.append(.item("Start", symbol: "play") { act([container], "start") })
        }
        entries += [
            .divider,
            .submenu("Copy", [
                .item("Name") { state.copy(container.name) },
                .item("ID") { state.copy(container.id) },
                .item("Image") { state.copy(container.image) },
            ]),
            .divider,
            .item("Remove…", symbol: "trash", destructive: true) { askRemove([container]) },
        ]
        return entries
    }

    private func act(_ targets: [DockerContainer], _ verb: String) {
        guard !targets.isEmpty else {
            state.show("Nothing to \(verb) in the selection", tone: .info)
            return
        }
        let client = client
        let store = store
        let title = targets.count == 1 ? "\(DKText.done(verb)) \(targets[0].name)" : "\(DKText.done(verb)) \(targets.count) containers"
        state.perform(title, notify: false) {
            defer { Task { await store.refreshContainers() } }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for target in targets {
                    group.addTask { try await client.containerAction(target.id, action: verb) }
                }
                try await group.waitForAll()
            }
        }
    }

    private func askKill(_ container: DockerContainer) {
        confirmation = CTConfirmation(title: "Kill \(container.name)?", message: "The container receives SIGKILL and has no chance to shut down cleanly.", confirmTitle: "Kill") {
            act([container], "kill")
        }
    }

    private func askRemove(_ targets: [DockerContainer]) {
        guard !targets.isEmpty else { return }
        let running = targets.filter(\.isRunning).count
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove container \(targets[0].name)?" : "Remove \(targets.count) containers?",
            message: (running > 0 ? "\(running == 1 ? "It is" : "\(running) are") still running and will be stopped by force. " : "") + "Anonymous volumes are removed too. This cannot be undone."
        ) {
            let client = client
            let store = store
            state.perform(targets.count == 1 ? "Removed \(targets[0].name)" : "Removed \(targets.count) containers", notify: false) {
                defer { Task { await store.refreshContainers() } }
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for target in targets {
                        group.addTask { try await client.removeContainer(target.id) }
                    }
                    try await group.waitForAll()
                }
            }
            nav.containerSelection = []
        }
    }

    private func run(_ spec: CTRunSpec) {
        let request = DockerRunRequest(
            image: spec.image,
            name: spec.name,
            ports: spec.ports.compactMap { pair in
                let parts = pair.split(separator: ":").map(String.init)
                guard let container = parts.last, !container.isEmpty else { return nil }
                // "80" publishes the port under the same number.
                return (host: parts.count >= 2 ? parts[parts.count - 2] : container, container: container)
            },
            env: spec.env,
            command: spec.command,
            gpus: spec.gpus,
            autoRemove: spec.autoRemove
        )
        let client = client
        let store = store
        state.perform("Started \(spec.image)", notify: false) {
            _ = try await client.run(request)
            await store.refresh()
        }
    }
}

struct DKContainerPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let client: DockerClient
    let endpointPath: String
    let container: DockerContainer
    @Binding var tab: CTSideTab
    let onAction: (String) -> Void
    let onRemove: () -> Void
    let onClose: () -> Void

    static func shellCommand(endpointPath: String, container: DockerContainer) -> String {
        "DOCKER_HOST=\(KubeCLI.shellQuote("unix://\(endpointPath)")) docker exec -it \(container.shortID) sh -c 'command -v bash >/dev/null && exec bash || exec sh'"
    }

    var body: some View {
        VStack(spacing: 0) {
            CTSideHeader(title: container.name, subtitle: container.image, status: (container.state, container.tone), onClose: onClose) {
                if container.isRunning {
                    IconButton("stop.fill", help: "Stop") { onAction("stop") }
                    IconButton("arrow.clockwise", help: "Restart") { onAction("restart") }
                } else if container.isPaused {
                    IconButton("play.fill", help: "Unpause") { onAction("unpause") }
                } else {
                    IconButton("play.fill", help: "Start") { onAction("start") }
                }
            }
            TabBar(items: CTSideTab.items, selection: $tab)
            Hairline()
            switch tab {
            case .overview: overview
            case .logs:
                let client = client
                let id = container.id
                CTLogPane(id: id) {
                    let tty = (try? await client.inspect(container: id))?.path("Config", "Tty")?.bool ?? false
                    return client.logs(id, tty: tty)
                }
            case .stats: DKContainerStatsPane(client: client, container: container)
            case .inspect:
                let client = client
                let id = container.id
                CTInspectPane(id: id) { YAMLCoding.encode(try await client.inspect(container: id)) }
            case .exec:
                let client = client
                let id = container.id
                CTExecPane(target: container.name, enabled: container.isRunning, stream: { client.exec(id, command: $0) }, onTerminal: {
                    state.openInTerminal(Self.shellCommand(endpointPath: endpointPath, container: container))
                })
            }
        }
        .background(theme.canvas)
    }

    private var mounts: [(String, String)] {
        (container.raw["Mounts"]?.array ?? []).map { mount in
            let source = mount["Name"]?.string ?? mount["Source"]?.string ?? ""
            let mode = mount["RW"]?.bool == false ? " (read-only)" : ""
            return (mount["Destination"]?.string ?? "", "\(mount["Type"]?.string ?? "bind"): \(source)\(mode)")
        }
    }

    private var networks: [(String, String)] {
        (container.raw.path("NetworkSettings", "Networks")?.object ?? [:]).sorted { $0.key < $1.key }.map { name, value in
            (name, value["IPAddress"]?.string ?? "")
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(spacing: Metrics.gap) {
                Panel("Container") {
                    VStack(alignment: .leading, spacing: 12) {
                        KeyValueList(pairs: [
                            ("Name", container.name),
                            ("ID", container.id),
                            ("Image", container.image),
                            ("Command", container.command),
                            ("Status", container.status),
                            ("Created", "\(KubeDate.age(container.created)) ago"),
                            ("Ports", container.ports),
                            ("Stack", container.composeProject.map { "\($0) / \(container.labels["com.docker.compose.service"] ?? "")" } ?? ""),
                        ])
                        HStack(spacing: 8) {
                            if container.isRunning {
                                Button("Stop") { onAction("stop") }
                                Button("Restart") { onAction("restart") }
                                Button("Pause") { onAction("pause") }
                            } else if container.isPaused {
                                Button("Unpause") { onAction("unpause") }
                            } else {
                                Button("Start") { onAction("start") }
                            }
                            Spacer()
                            Button("Remove…", role: .destructive, action: onRemove)
                        }
                        .controlSize(.small)
                    }
                }
                if !networks.isEmpty {
                    Panel("Networks") { KeyValueList(pairs: networks, mono: true) }
                }
                if !mounts.isEmpty {
                    Panel("Mounts") { KeyValueList(pairs: mounts, mono: true) }
                }
                Panel("Labels") { LabelChips(labels: container.labels) }
            }
            .padding(Metrics.gap)
        }
    }
}

/// Live CPU, memory and network for one container. Samples every two seconds, only while on screen.
struct DKContainerStatsPane: View {
    let client: DockerClient
    let container: DockerContainer
    @ViewState private var latest: DockerStats?
    @ViewState private var cpu = CTSeries()
    @ViewState private var memory = CTSeries()
    @ViewState private var receive = CTSeries()
    @ViewState private var transmit = CTSeries()
    @ViewState private var previous: (rx: Double, tx: Double, at: Date)?

    var body: some View {
        Group {
            if !container.isRunning {
                EmptyState(symbol: "chart.xyaxis.line", title: "Not running", message: "Stats are sampled only while the container runs.")
            } else if let latest {
                ScrollView {
                    VStack(spacing: Metrics.gap) {
                        HStack(spacing: Metrics.gap) {
                            CTMetricPanel(title: "CPU", value: DKText.percent(latest.cpuPercent), detail: "100% is one core", values: cpu.values, colorIndex: 0)
                            CTMetricPanel(
                                title: "Memory",
                                value: Quantity.formatBytes(latest.memoryUsage),
                                detail: latest.memoryLimit > 0 ? "of \(Quantity.formatBytes(latest.memoryLimit))" : nil,
                                values: memory.values,
                                colorIndex: 3,
                                fraction: latest.memoryLimit > 0 ? latest.memoryUsage / latest.memoryLimit : nil
                            )
                        }
                        HStack(spacing: Metrics.gap) {
                            CTMetricPanel(title: "Network in", value: DKText.rate(receive.values.last ?? 0), detail: "\(Quantity.formatBytes(latest.networkRx)) total", values: receive.values, colorIndex: 1)
                            CTMetricPanel(title: "Network out", value: DKText.rate(transmit.values.last ?? 0), detail: "\(Quantity.formatBytes(latest.networkTx)) total", values: transmit.values, colorIndex: 2)
                        }
                        Text("Sampled every 2 seconds while this tab is open.").font(.hxCaption).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(Metrics.gap)
                }
            } else {
                LoadingView(text: "Sampling…")
            }
        }
        .task(id: container.isRunning) {
            guard container.isRunning else { return }
            while !Task.isCancelled {
                if let sample = try? await client.stats(container.id), !Task.isCancelled {
                    let now = Date()
                    if let previous {
                        let elapsed = max(0.5, now.timeIntervalSince(previous.at))
                        receive.push(max(0, sample.networkRx - previous.rx) / elapsed)
                        transmit.push(max(0, sample.networkTx - previous.tx) / elapsed)
                    }
                    previous = (sample.networkRx, sample.networkTx, now)
                    cpu.push(sample.cpuPercent)
                    memory.push(sample.memoryUsage)
                    latest = sample
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}
