import AppKit
import HexoKit
import SwiftUI

enum HelmText {
    /// Helm prints "2024-03-07 10:15:30.123456 +0100 CET" in lists and RFC 3339 in history.
    static func date(_ text: String) -> Date? {
        let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        if let date = KubeDate.parse(clean) { return date }
        let parts = clean.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        var zone = String(parts[2])
        if zone.count == 5 { zone.insert(":", at: zone.index(zone.startIndex, offsetBy: 3)) }
        return KubeDate.parse("\(parts[0])T\(parts[1])\(zone)")
    }

    static func tone(_ status: String) -> StatusTone {
        let status = status.lowercased()
        if status == "deployed" { return .ok }
        if status.contains("fail") { return .error }
        if status.hasPrefix("pending") || status.contains("uninstall") { return .warning }
        if status == "superseded" { return .neutral }
        return .info
    }

    /// Splits "kube-prometheus-stack-58.2.1" into the chart name and its version.
    static func splitChart(_ chart: String) -> (name: String, version: String) {
        guard let range = chart.range(of: #"-v?\d+\.\d+(\.\d+)?([-+.][0-9A-Za-z.+-]*)?$"#, options: .regularExpression) else { return (chart, "") }
        return (String(chart[..<range.lowerBound]), String(chart[range.lowerBound...].dropFirst()))
    }
}

/// A release with its parsed update time, so sorting and ages never re-parse.
struct HelmReleaseRow: Identifiable {
    let release: HelmRelease
    let updated: Date?
    var id: String { release.id }
}

@Observable
final class HelmReleasesModel {
    let session: ClusterSession
    let list = HRFilteredList<HelmReleaseRow> { row in
        "\(row.release.name) \(row.release.namespace) \(row.release.chart) \(row.release.status) \(row.release.appVersion)"
    }
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error: String?
    private(set) var total = 0
    @ObservationIgnored private var everything: [HelmReleaseRow] = []
    @ObservationIgnored private var generation = 0

    init(session: ClusterSession) {
        self.session = session
    }

    func load() async {
        guard KubeCLI.helmAvailable else { return }
        generation += 1
        let token = generation
        loading = true
        let cli = session.cli
        do {
            let releases = try await cli.helmReleases()
            guard token == generation else { return }
            everything = releases.map { HelmReleaseRow(release: $0, updated: HelmText.date($0.updated)) }
            error = nil
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
        }
        loaded = true
        loading = false
        applyNamespace()
    }

    func applyNamespace() {
        total = everything.count
        if let namespace = session.namespace {
            list.set(everything.filter { $0.release.namespace == namespace })
        } else {
            list.set(everything)
        }
    }
}

struct HelmView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var model: HelmReleasesModel
    @ViewState private var selection: Set<String> = []
    @ViewState private var showDetail = true
    @ViewState private var installRequest: HelmInstallRequest?
    @ViewState private var uninstallTarget: HelmRelease?
    @ViewState private var preparingUpgrade = false
    @AppStorage("helm.detail.width") private var detailWidth = 560.0

    init(session: ClusterSession) {
        self.session = session
        _model = ViewState(initialValue: HelmReleasesModel(session: session))
    }

    private var selected: HelmRelease? {
        guard selection.count == 1 else { return nil }
        return model.list.row(id: selection.first)?.release
    }

    var body: some View {
        @Bindable var list = model.list
        Page("Helm Releases", subtitle: subtitle, symbol: "shippingbox") {
            if model.loading || preparingUpgrade { ProgressView().controlSize(.small) }
            SearchField(prompt: "Filter", text: $list.filter, width: 180)
            Button("Install Chart…") { installRequest = HelmInstallRequest(namespace: session.namespace) }
                .disabled(!KubeCLI.helmAvailable)
            IconButton("arrow.clockwise", help: "Reload") { Task { await model.load() } }
            IconButton("sidebar.right", help: showDetail ? "Hide details" : "Show details", tint: showDetail ? theme.accent : nil) { showDetail.toggle() }
        } content: {
            if !KubeCLI.helmAvailable {
                VStack(spacing: 0) {
                    ToolMissingBanner(tool: "Helm", install: "brew install helm").padding(Metrics.pagePadding)
                    EmptyState(symbol: "shippingbox", title: "Helm is needed to list releases", message: "Hexonetes runs your local helm binary against the selected kubeconfig context.")
                }
            } else {
                ResizableSplit(sideWidth: $detailWidth, showSide: showDetail && selected != nil, minSide: 420, minMain: 360) {
                    tableArea.background(theme.surface)
                } side: {
                    if let release = selected {
                        HelmReleaseDetail(session: session, release: release, onUpgrade: { upgrade(release) }, onUninstall: { uninstallTarget = release }, onClose: { showDetail = false }, onChanged: { Task { await model.load() } })
                            .id(release.id)
                    }
                }
            }
        }
        .task { await model.load() }
        .onChange(of: session.namespace) {
            selection = []
            model.applyNamespace()
        }
        .sheet(item: $installRequest) { request in
            HelmInstallSheet(request: request) { Task { await model.load() } }
        }
        .confirm($uninstallTarget, title: { "Uninstall \($0.name)?" }, message: { "Removes release \($0.name) and every resource it created in \($0.namespace). This cannot be undone." }, confirmTitle: "Uninstall") { release in
            let cli = session.cli
            state.perform("Uninstalled \(release.name)") {
                try await cli.helmUninstall(release: release.name, namespace: release.namespace)
                selection = []
                await model.load()
            }
        }
    }

    private var subtitle: String {
        let scope = session.namespace ?? "all namespaces"
        guard model.loaded, model.error == nil else { return scope }
        return "\(model.list.countText) · \(scope)"
    }

    @ViewBuilder
    private var tableArea: some View {
        let list = model.list
        if let error = model.error, list.all.isEmpty {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not list releases", message: error) {
                Button("Retry") { Task { await model.load() } }
            }
        } else if !model.loaded {
            LoadingView(text: "Loading releases…")
        } else if list.all.isEmpty {
            if model.total > 0, let namespace = session.namespace {
                EmptyState(symbol: "shippingbox", title: "No releases in \(namespace)", message: "\(model.total) releases exist in other namespaces.") {
                    Button("Show All Namespaces") { session.namespace = nil }
                }
            } else {
                EmptyState(symbol: "shippingbox", title: "No Helm releases", message: "Nothing has been installed with Helm on this cluster yet. Install a chart, or pick one from Helm Charts.") {
                    Button("Install Chart…") { installRequest = HelmInstallRequest(namespace: session.namespace) }.buttonStyle(.borderedProminent)
                    Button("Browse Charts") { state.navigation = .helmCharts }
                }
            }
        } else if list.rows.isEmpty {
            EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No release matches “\(list.filter)”.") {
                Button("Clear Filter") { list.filter = "" }
            }
        } else {
            DataTable(
                rows: list.rows,
                revision: list.revision,
                columns: columns,
                selection: $selection,
                defaultSort: TableSort(column: "Release"),
                autosaveName: "helm.releases",
                allowsMultipleSelection: false,
                onOpen: { row in
                    selection = [row.id]
                    showDetail = true
                },
                menu: { targets in
                    guard let release = targets.first?.release else { return [] }
                    return [
                        .item("Details", symbol: "info.circle") {
                            selection = [release.id]
                            showDetail = true
                        },
                        .item("Upgrade…", symbol: "arrow.up.circle") { upgrade(release) },
                        .divider,
                        .item("Copy Name", symbol: "doc.on.doc") { state.copy(release.name) },
                        .item("Copy helm status Command") {
                            state.copy("helm status \(release.name) -n \(release.namespace) --kube-context \(KubeCLI.shellQuote(session.profile.contextName))")
                        },
                        .divider,
                        .item("Uninstall…", symbol: "trash", destructive: true) { uninstallTarget = release },
                    ]
                }
            )
        }
    }

    private var columns: [TableColumn<HelmReleaseRow>] {
        var result: [TableColumn<HelmReleaseRow>] = [.text("Release", width: 220) { $0.release.name }]
        if session.namespace == nil {
            result.append(.text("Namespace", width: 140, secondary: true) { $0.release.namespace })
        }
        result += [
            .status("Status", width: 120) { ($0.release.status, HelmText.tone($0.release.status)) },
            .text("Chart", width: 220) { $0.release.chart },
            .text("App version", width: 100, secondary: true) { $0.release.appVersion },
            .number("Rev", width: 48) { Double($0.release.revision) ?? 0 },
            hrAgeColumn("Updated", width: 80) { $0.updated },
        ]
        return result
    }

    /// Opens the install sheet pre-filled with the release's chart, namespace and user-supplied values.
    private func upgrade(_ release: HelmRelease) {
        guard !preparingUpgrade else { return }
        preparingUpgrade = true
        let cli = session.cli
        Task {
            let (name, version) = HelmText.splitChart(release.chart)
            async let valuesResult = try? cli.helm(["get", "values", release.name, "-n", release.namespace, "-o", "yaml"])
            async let matches = try? HelmRepoClient.searchRepos(name)
            var values = await valuesResult.flatMap { $0.succeeded ? $0.output : nil } ?? ""
            if values.trimmingCharacters(in: .whitespacesAndNewlines) == "null" { values = "" }
            let candidates = (await matches ?? []).filter { $0.name.split(separator: "/").last.map(String.init) == name }
            let reference = candidates.first?.name
            let note: String
            if let reference, candidates.count == 1 {
                note = "Helm does not record where a release came from. \(reference) from your repositories matches \(release.chart); change it if the release was installed from somewhere else."
            } else if candidates.count > 1 {
                note = "Several of your repositories have a chart named \(name) (\(candidates.map(\.name).joined(separator: ", "))). Make sure the chart field points at the right one."
            } else {
                note = "None of your Helm repositories has a chart named \(name). Enter the chart as repo/chart, add a repository URL, or use an oci:// reference."
            }
            installRequest = HelmInstallRequest(chart: reference ?? name, version: version, release: release.name, namespace: release.namespace, values: values, isUpgrade: true, note: note)
            preparingUpgrade = false
        }
    }
}

/// Values, manifest and history of one release.
struct HelmReleaseDetail: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let release: HelmRelease
    let onUpgrade: () -> Void
    let onUninstall: () -> Void
    let onClose: () -> Void
    let onChanged: () -> Void
    @ViewState private var tab = Tab.values
    @ViewState private var text = ""
    @ViewState private var history: [HelmRevision] = []
    @ViewState private var historyFilter = ""
    @ViewState private var revisionSelection: Set<Int> = []
    @ViewState private var loading = false
    @ViewState private var error: String?
    @ViewState private var rollbackTarget: HelmRevision?

    enum Tab: String { case values, manifest, history }

    var body: some View {
        VStack(spacing: 0) {
            HRSideHeader(release.name, caption: "\(release.namespace) · \(release.chart)", onClose: onClose) {
                StatusBadge(text: release.status, tone: HelmText.tone(release.status))
            }
            HStack(spacing: 8) {
                Button("Upgrade…", action: onUpgrade)
                    .buttonStyle(.borderedProminent)
                    .help("Opens the install sheet with this release's chart, namespace and values")
                Tag("rev \(release.revision)", mono: true)
                if !release.appVersion.isEmpty { Tag("app \(release.appVersion)", mono: true) }
                Spacer(minLength: 0)
                Button("Uninstall…", role: .destructive, action: onUninstall)
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(height: 40)
            Hairline()
            HStack(spacing: 6) {
                TabBar(items: [(Tab.values, "Values"), (Tab.manifest, "Manifest"), (Tab.history, "History")], selection: $tab)
                if loading { ProgressView().controlSize(.small) }
                if tab == .history {
                    SearchField(prompt: "Filter", text: $historyFilter, width: 130)
                } else {
                    CopyButton(text: text, help: "Copy")
                }
                IconButton("arrow.clockwise", help: "Reload") { Task { await load() } }
            }
            .padding(.trailing, 8)
            Hairline()
            content
        }
        .background(theme.canvas)
        .task(id: tab) { await load() }
        .confirm($rollbackTarget, title: { "Roll back \(release.name) to revision \($0.revision)?" }, message: { "Helm re-applies the manifest of revision \($0.revision) (\($0.chart)) as a new revision in \(release.namespace)." }, confirmTitle: "Roll Back") { revision in
            let cli = session.cli
            let release = release
            state.perform("Rolled back \(release.name) to revision \(revision.revision)") {
                try await cli.helmRollback(release: release.name, namespace: release.namespace, revision: revision.revision)
                onChanged()
                await load()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not load \(tab.rawValue)", message: error) {
                Button("Retry") { Task { await load() } }
            }
        } else if tab == .history {
            historyTable
        } else if text.isEmpty, loading {
            LoadingView()
        } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            EmptyState(symbol: "doc.text", title: tab == .values ? "No values" : "Empty manifest", message: tab == .values ? "This release uses only the chart defaults." : "The release rendered no resources.")
        } else {
            CodeEditor(text: .constant(text), editable: false)
        }
    }

    private var filteredHistory: [HelmRevision] {
        let needle = historyFilter.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return history }
        return history.filter { "\($0.revision) \($0.status) \($0.chart) \($0.description ?? "")".localizedCaseInsensitiveContains(needle) }
    }

    @ViewBuilder
    private var historyTable: some View {
        let rows = filteredHistory
        if history.isEmpty {
            if loading { LoadingView() } else { EmptyState(symbol: "clock.arrow.circlepath", title: "No history", message: "Helm kept no earlier revisions of this release.") }
        } else if rows.isEmpty {
            EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No revision matches “\(historyFilter)”.") {
                Button("Clear Filter") { historyFilter = "" }
            }
        } else {
            VStack(spacing: 0) {
                DataTable(
                    rows: rows,
                    columns: [
                        .number("Rev", width: 44) { Double($0.revision) },
                        .status("Status", width: 110) { ($0.status, HelmText.tone($0.status)) },
                        .text("Chart", width: 170) { $0.chart },
                        hrAgeColumn("Updated", width: 70) { HelmText.date($0.updated) },
                        .text("Description", width: 260, secondary: true) { $0.description ?? "" },
                    ],
                    selection: $revisionSelection,
                    defaultSort: TableSort(column: "Rev", ascending: false),
                    autosaveName: "helm.history",
                    allowsMultipleSelection: false,
                    menu: { targets in
                        guard let revision = targets.first else { return [] }
                        return [
                            .item("Roll Back to Revision \(revision.revision)…", symbol: "arrow.uturn.backward", disabled: isCurrent(revision)) { rollbackTarget = revision },
                        ]
                    }
                )
                .background(theme.surface)
                if let revision = history.first(where: { revisionSelection.contains($0.revision) }) {
                    Hairline()
                    HStack(spacing: 10) {
                        Text(verbatim: isCurrent(revision) ? "Revision \(revision.revision) is the current one." : "Revision \(revision.revision) · \(revision.chart)")
                            .font(.hxBody)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Roll Back…", role: .destructive) { rollbackTarget = revision }
                            .controlSize(.small)
                            .disabled(isCurrent(revision))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                }
            }
        }
    }

    private func isCurrent(_ revision: HelmRevision) -> Bool {
        String(revision.revision) == release.revision
    }

    private func load() async {
        let cli = session.cli
        let current = tab
        loading = true
        error = nil
        if current != .history { text = "" }
        do {
            switch current {
            case .values:
                let loaded = try await cli.helmValues(release: release.name, namespace: release.namespace)
                guard current == tab, !Task.isCancelled else { return }
                text = loaded.trimmingCharacters(in: .whitespacesAndNewlines) == "null" ? "" : loaded
            case .manifest:
                let loaded = try await cli.helmManifest(release: release.name, namespace: release.namespace)
                guard current == tab, !Task.isCancelled else { return }
                text = loaded
            case .history:
                let loaded = try await cli.helmHistory(release: release.name, namespace: release.namespace)
                guard current == tab, !Task.isCancelled else { return }
                history = loaded
            }
            error = nil
        } catch {
            guard current == tab, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }
}
