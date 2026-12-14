import AppKit
import HexoKit
import SwiftUI

/// Registries, repositories, tags and the selected tag's manifest. Stale replies are dropped by generation.
@Observable
final class ImageRegistryModel {
    private(set) var registries: [ImageRegistryConfig] = []
    var selection: ImageRegistryConfig.ID? {
        didSet { if selection != oldValue { connect() } }
    }
    let repositories = HRFilteredList<RegistryRepository> { "\($0.name) \($0.description ?? "")" }
    let tags = HRFilteredList<RegistryTag> { "\($0.name) \($0.platforms.joined(separator: " "))" }
    var repository: RegistryRepository.ID? {
        didSet { if repository != oldValue { loadTags() } }
    }
    var tag: RegistryTag.ID? {
        didSet { if tag != oldValue { loadDetail() } }
    }
    private(set) var detail: RegistryTag?
    private(set) var loadingRepositories = false
    private(set) var loadingTags = false
    private(set) var loadingDetail = false
    private(set) var repositoryError: String?
    private(set) var tagError: String?
    @ObservationIgnored private var workspace: WorkspaceStore?
    @ObservationIgnored private var client: ImageRegistryClient?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tagGeneration = 0
    @ObservationIgnored private var detailGeneration = 0

    var config: ImageRegistryConfig? { registries.first { $0.id == selection } }

    func attach(_ workspace: WorkspaceStore) {
        guard self.workspace == nil else { return }
        self.workspace = workspace
        registries = workspace.snapshot.imageRegistries
        selection = registries.first?.id
    }

    func save(_ config: ImageRegistryConfig, secret: String?) {
        config.storeSecret(secret)
        workspace?.update { data in
            if let index = data.imageRegistries.firstIndex(where: { $0.id == config.id }) {
                data.imageRegistries[index] = config
            } else {
                data.imageRegistries.append(config)
            }
        }
        registries = workspace?.snapshot.imageRegistries ?? registries
        if selection == config.id { connect() } else { selection = config.id }
    }

    func remove(_ config: ImageRegistryConfig) {
        config.storeSecret(nil)
        workspace?.update { $0.imageRegistries.removeAll { $0.id == config.id } }
        registries = workspace?.snapshot.imageRegistries ?? []
        if selection == config.id { selection = registries.first?.id }
    }

    func connect() {
        generation += 1
        repositories.set([])
        repositories.filter = ""
        repositoryError = nil
        loadingRepositories = false
        repository = nil
        clearTags()
        guard let config else {
            client = nil
            return
        }
        client = ImageRegistryClient(config: config)
        reloadRepositories()
    }

    func reloadRepositories() {
        guard let client else { return }
        let token = generation
        loadingRepositories = true
        Task {
            do {
                let list = try await client.repositories()
                guard token == generation else { return }
                repositories.set(list)
                repositoryError = nil
                if repository == nil || !list.contains(where: { $0.id == repository }) { repository = list.first?.id }
            } catch {
                guard token == generation else { return }
                repositoryError = error.localizedDescription
            }
            loadingRepositories = false
        }
    }

    private func clearTags() {
        tagGeneration += 1
        detailGeneration += 1
        tags.set([])
        tags.filter = ""
        tagError = nil
        loadingTags = false
        loadingDetail = false
        detail = nil
        tag = nil
    }

    func loadTags() {
        clearTags()
        guard let client, let repository else { return }
        let token = tagGeneration
        loadingTags = true
        Task {
            do {
                let list = try await client.tags(for: repository)
                guard token == tagGeneration else { return }
                tags.set(list)
                tag = list.first?.id
            } catch {
                guard token == tagGeneration else { return }
                tagError = error.localizedDescription
            }
            loadingTags = false
        }
    }

    private func loadDetail() {
        detailGeneration += 1
        guard let client, let repository, let base = tags.row(id: tag) else {
            detail = nil
            loadingDetail = false
            return
        }
        detail = base
        let token = detailGeneration
        loadingDetail = true
        Task {
            let described = try? await client.describe(repository: repository, tag: base.name)
            guard token == detailGeneration else { return }
            if var merged = described {
                merged.updated = base.updated
                if merged.size == nil || merged.size == 0 { merged.size = base.size }
                if merged.platforms.isEmpty { merged.platforms = base.platforms }
                if merged.digest == nil { merged.digest = base.digest }
                detail = merged
            }
            loadingDetail = false
        }
    }

    func deleteManifest(repository: String, digest: String) async throws {
        guard let client else { return }
        try await client.delete(repository: repository, digest: digest)
        if self.repository == repository { loadTags() }
    }

    func reference(repository: String, tag: String) -> String {
        guard let config else { return "\(repository):\(tag)" }
        if config.kind == .dockerHub {
            return repository.hasPrefix("library/") ? "\(repository.dropFirst(8)):\(tag)" : "\(repository):\(tag)"
        }
        return "\(config.host)/\(repository):\(tag)"
    }
}

struct ImageRegistriesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var model = ImageRegistryModel()
    @ViewState private var editing: ImageRegistryConfig?
    @ViewState private var removeTarget: ImageRegistryConfig?
    @ViewState private var deleteTarget: DeleteRequest?
    @ViewState private var showDetail = true
    @AppStorage("images.detail.width") private var detailWidth = 340.0

    struct DeleteRequest {
        let repository: String
        let tag: String
        let digest: String
    }

    private var blank: ImageRegistryConfig {
        ImageRegistryConfig(name: "", kind: .dockerHub, url: ImageRegistryKind.dockerHub.defaultURL)
    }

    var body: some View {
        @Bindable var model = model
        Page("Image Registries", subtitle: subtitle, symbol: "archivebox") {
            if let config = model.config {
                if model.loadingRepositories || model.loadingTags { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", help: "Reload repositories") { model.reloadRepositories() }
                IconButton("slider.horizontal.3", help: "Edit \(config.name)") { editing = config }
                IconButton("sidebar.right", help: showDetail ? "Hide tag details" : "Show tag details", tint: showDetail ? theme.accent : nil) { showDetail.toggle() }
            }
            Button("Add Registry…") { editing = blank }
        } content: {
            if model.registries.isEmpty {
                EmptyState(symbol: "archivebox", title: "No image registries", message: "Add Docker Hub, GHCR, Harbor, Quay, ECR, Artifact Registry or any OCI registry to browse repositories, tags, digests and platforms. Credentials are stored encrypted on this Mac, and existing docker login credentials are reused.") {
                    Button("Add Registry…") { editing = blank }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 0) {
                    ListPane(title: "Registries", items: model.registries, selection: $model.selection, onAdd: { editing = blank }, menu: { registry in
                        [
                            .item("Edit…", symbol: "slider.horizontal.3") { editing = registry },
                            .item("Copy URL", symbol: "doc.on.doc") { state.copy(registry.url) },
                            .divider,
                            .item("Remove…", symbol: "trash", destructive: true) { removeTarget = registry },
                        ]
                    }) { registry in
                        HStack(spacing: 8) {
                            Image(systemName: registry.kind.symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(registry.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Text(registry.host).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .frame(width: 210)
                    Hairline(vertical: true)
                    if model.config != nil {
                        browser
                    } else {
                        EmptyState(symbol: "archivebox", title: "Select a registry", message: "Pick a registry on the left to browse it.")
                    }
                }
            }
        }
        .onAppear { model.attach(state.workspace) }
        .sheet(item: $editing) { registry in
            ImageRegistryEditor(config: registry) { updated, secret in model.save(updated, secret: secret) }
        }
        .confirm($removeTarget, title: { "Remove \($0.name)?" }, message: { _ in "The registry and its stored credentials are removed from Hexonetes. Nothing changes on the registry itself." }, confirmTitle: "Remove") { registry in
            model.remove(registry)
        }
        .confirm($deleteTarget, title: { "Delete \($0.repository):\($0.tag)?" }, message: { "Deletes manifest \($0.digest) and every tag that points at it. The registry must allow deletes. This cannot be undone." }, confirmTitle: "Delete Manifest") { request in
            state.perform("Deleted \(request.repository):\(request.tag)", notify: false) {
                try await model.deleteManifest(repository: request.repository, digest: request.digest)
            }
        }
    }

    private var subtitle: String {
        guard let config = model.config else { return "\(model.registries.count) configured" }
        return "\(config.kind.title) · \(config.url)"
    }

    private var hasRepositoryStats: Bool { model.config?.kind == .dockerHub }

    private var browser: some View {
        ResizableSplit(sideWidth: $detailWidth, showSide: showDetail && model.detail != nil, minSide: 300, minMain: 560) {
            HStack(spacing: 0) {
                repositoriesPane.frame(width: 280)
                Hairline(vertical: true)
                tagsPane
            }
            .background(theme.surface)
        } side: {
            if let detail = model.detail, let repository = model.repository {
                tagDetail(detail, repository: repository)
            }
        }
    }

    // MARK: Repositories

    private var repositoriesPane: some View {
        @Bindable var list = model.repositories
        return VStack(spacing: 0) {
            HRPaneHeader("Repositories", detail: list.all.isEmpty ? nil : list.countText) {
                SearchField(prompt: "Filter", text: $list.filter, width: 104)
            }
            if let error = model.repositoryError, list.all.isEmpty {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not list repositories", message: error) {
                    Button("Retry") { model.reloadRepositories() }
                    if let config = model.config { Button("Edit Registry…") { editing = config } }
                }
            } else if list.all.isEmpty {
                if model.loadingRepositories {
                    LoadingView(text: "Loading repositories…")
                } else {
                    EmptyState(symbol: "tray", title: "No repositories", message: "This account has none, or the registry hides its catalog. Add repository names in the registry settings.") {
                        if let config = model.config { Button("Edit Registry…") { editing = config } }
                    }
                }
            } else if list.rows.isEmpty {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No repository matches “\(list.filter)”.") {
                    Button("Clear Filter") { list.filter = "" }
                }
            } else {
                DataTable(
                    rows: list.rows,
                    revision: list.revision,
                    columns: repositoryColumns,
                    selection: hrSingle({ model.repository }, { if let id = $0 { model.repository = id } }),
                    autosaveName: "images.repositories",
                    allowsMultipleSelection: false,
                    menu: { targets in
                        guard let target = targets.first else { return [] }
                        return [.item("Copy Name", symbol: "doc.on.doc") { state.copy(target.name) }]
                    }
                )
            }
        }
    }

    private var repositoryColumns: [TableColumn<RegistryRepository>] {
        var columns: [TableColumn<RegistryRepository>] = [
            TableColumn("Repository", width: hasRepositoryStats ? 170 : 236, minWidth: 100, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { repository in
                repository.isPrivate == true ? .symbol("lock.fill", repository.name, .warning) : .mono(repository.name)
            },
        ]
        if hasRepositoryStats {
            columns.append(.number("Pulls", width: 54, format: { Int($0).formatted(.number.notation(.compactName)) }) { Double($0.pullCount ?? 0) })
            columns.append(.number("Stars", width: 54, format: { Int($0).formatted(.number.notation(.compactName)) }) { Double($0.starCount ?? 0) })
            columns.append(hrAgeColumn("Updated", width: 70) { $0.updated })
        }
        return columns
    }

    // MARK: Tags

    private var tagsPane: some View {
        @Bindable var list = model.tags
        return VStack(spacing: 0) {
            HRPaneHeader("Tags", detail: tagsCaption(list)) {
                SearchField(prompt: "Filter", text: $list.filter, width: 140)
            }
            if model.repository == nil {
                EmptyState(symbol: "tag", title: "Select a repository", message: "Its tags, sizes and platforms appear here.")
            } else if let error = model.tagError, list.all.isEmpty {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not list tags", message: error) {
                    Button("Retry") { model.loadTags() }
                }
            } else if list.all.isEmpty {
                if model.loadingTags {
                    LoadingView(text: "Loading tags…")
                } else {
                    EmptyState(symbol: "tag", title: "No tags", message: "Nothing has been pushed to this repository yet.")
                }
            } else if list.rows.isEmpty {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No tag matches “\(list.filter)”.") {
                    Button("Clear Filter") { list.filter = "" }
                }
            } else {
                DataTable(
                    rows: list.rows,
                    revision: list.revision,
                    columns: tagColumns(list.all),
                    selection: hrSingle({ model.tag }, { if let id = $0 { model.tag = id } }),
                    autosaveName: "images.tags",
                    allowsMultipleSelection: false,
                    onOpen: { tag in
                        model.tag = tag.id
                        showDetail = true
                    },
                    menu: { targets in tagMenu(targets) }
                )
            }
        }
    }

    /// Tag count plus what the registry knows about the repository (pulls, stars, last update).
    private func tagsCaption(_ list: HRFilteredList<RegistryTag>) -> String? {
        guard !list.all.isEmpty else { return nil }
        var parts = [list.countText]
        if let repository = model.repositories.row(id: model.repository) {
            if let stars = repository.starCount, stars > 0 { parts.append("\(stars.formatted(.number.notation(.compactName))) stars") }
        }
        return parts.joined(separator: " · ")
    }

    private func tagColumns(_ all: [RegistryTag]) -> [TableColumn<RegistryTag>] {
        var columns: [TableColumn<RegistryTag>] = [.text("Tag", width: 170, mono: true) { $0.name }]
        if all.contains(where: { $0.size != nil }) {
            columns.append(.number("Size", width: 70, format: { $0 > 0 ? Quantity.formatBytes($0) : "-" }) { $0.size ?? 0 })
        }
        if all.contains(where: { $0.updated != nil }) {
            columns.append(hrAgeColumn("Pushed", width: 66) { $0.updated })
        }
        if all.contains(where: { !$0.platforms.isEmpty }) {
            columns.append(.text("Platforms", width: 320, secondary: true) { $0.platforms.joined(separator: ", ") })
        }
        return columns
    }

    private func tagMenu(_ targets: [RegistryTag]) -> [MenuEntry] {
        guard let target = targets.first, let repository = model.repository else { return [] }
        let reference = model.reference(repository: repository, tag: target.name)
        let digest = target.digest ?? (model.detail?.name == target.name ? model.detail?.digest : nil)
        var entries: [MenuEntry] = [
            .item("Details", symbol: "info.circle") {
                model.tag = target.id
                showDetail = true
            },
            .item("Deploy to Cluster…", symbol: "arrow.up.forward.app") { deploy(reference, repository: repository) },
            .divider,
            .item("Copy Pull Command", symbol: "doc.on.doc") { state.copy("docker pull \(reference)", message: "Copied pull command") },
            .item("Copy Image Reference") { state.copy(reference) },
        ]
        if let digest { entries.append(.item("Copy Digest") { state.copy(digest) }) }
        if model.config?.kind != .dockerHub {
            entries.append(.divider)
            entries.append(.item("Delete Manifest…", symbol: "trash", destructive: true, disabled: digest == nil) {
                if let digest { deleteTarget = DeleteRequest(repository: repository, tag: target.name, digest: digest) }
            })
        }
        return entries
    }

    // MARK: Tag detail

    private func tagDetail(_ detail: RegistryTag, repository: String) -> some View {
        let reference = model.reference(repository: repository, tag: detail.name)
        return VStack(spacing: 0) {
            HRSideHeader(detail.name, caption: repository, mono: true, onClose: { showDetail = false }) {
                if model.loadingDetail { ProgressView().controlSize(.small) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    HStack(spacing: 8) {
                        Button("Deploy to Cluster…") { deploy(reference, repository: repository) }
                            .buttonStyle(.borderedProminent)
                            .help("Opens the web app template with this image filled in")
                        Button("Pull with Docker") {
                            state.navigation = .docker
                            state.copy(reference, message: "Image reference copied. Paste it into Docker, Images, Pull.")
                        }
                        Spacer(minLength: 0)
                        if model.config?.kind != .dockerHub, let digest = detail.digest {
                            Button("Delete…", role: .destructive) {
                                deleteTarget = DeleteRequest(repository: repository, tag: detail.name, digest: digest)
                            }
                        }
                    }
                    .controlSize(.small)
                    Panel("Pull command", symbol: "arrow.down.circle") {
                        CopyButton(text: "docker pull \(reference)", help: "Copy pull command")
                    } content: {
                        Text("docker pull \(reference)")
                            .font(.hxMono)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Panel("Manifest", symbol: "doc.text") {
                        if let digest = detail.digest { CopyButton(text: digest, help: "Copy digest") }
                    } content: {
                        KeyValueList(pairs: [
                            ("Digest", detail.digest ?? (model.loadingDetail ? "Loading…" : "")),
                            ("Size", detail.size.flatMap { $0 > 0 ? Quantity.formatBytes($0) : nil } ?? ""),
                            ("Media type", detail.mediaType ?? ""),
                            ("Pushed", detail.updated.map { "\($0.formatted(date: .abbreviated, time: .shortened)) (\(KubeDate.age($0)) ago)" } ?? ""),
                        ].filter { $0.0 == "Digest" || !$0.1.isEmpty })
                    }
                    if !detail.platforms.isEmpty {
                        Panel("Platforms", symbol: "cpu") {
                            Text("\(detail.platforms.count)").font(.hxCaption).foregroundStyle(.secondary)
                        } content: {
                            FlowLayout(spacing: 5) {
                                ForEach(Array(Set(detail.platforms)).sorted(), id: \.self) { platform in
                                    Tag(platform, color: platform.contains("arm64") ? theme.ok : nil, mono: true)
                                }
                            }
                        }
                    }
                }
                .padding(Metrics.pagePadding)
            }
        }
        .background(theme.canvas)
    }

    private func deploy(_ reference: String, repository: String) {
        state.launchTemplate(id: "web-app", values: ["image": reference, "name": String(repository.split(separator: "/").last ?? "app")])
    }
}

struct ImageRegistryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var config: ImageRegistryConfig
    private let isNew: Bool
    let onSave: (ImageRegistryConfig, String?) -> Void
    @ViewState private var secret = ""
    @ViewState private var repositoriesText = ""
    @ViewState private var testResult: (String, Bool)?
    @ViewState private var testing = false

    init(config: ImageRegistryConfig, onSave: @escaping (ImageRegistryConfig, String?) -> Void) {
        var initial = config
        isNew = config.name.isEmpty
        if initial.name.isEmpty { initial.name = initial.kind.title }
        _config = ViewState(initialValue: initial)
        _repositoriesText = ViewState(initialValue: config.repositories.joined(separator: ", "))
        self.onSave = onSave
    }

    var body: some View {
        SheetScaffold(isNew ? "Add image registry" : "Edit \(config.name)", subtitle: hint, primaryTitle: "Save", primaryDisabled: config.url.trimmingCharacters(in: .whitespaces).isEmpty, busy: testing, width: 540, onPrimary: {
            onSave(finalConfig, secret.isEmpty ? config.secret : secret)
            dismiss()
        }) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Type") {
                    Picker("", selection: $config.kind) {
                        ForEach(ImageRegistryKind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                HStack(alignment: .top, spacing: 12) {
                    FormField("Name") { TextField("Name", text: $config.name).textFieldStyle(.roundedBorder) }
                    FormField("Registry URL") { TextField("https://registry.example.com", text: $config.url).textFieldStyle(.roundedBorder) }
                }
                FormField(config.kind == .dockerHub ? "Namespace or organization" : "Repository prefix filter", help: config.kind == .dockerHub ? "For example library, nvidia or bitnami." : "Optional. Only repositories starting with this prefix are listed.") {
                    TextField(config.kind == .dockerHub ? "library" : "team/", text: $config.namespace).textFieldStyle(.roundedBorder)
                }
                if config.kind != .ecr {
                    HStack(alignment: .top, spacing: 12) {
                        FormField("Username") { TextField("Optional", text: $config.username).textFieldStyle(.roundedBorder) }
                        FormField(secretLabel) { SecureField(isNew ? "Optional" : "Unchanged", text: $secret).textFieldStyle(.roundedBorder) }
                    }
                }
                FormField("Extra repositories", help: "Comma separated. Use this when the registry does not expose a catalog.") {
                    TextField("owner/image, owner/other", text: $repositoriesText).textFieldStyle(.roundedBorder)
                }
                if [.privateRegistry, .oci, .harbor].contains(config.kind) {
                    Toggle("Allow self-signed certificates (skip TLS verification)", isOn: $config.insecure)
                        .font(.hxBody)
                }
                HStack(spacing: 8) {
                    Button(testing ? "Testing…" : "Test Connection") { test() }.disabled(testing)
                    Spacer()
                }
                if let testResult {
                    HRTestResult(message: testResult.0, succeeded: testResult.1)
                }
            }
            .padding(18)
        }
        .onChange(of: config.kind) { old, new in
            config.url = new.defaultURL
            if config.name.isEmpty || config.name == old.title { config.name = new.title }
            testResult = nil
        }
    }

    private var finalConfig: ImageRegistryConfig {
        var result = config
        result.repositories = repositoriesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if result.name.trimmingCharacters(in: .whitespaces).isEmpty { result.name = result.kind.title }
        return result
    }

    private var secretLabel: String {
        switch config.kind {
        case .ghcr: "Personal access token (read:packages)"
        case .gar: "Access token (blank uses gcloud)"
        case .dockerHub: "Password or access token"
        default: "Password or token"
        }
    }

    private var hint: String {
        switch config.kind {
        case .ecr: "ECR signs in with aws ecr get-login-password using your local AWS profile."
        case .gar: "Leave the token blank to use gcloud auth print-access-token. The URL looks like https://europe-docker.pkg.dev."
        case .ghcr: "GHCR hides its catalog from most tokens. List repositories under Extra repositories as owner/image."
        case .privateRegistry: "Your own registry: registry:2, Zot, Nexus, Artifactory, GitLab, Gitea. Use http://host:5000 for plain HTTP. Credentials from docker login are picked up automatically."
        case .dockerHub: "Leave the credentials empty to browse the public repositories of a namespace."
        default: "Uses the OCI Distribution API: catalog, tags and manifests."
        }
    }

    private func test() {
        testing = true
        testResult = nil
        let candidate = finalConfig
        // The client reads the secret from the store, so the typed one goes in for the test only.
        // Save stores it for good; Cancel must leave the saved credential as it was.
        let typed = !secret.isEmpty
        let previous = candidate.secret
        if typed { candidate.storeSecret(secret) }
        Task {
            do {
                let repositories = try await ImageRegistryClient(config: candidate).repositories()
                testResult = ("\(repositories.count) repositories visible.", true)
            } catch {
                testResult = (error.localizedDescription, false)
            }
            if typed { candidate.storeSecret(previous) }
            testing = false
        }
    }
}
