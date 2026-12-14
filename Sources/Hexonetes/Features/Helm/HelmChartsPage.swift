import AppKit
import HexoKit
import SwiftUI

@Observable
final class HelmChartsModel {
    enum Source: Int { case repositories, hub }

    private(set) var repositories: [HelmRepository] = []
    private(set) var repositoriesLoaded = false
    var repository: HelmRepository.ID?
    let charts = HRFilteredList<HelmChart> { "\($0.name) \($0.version) \($0.appVersion) \($0.description)" }
    var query = ""
    var source = Source.repositories
    var selection: HelmChart.ID?
    /// Where the charts in the table came from; the picker may already show something else.
    private(set) var resultSource = Source.repositories
    private(set) var resultQuery: String?
    private(set) var searching = false
    private(set) var error: String?
    private(set) var updating = false
    @ObservationIgnored private var generation = 0

    var selectedChart: HelmChart? { charts.row(id: selection) }

    func loadRepositories() async {
        guard KubeCLI.helmAvailable else { return }
        repositories = ((try? await HelmRepoClient.repositories()) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        repositoriesLoaded = true
        if let repository, !repositories.contains(where: { $0.id == repository }) { self.repository = nil }
    }

    /// Lists every chart of one of the user's repositories.
    func browse(_ repository: HelmRepository) {
        source = .repositories
        query = repository.name + "/"
        search()
    }

    func search() {
        guard KubeCLI.helmAvailable else { return }
        generation += 1
        let token = generation
        let keyword = query.trimmingCharacters(in: .whitespaces)
        let from = source
        searching = true
        Task {
            do {
                let found = from == .hub ? try await HelmRepoClient.searchHub(keyword) : try await HelmRepoClient.searchRepos(keyword)
                guard token == generation else { return }
                charts.set(found)
                charts.filter = ""
                error = nil
            } catch {
                guard token == generation else { return }
                charts.set([])
                self.error = error.localizedDescription
            }
            selection = nil
            resultSource = from
            resultQuery = keyword
            searching = false
        }
    }

    func updateRepositories() async throws {
        updating = true
        defer { updating = false }
        _ = try await HelmRepoClient.update()
    }
}

struct HelmChartsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var model = HelmChartsModel()
    @ViewState private var addingRepository = false
    @ViewState private var removeTarget: HelmRepository?
    @ViewState private var installRequest: HelmInstallRequest?
    @AppStorage("charts.detail.width") private var detailWidth = 520.0

    var body: some View {
        @Bindable var model = model
        Page("Helm Charts", subtitle: subtitle, symbol: "books.vertical") {
            if model.searching || model.updating { ProgressView().controlSize(.small) }
            Picker("", selection: $model.source) {
                Text("My Repos").tag(HelmChartsModel.Source.repositories)
                Text("Artifact Hub").tag(HelmChartsModel.Source.hub)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
            .help("Search the repositories on this Mac, or every public chart on Artifact Hub")
            SearchField(prompt: "Search charts, Return to run", text: $model.query, width: 230) { model.search() }
            IconButton("arrow.triangle.2.circlepath", help: "Update repository indexes (helm repo update)") { updateAndSearch() }
            .disabled(!KubeCLI.helmAvailable || model.updating)
            Button("Install Chart…") { installRequest = HelmInstallRequest() }
                .disabled(!KubeCLI.helmAvailable)
        } content: {
            VStack(spacing: 0) {
                if !KubeCLI.helmAvailable {
                    ToolMissingBanner(tool: "Helm", install: "brew install helm").padding(Metrics.pagePadding)
                    Hairline()
                }
                HStack(spacing: 0) {
                    repositoriesPane.frame(width: 230)
                    Hairline(vertical: true)
                    ResizableSplit(sideWidth: $detailWidth, showSide: model.selectedChart != nil, minSide: 400, minMain: 360) {
                        chartsPane.background(theme.surface)
                    } side: {
                        if let chart = model.selectedChart {
                            HelmChartDetail(chart: chart, fromHub: model.resultSource == .hub, onInstall: { install(chart) }, onClose: { model.selection = nil })
                                .id(chart.id)
                        }
                    }
                }
            }
        }
        .task {
            await model.loadRepositories()
            if model.resultQuery == nil, model.repository == nil, let first = model.repositories.first {
                model.repository = first.id
            }
        }
        .onChange(of: model.repository) { _, new in
            if let repository = model.repositories.first(where: { $0.id == new }) { model.browse(repository) }
        }
        .onChange(of: model.source) {
            if !model.query.trimmingCharacters(in: .whitespaces).isEmpty { model.search() }
        }
        .sheet(isPresented: $addingRepository, onDismiss: { Task { await model.loadRepositories() } }) { AddHelmRepoSheet() }
        .sheet(item: $installRequest) { request in HelmInstallSheet(request: request) }
        .confirm($removeTarget, title: { "Remove repository \($0.name)?" }, message: { "Runs helm repo remove \($0.name). Installed releases are not affected, and you can add the repository again later." }, confirmTitle: "Remove") { repository in
            state.perform("Removed \(repository.name)", notify: false) {
                try await HelmRepoClient.remove(repository.name)
                await model.loadRepositories()
            }
        }
    }

    private var subtitle: String {
        let count = model.repositories.count
        return count == 1 ? "1 repository" : "\(count) repositories"
    }

    private var repositoriesPane: some View {
        @Bindable var model = model
        return ListPane(title: "Repositories", items: model.repositories, selection: $model.repository, onAdd: { addingRepository = true }, menu: { repository in
            [
                .item("List Charts", symbol: "list.bullet") {
                    if model.repository == repository.id { model.browse(repository) } else { model.repository = repository.id }
                },
                .item("Copy URL", symbol: "doc.on.doc") { state.copy(repository.url) },
                .divider,
                .item("Remove…", symbol: "trash", destructive: true) { removeTarget = repository },
            ]
        }) { repository in
            VStack(alignment: .leading, spacing: 1) {
                Text(repository.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(repository.url).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .help(repository.url)
        }
        .overlay {
            if model.repositoriesLoaded, model.repositories.isEmpty {
                VStack(spacing: 8) {
                    Text("No repositories yet").font(.system(size: 12.5, weight: .semibold))
                    Text("Add bitnami, prometheus-community or your own, or search Artifact Hub without adding anything.")
                        .font(.hxCaption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Add Repository…") { addingRepository = true }.controlSize(.small)
                }
                .padding(16)
            }
        }
    }

    private var chartsPane: some View {
        @Bindable var list = model.charts
        return VStack(spacing: 0) {
            HRPaneHeader("Charts", detail: resultCaption) {
                SearchField(prompt: "Filter results", text: $list.filter, width: 160)
            }
            if model.searching, list.all.isEmpty {
                LoadingView(text: model.source == .hub ? "Searching Artifact Hub…" : "Searching repositories…")
            } else if let error = model.error {
                EmptyState(symbol: "exclamationmark.triangle", title: "Search failed", message: error) {
                    Button("Retry") { model.search() }
                }
            } else if model.resultQuery == nil {
                EmptyState(symbol: "magnifyingglass", title: "Search for a chart", message: "Pick a repository on the left to list its charts, or type a keyword such as postgres or gpu-operator and press Return. Artifact Hub searches public charts without adding a repository.") {
                    Button("Add Repository…") { addingRepository = true }
                }
            } else if list.all.isEmpty {
                EmptyState(symbol: "books.vertical", title: "No charts found", message: model.resultSource == .hub ? "Artifact Hub has nothing matching “\(model.resultQuery ?? "")”." : "Your repositories have nothing matching “\(model.resultQuery ?? "")”. Update the repository indexes or try Artifact Hub.") {
                    if model.resultSource == .repositories {
                        Button("Update Indexes") { updateAndSearch() }.disabled(model.updating)
                        Button("Search Artifact Hub") { model.source = .hub }
                    }
                }
            } else if list.rows.isEmpty {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No result matches “\(list.filter)”.") {
                    Button("Clear Filter") { list.filter = "" }
                }
            } else {
                DataTable(
                    rows: list.rows,
                    revision: list.revision,
                    columns: [
                        .text("Chart", width: 260) { $0.name },
                        .text("Version", width: 90, mono: true) { $0.version },
                        .text("App version", width: 100, secondary: true) { $0.appVersion },
                        .text("Description", width: 520, secondary: true) { $0.description },
                    ],
                    selection: hrSingle({ model.selection }, { model.selection = $0 }),
                    autosaveName: "helm.charts",
                    allowsMultipleSelection: false,
                    onOpen: { chart in model.selection = chart.id },
                    menu: { targets in
                        guard let chart = targets.first else { return [] }
                        return [
                            .item("Show Values and README", symbol: "doc.text") { model.selection = chart.id },
                            .item("Install…", symbol: "arrow.down.circle") { install(chart) },
                            .divider,
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(chart.name) },
                        ]
                    }
                )
            }
        }
    }

    private var resultCaption: String? {
        guard let query = model.resultQuery, model.error == nil else { return nil }
        let origin = model.resultSource == .hub ? "Artifact Hub" : "my repos"
        return "\(model.charts.countText) · \(origin)\(query.isEmpty ? "" : " · “\(query)”")"
    }

    /// A repository that was added but never updated has no local index, so searches come back empty.
    private func updateAndSearch() {
        state.perform("Helm repositories updated", notify: false) {
            try await model.updateRepositories()
            model.search()
        }
    }

    private func install(_ chart: HelmChart) {
        if model.resultSource == .hub, let repo = chart.repositoryURL {
            installRequest = HelmInstallRequest(chart: String(chart.name.split(separator: "/").last ?? ""), repo: repo, version: chart.version)
        } else {
            installRequest = HelmInstallRequest(chart: chart.name, version: chart.version)
        }
    }
}

/// Default values, README and metadata of one chart.
struct HelmChartDetail: View {
    @Environment(\.theme) private var theme
    let chart: HelmChart
    let fromHub: Bool
    let onInstall: () -> Void
    let onClose: () -> Void
    @ViewState private var tab = "values"
    @ViewState private var text = ""
    @ViewState private var loading = false
    @ViewState private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HRSideHeader(chart.name, caption: chart.description, onClose: onClose) {
                Tag(chart.version, mono: true)
            }
            HStack(spacing: 8) {
                Button("Install…", action: onInstall).buttonStyle(.borderedProminent)
                if !chart.appVersion.isEmpty { Tag("app \(chart.appVersion)", mono: true) }
                if fromHub, let url = chart.repositoryURL {
                    Text("Installs straight from \(url)")
                        .font(.hxCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("No need to add the repository first")
                }
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(height: 40)
            Hairline()
            HStack(spacing: 6) {
                TabBar(items: [("values", "Values"), ("readme", "README"), ("chart", "Chart")], selection: $tab)
                if loading { ProgressView().controlSize(.small) }
                CopyButton(text: text, help: "Copy")
            }
            .padding(.trailing, 8)
            Hairline()
            if let error {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not load \(tab)", message: error) {
                    Button("Retry") { Task { await load() } }
                }
            } else if text.isEmpty {
                if loading { LoadingView() } else { EmptyState(symbol: "doc.text", title: "Nothing to show", message: "The chart has no \(tab).") }
            } else {
                CodeEditor(text: .constant(text), editable: false, language: tab == "readme" ? .plain : .yaml)
            }
        }
        .background(theme.canvas)
        .task(id: tab) { await load() }
    }

    private func load() async {
        let what = tab
        let name = fromHub ? String(chart.name.split(separator: "/").last ?? "") : chart.name
        loading = true
        error = nil
        text = ""
        do {
            let loaded = try await HelmRepoClient.show(what, chart: name, version: chart.version, repo: fromHub ? chart.repositoryURL : nil)
            guard what == tab, !Task.isCancelled else { return }
            text = loaded
        } catch {
            guard what == tab, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct AddHelmRepoSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var url = ""
    @ViewState private var username = ""
    @ViewState private var password = ""
    @ViewState private var busy = false
    @ViewState private var error: String?

    private static let presets: [(String, String)] = [
        ("bitnami", "https://charts.bitnami.com/bitnami"),
        ("prometheus-community", "https://prometheus-community.github.io/helm-charts"),
        ("grafana", "https://grafana.github.io/helm-charts"),
        ("ingress-nginx", "https://kubernetes.github.io/ingress-nginx"),
        ("jetstack", "https://charts.jetstack.io"),
        ("nvidia", "https://helm.ngc.nvidia.com/nvidia"),
        ("kuberay", "https://ray-project.github.io/kuberay-helm/"),
        ("argo", "https://argoproj.github.io/argo-helm"),
        ("kserve", "oci://ghcr.io/kserve/charts"),
        ("community-charts", "https://community-charts.github.io/helm-charts"),
        ("seaweedfs", "https://seaweedfs.github.io/seaweedfs/helm"),
        ("metrics-server", "https://kubernetes-sigs.github.io/metrics-server/"),
    ]

    private var isOCI: Bool { url.hasPrefix("oci://") }

    var body: some View {
        SheetScaffold("Add Helm repository", subtitle: "Runs helm repo add on this Mac.", primaryTitle: "Add", primaryDisabled: name.isEmpty || url.isEmpty || isOCI || !KubeCLI.helmAvailable, busy: busy, width: 520, onPrimary: add) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Preset") {
                    Picker("", selection: Binding<String?>(get: { nil }, set: { chosen in
                        if let preset = Self.presets.first(where: { $0.0 == chosen }) {
                            name = preset.0
                            url = preset.1
                        }
                    })) {
                        Text("Choose a well-known repository").tag(String?.none)
                        ForEach(Self.presets, id: \.0) { Text($0.0).tag(String?.some($0.0)) }
                    }
                    .labelsHidden()
                }
                FormField("Name") { TextField("bitnami", text: $name).textFieldStyle(.roundedBorder) }
                FormField("URL") { TextField("https://charts.example.com", text: $url).textFieldStyle(.roundedBorder) }
                HStack(alignment: .top, spacing: 12) {
                    FormField("Username") { TextField("Private repositories only", text: $username).textFieldStyle(.roundedBorder) }
                    FormField("Password or token") { SecureField("Optional", text: $password).textFieldStyle(.roundedBorder) }
                }
                if isOCI {
                    InlineBanner(tone: .info, title: "OCI registries need no repository", message: "Install the chart directly with its oci:// reference from Install Chart.")
                }
                if let error {
                    InlineBanner(tone: .error, title: "Could not add the repository", message: error)
                }
            }
            .padding(18)
        }
    }

    private func add() {
        busy = true
        error = nil
        let name = name.trimmingCharacters(in: .whitespaces)
        let url = url.trimmingCharacters(in: .whitespaces)
        let username = username
        let password = password
        Task {
            do {
                try await HelmRepoClient.add(name: name, url: url, username: username, password: password)
                state.show("Added repository \(name)")
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
