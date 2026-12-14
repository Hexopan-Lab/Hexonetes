import AppKit
import HexoKit
import SwiftUI

struct CDStat {
    let cpu: Double
    let memoryPercent: Double
    let memoryUsage: String
    let network: String
    let block: String
    let pids: String

    init(_ json: JSONValue) {
        cpu = Self.percent(json["CPUPerc"]?.string)
        memoryPercent = Self.percent(json["MemPerc"]?.string)
        memoryUsage = json["MemUsage"]?.string ?? ""
        network = json["NetIO"]?.string ?? ""
        block = json["BlockIO"]?.string ?? ""
        pids = json["PIDs"]?.string ?? json["PIDs"]?.int.map(String.init) ?? ""
    }

    private static func percent(_ text: String?) -> Double {
        Double((text ?? "").replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
    }

    /// The used part of "12.3MiB / 1.9GiB".
    var memoryUsed: String { memoryUsage.components(separatedBy: " / ").first ?? memoryUsage }
}

@Observable
final class CDStore {
    /// nil while local CLIs are being detected.
    private(set) var runtimes: [ContainerdRuntime]?
    private(set) var runtime: ContainerdRuntime?
    private(set) var namespaces: [String] = ["default"]
    private(set) var namespace = "default"
    private(set) var containers: [ContainerdContainer] = []
    private(set) var images: [ContainerdImage] = []
    private(set) var stats: [String: CDStat] = [:]
    private(set) var revision = 0
    private(set) var statsRevision = 0
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var failure: String?
    @ObservationIgnored private var generation = 0

    var client: ContainerdClient? { runtime.map { ContainerdClient(runtime: $0, namespace: namespace) } }

    func detect(hosts: [SSHHost]) async {
        // The first PATH lookup starts a login shell, so detection stays off the main thread.
        let local = await Task.detached { ContainerdRuntime.detect() }.value
        var all = local + hosts.flatMap { [ContainerdRuntime.remote($0, sudo: false), ContainerdRuntime.remote($0, sudo: true)] }
        if CTDebug.value("HEXONETES_CT_EMPTY") != nil { all = [] }
        runtimes = all
        if let runtime, all.contains(runtime) {
            await load()
        } else {
            await select(runtime: all.first)
        }
    }

    func select(runtime next: ContainerdRuntime?) async {
        generation += 1
        let token = generation
        runtime = next
        containers = []
        images = []
        stats = [:]
        loaded = false
        failure = nil
        revision &+= 1
        statsRevision &+= 1
        guard let client else { return }
        let names = (try? await client.namespaces()) ?? ["default"]
        guard token == generation else { return }
        namespaces = names
        if !names.contains(namespace) { namespace = names.first ?? "default" }
        await load()
    }

    func select(namespace next: String) async {
        guard next != namespace else { return }
        generation += 1
        namespace = next
        containers = []
        images = []
        stats = [:]
        loaded = false
        revision &+= 1
        statsRevision &+= 1
        await load()
    }

    func load() async {
        guard let client else { return }
        let token = generation
        loading = true
        defer { if token == generation { loading = false } }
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
            loaded = true
        } catch {
            guard token == generation else { return }
            failure = Self.readable(error.localizedDescription)
        }
    }

    /// CLI wrappers log in logfmt; show the message, not the envelope.
    private static func readable(_ text: String) -> String {
        text.split(separator: "\n").map { line -> String in
            guard let start = line.range(of: "msg=\""), let end = line.lastIndex(of: "\""), end > start.upperBound else { return String(line) }
            let message = String(line[start.upperBound..<end])
            return message.prefix(1).uppercased() + message.dropFirst()
        }.joined(separator: "\n")
    }

    func sampleStats() async {
        guard let client, loaded, containers.contains(where: \.isRunning) else { return }
        let token = generation
        guard let list = try? await client.stats(), token == generation else { return }
        var next: [String: CDStat] = [:]
        for item in list {
            let stat = CDStat(item)
            if let id = item["ID"]?.string, !id.isEmpty { next[String(id.prefix(12))] = stat }
            if let name = item["Name"]?.string, !name.isEmpty { next[name] = stat }
        }
        stats = next
        statsRevision &+= 1
    }

    func stat(for container: ContainerdContainer) -> CDStat? {
        stats[String(container.id.prefix(12))] ?? stats[container.name]
    }
}

private extension ContainerdContainer {
    var cdTone: StatusTone {
        let text = status.lowercased()
        if text.hasPrefix("up") { return text.contains("paused") ? .warning : .ok }
        if text.hasPrefix("paused") || text.hasPrefix("restarting") { return .warning }
        if text.hasPrefix("exited (0)") || text.hasPrefix("created") { return .neutral }
        if text.hasPrefix("exited") || text.hasPrefix("dead") { return .error }
        return .neutral
    }
}

private extension ContainerdImage {
    var cdReference: String { tag.isEmpty || tag == "<none>" ? repository : "\(repository):\(tag)" }
}

struct ContainerdView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var store = CDStore()
    @ViewState private var console = CTConsole()
    @ViewState private var tab = 0

    var body: some View {
        Page("containerd", subtitle: subtitle, symbol: "cube.box") {
            if store.loading { ProgressView().controlSize(.small) }
            if let runtimes = store.runtimes, !runtimes.isEmpty {
                Picker("Runtime", selection: Binding(get: { store.runtime }, set: { runtime in Task { await store.select(runtime: runtime) } })) {
                    ForEach(runtimes) { Text($0.name).tag(ContainerdRuntime?.some($0)) }
                }
                .labelsHidden()
                .frame(width: 190)
                .help("The nerdctl-compatible CLI that talks to containerd, locally or on a workspace VM over SSH")
                Picker("Namespace", selection: Binding(get: { store.namespace }, set: { namespace in Task { await store.select(namespace: namespace) } })) {
                    ForEach(store.namespaces, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 130)
                .help("containerd namespace. k8s.io holds what a local Kubernetes uses.")
            }
            CTConsoleButton(console: console)
            IconButton("arrow.clockwise", help: "Rescan runtimes and reload") { Task { await store.detect(hosts: state.workspace.snapshot.vms) } }
        } content: {
            VStack(spacing: 0) {
                content
                if console.shown { CTConsoleDrawer(console: console) }
            }
        }
        .task { await store.detect(hosts: state.workspace.snapshot.vms) }
    }

    private var subtitle: String {
        guard let runtimes = store.runtimes else { return "Looking for a nerdctl-compatible CLI…" }
        guard let runtime = store.runtime else { return runtimes.isEmpty ? "No nerdctl-compatible CLI found" : "" }
        return "via \(runtime.name) · namespace \(store.namespace)"
    }

    @ViewBuilder
    private var content: some View {
        if store.runtimes == nil {
            LoadingView(text: "Looking for nerdctl, Colima, Lima and Finch…")
        } else if store.runtime == nil {
            VStack(spacing: 0) {
                ToolMissingBanner(tool: "A containerd CLI (nerdctl)", install: "brew install colima && colima start --runtime containerd")
                    .padding(Metrics.pagePadding)
                EmptyState(symbol: "cube.box", title: "No containerd runtime found", message: "Hexonetes talks to containerd through nerdctl. It detects nerdctl, Colima, Lima and Finch on this Mac, and offers nerdctl on every host you add under Virtual Machines. The k8s.io namespace shows the images and containers a local Kubernetes uses.") {
                    Button("Rescan") { Task { await store.detect(hosts: state.workspace.snapshot.vms) } }
                    Button("Open Virtual Machines") { state.navigation = .virtualMachines }
                }
            }
        } else if let failure = store.failure, !store.loaded {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not reach containerd", message: "\(failure). Start \(store.runtime?.name ?? "the runtime") or pick another one in the header, then retry.") {
                Button("Retry") { Task { await store.load() } }
            }
        } else if !store.loaded {
            LoadingView(text: "Loading from \(store.runtime?.name ?? "containerd")…")
        } else if let client = store.client {
            TabBar(items: [(0, "Containers \(store.containers.count)"), (1, "Images \(store.images.count)")], selection: $tab)
            Hairline()
            if let failure = store.failure {
                InlineBanner(tone: .error, title: "The last reload failed", message: failure) {
                    Button("Retry") { Task { await store.load() } }.controlSize(.small)
                }
                .padding(Metrics.gap)
            }
            Group {
                if tab == 0 {
                    CDContainersSection(store: store, client: client, console: console)
                } else {
                    CDImagesSection(store: store, client: client, console: console)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private func cdRun(_ spec: CTRunSpec, store: CDStore, client: ContainerdClient, console: CTConsole) {
    console.run("nerdctl run -d \(spec.image)", stream: client.runContainer(image: spec.image, name: spec.name, ports: spec.ports, env: spec.env, command: spec.command)) {
        Task { await store.load() }
    }
}

struct CDContainersSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: CDStore
    let client: ContainerdClient
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var sideTab: CTSideTab = .overview
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @AppStorage("containerd.side.width") private var sideWidth = 520.0

    var body: some View {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.containers : store.containers.filter { $0.name.lowercased().contains(needle) || $0.image.lowercased().contains(needle) || $0.id.hasPrefix(needle) || $0.status.lowercased().contains(needle) }
        let selected = selection.count == 1 ? store.containers.first { $0.id == selection.first } : nil
        let store = store
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter containers", filter: $filter) { EmptyView() } trailing: {
                    Text("\(store.containers.filter(\.isRunning).count) of \(store.containers.count) running").font(.hxCaption).foregroundStyle(.secondary)
                    Button { runRequest = CTRunRequest(image: "") } label: { Label("Run…", systemImage: "play") }
                    Button("Prune…", role: .destructive) { askPrune() }
                }
                if rows.isEmpty {
                    EmptyState(symbol: "cube.box", title: store.containers.isEmpty ? "No containers in \(store.namespace)" : "No matches", message: store.containers.isEmpty ? "Run a container, or switch namespace. A local Kubernetes keeps its containers in k8s.io." : "Nothing matches “\(filter)”.") {
                        if store.containers.isEmpty { Button("Run…") { runRequest = CTRunRequest(image: "") } }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, store.statsRevision, filter),
                        columns: [
                            .text("Name", width: 210) { $0.name },
                            .status("Status", width: 170) { ($0.status, $0.cdTone) },
                            .text("Image", width: 240, mono: true) { $0.image },
                            TableColumn("CPU", width: 118, minWidth: 80, compare: { (store.stat(for: $0)?.cpu ?? -1) < (store.stat(for: $1)?.cpu ?? -1) }) { container in
                                guard let sample = store.stat(for: container) else { return .text("-") }
                                return .meter(sample.cpu / 100, DKText.percent(sample.cpu))
                            },
                            TableColumn("Memory", width: 130, minWidth: 80, compare: { (store.stat(for: $0)?.memoryPercent ?? -1) < (store.stat(for: $1)?.memoryPercent ?? -1) }) { container in
                                guard let sample = store.stat(for: container) else { return .text("-") }
                                return .meter(sample.memoryPercent / 100, sample.memoryUsed)
                            },
                            .text("Ports", width: 180, mono: true) { $0.ports },
                            .text("Created", width: 190, secondary: true) { $0.created },
                            .text("ID", width: 104, mono: true) { String($0.id.prefix(12)) },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Name"),
                        autosaveName: "containerd.containers",
                        onOpen: { container in open(container, .logs) },
                        menu: { targets in menu(for: targets) }
                    )
                }
                if selection.count > 1 {
                    let targets = store.containers.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "containers") {
                        Button("Start") { act(targets.filter { !$0.isRunning }, "start") }
                        Button("Stop") { act(targets.filter(\.isRunning), "stop") }
                        Button("Remove…", role: .destructive) { askRemove(targets) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                CDContainerPane(store: store, client: client, container: selected, tab: $sideTab, onAction: { act([selected], $0) }, onRemove: { askRemove([selected]) }, onClose: { selection = [] })
                    .id(selected.id)
            }
        }
        .task(id: store.revision) {
            while !Task.isCancelled {
                await store.sampleStats()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .ctConfirm($confirmation)
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: store.runtime?.name ?? "nerdctl", image: request.image, features: []) { spec in
                cdRun(spec, store: store, client: client, console: console)
            }
        }
    }

    private func open(_ container: ContainerdContainer, _ tab: CTSideTab) {
        selection = [container.id]
        sideTab = tab
    }

    private func menu(for targets: [ContainerdContainer]) -> [MenuEntry] {
        guard let container = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Start \(targets.count) Containers", symbol: "play") { act(targets.filter { !$0.isRunning }, "start") },
                .item("Stop \(targets.count) Containers", symbol: "stop") { act(targets.filter(\.isRunning), "stop") },
                .divider,
                .item("Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                .divider,
                .item("Remove \(targets.count) Containers…", symbol: "trash", destructive: true) { askRemove(targets) },
            ]
        }
        var entries: [MenuEntry] = [
            .item("Details", symbol: "info.circle") { open(container, .overview) },
            .item("Logs", symbol: "text.alignleft") { open(container, .logs) },
            .item("Stats", symbol: "chart.xyaxis.line") { open(container, .stats) },
            .item("Inspect", symbol: "curlybraces") { open(container, .inspect) },
            .item("Exec Command", symbol: "terminal", disabled: !container.isRunning) { open(container, .exec) },
            .divider,
        ]
        if container.isRunning {
            entries += [
                .item("Stop", symbol: "stop") { act([container], "stop") },
                .item("Restart", symbol: "arrow.clockwise") { act([container], "restart") },
                .item("Pause", symbol: "pause") { act([container], "pause") },
                .item("Unpause", symbol: "play") { act([container], "unpause") },
            ]
        } else {
            entries += [
                .item("Start", symbol: "play") { act([container], "start") },
                .item("Unpause") { act([container], "unpause") },
            ]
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

    private func act(_ targets: [ContainerdContainer], _ verb: String) {
        guard !targets.isEmpty else {
            state.show("Nothing to \(verb) in the selection", tone: .info)
            return
        }
        let store = store
        let client = client
        state.perform(targets.count == 1 ? "\(DKText.done(verb)) \(targets[0].name)" : "\(DKText.done(verb)) \(targets.count) containers", notify: false) {
            defer { Task { await store.load() } }
            for target in targets { try await client.action(verb, container: target.id) }
        }
    }

    private func askRemove(_ targets: [ContainerdContainer]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove container \(targets[0].name)?" : "Remove \(targets.count) containers?",
            message: "Running containers are stopped by force. This cannot be undone."
        ) {
            let store = store
            let client = client
            state.perform(targets.count == 1 ? "Removed \(targets[0].name)" : "Removed \(targets.count) containers", notify: false) {
                defer { Task { await store.load() } }
                for target in targets { try await client.remove(container: target.id) }
            }
            selection = []
        }
    }

    private func askPrune() {
        confirmation = CTConfirmation(title: "Prune namespace \(store.namespace)?", message: "Runs system prune: removes stopped containers, unused networks, dangling images and build cache. This cannot be undone.", confirmTitle: "Prune") {
            let store = store
            console.run("nerdctl system prune -f", stream: client.stream(["system", "prune", "-f"])) {
                Task { await store.load() }
            }
        }
    }
}

struct CDContainerPane: View {
    @Environment(\.theme) private var theme
    let store: CDStore
    let client: ContainerdClient
    let container: ContainerdContainer
    @Binding var tab: CTSideTab
    let onAction: (String) -> Void
    let onRemove: () -> Void
    let onClose: () -> Void
    @ViewState private var cpu = CTSeries()
    @ViewState private var memory = CTSeries()

    var body: some View {
        let client = client
        let id = container.id
        VStack(spacing: 0) {
            CTSideHeader(title: container.name, subtitle: container.image, status: (container.isRunning ? "running" : "stopped", container.cdTone), onClose: onClose) {
                if container.isRunning {
                    IconButton("stop.fill", help: "Stop") { onAction("stop") }
                    IconButton("arrow.clockwise", help: "Restart") { onAction("restart") }
                } else {
                    IconButton("play.fill", help: "Start") { onAction("start") }
                }
            }
            TabBar(items: CTSideTab.items, selection: $tab)
            Hairline()
            switch tab {
            case .overview: overview
            case .logs: CTLogPane(id: id) { client.stream(["logs", "--follow", "--tail", "500", id]) }
            case .stats: statsView
            case .inspect: CTInspectPane(id: id, language: .plain) { try await client.inspect(id) }
            case .exec: CTExecPane(target: container.name, enabled: container.isRunning, initial: "ps", stream: { client.exec(id, command: $0) })
            }
        }
        .background(theme.canvas)
        .onChange(of: store.statsRevision) {
            guard let sample = store.stat(for: container) else { return }
            cpu.push(sample.cpu)
            memory.push(sample.memoryPercent)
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
                            ("Ports", container.ports),
                            ("Created", container.created),
                            ("Namespace", client.namespace),
                            ("Runtime", client.runtime.name),
                        ])
                        HStack(spacing: 8) {
                            if container.isRunning {
                                Button("Stop") { onAction("stop") }
                                Button("Restart") { onAction("restart") }
                                Button("Pause") { onAction("pause") }
                            } else {
                                Button("Start") { onAction("start") }
                            }
                            Spacer()
                            Button("Remove…", role: .destructive, action: onRemove)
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
        } else if let sample = store.stat(for: container) {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    HStack(spacing: Metrics.gap) {
                        CTMetricPanel(title: "CPU", value: DKText.percent(sample.cpu), detail: sample.pids.isEmpty ? nil : "\(sample.pids) processes", values: cpu.values, colorIndex: 0)
                        CTMetricPanel(title: "Memory", value: sample.memoryUsed, detail: DKText.percent(sample.memoryPercent), values: memory.values, colorIndex: 3, fraction: sample.memoryPercent / 100)
                    }
                    Panel("Totals") {
                        KeyValueList(pairs: [("Memory", sample.memoryUsage), ("Network in / out", sample.network), ("Block in / out", sample.block)])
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

private struct CDTagRequest: Identifiable {
    let id = UUID()
    let source: String
    let push: Bool
}

struct CDImagesSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: CDStore
    let client: ContainerdClient
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @ViewState private var tagRequest: CDTagRequest?
    @ViewState private var pulling = false
    @ViewState private var building = false
    @AppStorage("containerd.images.side.width") private var sideWidth = 480.0

    var body: some View {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.images : store.images.filter { $0.cdReference.lowercased().contains(needle) || $0.platform.lowercased().contains(needle) }
        let selected = selection.count == 1 ? store.images.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil, minSide: 320) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter images", filter: $filter) { EmptyView() } trailing: {
                    Text(ctCount(rows.count, "image")).font(.hxCaption).foregroundStyle(.secondary)
                    Button { pulling = true } label: { Label("Pull…", systemImage: "arrow.down.circle") }
                    Button { building = true } label: { Label("Build…", systemImage: "hammer") }
                        .help(store.runtime?.host != nil ? "The folder path must exist on the remote host" : "Build an image from a folder")
                }
                if rows.isEmpty {
                    EmptyState(symbol: "square.stack", title: store.images.isEmpty ? "No images in \(store.namespace)" : "No matches", message: store.images.isEmpty ? "Pull an image or switch namespace." : "No image matches “\(filter)”.") {
                        if store.images.isEmpty { Button("Pull…") { pulling = true } }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, filter),
                        columns: [
                            .text("Repository", width: 340) { $0.repository },
                            .text("Tag", width: 130, mono: true) { $0.tag },
                            .text("Platform", width: 120, secondary: true) { $0.platform },
                            TableColumn("Size", width: 90, compare: { (Quantity.parse($0.size.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "B", with: "")) ?? 0) < (Quantity.parse($1.size.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "B", with: "")) ?? 0) }) { .number($0.size) },
                            .text("Created", width: 150, secondary: true) { $0.created },
                            .text("ID", width: 110, mono: true) { String(($0.raw["ID"]?.string ?? "").prefix(12)) },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Repository"),
                        autosaveName: "containerd.images",
                        menu: { targets in menu(for: targets) }
                    )
                }
                if selection.count > 1 {
                    let targets = store.images.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "images") {
                        Button("Remove…", role: .destructive) { askRemove(targets) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                CDImagePane(client: client, image: selected, onRun: { runRequest = CTRunRequest(image: selected.cdReference) }, onClose: { selection = [] })
                    .id(selected.id)
            }
        }
        .ctConfirm($confirmation)
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: store.runtime?.name ?? "nerdctl", image: request.image, features: []) { spec in
                cdRun(spec, store: store, client: client, console: console)
            }
        }
        .sheet(item: $tagRequest) { request in
            CDTagSheet(source: request.source, push: request.push) { target in
                let store = store
                let client = client
                let console = console
                state.perform("Tagged \(target)", notify: false) {
                    try await client.tag(request.source, target)
                    await store.load()
                    if request.push { console.run("nerdctl push \(target)", stream: client.push(target)) }
                }
            }
        }
        .sheet(isPresented: $pulling) {
            CTPullSheet(tool: store.runtime?.name ?? "nerdctl", example: "docker.io/library/nginx:alpine") { reference in
                let store = store
                let namespace = store.namespace
                console.run("nerdctl pull \(reference)", notify: false, stream: client.stream(["pull", reference])) {
                    NotificationManager.shared.post(title: "containerd pulled \(reference)", body: namespace, category: .container)
                    Task { await store.load() }
                }
            }
        }
        .sheet(isPresented: $building) {
            CTBuildSheet(tool: "nerdctl build", showsDockerfile: false, showsPlatform: false) { spec in
                let store = store
                console.run("nerdctl build -t \(spec.tag) \(spec.folder.path)", stream: client.build(context: spec.folder, tag: spec.tag)) {
                    Task { await store.load() }
                }
            }
        }
    }

    private func menu(for targets: [ContainerdImage]) -> [MenuEntry] {
        guard let image = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Copy References", symbol: "doc.on.doc") { state.copy(targets.map(\.cdReference).joined(separator: "\n")) },
                .divider,
                .item("Remove \(targets.count) Images…", symbol: "trash", destructive: true) { askRemove(targets) },
            ]
        }
        let reference = image.cdReference
        return [
            .item("Run…", symbol: "play") { runRequest = CTRunRequest(image: reference) },
            .item("Push", symbol: "arrow.up.circle") { console.run("nerdctl push \(reference)", stream: client.push(reference)) },
            .item("Tag…", symbol: "tag") { tagRequest = CDTagRequest(source: reference, push: false) },
            .item("Tag and Push…") { tagRequest = CDTagRequest(source: reference, push: true) },
            .divider,
            .item("Copy Reference", symbol: "doc.on.doc") { state.copy(reference) },
            .divider,
            .item("Remove…", symbol: "trash", destructive: true) { askRemove([image]) },
        ]
    }

    private func askRemove(_ targets: [ContainerdImage]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove image \(targets[0].cdReference)?" : "Remove \(targets.count) images?",
            message: "Images used by a container are skipped with an error. This cannot be undone."
        ) {
            let store = store
            let client = client
            state.perform(targets.count == 1 ? "Removed \(targets[0].cdReference)" : "Removed \(targets.count) images", notify: false) {
                defer { Task { await store.load() } }
                for target in targets { try await client.removeImage(target.cdReference) }
            }
            selection = []
        }
    }
}

private struct CDTagSheet: View {
    @Environment(\.dismiss) private var dismiss
    let source: String
    let push: Bool
    let onTag: (String) -> Void
    @ViewState private var target = ""

    var body: some View {
        SheetScaffold(push ? "Tag and push" : "Tag image", subtitle: source, primaryTitle: push ? "Tag and Push" : "Tag", primaryDisabled: target.trimmingCharacters(in: .whitespaces).isEmpty, width: 480, onPrimary: {
            onTag(target.trimmingCharacters(in: .whitespaces))
            dismiss()
        }) {
            FormField("New reference", help: push ? "The push output streams to the console." : nil) {
                TextField("registry.example.com/team/app:1.0", text: $target).textFieldStyle(.roundedBorder).font(.hxMono)
            }
            .padding(18)
        }
        .onAppear { if target.isEmpty { target = source } }
    }
}

struct CDImagePane: View {
    @Environment(\.theme) private var theme
    let client: ContainerdClient
    let image: ContainerdImage
    let onRun: () -> Void
    let onClose: () -> Void
    @ViewState private var tab = 0

    var body: some View {
        let client = client
        let reference = image.cdReference
        VStack(spacing: 0) {
            CTSideHeader(title: reference, subtitle: image.platform, onClose: onClose) {
                Button { onRun() } label: { Label("Run…", systemImage: "play") }
            }
            TabBar(items: [(0, "Overview"), (1, "History")], selection: $tab)
            Hairline()
            if tab == 0 {
                ScrollView {
                    Panel("Image") {
                        KeyValueList(pairs: [
                            ("Repository", image.repository),
                            ("Tag", image.tag),
                            ("ID", image.raw["ID"]?.string ?? ""),
                            ("Digest", image.raw["Digest"]?.string ?? ""),
                            ("Platform", image.platform),
                            ("Size", image.size),
                            ("Created", image.created),
                            ("Namespace", client.namespace),
                        ])
                    }
                    .padding(Metrics.gap)
                }
            } else {
                CTInspectPane(id: image.id, language: .plain) { try await client.imageHistory(reference) }
            }
        }
        .background(theme.canvas)
    }
}
