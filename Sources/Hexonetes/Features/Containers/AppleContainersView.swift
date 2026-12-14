import AppKit
import HexoKit
import SwiftUI

@Observable
final class APStore {
    private(set) var host: SSHHost?
    /// nil while the CLI is being looked up.
    private(set) var installed: Bool?
    private(set) var running: Bool?
    private(set) var containers: [AppleContainer] = []
    private(set) var images: [AppleImage] = []
    private(set) var stats: [String: AppleContainerStats] = [:]
    private(set) var cpu: [String: Double] = [:]
    private(set) var revision = 0
    private(set) var statsRevision = 0
    private(set) var loading = false
    private(set) var failure: String?
    @ObservationIgnored private var previousCPU: [String: (Double, Date)] = [:]
    @ObservationIgnored private var generation = 0

    var client: AppleContainerClient { AppleContainerClient(host: host) }

    func select(host: SSHHost?) async {
        self.host = host
        generation += 1
        containers = []
        images = []
        stats = [:]
        cpu = [:]
        previousCPU = [:]
        running = nil
        failure = nil
        revision &+= 1
        statsRevision &+= 1
        await reload()
    }

    func reload() async {
        let token = generation
        let client = client
        loading = true
        defer { if token == generation { loading = false } }
        if host == nil {
            // The first PATH lookup starts a login shell, so it stays off the main thread.
            let found = await Task.detached { AppleContainerClient.isInstalled }.value
            guard token == generation else { return }
            installed = found
            guard found else { return }
        } else {
            installed = true
        }
        let isRunning = await client.systemRunning()
        guard token == generation else { return }
        running = isRunning
        guard isRunning else {
            if !containers.isEmpty || !images.isEmpty {
                containers = []
                images = []
                revision &+= 1
            }
            return
        }
        do {
            async let containerCall = client.containers()
            async let imageCall = client.images()
            let nextContainers = try await containerCall
            let nextImages = try await imageCall
            guard token == generation else { return }
            if nextContainers != containers || nextImages != images {
                containers = nextContainers
                images = nextImages
                revision &+= 1
            }
            failure = nil
        } catch {
            guard token == generation else { return }
            failure = error.localizedDescription
        }
    }

    /// One stats sample for the running containers. CPU is derived from the change in CPU time between samples.
    func sampleStats() async {
        let token = generation
        guard running == true, containers.contains(where: \.isRunning), let list = try? await client.stats(), token == generation else { return }
        let now = Date()
        var nextStats: [String: AppleContainerStats] = [:]
        for item in list {
            if let previous = previousCPU[item.id] {
                let elapsed = now.timeIntervalSince(previous.1) * 1_000_000
                if elapsed > 0 { cpu[item.id] = max(0, (item.cpuUsec - previous.0) / elapsed * 100) }
            }
            previousCPU[item.id] = (item.cpuUsec, now)
            nextStats[item.id] = item
        }
        stats = nextStats
        statsRevision &+= 1
    }
}

struct AppleContainersView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var store = APStore()
    @ViewState private var console = CTConsole()
    @ViewState private var tab = 0
    @ViewState private var confirmation: CTConfirmation?

    var body: some View {
        Page("Apple Containers", subtitle: subtitle, symbol: "apple.logo") {
            statusBadge
            CTHostPicker(host: Binding(get: { store.host }, set: { host in Task { await store.select(host: host) } }))
            if store.installed == true {
                if store.running == false {
                    Button { startSystem() } label: { Label("Start System", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(console.runner.isRunning)
                } else if store.running == true {
                    Button("Stop System") {
                        confirmation = CTConfirmation(title: "Stop the container system?", message: "Every running container on \(store.host?.name ?? "this Mac") stops.", confirmTitle: "Stop") {
                            let store = store
                            state.perform("Stopped the container system", notify: false) {
                                try await store.client.stopSystem()
                                await store.reload()
                            }
                        }
                    }
                }
            }
            CTConsoleButton(console: console)
            IconButton("arrow.clockwise", help: "Refresh") { Task { await store.reload() } }
        } content: {
            VStack(spacing: 0) {
                content
                if console.shown { CTConsoleDrawer(console: console) }
            }
        }
        .task { await store.reload() }
        .ctConfirm($confirmation)
    }

    private var subtitle: String {
        if let host = store.host { return "\(host.name) over SSH · Apple's container framework on another Mac" }
        return "Linux containers in lightweight virtual machines, on Apple silicon"
    }

    @ViewBuilder
    private var statusBadge: some View {
        if store.installed == false {
            StatusBadge(text: "Not installed", tone: .neutral)
        } else if let running = store.running {
            StatusBadge(text: running ? "System running" : "System stopped", tone: running ? .ok : .warning)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.installed == nil {
            LoadingView(text: "Looking for the container CLI…")
        } else if store.installed == false {
            VStack(spacing: 0) {
                ToolMissingBanner(tool: "Apple container", install: "brew install container")
                    .padding(Metrics.pagePadding)
                EmptyState(symbol: "apple.logo", title: "The container CLI is not on this Mac", message: "Apple's container tool runs each Linux container in its own lightweight VM. Install it, then start the system service here. To manage another Mac, pick it in the host menu; hosts come from Virtual Machines.") {
                    Button("Check Again") { Task { await store.reload() } }
                    Button("Open Project Page") {
                        if let url = URL(string: "https://github.com/apple/container") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        } else if store.running == nil {
            LoadingView(text: "Checking the container system…")
        } else if store.running == false {
            EmptyState(symbol: "power", title: "The container system is stopped", message: "Start it to list and run containers. The first start may download a Linux kernel; progress streams to the console.") {
                Button("Start System") { startSystem() }.buttonStyle(.borderedProminent).disabled(console.runner.isRunning)
            }
        } else {
            TabBar(items: [(0, "Containers \(store.containers.count)"), (1, "Images \(store.images.count)")], selection: $tab)
            Hairline()
            if let failure = store.failure {
                InlineBanner(tone: .error, title: "Could not list containers", message: failure) {
                    Button("Retry") { Task { await store.reload() } }.controlSize(.small)
                }
                .padding(Metrics.gap)
            }
            Group {
                if tab == 0 {
                    APContainersSection(store: store, console: console)
                } else {
                    APImagesSection(store: store, console: console)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func startSystem() {
        let store = store
        console.run("container system start", stream: store.client.startSystem()) {
            Task { await store.reload() }
        }
    }
}

private func apRun(_ spec: CTRunSpec, store: APStore, console: CTConsole) {
    var request = AppleRunRequest(image: spec.image)
    request.name = spec.name
    request.ports = spec.ports
    request.env = spec.env
    request.volumes = spec.volumes
    request.cpus = spec.cpus.trimmingCharacters(in: .whitespaces)
    request.memory = spec.memory.trimmingCharacters(in: .whitespaces)
    request.command = spec.command
    request.rosetta = spec.rosetta
    request.remove = spec.autoRemove
    console.run("container run \(spec.image)", stream: store.client.runContainer(request)) {
        Task { await store.reload() }
    }
}

struct APContainersSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: APStore
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var sideTab: CTSideTab = .overview
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @AppStorage("apple.side.width") private var sideWidth = 520.0

    var body: some View {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.containers : store.containers.filter { $0.id.lowercased().contains(needle) || $0.image.lowercased().contains(needle) || $0.state.contains(needle) }
        let selected = selection.count == 1 ? store.containers.first { $0.id == selection.first } : nil
        let stats = store.stats
        let cpu = store.cpu
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter containers", filter: $filter) { EmptyView() } trailing: {
                    Text("\(store.containers.filter(\.isRunning).count) of \(store.containers.count) running").font(.hxCaption).foregroundStyle(.secondary)
                    Button { runRequest = CTRunRequest(image: "") } label: { Label("Run…", systemImage: "play") }
                    Button("Prune…", role: .destructive) {
                        confirmation = CTConfirmation(title: "Prune stopped containers?", message: "Removes every stopped container. This cannot be undone.", confirmTitle: "Prune") {
                            let store = store
                            state.perform("Pruned stopped containers", notify: false) {
                                _ = try await store.client.prune()
                                await store.reload()
                            }
                        }
                    }
                }
                if rows.isEmpty {
                    EmptyState(symbol: "shippingbox", title: store.containers.isEmpty ? "No containers" : "No matches", message: store.containers.isEmpty ? "Run a container from an image to see it here." : "Nothing matches “\(filter)”.") {
                        if store.containers.isEmpty { Button("Run…") { runRequest = CTRunRequest(image: "") } }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, store.statsRevision, filter),
                        columns: [
                            .text("Name", width: 200) { $0.id },
                            .status("State", width: 96) { ($0.state, $0.tone) },
                            .text("Image", width: 240, mono: true) { $0.image },
                            TableColumn("CPU", width: 118, minWidth: 80, compare: { (cpu[$0.id] ?? -1) < (cpu[$1.id] ?? -1) }) { container in
                                guard container.isRunning, let value = cpu[container.id] else { return .text("-") }
                                return .meter(value / 100, DKText.percent(value))
                            },
                            TableColumn("Memory", width: 124, minWidth: 80, compare: { (stats[$0.id]?.memory ?? -1) < (stats[$1.id]?.memory ?? -1) }) { container in
                                guard container.isRunning, let sample = stats[container.id] else { return .secondary(container.memory > 0 ? "max \(Quantity.formatBytes(container.memory))" : "-") }
                                return .meter(sample.memoryLimit > 0 ? sample.memory / sample.memoryLimit : 0, Quantity.formatBytes(sample.memory))
                            },
                            .text("Address", width: 120, mono: true) { $0.address },
                            .text("Ports", width: 170, mono: true) { $0.ports },
                            .text("Platform", width: 100, secondary: true) { $0.platform },
                            TableColumn("Started", width: 76, compare: { ($0.started ?? .distantPast) > ($1.started ?? .distantPast) }) { .secondary($0.started.map { KubeDate.age($0) } ?? "-") },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Name"),
                        autosaveName: "apple.containers",
                        onOpen: { container in open(container, .logs) },
                        menu: { targets in menu(for: targets) }
                    )
                }
                if selection.count > 1 {
                    let targets = store.containers.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "containers") {
                        Button("Start") { act(targets.filter { !$0.isRunning }, "start") }
                        Button("Stop") { act(targets.filter(\.isRunning), "stop") }
                        Button("Delete…", role: .destructive) { askDelete(targets) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                APContainerPane(store: store, container: selected, tab: $sideTab, shell: shellCommand(selected), onAction: { act([selected], $0) }, onDelete: { askDelete([selected]) }, onClose: { selection = [] })
                    .id(selected.id)
            }
        }
        .task {
            while !Task.isCancelled {
                await store.sampleStats()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .ctConfirm($confirmation)
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: "Apple container", image: request.image, features: [.volumes, .resources, .rosetta, .autoRemove]) { spec in
                apRun(spec, store: store, console: console)
            }
        }
    }

    private func open(_ container: AppleContainer, _ tab: CTSideTab) {
        selection = [container.id]
        sideTab = tab
    }

    private func shellCommand(_ container: AppleContainer) -> String {
        let local = "container exec -it \(KubeCLI.shellQuote(container.id)) sh"
        guard let host = store.host else { return local }
        return (["ssh", "-t"] + SSHClient(host: host).arguments(batch: false) + ["PATH=$PATH:/opt/homebrew/bin:/usr/local/bin " + local]).map(KubeCLI.shellQuote).joined(separator: " ")
    }

    private func menu(for targets: [AppleContainer]) -> [MenuEntry] {
        guard let container = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Start \(targets.count) Containers", symbol: "play") { act(targets.filter { !$0.isRunning }, "start") },
                .item("Stop \(targets.count) Containers", symbol: "stop") { act(targets.filter(\.isRunning), "stop") },
                .divider,
                .item("Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.id).joined(separator: "\n")) },
                .divider,
                .item("Delete \(targets.count) Containers…", symbol: "trash", destructive: true) { askDelete(targets) },
            ]
        }
        var entries: [MenuEntry] = [
            .item("Details", symbol: "info.circle") { open(container, .overview) },
            .item("Logs", symbol: "text.alignleft") { open(container, .logs) },
            .item("Stats", symbol: "chart.xyaxis.line") { open(container, .stats) },
            .item("Inspect", symbol: "curlybraces") { open(container, .inspect) },
            .item("Exec Command", symbol: "terminal", disabled: !container.isRunning) { open(container, .exec) },
            .item("Shell in Terminal", disabled: !container.isRunning) { state.openInTerminal(shellCommand(container)) },
            .divider,
        ]
        if container.isRunning {
            entries += [
                .item("Stop", symbol: "stop") { act([container], "stop") },
                .item("Kill", symbol: "xmark.octagon") {
                    confirmation = CTConfirmation(title: "Kill \(container.id)?", message: "The container is stopped by force.", confirmTitle: "Kill") { act([container], "kill") }
                },
            ]
        } else {
            entries.append(.item("Start", symbol: "play") { act([container], "start") })
        }
        entries += [
            .divider,
            .submenu("Copy", [
                .item("Name") { state.copy(container.id) },
                .item("Image") { state.copy(container.image) },
                .item("Address") { state.copy(container.address) },
            ]),
            .divider,
            .item("Delete…", symbol: "trash", destructive: true) { askDelete([container]) },
        ]
        return entries
    }

    private func act(_ targets: [AppleContainer], _ verb: String) {
        guard !targets.isEmpty else {
            state.show("Nothing to \(verb) in the selection", tone: .info)
            return
        }
        let store = store
        let client = store.client
        state.perform(targets.count == 1 ? "\(DKText.done(verb)) \(targets[0].id)" : "\(DKText.done(verb)) \(targets.count) containers", notify: false) {
            defer { Task { await store.reload() } }
            for target in targets { try await client.action(verb, target.id) }
        }
    }

    private func askDelete(_ targets: [AppleContainer]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Delete container \(targets[0].id)?" : "Delete \(targets.count) containers?",
            message: "Running containers are stopped by force. This cannot be undone.",
            confirmTitle: "Delete"
        ) {
            let store = store
            let client = store.client
            state.perform(targets.count == 1 ? "Deleted \(targets[0].id)" : "Deleted \(targets.count) containers", notify: false) {
                defer { Task { await store.reload() } }
                for target in targets { try await client.delete(target.id) }
            }
            selection = []
        }
    }
}

struct APContainerPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: APStore
    let container: AppleContainer
    @Binding var tab: CTSideTab
    let shell: String
    let onAction: (String) -> Void
    let onDelete: () -> Void
    let onClose: () -> Void
    @ViewState private var cpu = CTSeries()
    @ViewState private var memory = CTSeries()
    @ViewState private var receive = CTSeries()
    @ViewState private var transmit = CTSeries()
    @ViewState private var previous: (rx: Double, tx: Double, at: Date)?

    var body: some View {
        let client = store.client
        let id = container.id
        VStack(spacing: 0) {
            CTSideHeader(title: container.id, subtitle: container.image, status: (container.state, container.tone), onClose: onClose) {
                if container.isRunning {
                    IconButton("stop.fill", help: "Stop") { onAction("stop") }
                } else {
                    IconButton("play.fill", help: "Start") { onAction("start") }
                }
            }
            TabBar(items: CTSideTab.items, selection: $tab)
            Hairline()
            switch tab {
            case .overview: overview
            case .logs: CTLogPane(id: id) { client.logs(id) }
            case .stats: statsView
            case .inspect: CTInspectPane(id: id, language: .plain) { try await client.inspect(id) }
            case .exec:
                CTExecPane(target: id, enabled: container.isRunning, initial: "uname -a && cat /etc/os-release | head -2", stream: { client.exec(id, command: $0) }, onTerminal: {
                    state.openInTerminal(shell)
                })
            }
        }
        .background(theme.canvas)
        .onChange(of: store.statsRevision) { record() }
    }

    private func record() {
        guard let sample = store.stats[container.id] else { return }
        let now = Date()
        if let previous {
            let elapsed = max(0.5, now.timeIntervalSince(previous.at))
            receive.push(max(0, sample.rx - previous.rx) / elapsed)
            transmit.push(max(0, sample.tx - previous.tx) / elapsed)
        }
        previous = (sample.rx, sample.tx, now)
        if let value = store.cpu[container.id] { cpu.push(value) }
        memory.push(sample.memory)
    }

    private var overview: some View {
        ScrollView {
            VStack(spacing: Metrics.gap) {
                Panel("Container") {
                    VStack(alignment: .leading, spacing: 12) {
                        KeyValueList(pairs: [
                            ("Name", container.id),
                            ("Image", container.image),
                            ("Command", container.command),
                            ("Platform", container.platform),
                            ("Address", container.address),
                            ("Ports", container.ports),
                            ("CPUs", container.cpus > 0 ? "\(container.cpus)" : ""),
                            ("Memory", container.memory > 0 ? Quantity.formatBytes(container.memory) : ""),
                            ("Started", container.started.map { "\(KubeDate.age($0)) ago" } ?? ""),
                        ])
                        HStack(spacing: 8) {
                            if container.isRunning {
                                Button("Stop") { onAction("stop") }
                            } else {
                                Button("Start") { onAction("start") }
                            }
                            Spacer()
                            Button("Delete…", role: .destructive, action: onDelete)
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(Metrics.gap)
        }
    }

    @ViewBuilder
    private var statsView: some View {
        if !container.isRunning {
            EmptyState(symbol: "chart.xyaxis.line", title: "Not running", message: "Stats are sampled only while the container runs.")
        } else if let sample = store.stats[container.id] {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    HStack(spacing: Metrics.gap) {
                        CTMetricPanel(title: "CPU", value: store.cpu[container.id].map { DKText.percent($0) } ?? "-", detail: "\(sample.processes) processes", values: cpu.values, colorIndex: 0)
                        CTMetricPanel(title: "Memory", value: Quantity.formatBytes(sample.memory), detail: sample.memoryLimit > 0 ? "of \(Quantity.formatBytes(sample.memoryLimit))" : nil, values: memory.values, colorIndex: 3, fraction: sample.memoryLimit > 0 ? sample.memory / sample.memoryLimit : nil)
                    }
                    HStack(spacing: Metrics.gap) {
                        CTMetricPanel(title: "Network in", value: DKText.rate(receive.values.last ?? 0), detail: "\(Quantity.formatBytes(sample.rx)) total", values: receive.values, colorIndex: 1)
                        CTMetricPanel(title: "Network out", value: DKText.rate(transmit.values.last ?? 0), detail: "\(Quantity.formatBytes(sample.tx)) total", values: transmit.values, colorIndex: 2)
                    }
                    Text("Sampled every 4 seconds while the Containers tab is open.").font(.hxCaption).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Metrics.gap)
            }
        } else {
            LoadingView(text: "Sampling…")
        }
    }
}

struct APImagesSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: APStore
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @ViewState private var pulling = false
    @ViewState private var building = false
    @AppStorage("apple.images.side.width") private var sideWidth = 440.0

    var body: some View {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.images : store.images.filter { $0.reference.lowercased().contains(needle) || $0.digest.contains(needle) }
        let selected = selection.count == 1 ? store.images.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil, minSide: 320) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter images", filter: $filter) { EmptyView() } trailing: {
                    Text(ctCount(rows.count, "image")).font(.hxCaption).foregroundStyle(.secondary)
                    Button { pulling = true } label: { Label("Pull…", systemImage: "arrow.down.circle") }
                    Button { building = true } label: { Label("Build…", systemImage: "hammer") }
                        .disabled(store.host != nil)
                        .help(store.host != nil ? "Builds run on this Mac only" : "Build an image from a folder with a Dockerfile or Containerfile")
                }
                if rows.isEmpty {
                    EmptyState(symbol: "square.stack", title: store.images.isEmpty ? "No images" : "No matches", message: store.images.isEmpty ? "Pull an image, for example docker.io/library/alpine:latest, or build one from a folder." : "No image matches “\(filter)”.") {
                        if store.images.isEmpty { Button("Pull…") { pulling = true } }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, filter),
                        columns: [
                            .text("Reference", width: 360, mono: true) { $0.reference },
                            .text("Platforms", width: 200, secondary: true) { $0.platforms.joined(separator: ", ") },
                            .number("Size", width: 80, format: { Quantity.formatBytes($0) }) { $0.size },
                            TableColumn("Created", width: 80, compare: { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }) { .secondary($0.created.map { KubeDate.age($0) } ?? "-") },
                            .text("Digest", width: 120, mono: true) { String($0.digest.dropFirst(7).prefix(12)) },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Reference"),
                        autosaveName: "apple.images",
                        menu: { targets in
                            guard let image = targets.first else { return [] }
                            if targets.count > 1 {
                                return [
                                    .item("Copy References", symbol: "doc.on.doc") { state.copy(targets.map(\.reference).joined(separator: "\n")) },
                                    .divider,
                                    .item("Delete \(targets.count) Images…", symbol: "trash", destructive: true) { askDelete(targets) },
                                ]
                            }
                            return [
                                .item("Run…", symbol: "play") { runRequest = CTRunRequest(image: image.reference) },
                                .item("Copy Reference", symbol: "doc.on.doc") { state.copy(image.reference) },
                                .item("Copy Digest") { state.copy(image.digest) },
                                .divider,
                                .item("Delete…", symbol: "trash", destructive: true) { askDelete([image]) },
                            ]
                        }
                    )
                }
                if selection.count > 1 {
                    let targets = store.images.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "images") {
                        Button("Delete…", role: .destructive) { askDelete(targets) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                CTRawPane(
                    title: selected.reference,
                    pairs: [
                        ("Reference", selected.reference),
                        ("Digest", selected.digest),
                        ("Size", Quantity.formatBytes(selected.size)),
                        ("Platforms", selected.platforms.joined(separator: "\n")),
                        ("Created", selected.created.map { "\(KubeDate.age($0)) ago" } ?? ""),
                    ],
                    raw: selected.raw,
                    onClose: { selection = [] }
                )
                .id(selected.id)
            }
        }
        .ctConfirm($confirmation)
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: "Apple container", image: request.image, features: [.volumes, .resources, .rosetta, .autoRemove]) { spec in
                apRun(spec, store: store, console: console)
            }
        }
        .sheet(isPresented: $pulling) {
            CTPullSheet(tool: "Apple container", example: "docker.io/library/redis:7") { reference in
                let store = store
                console.run("container image pull \(reference)", stream: store.client.pull(reference)) {
                    Task { await store.reload() }
                }
            }
        }
        .sheet(isPresented: $building) {
            CTBuildSheet(tool: "container build", showsPlatform: false) { spec in
                let store = store
                console.run("container build --tag \(spec.tag) \(spec.folder.path)", stream: store.client.build(context: spec.folder, tag: spec.tag, file: spec.dockerfile)) {
                    Task { await store.reload() }
                }
            }
        }
    }

    private func askDelete(_ targets: [AppleImage]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Delete image \(targets[0].reference)?" : "Delete \(targets.count) images?",
            message: "Images used by a container are skipped with an error. This cannot be undone.",
            confirmTitle: "Delete"
        ) {
            let store = store
            let client = store.client
            state.perform(targets.count == 1 ? "Deleted \(targets[0].reference)" : "Deleted \(targets.count) images", notify: false) {
                defer { Task { await store.reload() } }
                for target in targets { try await client.deleteImage(target.reference) }
            }
            selection = []
        }
    }
}
