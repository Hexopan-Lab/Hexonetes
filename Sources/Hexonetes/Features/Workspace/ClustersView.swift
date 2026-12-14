import AppKit
import HexoKit
import SwiftUI

// MARK: - Shared helpers

extension AppState {
    /// Opens a session for a context without leaving the current page or changing the selected cluster.
    func wsConnectInBackground(profileID: String) {
        connectInBackground(profileID: profileID)
    }
}

extension ClusterEnvironment {
    var wsTone: StatusTone {
        switch self {
        case .production: .error
        case .staging: .warning
        case .local: .ok
        case .development: .info
        case .ml: .neutral
        }
    }
}

enum WSFormat {
    static func ago(_ date: Date?) -> String {
        guard let date else { return "-" }
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        return KubeDate.age(date) + " ago"
    }

    static let dateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

/// One context in the fleet table, with whatever its session knows right now.
fileprivate struct FleetRow: Identifiable {
    let profile: ClusterProfile
    let selected: Bool
    let stateText: String
    let stateTone: StatusTone
    let version: String
    let nodes: Int?
    let pods: Int?
    let failure: String?

    var id: String { profile.id }
    var auth: String { profile.user?.methodDescription ?? "none" }
}

fileprivate enum ClustersTab: String, Hashable {
    case contexts, sources
}

// MARK: - Page

struct ClustersView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @AppStorage("clusters.tab") private var tab = ClustersTab.contexts
    @ViewState private var search = ""
    @ViewState private var selection: Set<String> = []
    @ViewState private var sourceSelection: Set<UUID> = []
    @ViewState private var showDetails = true
    @ViewState private var pasting = false
    @ViewState private var addingManual = false
    @ViewState private var editingSource: KubeConfigSource?
    @ViewState private var renamingSource: KubeConfigSource?
    @ViewState private var removingSource: KubeConfigSource?
    @ViewState private var removingContext: ClusterProfile?
    @ViewState private var sourcesRevision = 0
    @AppStorage("clusters.detailWidth") private var detailWidth = 380.0

    private var sources: [KubeConfigSource] {
        _ = sourcesRevision
        return state.configStore.sources
    }

    private var connectedSessions: [ClusterSession] {
        state.sessions.values.filter { $0.state.isConnected }.sorted { $0.id < $1.id }
    }

    var body: some View {
        let rows = fleetRows
        let sources = sources
        Page("Clusters", subtitle: subtitle(rows, sources: sources), symbol: "square.stack.3d.up") {
            if tab == .contexts {
                SearchField(prompt: "Filter contexts", text: $search, width: 190)
            }
            Menu {
                Button("Import kubeconfig file…") { importFiles(copy: false) }
                Button("Import a managed copy…") { importFiles(copy: true) }
                Button("Paste kubeconfig YAML…") { pasting = true }
                Divider()
                Button("Add cluster by hand…") { addingManual = true }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .menuStyle(.button)
            .fixedSize()
            IconButton("arrow.clockwise", help: "Reload kubeconfig files") {
                state.reloadProfiles()
                sourcesRevision += 1
                state.show("Reloaded kubeconfig files")
            }
            IconButton("sidebar.right", help: showDetails ? "Hide details" : "Show details", tint: showDetails ? theme.accent : nil) { showDetails.toggle() }
        } content: {
            if state.profiles.isEmpty, sources.isEmpty {
                onboarding
            } else {
                VStack(spacing: 0) {
                    summary(rows)
                    errorBanners(sources)
                    TabBar(items: [(ClustersTab.contexts, "Contexts  \(state.profiles.count)"), (ClustersTab.sources, "Kubeconfig files  \(sources.count)")], selection: $tab)
                        .background(theme.surface)
                    Hairline()
                    switch tab {
                    case .contexts: contextsPane(rows)
                    case .sources: sourcesPane(sources)
                    }
                }
            }
        }
        .keepsLive(connectedSessions.flatMap { [$0.clusterFeed(.node), $0.clusterFeed(.pod)] })
        .sheet(isPresented: $pasting) { PasteKubeconfigSheet { sourcesRevision += 1 } }
        .sheet(isPresented: $addingManual) { ManualClusterSheet { sourcesRevision += 1 } }
        .sheet(item: $editingSource) { source in KubeconfigSourceSheet(source: source) }
        .sheet(item: $renamingSource) { source in
            RenameSourceSheet(source: source) { sourcesRevision += 1 }
        }
        .confirm($removingSource, title: { "Remove \($0.name)?" }, message: { source in
            source.managed
                ? "This deletes the managed copy inside the Hexonetes data folder and forgets its contexts. This cannot be undone."
                : "Hexonetes forgets this file and its contexts. The file at \(source.path) is left untouched."
        }, confirmTitle: "Remove") { source in
            removeSource(source)
        }
        .confirm($removingContext, title: { "Remove context \($0.contextName)?" }, message: { profile in
            "This edits \(profile.source.path) and removes cluster and user entries nothing else uses."
                + (profile.source.managed ? "" : " A backup is written next to the file.")
        }, confirmTitle: "Remove") { profile in
            removeContext(profile)
        }
    }

    // MARK: Derived data

    private var fleetRows: [FleetRow] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return state.profiles.compactMap { profile in
            if !needle.isEmpty {
                let haystack = [profile.displayName, profile.contextName, profile.server, profile.preferences.environment.title, profile.source.name]
                guard haystack.contains(where: { $0.lowercased().contains(needle) }) else { return nil }
            }
            let session = state.sessions[profile.id]
            var text = "Not connected"
            var tone = StatusTone.neutral
            var version = "-"
            var nodes: Int?
            var pods: Int?
            var failure: String?
            switch session?.state {
            case .connecting?:
                text = "Connecting"
                tone = .info
            case .connected(let gitVersion)?:
                text = "Connected"
                tone = .ok
                version = gitVersion
                if let session {
                    let nodeFeed = session.clusterFeed(.node)
                    let podFeed = session.clusterFeed(.pod)
                    if nodeFeed.isLoaded { nodes = nodeFeed.count }
                    if podFeed.isLoaded { pods = podFeed.count }
                }
            case .failed(let message)?:
                text = "Failed"
                tone = .error
                failure = message
            case nil:
                break
            }
            return FleetRow(profile: profile, selected: state.selectedProfileID == profile.id, stateText: text, stateTone: tone, version: version, nodes: nodes, pods: pods, failure: failure)
        }
    }

    private func subtitle(_ rows: [FleetRow], sources: [KubeConfigSource]) -> String {
        let total = state.profiles.count
        let shown = rows.count == total ? "\(total) \(total == 1 ? "context" : "contexts")" : "\(rows.count) of \(total) contexts"
        return "\(shown) · \(sources.count) kubeconfig \(sources.count == 1 ? "file" : "files")"
    }

    // MARK: Sections

    private func summary(_ rows: [FleetRow]) -> some View {
        let all = state.profiles
        let connected = state.sessions.values.filter { $0.state.isConnected }.count
        let failed = state.sessions.values.filter { if case .failed = $0.state { return true } else { return false } }.count
        let nodes = rows.compactMap(\.nodes).reduce(0, +)
        let pods = rows.compactMap(\.pods).reduce(0, +)
        let production = all.filter { $0.preferences.environment == .production }.count
        return HStack(spacing: Metrics.gap) {
            StatTile(title: "Contexts", value: "\(all.count)", detail: { let count = all.filter(\.preferences.favorite).count; return "\(count) \(count == 1 ? "favourite" : "favourites")" }(), symbol: "square.stack.3d.up")
            StatTile(title: "Connected", value: "\(connected)", detail: failed > 0 ? "\(failed) failed" : "of \(all.count)", symbol: "bolt.horizontal", tone: failed > 0 ? .error : (connected > 0 ? .ok : .neutral))
            StatTile(title: "Nodes", value: connected > 0 ? "\(nodes)" : "-", detail: "across connected clusters", symbol: "server.rack")
            StatTile(title: "Pods", value: connected > 0 ? "\(pods)" : "-", detail: "across connected clusters", symbol: "cube")
            StatTile(title: "Production", value: "\(production)", detail: "contexts tagged production", symbol: "exclamationmark.shield", tone: production > 0 ? .warning : .neutral)
        }
        .padding(Metrics.pagePadding)
    }

    @ViewBuilder
    private func errorBanners(_ sources: [KubeConfigSource]) -> some View {
        let broken = sources.filter { state.sourceErrors[$0.id.uuidString] != nil }
        if !broken.isEmpty {
            VStack(spacing: 8) {
                ForEach(broken) { source in
                    InlineBanner(tone: .error, title: "Could not load \(source.name)", message: "\(state.sourceErrors[source.id.uuidString] ?? "")\n\(source.path)") {
                        Button("Edit YAML") { editingSource = source }.controlSize(.small)
                        Button("Remove", role: .destructive) { removingSource = source }.controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.bottom, Metrics.gap)
        }
    }

    private var onboarding: some View {
        EmptyState(symbol: "square.stack.3d.up", title: "No clusters yet", message: "Import a kubeconfig file, paste one, or add an API server by hand. Tokens, client certificates, exec plugins (EKS, GKE, AKS, OIDC) and custom CAs are supported. ~/.kube/config is picked up automatically when it exists.") {
            Button("Import kubeconfig…") { importFiles(copy: false) }.buttonStyle(.borderedProminent)
            Button("Paste YAML…") { pasting = true }
            Button("Add by hand…") { addingManual = true }
        }
    }

    @ViewBuilder
    private func contextsPane(_ rows: [FleetRow]) -> some View {
        let selected = selection.count == 1 ? state.profiles.first { $0.id == selection.first } : nil
        ResizableSplit(sideWidth: $detailWidth, showSide: showDetails && selected != nil, minSide: 340, minMain: 420) {
            Group {
                if rows.isEmpty {
                    if state.profiles.isEmpty {
                        EmptyState(symbol: "doc.questionmark", title: "No contexts", message: "The kubeconfig files Hexonetes knows about define no contexts, or could not be read.") {
                            Button("Show kubeconfig files") { tab = .sources }
                        }
                    } else {
                        EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No context matches “\(search)”.") {
                            Button("Clear Filter") { search = "" }
                        }
                    }
                } else {
                    DataTable(
                        rows: rows,
                        columns: fleetColumns,
                        selection: $selection,
                        autosaveName: "clusters.fleet",
                        onOpen: { state.select(profileID: $0.id) },
                        menu: { fleetMenu($0) }
                    )
                }
            }
            .background(theme.surface)
        } side: {
            if let selected {
                ClusterDetailPane(
                    profile: selected,
                    onRemove: { removingContext = selected },
                    onRenamed: { selection = [$0] }
                )
                .id(selected.id)
            }
        }
        .onAppear {
            if selection.isEmpty, let current = state.selectedProfileID ?? state.profiles.first?.id { selection = [current] }
        }
    }

    private var fleetColumns: [TableColumn<FleetRow>] {
        [
            TableColumn("Name", width: 190, compare: { $0.profile.displayName.localizedStandardCompare($1.profile.displayName) == .orderedAscending }) { row in
                .symbol(row.profile.preferences.favorite ? "star.fill" : (row.selected ? "checkmark.circle.fill" : "circle"), row.profile.displayName, row.profile.preferences.favorite ? .warning : (row.selected ? .ok : nil))
            },
            .status("Environment", width: 110) { ($0.profile.preferences.environment.title, $0.profile.preferences.environment.wsTone) },
            .status("State", width: 110) { ($0.stateText, $0.stateTone) },
            .text("Version", width: 90, mono: true) { $0.version },
            TableColumn("Nodes", width: 60, compare: { ($0.nodes ?? -1) < ($1.nodes ?? -1) }) { .number($0.nodes.map(String.init) ?? "-") },
            TableColumn("Pods", width: 64, compare: { ($0.pods ?? -1) < ($1.pods ?? -1) }) { .number($0.pods.map(String.init) ?? "-") },
            .text("Server", width: 220, mono: true) { $0.profile.server },
            .text("Auth", width: 130, secondary: true) { $0.auth },
            .text("Namespace", width: 100) { $0.profile.namespace },
            .text("Context", width: 150, secondary: true) { $0.profile.contextName },
            .text("Source", width: 130, secondary: true) { $0.profile.source.name },
            TableColumn("Last connected", width: 110, compare: { ($0.profile.preferences.lastConnected ?? .distantPast) < ($1.profile.preferences.lastConnected ?? .distantPast) }) { .secondary(WSFormat.ago($0.profile.preferences.lastConnected)) },
        ]
    }

    private func fleetMenu(_ rows: [FleetRow]) -> [MenuEntry] {
        guard let row = rows.first else { return [] }
        if rows.count > 1 {
            return [
                .item("Connect \(rows.count) in background", symbol: "bolt.horizontal") {
                    for row in rows where state.sessions[row.id] == nil { state.wsConnectInBackground(profileID: row.id) }
                },
                .item("Disconnect \(rows.count)", symbol: "bolt.slash", disabled: !rows.contains { state.sessions[$0.id] != nil }) {
                    for row in rows { state.disconnect(profileID: row.id) }
                },
                .divider,
                .item("Mark as favourite", symbol: "star") { setFavourite(rows.map(\.profile), true) },
                .item("Remove from favourites", symbol: "star.slash") { setFavourite(rows.map(\.profile), false) },
            ]
        }
        let profile = row.profile
        let hasSession = state.sessions[profile.id] != nil
        return [
            .item("Open", symbol: "arrow.right.circle") { state.select(profileID: profile.id) },
            .item("Connect in background", symbol: "bolt.horizontal", disabled: hasSession) { state.wsConnectInBackground(profileID: profile.id) },
            .item("Disconnect", symbol: "bolt.slash", disabled: !hasSession) { state.disconnect(profileID: profile.id) },
            .divider,
            .item(profile.preferences.favorite ? "Remove from favourites" : "Mark as favourite", symbol: profile.preferences.favorite ? "star.slash" : "star") {
                setFavourite([profile], !profile.preferences.favorite)
            },
            .submenu("Environment", ClusterEnvironment.allCases.map { environment in
                MenuEntry.item(environment.title, symbol: profile.preferences.environment == environment ? "checkmark" : nil) {
                    var preferences = profile.preferences
                    preferences.environment = environment
                    state.updatePreferences(preferences, for: profile)
                }
            }),
            .divider,
            .item("Open kubectl in Terminal", symbol: "terminal") { ClusterActions.openTerminal(profile, state: state) },
            .item("Copy kubectl prefix", symbol: "doc.on.doc") { state.copy(KubeCLI(profile: profile).terminalCommand([]), message: "Copied kubectl prefix") },
            .item("Export as kubeconfig…", symbol: "square.and.arrow.up") { ClusterActions.export(profile, state: state) },
            .item("Edit source YAML…", symbol: "doc.text") { editingSource = profile.source },
            .divider,
            .item("Remove context…", symbol: "trash", destructive: true) { removingContext = profile },
        ]
    }

    // MARK: Sources

    private func sourcesPane(_ sources: [KubeConfigSource]) -> some View {
        let picked = sourceSelection.count == 1 ? sources.first { $0.id == sourceSelection.first } : nil
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(picked.map { $0.path } ?? "Select a kubeconfig file to edit, rename or remove it.")
                    .font(.hxMonoSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Group {
                    Button("Edit YAML…") { editingSource = picked }
                    Button("Rename…") { renamingSource = picked }
                    Button("Reveal in Finder") { if let picked { NSWorkspace.shared.activateFileViewerSelecting([picked.url]) } }
                    Button("Remove…", role: .destructive) { removingSource = picked }
                }
                .controlSize(.small)
                .disabled(picked == nil)
            }
            .padding(.horizontal, Metrics.pagePadding)
            .frame(height: 38)
            Hairline()
            if sources.isEmpty {
                EmptyState(symbol: "doc.badge.plus", title: "No kubeconfig files", message: "Import a file or paste YAML to add one.") {
                    Button("Import kubeconfig…") { importFiles(copy: false) }
                }
            } else {
                DataTable(
                    rows: sources,
                    columns: sourceColumns,
                    selection: $sourceSelection,
                    defaultSort: TableSort(column: "Name"),
                    autosaveName: "clusters.sources",
                    allowsMultipleSelection: false,
                    onOpen: { editingSource = $0 },
                    menu: { rows in
                        guard let source = rows.first else { return [] }
                        return [
                            .item("Edit YAML…", symbol: "doc.text") { editingSource = source },
                            .item("Rename…", symbol: "pencil") { renamingSource = source },
                            .item("Reveal in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([source.url]) },
                            .item("Copy path", symbol: "doc.on.doc") { state.copy(source.url.path, message: "Copied path") },
                            .divider,
                            .item("Remove…", symbol: "trash", destructive: true) { removingSource = source },
                        ]
                    }
                )
            }
        }
        .background(theme.surface)
    }

    private var sourceColumns: [TableColumn<KubeConfigSource>] {
        let counts = Dictionary(grouping: state.profiles, by: { $0.source.id }).mapValues(\.count)
        let errors = state.sourceErrors
        return [
            TableColumn("Name", width: 220, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .symbol($0.managed ? "tray.full" : "doc.text", $0.name, nil) },
            .status("Status", width: 110) { errors[$0.id.uuidString] == nil ? ("Loaded", .ok) : ("Error", .error) },
            .text("Kind", width: 110, secondary: true) { $0.managed ? "Managed copy" : "Referenced file" },
            TableColumn("Contexts", width: 70, compare: { (counts[$0.id] ?? 0) < (counts[$1.id] ?? 0) }) { .number("\(counts[$0.id] ?? 0)") },
            .text("Path", width: 420, mono: true) { $0.path },
            TableColumn("Added", width: 150, compare: { $0.addedAt < $1.addedAt }) { .secondary($0.addedAt.timeIntervalSinceReferenceDate < 86_400 ? "-" : WSFormat.dateTime.string(from: $0.addedAt)) },
            .text("Problem", width: 300, secondary: true) { errors[$0.id.uuidString] ?? "" },
        ]
    }

    // MARK: Actions

    private func importFiles(copy: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = copy ? "Choose kubeconfig files to copy into Hexonetes" : "Choose kubeconfig files to reference in place"
        panel.prompt = "Import"
        panel.directoryURL = URL(fileURLWithPath: ("~/.kube" as NSString).expandingTildeInPath)
        guard panel.runModal() == .OK else { return }
        var imported: [String] = []
        var failures: [String] = []
        for url in panel.urls {
            do {
                try state.configStore.addFile(at: url, copy: copy)
                imported.append(url.lastPathComponent)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        state.reloadProfiles()
        sourcesRevision += 1
        if !failures.isEmpty {
            state.show("Import failed. \(failures.joined(separator: "; "))", tone: .error)
        } else if !imported.isEmpty {
            state.show("Imported \(imported.joined(separator: ", "))")
        }
    }

    private func setFavourite(_ profiles: [ClusterProfile], _ favourite: Bool) {
        for profile in profiles {
            var preferences = profile.preferences
            preferences.favorite = favourite
            state.configStore.updatePreferences(preferences, for: profile.id)
        }
        state.reloadProfiles()
    }

    private func removeSource(_ source: KubeConfigSource) {
        state.configStore.removeSource(source)
        state.reloadProfiles()
        sourceSelection = []
        sourcesRevision += 1
        state.show("Removed \(source.name)")
    }

    private func removeContext(_ profile: ClusterProfile) {
        do {
            var config = try state.configStore.loadConfig(for: profile.source)
            config.removeContext(profile.contextName)
            try state.configStore.save(config, to: profile.source)
            state.disconnect(profileID: profile.id)
            state.reloadProfiles()
            selection.remove(profile.id)
            state.show("Removed \(profile.contextName)")
        } catch {
            state.show("Could not remove \(profile.contextName): \(error.localizedDescription)", tone: .error)
        }
    }
}

enum ClusterActions {
    static func openTerminal(_ profile: ClusterProfile, state: AppState) {
        state.openInTerminal(KubeCLI(profile: profile).shellAliasCommand + "; kubectl get nodes -o wide")
    }

    static func export(_ profile: ClusterProfile, state: AppState) {
        do {
            let yaml = try state.configStore.exportYAML(for: profile)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(profile.contextName).kubeconfig.yaml"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try yaml.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            state.show("Exported \(url.lastPathComponent)")
        } catch {
            state.show("Export failed: \(error.localizedDescription)", tone: .error)
        }
    }
}

// MARK: - Detail pane

fileprivate struct ClusterDetailPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let profile: ClusterProfile
    let onRemove: () -> Void
    let onRenamed: (String) -> Void

    @ViewState private var alias: String
    @ViewState private var environment: ClusterEnvironment
    @ViewState private var favourite: Bool
    @ViewState private var useColor: Bool
    @ViewState private var color: Color
    @ViewState private var contextName: String
    @ViewState private var namespace: String

    init(profile: ClusterProfile, onRemove: @escaping () -> Void, onRenamed: @escaping (String) -> Void) {
        self.profile = profile
        self.onRemove = onRemove
        self.onRenamed = onRenamed
        _alias = ViewState(initialValue: profile.preferences.alias ?? "")
        _environment = ViewState(initialValue: profile.preferences.environment)
        _favourite = ViewState(initialValue: profile.preferences.favorite)
        _useColor = ViewState(initialValue: profile.preferences.colorHex != nil)
        _color = ViewState(initialValue: profile.preferences.colorHex.flatMap { Color(hexString: $0) } ?? Color(nsColor: Palette.infoNS))
        _contextName = ViewState(initialValue: profile.contextName)
        _namespace = ViewState(initialValue: profile.preferences.defaultNamespace ?? profile.context.namespace ?? "")
    }

    private var session: ClusterSession? { state.sessions[profile.id] }
    private var isSelected: Bool { state.selectedProfileID == profile.id }

    private var tagColor: Color {
        if let hex = profile.preferences.colorHex, let custom = Color(hexString: hex) { return custom }
        return theme.color(for: profile.preferences.environment.wsTone)
    }

    private var dirty: Bool {
        let preferences = profile.preferences
        return alias != (preferences.alias ?? "")
            || environment != preferences.environment
            || favourite != preferences.favorite
            || useColor != (preferences.colorHex != nil)
            || (useColor && color.hexString != (preferences.colorHex ?? ""))
            || contextName != profile.contextName
            || namespace != (preferences.defaultNamespace ?? profile.context.namespace ?? "")
    }

    private var nameProblem: String? {
        let trimmed = contextName.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "The context name cannot be empty." }
        if trimmed != profile.contextName, state.profiles.contains(where: { $0.source.id == profile.source.id && $0.contextName == trimmed }) {
            return "Another context in this file already uses that name."
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    connection
                    Panel("Details", symbol: "info.circle") {
                        KeyValueList(pairs: facts)
                    }
                    Panel("Display", symbol: "paintbrush") {
                        VStack(alignment: .leading, spacing: 10) {
                            FormField("Alias", help: "Shown instead of the context name everywhere in Hexonetes.") {
                                TextField(profile.contextName, text: $alias).textFieldStyle(.roundedBorder)
                            }
                            FormField("Environment") {
                                Picker("", selection: $environment) {
                                    ForEach(ClusterEnvironment.allCases) { Text($0.title).tag($0) }
                                }
                                .labelsHidden()
                            }
                            Toggle("Favourite, listed first", isOn: $favourite)
                            HStack(spacing: 8) {
                                Toggle("Custom colour", isOn: $useColor)
                                if useColor {
                                    ColorPicker("", selection: $color, supportsOpacity: false).labelsHidden()
                                }
                                Spacer()
                            }
                        }
                        .font(.hxBody)
                    }
                    Panel("Kubeconfig", symbol: "doc.text") {
                        VStack(alignment: .leading, spacing: 10) {
                            FormField("Context name", help: nameProblem ?? "Renaming rewrites \(profile.source.name).") {
                                TextField("Context name", text: $contextName).textFieldStyle(.roundedBorder)
                            }
                            FormField("Default namespace", help: "Leave empty to start on all namespaces.") {
                                HStack(spacing: 6) {
                                    TextField("default", text: $namespace).textFieldStyle(.roundedBorder)
                                    if let namespaces = session?.namespaces, !namespaces.isEmpty {
                                        Menu {
                                            ForEach(namespaces, id: \.self) { item in
                                                Button(item) { namespace = item }
                                            }
                                        } label: {
                                            Image(systemName: "chevron.down")
                                        }
                                        .menuStyle(.button)
                                        .menuIndicator(.hidden)
                                        .fixedSize()
                                        .help("Pick a namespace from the cluster")
                                    }
                                }
                            }
                        }
                    }
                    Panel("Tools", symbol: "wrench.and.screwdriver") {
                        FlowLayout(spacing: 8) {
                            Button("kubectl in Terminal") { ClusterActions.openTerminal(profile, state: state) }
                            Button("Copy kubectl prefix") { state.copy(KubeCLI(profile: profile).terminalCommand([]), message: "Copied kubectl prefix") }
                            Button("Export…") { ClusterActions.export(profile, state: state) }
                            Button("Reveal file") { NSWorkspace.shared.activateFileViewerSelecting([profile.source.url]) }
                            Button("Remove context…", role: .destructive, action: onRemove)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(Metrics.pagePadding)
            }
            Hairline()
            HStack(spacing: 8) {
                if dirty {
                    Text("Unsaved changes").font(.hxCaption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Revert") { revert() }.disabled(!dirty)
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!dirty || nameProblem != nil)
            }
            .padding(.horizontal, Metrics.pagePadding)
            .frame(height: 44)
        }
        .background(theme.canvas)
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(tagColor).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.displayName).font(.hxTitle).lineLimit(1)
                    Tag(profile.preferences.environment.title, color: tagColor)
                    if isSelected { Tag("Current", color: theme.accent) }
                }
                Text(profile.server).font(.hxMonoSmall).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            IconButton(profile.preferences.favorite ? "star.fill" : "star", help: profile.preferences.favorite ? "Remove from favourites" : "Mark as favourite", tint: profile.preferences.favorite ? theme.warning : nil) {
                var preferences = profile.preferences
                preferences.favorite.toggle()
                favourite = preferences.favorite
                state.updatePreferences(preferences, for: profile)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: Metrics.headerHeight)
        .background(theme.surface)
    }

    @ViewBuilder
    private var connection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                switch session?.state {
                case .connecting?:
                    ProgressView().controlSize(.small)
                    Text("Connecting…").font(.hxBody)
                case .connected(let version)?:
                    StatusBadge(text: "Connected", tone: .ok)
                    Tag(version, mono: true)
                case .failed?:
                    StatusBadge(text: "Connection failed", tone: .error)
                case nil:
                    StatusBadge(text: "Not connected", tone: .neutral)
                }
                Spacer(minLength: 4)
            }
            if case .failed(let message)? = session?.state {
                Text(message).font(.hxCaption).foregroundStyle(theme.error).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(isSelected ? "Open overview" : "Open") {
                    state.select(profileID: profile.id)
                    state.navigation = .overview
                }
                .buttonStyle(.borderedProminent)
                if let session {
                    if case .failed = session.state {
                        Button("Retry") { Task { await session.reconnect() } }
                    }
                    Button("Disconnect") { state.disconnect(profileID: profile.id) }
                } else {
                    Button("Connect in background") { state.wsConnectInBackground(profileID: profile.id) }
                        .help("Opens a session and keeps the current cluster selected")
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private var facts: [(String, String)] {
        var pairs: [(String, String)] = [
            ("Context", profile.contextName),
            ("Cluster entry", profile.context.cluster),
            ("User entry", profile.context.user),
            ("Auth", profile.user?.methodDescription ?? "none"),
            ("TLS", profile.cluster?.insecureSkipTLSVerify == true ? "verification skipped" : (profile.cluster?.certificateAuthorityData != nil || profile.cluster?.certificateAuthority != nil ? "custom CA" : "system trust")),
            ("Namespace", profile.namespace),
        ]
        if let session, session.state.isConnected {
            let nodes = session.clusterFeed(.node)
            let pods = session.clusterFeed(.pod)
            pairs.append(("Nodes", nodes.isLoaded ? "\(nodes.count)" : "loading"))
            pairs.append(("Pods", pods.isLoaded ? "\(pods.count)" : "loading"))
            pairs.append(("Namespaces", "\(session.namespaces.count)"))
        }
        pairs.append(("Source", "\(profile.source.name) (\(profile.source.managed ? "managed copy" : "referenced file"))"))
        pairs.append(("File", profile.source.path))
        pairs.append(("Last connected", profile.preferences.lastConnected.map { WSFormat.dateTime.string(from: $0) } ?? "never"))
        return pairs
    }

    private func revert() {
        let preferences = profile.preferences
        alias = preferences.alias ?? ""
        environment = preferences.environment
        favourite = preferences.favorite
        useColor = preferences.colorHex != nil
        color = preferences.colorHex.flatMap { Color(hexString: $0) } ?? Color(nsColor: Palette.infoNS)
        contextName = profile.contextName
        namespace = preferences.defaultNamespace ?? profile.context.namespace ?? ""
    }

    private func save() {
        var preferences = profile.preferences
        let trimmedAlias = alias.trimmingCharacters(in: .whitespaces)
        let newName = contextName.trimmingCharacters(in: .whitespaces)
        let newNamespace = namespace.trimmingCharacters(in: .whitespaces)
        preferences.alias = trimmedAlias.isEmpty ? nil : trimmedAlias
        preferences.environment = environment
        preferences.favorite = favourite
        preferences.colorHex = useColor ? color.hexString : nil
        preferences.defaultNamespace = newNamespace.isEmpty ? nil : newNamespace
        do {
            if newName != profile.contextName || newNamespace != (profile.context.namespace ?? "") {
                var config = try state.configStore.loadConfig(for: profile.source)
                config.setNamespace(newNamespace.isEmpty ? nil : newNamespace, forContext: profile.contextName)
                if newName != profile.contextName {
                    config.renameContext(profile.contextName, to: newName)
                }
                try state.configStore.save(config, to: profile.source)
            }
            let newID = "\(profile.source.id.uuidString)::\(newName)"
            state.configStore.updatePreferences(preferences, for: newID)
            if newID != profile.id { state.disconnect(profileID: profile.id) }
            state.reloadProfiles()
            state.show("Saved \(preferences.alias ?? newName)")
            if newID != profile.id { onRenamed(newID) }
        } catch {
            state.show("Could not save: \(error.localizedDescription)", tone: .error)
        }
    }
}
