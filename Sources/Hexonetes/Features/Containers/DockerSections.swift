import AppKit
import HexoKit
import SwiftUI

// MARK: - Compose

struct DKComposeSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    let nav: DKNavigation
    let console: CTConsole
    @ViewState private var selection: String?
    @ViewState private var serviceSelection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?

    private var project: DockerComposeProject? {
        store.projects.first { $0.id == selection } ?? store.projects.first
    }

    var body: some View {
        Group {
            if store.projects.isEmpty {
                EmptyState(symbol: "square.stack.3d.up", title: "No Compose stacks", message: "Containers started with docker compose up appear here, grouped by project.")
            } else {
                HStack(spacing: 0) {
                    ListPane(title: "Stacks", items: store.projects, selection: Binding(get: { project?.id }, set: { selection = $0; serviceSelection = [] })) { item in
                        HStack(spacing: 8) {
                            StatusDot(tone: tone(item))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Text("\(item.running) of \(item.containers.count) running").font(.hxCaption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 230)
                    Hairline(vertical: true)
                    if let project { detail(project) }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await store.sampleStats()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .ctConfirm($confirmation)
    }

    private func tone(_ project: DockerComposeProject) -> StatusTone {
        project.running == project.containers.count ? .ok : (project.running == 0 ? .neutral : .warning)
    }

    private func detail(_ project: DockerComposeProject) -> some View {
        let samples = project.containers.compactMap { store.stats[$0.id] }
        let cpu = samples.reduce(0) { $0 + $1.cpuPercent }
        let memory = samples.reduce(0) { $0 + $1.memoryUsage }
        let rx = samples.reduce(0) { $0 + $1.networkRx }
        let tx = samples.reduce(0) { $0 + $1.networkTx }
        let stats = store.stats
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).font(.hxSection)
                    Text(project.workingDirectory ?? "Working directory unknown").font(.hxMonoSmall).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                StatusBadge(text: "\(project.running)/\(project.containers.count) running", tone: tone(project))
                Spacer(minLength: 8)
                Group {
                    Button("Up") { compose(project, "up -d") }
                    Button("Restart") { compose(project, "restart") }
                    Button("Pull") { compose(project, "pull") }
                    Button("Stop") { compose(project, "stop") }
                    Button("Down…", role: .destructive) {
                        confirmation = CTConfirmation(title: "Take down \(project.name)?", message: "Stops and removes the stack's containers and networks. Named volumes are kept.", confirmTitle: "Down") {
                            compose(project, "down")
                        }
                    }
                }
                // Compose reads the stack's files from its working directory, which is on the remote host.
                .disabled(store.remoteHost != nil)
                .help(store.remoteHost != nil ? "Compose commands use the local docker CLI and the stack's files, so they are available for local engines" : "")
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(theme.surface)
            Hairline()
            HStack(spacing: Metrics.gap) {
                StatTile(title: "Services", value: "\(project.running)/\(project.containers.count)", detail: "running", symbol: "square.stack.3d.up", tone: tone(project))
                StatTile(title: "CPU", value: samples.isEmpty ? "-" : DKText.percent(cpu), detail: "100% is one core", symbol: "cpu")
                StatTile(title: "Memory", value: samples.isEmpty ? "-" : Quantity.formatBytes(memory), detail: "across running services", symbol: "memorychip")
                StatTile(title: "Network", value: samples.isEmpty ? "-" : "\(Quantity.formatBytes(rx)) / \(Quantity.formatBytes(tx))", detail: "received / sent", symbol: "network")
            }
            .padding(Metrics.gap)
            Hairline()
            CTTable(
                rows: project.containers,
                revision: ctRevision(store.revision, store.statsRevision, project.id),
                columns: [
                    .text("Service", width: 170) { $0.labels["com.docker.compose.service"] ?? $0.name },
                    .status("State", width: 96) { ($0.state, $0.tone) },
                    TableColumn("CPU", width: 118, minWidth: 80, compare: { (stats[$0.id]?.cpuPercent ?? -1) < (stats[$1.id]?.cpuPercent ?? -1) }) { container in
                        guard let sample = stats[container.id] else { return .text("-") }
                        return .meter(sample.cpuPercent / 100, DKText.percent(sample.cpuPercent))
                    },
                    TableColumn("Memory", width: 124, minWidth: 80, compare: { (stats[$0.id]?.memoryUsage ?? -1) < (stats[$1.id]?.memoryUsage ?? -1) }) { container in
                        guard let sample = stats[container.id] else { return .text("-") }
                        return .meter(sample.memoryLimit > 0 ? sample.memoryUsage / sample.memoryLimit : 0, Quantity.formatBytes(sample.memoryUsage))
                    },
                    TableColumn("Net RX / TX", width: 130) { container in
                        guard let sample = stats[container.id] else { return .text("-") }
                        return .secondary("\(Quantity.formatBytes(sample.networkRx)) / \(Quantity.formatBytes(sample.networkTx))")
                    },
                    .text("Image", width: 200, mono: true) { $0.image },
                    .text("Ports", width: 180, mono: true) { $0.ports },
                    .text("Container", width: 180, secondary: true) { $0.name },
                ],
                selection: $serviceSelection,
                defaultSort: TableSort(column: "Service"),
                autosaveName: "docker.compose.services",
                onOpen: { container in nav.open(container, .logs) },
                menu: { targets in
                    guard let container = targets.first, targets.count == 1 else { return [] }
                    return [
                        .item("Logs", symbol: "text.alignleft") { nav.open(container, .logs) },
                        .item("Stats", symbol: "chart.xyaxis.line") { nav.open(container, .stats) },
                        .item("Show in Containers", symbol: "shippingbox") { nav.open(container, .overview) },
                        .divider,
                        .item("Copy Name") { state.copy(container.name) },
                    ]
                }
            )
            .background(theme.surface)
        }
    }

    private func compose(_ project: DockerComposeProject, _ command: String) {
        let store = store
        console.run("docker compose -p \(project.name) \(command)", stream: client.compose(project, ctWords(command))) {
            Task { await store.refresh() }
        }
    }
}

// MARK: - Images

struct DKImagesSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    let console: CTConsole
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?
    @ViewState private var runRequest: CTRunRequest?
    @ViewState private var pulling = false
    @ViewState private var building = false
    @ViewState private var paneTab = 0
    @AppStorage("docker.images.unusedOnly") private var unusedOnly = false
    @AppStorage("docker.images.side.width") private var sideWidth = 500.0

    private var usage: [String: Int] {
        var result: [String: Int] = [:]
        for container in store.containers {
            if let id = container.raw["ImageID"]?.string { result[id, default: 0] += 1 }
        }
        return result
    }

    var body: some View {
        let usage = usage
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = store.images.filter { image in
            if unusedOnly, usage[image.id] != nil { return false }
            if needle.isEmpty { return true }
            return image.tags.contains { $0.lowercased().contains(needle) } || image.id.contains(needle)
        }
        let selected = selection.count == 1 ? store.images.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter images", filter: $filter) {
                    Toggle("Unused only", isOn: $unusedOnly).toggleStyle(.checkbox)
                } trailing: {
                    Text("\(ctCount(rows.count, "image")) · \(Quantity.formatBytes(rows.reduce(0) { $0 + $1.size }))").font(.hxCaption).foregroundStyle(.secondary)
                    Button { pulling = true } label: { Label("Pull…", systemImage: "arrow.down.circle") }
                    Button { building = true } label: { Label("Build…", systemImage: "hammer") }
                        .disabled(store.remoteHost != nil)
                        .help(store.remoteHost != nil ? "Builds use the local docker CLI and are available for local engines" : "Build an image from a folder")
                }
                if rows.isEmpty {
                    if store.images.isEmpty {
                        EmptyState(symbol: "square.stack", title: "No images", message: "Pull an image or build one from a folder.") {
                            Button("Pull…") { pulling = true }
                        }
                    } else {
                        EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No image matches the current filter.") {
                            Button("Clear Filter") {
                                filter = ""
                                unusedOnly = false
                            }
                        }
                    }
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, filter, unusedOnly),
                        columns: [
                            .text("Repository:Tag", width: 320) { $0.displayName },
                            .text("ID", width: 110, mono: true) { $0.shortID },
                            .number("Size", width: 80, format: { Quantity.formatBytes($0) }) { $0.size },
                            TableColumn("Created", width: 80, compare: { $0.created > $1.created }) { .secondary(KubeDate.age($0.created)) },
                            .number("Tags", width: 54) { Double($0.tags.count) },
                            TableColumn("Used by", width: 90, compare: { (usage[$0.id] ?? 0) < (usage[$1.id] ?? 0) }) { image in
                                guard let count = usage[image.id] else { return .secondary("unused") }
                                return .status(count == 1 ? "1 container" : "\(count) containers", .ok)
                            },
                        ],
                        selection: $selection,
                        autosaveName: "docker.images",
                        onOpen: { image in selection = [image.id] },
                        menu: { targets in menu(for: targets) }
                    )
                }
                if selection.count > 1 {
                    let targets = store.images.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "images") {
                        Text(Quantity.formatBytes(targets.reduce(0) { $0 + $1.size })).font(.hxCaption).foregroundStyle(.secondary)
                        Button("Remove…", role: .destructive) { askRemove(targets, force: false) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                DKImagePane(client: client, image: selected, usedBy: usage[selected.id] ?? 0, tab: $paneTab, onRun: {
                    runRequest = CTRunRequest(image: selected.tags.first ?? selected.id)
                }, onPush: { reference in
                    console.run("docker push \(reference)", stream: client.push(reference))
                }, onChanged: {
                    Task { await store.refresh() }
                }, onClose: { selection = [] })
                    .id(selected.id)
            }
        }
        .ctConfirm($confirmation)
        .onAppear {
            if let match = CTDebug.value("HEXONETES_CT_IMAGE"), let image = store.images.first(where: { $0.displayName.contains(match) }) {
                selection = [image.id]
                paneTab = Int(CTDebug.value("HEXONETES_CT_SIDE") ?? "") ?? 0
            }
        }
        .sheet(item: $runRequest) { request in
            CTRunSheet(tool: "Docker", image: request.image, features: [.gpus, .autoRemove]) { spec in run(spec) }
        }
        .sheet(isPresented: $pulling) {
            CTPullSheet(tool: "Docker") { reference in
                let store = store
                let name = store.endpoint?.name ?? ""
                console.run("docker pull \(reference)", notify: false, stream: client.pull(reference)) {
                    NotificationManager.shared.post(title: "Pulled \(reference)", body: name, category: .container)
                    Task { await store.refresh() }
                }
            }
        }
        .sheet(isPresented: $building) {
            CTBuildSheet(tool: "docker build") { spec in
                let store = store
                console.run("docker build -t \(spec.tag) \(spec.folder.path)", stream: client.build(context: spec.folder, tag: spec.tag, dockerfile: spec.dockerfile, platform: spec.platform, noCache: spec.noCache)) {
                    Task { await store.refresh() }
                }
            }
        }
    }

    private func menu(for targets: [DockerImage]) -> [MenuEntry] {
        guard let image = targets.first else { return [] }
        if targets.count > 1 {
            return [
                .item("Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.displayName).joined(separator: "\n")) },
                .divider,
                .item("Remove \(targets.count) Images…", symbol: "trash", destructive: true) { askRemove(targets, force: false) },
                .item("Force Remove \(targets.count) Images…", destructive: true) { askRemove(targets, force: true) },
            ]
        }
        return [
            .item("Run…", symbol: "play") { runRequest = CTRunRequest(image: image.tags.first ?? image.id) },
            .item("Details", symbol: "info.circle") {
                selection = [image.id]
                paneTab = 0
            },
            .item("Layers", symbol: "square.3.layers.3d") {
                selection = [image.id]
                paneTab = 1
            },
            .item("Tag and Push…", symbol: "arrow.up.circle") {
                selection = [image.id]
                paneTab = 0
            },
            .divider,
            .submenu("Copy", [
                .item("Name") { state.copy(image.displayName) },
                .item("ID") { state.copy(image.id) },
            ]),
            .divider,
            .item("Remove…", symbol: "trash", destructive: true) { askRemove([image], force: false) },
            .item("Force Remove…", destructive: true) { askRemove([image], force: true) },
        ]
    }

    private func askRemove(_ targets: [DockerImage], force: Bool) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove image \(targets[0].displayName)?" : "Remove \(targets.count) images?",
            message: force ? "Force removal also untags images that containers still reference. This cannot be undone." : "Images in use by a container are skipped with an error. This cannot be undone.",
            confirmTitle: force ? "Force Remove" : "Remove"
        ) {
            let client = client
            let store = store
            state.perform(targets.count == 1 ? "Removed \(targets[0].displayName)" : "Removed \(targets.count) images", notify: false) {
                defer { Task { await store.refresh() } }
                var failures: [String] = []
                for target in targets {
                    do {
                        try await client.removeImage(target.id, force: force)
                    } catch {
                        failures.append("\(target.displayName): \(error.localizedDescription)")
                    }
                }
                if let first = failures.first {
                    throw KubeError.tool(failures.count == 1 ? first : "\(failures.count) of \(targets.count) failed. \(first)")
                }
            }
            selection = []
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

private struct DKLayerRow: Identifiable {
    let id: Int
    let layer: DockerLayer
}

struct DKImagePane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let client: DockerClient
    let image: DockerImage
    let usedBy: Int
    @Binding var tab: Int
    let onRun: () -> Void
    let onPush: (String) -> Void
    let onChanged: () -> Void
    let onClose: () -> Void
    @ViewState private var layers: [DKLayerRow]?
    @ViewState private var layerSelection: Set<Int> = []
    @ViewState private var details: JSONValue = .null
    @ViewState private var repository = ""
    @ViewState private var tag = "latest"

    var body: some View {
        VStack(spacing: 0) {
            CTSideHeader(title: image.displayName, subtitle: image.shortID, onClose: onClose) {
                Button { onRun() } label: { Label("Run…", systemImage: "play") }
            }
            TabBar(items: [(0, "Overview"), (1, "Layers\(layers.map { " \($0.count)" } ?? "")"), (2, "Inspect")], selection: $tab)
            Hairline()
            switch tab {
            case 1: layersView
            case 2:
                let client = client
                let id = image.id
                CTInspectPane(id: id) { YAMLCoding.encode(try await client.inspectImage(id)) }
            default: overview
            }
        }
        .background(theme.canvas)
        .task(id: image.id) {
            repository = image.tags.first.map { reference in
                guard let colon = reference.lastIndex(of: ":"), !reference[colon...].contains("/") else { return reference }
                return String(reference[..<colon])
            } ?? ""
            async let historyCall = try? client.imageHistory(image.id)
            async let detailCall = try? client.inspectImage(image.id)
            let history = await historyCall
            details = await detailCall ?? .null
            layers = (history ?? []).enumerated().map { DKLayerRow(id: $0.offset, layer: $0.element) }
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(spacing: Metrics.gap) {
                Panel("Image") {
                    KeyValueList(pairs: [
                        ("Tags", image.tags.isEmpty ? "untagged" : image.tags.joined(separator: "\n")),
                        ("ID", image.id),
                        ("Size", Quantity.formatBytes(image.size)),
                        ("Created", "\(KubeDate.age(image.created)) ago"),
                        ("Platform", details.isNull ? "" : "\(details["Os"]?.string ?? "")/\(details["Architecture"]?.string ?? "")"),
                        ("Entrypoint", (details.path("Config", "Entrypoint")?.array ?? []).compactMap(\.string).joined(separator: " ")),
                        ("Command", (details.path("Config", "Cmd")?.array ?? []).compactMap(\.string).joined(separator: " ")),
                        ("Exposed ports", (details.path("Config", "ExposedPorts")?.object.keys.sorted() ?? []).joined(separator: ", ")),
                        ("Used by", usedBy == 0 ? "no containers" : (usedBy == 1 ? "1 container" : "\(usedBy) containers")),
                    ])
                }
                Panel("Tag and push") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            TextField("registry.example.com/team/app", text: $repository).textFieldStyle(.roundedBorder).font(.hxMono)
                            Text(":").foregroundStyle(.secondary)
                            TextField("tag", text: $tag).textFieldStyle(.roundedBorder).font(.hxMono).frame(width: 110)
                        }
                        HStack(spacing: 8) {
                            Text("Push output streams to the console.").font(.hxCaption).foregroundStyle(.tertiary)
                            Spacer()
                            Button("Tag") { applyTag(push: false) }
                            Button("Tag and Push") { applyTag(push: true) }.buttonStyle(.borderedProminent)
                        }
                        .controlSize(.small)
                        .disabled(repository.trimmingCharacters(in: .whitespaces).isEmpty || tag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let labels = details.path("Config", "Labels")?.object.compactMapValues(\.string), !labels.isEmpty {
                    Panel("Labels") { LabelChips(labels: labels) }
                }
            }
            .padding(Metrics.gap)
        }
    }

    @ViewBuilder
    private var layersView: some View {
        if let layers {
            if layers.isEmpty {
                EmptyState(symbol: "square.3.layers.3d", title: "No layer history", message: "The engine returned no history for this image.")
            } else {
                CTTable(
                    rows: layers,
                    revision: layers.count,
                    columns: [
                        .number("#", width: 34) { Double($0.id + 1) },
                        .number("Size", width: 76, format: { Quantity.formatBytes($0) }) { $0.layer.size },
                        TableColumn("Created", width: 70, compare: { $0.layer.created > $1.layer.created }) { .secondary(KubeDate.age($0.layer.created)) },
                        .text("Instruction", width: 900, mono: true) { $0.layer.createdBy },
                    ],
                    selection: $layerSelection,
                    menu: { targets in
                        guard let row = targets.first else { return [] }
                        return [.item("Copy Instruction", symbol: "doc.on.doc") { state.copy(row.layer.createdBy) }]
                    }
                )
                .background(theme.surface)
            }
        } else {
            LoadingView(text: "Loading layers…")
        }
    }

    private func applyTag(push: Bool) {
        let repository = repository.trimmingCharacters(in: .whitespaces)
        let tag = tag.trimmingCharacters(in: .whitespaces)
        let reference = "\(repository):\(tag)"
        let client = client
        let id = image.id
        let onPush = onPush
        let onChanged = onChanged
        state.perform("Tagged \(reference)", notify: false) {
            try await client.tag(id, repository: repository, tag: tag)
            onChanged()
            if push { onPush(reference) }
        }
    }
}

// MARK: - Volumes

struct DKVolumesSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?
    @AppStorage("docker.simple.side.width") private var sideWidth = 440.0

    private var usage: [String: [String]] {
        var result: [String: [String]] = [:]
        for container in store.containers {
            for mount in container.raw["Mounts"]?.array ?? [] where mount["Type"]?.string == "volume" {
                if let name = mount["Name"]?.string { result[name, default: []].append(container.name) }
            }
        }
        return result
    }

    var body: some View {
        let usage = usage
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.volumes : store.volumes.filter { $0.name.lowercased().contains(needle) || $0.driver.lowercased().contains(needle) }
        let selected = selection.count == 1 ? store.volumes.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil, minSide: 320) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter volumes", filter: $filter) { EmptyView() } trailing: {
                    Text("\(ctCount(rows.count, "volume")) · \(rows.filter { usage[$0.name] == nil }.count) unused").font(.hxCaption).foregroundStyle(.secondary)
                }
                if rows.isEmpty {
                    EmptyState(symbol: "externaldrive", title: store.volumes.isEmpty ? "No volumes" : "No matches", message: store.volumes.isEmpty ? "Named volumes created by containers and Compose stacks appear here." : "No volume matches “\(filter)”.")
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, filter),
                        columns: [
                            .text("Name", width: 300, mono: true) { $0.name },
                            .text("Driver", width: 80) { $0.driver },
                            TableColumn("Used by", width: 190, compare: { (usage[$0.name]?.count ?? 0) < (usage[$1.name]?.count ?? 0) }) { volume in
                                guard let users = usage[volume.name] else { return .secondary("unused") }
                                return .status(users.joined(separator: ", "), .ok)
                            },
                            .text("Created", width: 170, secondary: true) { $0.created },
                            .text("Mountpoint", width: 360, mono: true) { $0.mountpoint },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Name"),
                        autosaveName: "docker.volumes",
                        menu: { targets in
                            guard let volume = targets.first else { return [] }
                            return [
                                .item(targets.count == 1 ? "Copy Name" : "Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                                .item("Copy Mountpoint", disabled: targets.count != 1) { state.copy(volume.mountpoint) },
                                .divider,
                                .item(targets.count == 1 ? "Remove…" : "Remove \(targets.count) Volumes…", symbol: "trash", destructive: true) { askRemove(targets) },
                            ]
                        }
                    )
                }
                if selection.count > 1 {
                    let targets = store.volumes.filter { selection.contains($0.id) }
                    CTBulkBar(count: targets.count, noun: "volumes") {
                        Button("Remove…", role: .destructive) { askRemove(targets) }
                        Button("Clear") { selection = [] }
                    }
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                CTRawPane(
                    title: selected.name,
                    pairs: [
                        ("Name", selected.name),
                        ("Driver", selected.driver),
                        ("Scope", selected.raw["Scope"]?.string ?? ""),
                        ("Created", selected.created),
                        ("Mountpoint", selected.mountpoint),
                        ("Used by", usage[selected.name]?.joined(separator: ", ") ?? "no containers"),
                    ],
                    labels: selected.raw["Labels"]?.object.compactMapValues(\.string) ?? [:],
                    raw: selected.raw,
                    onClose: { selection = [] }
                )
                .id(selected.id)
            }
        }
        .ctConfirm($confirmation)
    }

    private func askRemove(_ targets: [DockerVolume]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove volume \(targets[0].name)?" : "Remove \(targets.count) volumes?",
            message: "All data stored in \(targets.count == 1 ? "it" : "them") is deleted. Volumes in use are skipped with an error."
        ) {
            let client = client
            let store = store
            state.perform(targets.count == 1 ? "Removed volume \(targets[0].name)" : "Removed \(targets.count) volumes", notify: false) {
                defer { Task { await store.refresh() } }
                for target in targets { try await client.removeVolume(target.name) }
            }
            selection = []
        }
    }
}

// MARK: - Networks

struct DKNetworksSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    @ViewState private var filter = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var confirmation: CTConfirmation?
    @AppStorage("docker.simple.side.width") private var sideWidth = 440.0

    private static let builtIn: Set<String> = ["bridge", "host", "none"]

    private var usage: [String: [String]] {
        var result: [String: [String]] = [:]
        for container in store.containers {
            for name in (container.raw.path("NetworkSettings", "Networks")?.object ?? [:]).keys { result[name, default: []].append(container.name) }
        }
        return result
    }

    var body: some View {
        let usage = usage
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? store.networks : store.networks.filter { $0.name.lowercased().contains(needle) || $0.driver.lowercased().contains(needle) || $0.subnet.contains(needle) }
        let selected = selection.count == 1 ? store.networks.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $sideWidth, showSide: selected != nil, minSide: 320) {
            VStack(spacing: 0) {
                CTTableBar(prompt: "Filter networks", filter: $filter) { EmptyView() } trailing: {
                    Text(ctCount(rows.count, "network")).font(.hxCaption).foregroundStyle(.secondary)
                }
                if rows.isEmpty {
                    EmptyState(symbol: "network", title: "No matches", message: "No network matches “\(filter)”.")
                } else {
                    CTTable(
                        rows: rows,
                        revision: ctRevision(store.revision, filter),
                        columns: [
                            .text("Name", width: 240) { $0.name },
                            .text("Driver", width: 90) { $0.driver },
                            .text("Scope", width: 70, secondary: true) { $0.scope },
                            .text("Subnet", width: 150, mono: true) { $0.subnet },
                            .number("Containers", width: 84) { Double(usage[$0.name]?.count ?? 0) },
                            .text("ID", width: 110, mono: true) { String($0.id.prefix(12)) },
                        ],
                        selection: $selection,
                        defaultSort: TableSort(column: "Name"),
                        autosaveName: "docker.networks",
                        menu: { targets in
                            guard let network = targets.first else { return [] }
                            let removable = targets.filter { !Self.builtIn.contains($0.name) }
                            return [
                                .item(targets.count == 1 ? "Copy Name" : "Copy Names", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                                .item("Copy ID", disabled: targets.count != 1) { state.copy(network.id) },
                                .divider,
                                .item(removable.count <= 1 ? "Remove…" : "Remove \(removable.count) Networks…", symbol: "trash", destructive: true, disabled: removable.isEmpty) { askRemove(removable) },
                            ]
                        }
                    )
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                CTRawPane(
                    title: selected.name,
                    subtitle: String(selected.id.prefix(12)),
                    pairs: [
                        ("Name", selected.name),
                        ("ID", selected.id),
                        ("Driver", selected.driver),
                        ("Scope", selected.scope),
                        ("Subnet", selected.subnet),
                        ("Gateway", selected.raw.path("IPAM", "Config")?[0]?["Gateway"]?.string ?? ""),
                        ("Internal", selected.raw["Internal"]?.bool == true ? "yes" : "no"),
                        ("Containers", usage[selected.name]?.joined(separator: ", ") ?? "none"),
                    ],
                    labels: selected.raw["Labels"]?.object.compactMapValues(\.string) ?? [:],
                    raw: selected.raw,
                    onClose: { selection = [] }
                )
                .id(selected.id)
            }
        }
        .ctConfirm($confirmation)
    }

    private func askRemove(_ targets: [DockerNetwork]) {
        guard !targets.isEmpty else { return }
        confirmation = CTConfirmation(
            title: targets.count == 1 ? "Remove network \(targets[0].name)?" : "Remove \(targets.count) networks?",
            message: "Networks with connected containers are skipped with an error."
        ) {
            let client = client
            let store = store
            state.perform(targets.count == 1 ? "Removed network \(targets[0].name)" : "Removed \(targets.count) networks", notify: false) {
                defer { Task { await store.refresh() } }
                for target in targets { try await client.removeNetwork(target.id) }
            }
            selection = []
        }
    }
}

// MARK: - System

struct DKSystemSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let store: DKStore
    let client: DockerClient
    @ViewState private var confirmation: CTConfirmation?

    var body: some View {
        let info = store.info
        ScrollView {
            VStack(spacing: Metrics.gap) {
                HStack(spacing: Metrics.gap) {
                    let total = info["Containers"]?.int ?? store.containers.count
                    let running = info["ContainersRunning"]?.int ?? store.runningCount
                    StatTile(title: "Containers", value: "\(running)/\(total)", detail: "running", symbol: "shippingbox", tone: running > 0 ? .ok : .neutral)
                    StatTile(title: "Images", value: "\(info["Images"]?.int ?? store.images.count)", detail: "\(Quantity.formatBytes(store.images.reduce(0) { $0 + $1.size })) listed", symbol: "square.stack")
                    StatTile(title: "CPUs", value: "\(info["NCPU"]?.int ?? 0)", detail: info["Architecture"]?.string, symbol: "cpu")
                    StatTile(title: "Memory", value: Quantity.formatBytes(info["MemTotal"]?.double ?? 0), detail: "available to the engine", symbol: "memorychip")
                    StatTile(
                        title: "Disk",
                        value: store.disk.map { Quantity.formatBytes($0.total) } ?? "-",
                        detail: store.disk.map { "\(Quantity.formatBytes($0.reclaimable)) reclaimable" } ?? (store.diskLoading ? "calculating…" : "not calculated"),
                        symbol: "internaldrive",
                        fraction: store.disk.map { $0.total > 0 ? $0.reclaimable / $0.total : 0 }
                    )
                }
                HStack(alignment: .top, spacing: Metrics.gap) {
                    diskPanel
                    Panel("Engine", symbol: "gearshape.2") {
                        KeyValueList(pairs: [
                            ("Name", info["Name"]?.string ?? ""),
                            ("Version", store.versionText),
                            ("OS", info["OperatingSystem"]?.string ?? ""),
                            ("Kernel", info["KernelVersion"]?.string ?? ""),
                            ("Storage driver", info["Driver"]?.string ?? ""),
                            ("Cgroup", "\(info["CgroupDriver"]?.string ?? "-") v\(info["CgroupVersion"]?.string ?? "-")"),
                            ("Runtimes", (info["Runtimes"]?.object.keys.sorted() ?? []).joined(separator: ", ")),
                            ("Root dir", info["DockerRootDir"]?.string ?? ""),
                            ("Socket", store.endpoint?.path ?? ""),
                        ])
                    }
                }
            }
            .padding(Metrics.pagePadding)
        }
        .ctConfirm($confirmation)
    }

    private var diskPanel: some View {
        Panel("Disk usage", symbol: "internaldrive", padding: 0) {
            if store.diskLoading { ProgressView().controlSize(.small) }
            Button("Recalculate") { Task { await store.loadDiskUsage() } }
                .controlSize(.small)
                .disabled(store.diskLoading)
        } content: {
            if let disk = store.disk {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                    GridRow {
                        Text("Type")
                        Text("Items").gridColumnAlignment(.trailing)
                        Text("Size").gridColumnAlignment(.trailing)
                        Text("Reclaimable")
                        Text("").gridColumnAlignment(.trailing)
                    }
                    .font(.hxCaption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 7)
                    ForEach(disk.rows) { row in
                        Hairline().gridCellColumns(5)
                        GridRow {
                            Text(row.title).font(.system(size: 12.5, weight: .medium))
                            Text("\(row.count)").monospacedDigit()
                            Text(Quantity.formatBytes(row.size)).monospacedDigit()
                            HStack(spacing: 8) {
                                Meter(fraction: row.size > 0 ? row.reclaimable / row.size : 0, color: theme.warning).frame(minWidth: 60, maxWidth: .infinity)
                                Text(Quantity.formatBytes(row.reclaimable)).monospacedDigit().frame(width: 58, alignment: .trailing)
                            }
                            Button("Prune…", role: .destructive) { askPrune(row.id, title: row.title, reclaimable: row.reclaimable) }
                                .controlSize(.small)
                        }
                        .font(.hxBody)
                        .padding(.vertical, 7)
                    }
                    Hairline().gridCellColumns(5)
                    GridRow {
                        Text("Total").font(.system(size: 12.5, weight: .semibold))
                        Text("")
                        Text(Quantity.formatBytes(disk.total)).monospacedDigit().font(.system(size: 12.5, weight: .semibold))
                        Text("\(Quantity.formatBytes(disk.reclaimable)) can be reclaimed").font(.hxCaption).foregroundStyle(.secondary)
                        Button("Prune Networks…", role: .destructive) { askPrune("networks", title: "Networks", reclaimable: 0) }
                            .controlSize(.small)
                    }
                    .padding(.vertical, 7)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            } else if store.diskLoading {
                LoadingView(text: "Calculating disk usage…").frame(height: 160)
            } else {
                EmptyState(symbol: "internaldrive", title: "Disk usage not calculated", message: "The engine did not report disk usage. Try again.") {
                    Button("Calculate") { Task { await store.loadDiskUsage() } }
                }
                .frame(height: 200)
            }
        }
    }

    private func askPrune(_ target: String, title: String, reclaimable: Double) {
        let what: String
        switch target {
        case "images": what = "Removes dangling images that no container uses."
        case "containers": what = "Removes every stopped container."
        case "volumes": what = "Removes anonymous volumes that no container uses, with their data."
        case "build": what = "Removes unused build cache."
        default: what = "Removes networks that no container is connected to."
        }
        confirmation = CTConfirmation(title: "Prune \(title.lowercased())?", message: "\(what) This cannot be undone.", confirmTitle: "Prune") {
            let client = client
            let store = store
            let state = state
            state.perform("Pruned \(title.lowercased())", notify: false) {
                let result = try await client.prune(target)
                let reclaimed = result["SpaceReclaimed"]?.double ?? 0
                await store.refresh()
                await store.loadDiskUsage()
                if reclaimed > 0 {
                    Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        state.show("Reclaimed \(Quantity.formatBytes(reclaimed))")
                    }
                }
            }
        }
    }
}
