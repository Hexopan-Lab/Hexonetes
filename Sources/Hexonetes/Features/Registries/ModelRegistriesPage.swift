import AppKit
import HexoKit
import SwiftUI

/// A model version with a stable row id (registries can report the same version name twice).
struct ModelVersionRow: Identifiable {
    let id: Int
    let entry: ModelVersionEntry
}

@Observable
final class ModelRegistryModel {
    private(set) var registries: [ModelRegistryConfig] = []
    var selection: ModelRegistryConfig.ID? {
        didSet { if selection != oldValue { connect() } }
    }
    let models = HRFilteredList<ModelEntry> { "\($0.name) \($0.tags.joined(separator: " ")) \($0.stage ?? "") \($0.summary ?? "")" }
    let versions = HRFilteredList<ModelVersionRow> { row in
        "\(row.entry.version) \(row.entry.stage ?? "") \(row.entry.status ?? "") \(row.entry.source ?? "") \(row.entry.aliases.joined(separator: " "))"
    }
    var model: ModelEntry.ID? {
        didSet { if model != oldValue { loadVersions() } }
    }
    var version: Int?
    private(set) var loadingModels = false
    private(set) var loadingVersions = false
    private(set) var modelError: String?
    private(set) var versionError: String?
    /// The text last sent to the registry as a server-side search.
    private(set) var serverSearch = ""
    @ObservationIgnored private var workspace: WorkspaceStore?
    @ObservationIgnored private var client: ModelRegistryClient?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var versionGeneration = 0

    var config: ModelRegistryConfig? { registries.first { $0.id == selection } }
    var selectedModel: ModelEntry? { models.row(id: model) }
    var selectedVersion: ModelVersionEntry? { versions.row(id: version)?.entry }

    func attach(_ workspace: WorkspaceStore) {
        guard self.workspace == nil else { return }
        self.workspace = workspace
        registries = workspace.snapshot.modelRegistries
        selection = registries.first?.id
    }

    func save(_ config: ModelRegistryConfig, secret: String?) {
        config.storeSecret(secret)
        workspace?.update { data in
            if let index = data.modelRegistries.firstIndex(where: { $0.id == config.id }) {
                data.modelRegistries[index] = config
            } else {
                data.modelRegistries.append(config)
            }
        }
        registries = workspace?.snapshot.modelRegistries ?? registries
        if selection == config.id { connect() } else { selection = config.id }
    }

    func remove(_ config: ModelRegistryConfig) {
        config.storeSecret(nil)
        workspace?.update { $0.modelRegistries.removeAll { $0.id == config.id } }
        registries = workspace?.snapshot.modelRegistries ?? []
        if selection == config.id { selection = registries.first?.id }
    }

    func connect() {
        generation += 1
        models.set([])
        models.filter = ""
        serverSearch = ""
        modelError = nil
        loadingModels = false
        model = nil
        clearVersions()
        guard let config else {
            client = nil
            return
        }
        client = ModelRegistryClient(config: config)
        loadModels(search: "")
    }

    /// Asks the registry for models matching the text (empty lists everything).
    func loadModels(search: String) {
        guard let client else { return }
        generation += 1
        let token = generation
        let keyword = search.trimmingCharacters(in: .whitespaces)
        loadingModels = true
        Task {
            do {
                let list = try await client.models(search: keyword)
                guard token == generation else { return }
                serverSearch = keyword
                models.set(list)
                modelError = nil
                if model == nil || !list.contains(where: { $0.id == model }) { model = list.first?.id }
            } catch {
                guard token == generation else { return }
                modelError = error.localizedDescription
            }
            loadingModels = false
        }
    }

    private func clearVersions() {
        versionGeneration += 1
        versions.set([])
        versions.filter = ""
        versionError = nil
        loadingVersions = false
        version = nil
    }

    func loadVersions() {
        clearVersions()
        guard let client, let item = selectedModel else { return }
        let token = versionGeneration
        loadingVersions = true
        Task {
            do {
                let list = try await client.versions(of: item)
                guard token == versionGeneration else { return }
                versions.set(list.enumerated().map { ModelVersionRow(id: $0.offset, entry: $0.element) })
                version = list.isEmpty ? nil : 0
            } catch {
                guard token == versionGeneration else { return }
                versionError = error.localizedDescription
            }
            loadingVersions = false
        }
    }
}

struct ModelRegistriesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var model = ModelRegistryModel()
    @ViewState private var editing: ModelRegistryConfig?
    @ViewState private var removeTarget: ModelRegistryConfig?
    @ViewState private var showDetail = true
    @AppStorage("models.detail.width") private var detailWidth = 500.0

    private var blank: ModelRegistryConfig {
        ModelRegistryConfig(name: "", kind: .mlflow, url: ModelRegistryKind.mlflow.defaultURL)
    }

    var body: some View {
        @Bindable var model = model
        Page("Model Registries", subtitle: subtitle, symbol: "brain") {
            if let config = model.config {
                if model.loadingModels || model.loadingVersions { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", help: "Reload models") { model.loadModels(search: model.serverSearch) }
                IconButton("slider.horizontal.3", help: "Edit \(config.name)") { editing = config }
                IconButton("sidebar.right", help: showDetail ? "Hide model details" : "Show model details", tint: showDetail ? theme.accent : nil) { showDetail.toggle() }
            }
            Button("Add Registry…") { editing = blank }
        } content: {
            if model.registries.isEmpty {
                EmptyState(symbol: "brain", title: "No model registries", message: "Add MLflow (self-hosted or Databricks), Hugging Face Hub, Kubeflow Model Registry or an S3 bucket to browse models and versions, then serve them on your cluster with KServe or vLLM. Tokens are stored encrypted on this Mac.") {
                    Button("Add Registry…") { editing = blank }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 0) {
                    ListPane(title: "Registries", items: model.registries, selection: $model.selection, onAdd: { editing = blank }, menu: { registry in
                        [
                            .item("Edit…", symbol: "slider.horizontal.3") { editing = registry },
                            .divider,
                            .item("Remove…", symbol: "trash", destructive: true) { removeTarget = registry },
                        ]
                    }) { registry in
                        HStack(spacing: 8) {
                            Image(systemName: registry.kind.symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(registry.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                Text(Self.location(registry)).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .frame(width: 210)
                    Hairline(vertical: true)
                    if let config = model.config {
                        ResizableSplit(sideWidth: $detailWidth, showSide: showDetail && model.selectedModel != nil, minSide: 400, minMain: 360) {
                            modelsPane(config).background(theme.surface)
                        } side: {
                            if let item = model.selectedModel {
                                modelDetail(item, config: config)
                            }
                        }
                    } else {
                        EmptyState(symbol: "brain", title: "Select a registry", message: "Pick a registry on the left to browse its models.")
                    }
                }
            }
        }
        .onAppear { model.attach(state.workspace) }
        .sheet(item: $editing) { registry in
            ModelRegistryEditor(config: registry) { updated, secret in model.save(updated, secret: secret) }
        }
        .confirm($removeTarget, title: { "Remove \($0.name)?" }, message: { _ in "The registry and its stored token are removed from Hexonetes. Nothing changes on the registry itself." }, confirmTitle: "Remove") { registry in
            model.remove(registry)
        }
    }

    private var subtitle: String {
        guard let config = model.config else { return "\(model.registries.count) configured" }
        return "\(config.kind.title) · \(Self.location(config))"
    }

    private static func location(_ config: ModelRegistryConfig) -> String {
        switch config.kind {
        case .s3: "s3://\(config.bucket)\(config.prefix.isEmpty ? "" : "/\(config.prefix)")"
        case .huggingFace: config.owner.isEmpty ? "huggingface.co" : "huggingface.co/\(config.owner)"
        default: config.url
        }
    }

    // MARK: Models

    private func modelsPane(_ config: ModelRegistryConfig) -> some View {
        @Bindable var list = model.models
        return VStack(spacing: 0) {
            HRPaneHeader("Models", detail: list.all.isEmpty ? nil : list.countText + (model.serverSearch.isEmpty ? "" : " · search “\(model.serverSearch)”")) {
                SearchField(prompt: "Filter, Return to search", text: $list.filter, width: 190) { model.loadModels(search: list.filter) }
                    .help("Typing filters the loaded models. Press Return to search the registry.")
            }
            if let error = model.modelError, list.all.isEmpty {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not list models", message: error) {
                    Button("Retry") { model.loadModels(search: model.serverSearch) }
                    Button("Edit Registry…") { editing = config }
                }
            } else if list.all.isEmpty {
                if model.loadingModels {
                    LoadingView(text: "Loading models…")
                } else if !model.serverSearch.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: "No models found", message: "The registry has nothing matching “\(model.serverSearch)”.") {
                        Button("Show All") {
                            list.filter = ""
                            model.loadModels(search: "")
                        }
                    }
                } else {
                    EmptyState(symbol: "brain", title: "No models", message: "This registry has no registered models yet.")
                }
            } else if list.rows.isEmpty {
                EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No loaded model matches “\(list.filter)”. Press Return in the filter field to search the registry.") {
                    Button("Search Registry") { model.loadModels(search: list.filter) }
                    Button("Clear Filter") { list.filter = "" }
                }
            } else {
                DataTable(
                    rows: list.rows,
                    revision: list.revision,
                    columns: modelColumns(config, all: list.all),
                    selection: hrSingle({ model.model }, { if let id = $0 { model.model = id } }),
                    autosaveName: "models.\(config.kind.rawValue)",
                    allowsMultipleSelection: false,
                    onOpen: { item in
                        model.model = item.id
                        showDetail = true
                    },
                    menu: { targets in
                        guard let item = targets.first else { return [] }
                        var entries: [MenuEntry] = [
                            .item("Details", symbol: "info.circle") {
                                model.model = item.id
                                showDetail = true
                            },
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(item.name) },
                        ]
                        if let url = webURL(item, config: config) {
                            entries.append(.item("Open in Browser", symbol: "safari") { NSWorkspace.shared.open(url) })
                        }
                        if config.kind == .huggingFace {
                            entries += [.divider, .item("Serve with vLLM…", symbol: "bolt.horizontal") { serve(item, config: config, version: nil) }]
                        }
                        return entries
                    }
                )
            }
        }
        .onChange(of: list.filter) { _, new in
            // Clearing the field after a registry search brings the full list back.
            if new.isEmpty, !model.serverSearch.isEmpty { model.loadModels(search: "") }
        }
    }

    private func modelColumns(_ config: ModelRegistryConfig, all: [ModelEntry]) -> [TableColumn<ModelEntry>] {
        var columns: [TableColumn<ModelEntry>] = [.text("Model", width: 250) { $0.name }]
        if all.contains(where: { $0.latestVersion != nil }) {
            columns.append(.text(config.kind == .huggingFace ? "Revision" : "Latest", width: 84, mono: true) { item in
                item.latestVersion.map { config.kind == .huggingFace ? $0 : "v\($0)" } ?? "-"
            })
        }
        if all.contains(where: { Self.stage($0.stage) != nil }) {
            columns.append(.status("Stage", width: 110) { item in
                Self.stage(item.stage).map { ($0, Self.stageTone($0)) } ?? ("-", .neutral)
            })
        }
        if config.kind == .huggingFace {
            columns.append(.number("Downloads", width: 80, format: { Int($0).formatted(.number.notation(.compactName)) }) { Self.metric($0, "Downloads") })
            columns.append(.number("Likes", width: 50, format: { Int($0).formatted(.number.notation(.compactName)) }) { Self.metric($0, "Likes") })
        }
        if all.contains(where: { $0.updated != nil }) {
            columns.append(hrAgeColumn("Updated", width: 70) { $0.updated })
        }
        columns.append(.text("Tags", width: 260, secondary: true) { $0.tags.joined(separator: ", ") })
        return columns
    }

    private static func metric(_ item: ModelEntry, _ key: String) -> Double {
        item.metrics.first { $0.0 == key }.flatMap { Double($0.1) } ?? 0
    }

    private static func stage(_ stage: String?) -> String? {
        guard let stage, !stage.isEmpty, stage != "None" else { return nil }
        return stage
    }

    private static func stageTone(_ stage: String) -> StatusTone {
        switch stage.lowercased() {
        case "production", "live", "main": .ok
        case "staging": .warning
        case "archived": .neutral
        default: .info
        }
    }

    // MARK: Model detail

    private func modelDetail(_ item: ModelEntry, config: ModelRegistryConfig) -> some View {
        @Bindable var list = model.versions
        let isHub = config.kind == .huggingFace
        return VStack(spacing: 0) {
            HRSideHeader(item.name, caption: item.summary?.isEmpty == false ? item.summary : nil, onClose: { showDetail = false }) {
                if let url = webURL(item, config: config) {
                    IconButton("safari", help: "Open in browser") { NSWorkspace.shared.open(url) }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button(serveTitle(config.kind)) { serve(item, config: config, version: model.selectedVersion ?? list.all.first?.entry) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!isHub && list.all.isEmpty)
                        .help(isHub ? "Opens the vLLM server template with this model" : "Opens the KServe InferenceService template with the selected version")
                    if let source = (model.selectedVersion ?? list.all.first?.entry)?.source {
                        Button("Copy URI") { state.copy(source, message: "Copied \(source)") }
                    }
                    Spacer(minLength: 0)
                }
                .controlSize(.small)
                if !item.metrics.isEmpty || !item.tags.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(Array(item.metrics.enumerated()), id: \.offset) { _, metric in Tag("\(metric.0): \(metric.1)") }
                        ForEach(Array(item.tags.prefix(24).enumerated()), id: \.offset) { _, tag in Tag(tag, color: theme.accent) }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
            VStack(spacing: 0) {
                HRPaneHeader(isHub ? "Revisions" : "Versions", detail: list.all.isEmpty ? nil : list.countText) {
                    SearchField(prompt: "Filter", text: $list.filter, width: 140)
                }
                if let error = model.versionError, list.all.isEmpty {
                    EmptyState(symbol: "exclamationmark.triangle", title: "Could not list versions", message: error) {
                        Button("Retry") { model.loadVersions() }
                    }
                } else if list.all.isEmpty {
                    if model.loadingVersions {
                        LoadingView(text: "Loading versions…")
                    } else {
                        EmptyState(symbol: "clock.arrow.circlepath", title: "No versions", message: "This model has no registered versions.")
                    }
                } else if list.rows.isEmpty {
                    EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No version matches “\(list.filter)”.") {
                        Button("Clear Filter") { list.filter = "" }
                    }
                } else {
                    DataTable(
                        rows: list.rows,
                        revision: list.revision,
                        columns: versionColumns(isHub: isHub, all: list.all),
                        selection: hrSingle({ model.version }, { if let id = $0 { model.version = id } }),
                        autosaveName: "models.versions.\(config.kind.rawValue)",
                        allowsMultipleSelection: false,
                        menu: { targets in
                            guard let entry = targets.first?.entry else { return [] }
                            var entries: [MenuEntry] = [.item("\(serveTitle(config.kind)) (this version)…", symbol: "bolt.horizontal") { serve(item, config: config, version: entry) }]
                            if let source = entry.source { entries.append(.item("Copy URI", symbol: "doc.on.doc") { state.copy(source) }) }
                            if let run = entry.runID { entries.append(.item("Copy Run ID") { state.copy(run) }) }
                            return entries
                        }
                    )
                    // A short list keeps its natural height so the files below get the room.
                    .frame(height: list.rows.count <= 8 ? CGFloat(list.rows.count) * Metrics.rowHeight + 46 : nil)
                }
            }
            .background(theme.surface)
            if let entry = model.selectedVersion {
                Hairline()
                if list.rows.count <= 8, !list.rows.isEmpty {
                    versionDetail(entry, isHub: isHub).frame(maxHeight: .infinity)
                } else {
                    versionDetail(entry, isHub: isHub).frame(height: 230)
                }
            }
        }
        .background(theme.canvas)
    }

    private func versionColumns(isHub: Bool, all: [ModelVersionRow]) -> [TableColumn<ModelVersionRow>] {
        var columns: [TableColumn<ModelVersionRow>] = [
            .text(isHub ? "Commit" : "Version", width: isHub ? 110 : 76, mono: true) { isHub ? $0.entry.version : "v\($0.entry.version)" },
        ]
        if all.contains(where: { Self.stage($0.entry.stage) != nil }) {
            columns.append(.status(isHub ? "Ref" : "Stage", width: 96) { row in
                Self.stage(row.entry.stage).map { ($0, Self.stageTone($0)) } ?? ("-", .neutral)
            })
        }
        if all.contains(where: { !$0.entry.aliases.isEmpty }) {
            columns.append(.text("Aliases", width: 110) { $0.entry.aliases.map { "@\($0)" }.joined(separator: " ") })
        }
        if all.contains(where: { !($0.entry.status ?? "").isEmpty }) {
            columns.append(.text("Status", width: isHub ? 84 : 150, secondary: true) { $0.entry.status ?? "" })
        }
        if all.contains(where: { $0.entry.created != nil }) {
            columns.append(hrAgeColumn("Created", width: 70) { $0.entry.created })
        }
        columns.append(.text("Source", width: 320, mono: true) { $0.entry.source ?? "-" })
        return columns
    }

    private func versionDetail(_ entry: ModelVersionEntry, isHub: Bool) -> some View {
        var pairs: [(String, String)] = [("Source", entry.source ?? "")]
        if let run = entry.runID, !run.isEmpty { pairs.append(("Run", run)) }
        if let created = entry.created { pairs.append(("Created", created.formatted(date: .abbreviated, time: .shortened))) }
        if let status = entry.status, !status.isEmpty { pairs.append(("Status", status)) }
        if !entry.aliases.isEmpty { pairs.append(("Aliases", entry.aliases.map { "@\($0)" }.joined(separator: ", "))) }
        let shown = entry.details.prefix(300)
        let more = entry.details.count - shown.count
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel(isHub ? "Revision \(entry.version)" : "Version \(entry.version)")
                    Spacer()
                    if let source = entry.source { CopyButton(text: source, help: "Copy URI") }
                }
                KeyValueList(pairs: pairs, mono: true)
                if !entry.details.isEmpty {
                    SectionLabel(isHub ? "Files (\(entry.details.count))" : "Details")
                    Text(shown.joined(separator: "\n") + (more > 0 ? "\n… \(more) more" : ""))
                        .font(.hxMonoSmall)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // MARK: Actions

    private func webURL(_ item: ModelEntry, config: ModelRegistryConfig) -> URL? {
        switch config.kind {
        case .huggingFace:
            return URL(string: "https://huggingface.co/\(item.id)")
        case .mlflow:
            let base = config.url.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            return URL(string: "\(base)/#/models/\(item.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.name)")
        case .kubeflow, .s3:
            return nil
        }
    }

    private func serveTitle(_ kind: ModelRegistryKind) -> String {
        kind == .huggingFace ? "Serve with vLLM" : "Serve with KServe"
    }

    private func serve(_ item: ModelEntry, config: ModelRegistryConfig, version: ModelVersionEntry?) {
        let safe = String(item.name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let name = String(safe.trimmingCharacters(in: CharacterSet(charactersIn: "-")).suffix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        switch config.kind {
        case .huggingFace:
            state.launchTemplate(id: "vllm-server", values: ["model": item.id, "name": name])
        case .mlflow, .kubeflow, .s3:
            let uri = version?.source ?? ""
            guard ["s3://", "gs://", "https://", "http://", "pvc://", "hf://", "oci://"].contains(where: uri.hasPrefix) else {
                state.show("KServe cannot pull \(uri.isEmpty ? "this model" : uri) directly. Log the model to S3, GCS or a PVC first.", tone: .error)
                return
            }
            let format = config.kind == .mlflow ? "mlflow" : Self.kserveFormat(version?.stage)
            state.launchTemplate(id: "kserve-isvc", values: ["name": name, "storage_uri": uri, "format": format])
        }
    }

    private static func kserveFormat(_ detected: String?) -> String {
        switch detected {
        case "safetensors": "huggingface"
        case "tensorflow", "onnx", "pytorch", "sklearn", "mlflow", "triton": detected ?? "sklearn"
        default: "sklearn"
        }
    }
}

struct ModelRegistryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var config: ModelRegistryConfig
    private let isNew: Bool
    let onSave: (ModelRegistryConfig, String?) -> Void
    @ViewState private var secret = ""
    @ViewState private var testResult: (String, Bool)?
    @ViewState private var testing = false

    init(config: ModelRegistryConfig, onSave: @escaping (ModelRegistryConfig, String?) -> Void) {
        var initial = config
        isNew = config.name.isEmpty
        if initial.name.isEmpty { initial.name = initial.kind.title }
        _config = ViewState(initialValue: initial)
        self.onSave = onSave
    }

    private var incomplete: Bool {
        config.kind == .s3 ? config.bucket.trimmingCharacters(in: .whitespaces).isEmpty : config.url.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        SheetScaffold(isNew ? "Add model registry" : "Edit \(config.name)", subtitle: hint, primaryTitle: "Save", primaryDisabled: incomplete, busy: testing, width: 540, onPrimary: {
            var result = config
            if result.name.trimmingCharacters(in: .whitespaces).isEmpty { result.name = result.kind.title }
            onSave(result, secret.isEmpty ? config.secret : secret)
            dismiss()
        }) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Type") {
                    Picker("", selection: $config.kind) {
                        ForEach(ModelRegistryKind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                FormField("Name") { TextField("Name", text: $config.name).textFieldStyle(.roundedBorder) }
                if config.kind == .s3 {
                    HStack(alignment: .top, spacing: 12) {
                        FormField("Bucket") { TextField("my-models", text: $config.bucket).textFieldStyle(.roundedBorder) }
                        FormField("Prefix") { TextField("Optional, e.g. models/", text: $config.prefix).textFieldStyle(.roundedBorder) }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        FormField("Region", help: "Blank uses ~/.aws or us-east-1.") { TextField("us-east-1", text: $config.region).textFieldStyle(.roundedBorder) }
                        FormField("Endpoint", help: "Blank uses AWS. Set it for MinIO, R2, Wasabi or Ceph.") { TextField("http://localhost:9000", text: $config.url).textFieldStyle(.roundedBorder) }
                    }
                } else {
                    FormField("URL") { TextField(config.kind.defaultURL, text: $config.url).textFieldStyle(.roundedBorder) }
                }
                if config.kind == .huggingFace {
                    FormField("Author or organization", help: "For example meta-llama or your own organization.") {
                        TextField("Optional", text: $config.owner).textFieldStyle(.roundedBorder)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    FormField(config.kind == .s3 ? "Access key ID" : "Username") {
                        TextField("Optional", text: $config.username).textFieldStyle(.roundedBorder)
                    }
                    FormField(config.kind == .s3 ? "Secret access key" : (config.kind == .huggingFace ? "Access token (hf_…)" : "Token or password")) {
                        SecureField(isNew ? "Optional" : "Unchanged", text: $secret).textFieldStyle(.roundedBorder)
                    }
                }
                HStack(spacing: 8) {
                    Button(testing ? "Testing…" : "Test Connection") { test() }.disabled(testing || incomplete)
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

    private var hint: String {
        switch config.kind {
        case .mlflow: "Point at the tracking server, for example http://mlflow.ml.svc:5000 or a port forward. Databricks: your workspace URL with a personal access token."
        case .huggingFace: "Lists the most recently updated models of the author. Add a token to include private and gated repositories."
        case .kubeflow: "The Model Registry REST endpoint, for example a port forward of model-registry-service:8080."
        case .s3: "Only the bucket is required. Credentials come from ~/.aws unless you enter keys. Each top-level folder under the prefix is a model and its sub-folders are versions."
        }
    }

    private func test() {
        testing = true
        testResult = nil
        let candidate = config
        // The client reads the secret from the store, so the typed one goes in for the test only.
        // Save stores it for good; Cancel must leave the saved credential as it was.
        let typed = !secret.isEmpty
        let previous = candidate.secret
        if typed { candidate.storeSecret(secret) }
        Task {
            do {
                let models = try await ModelRegistryClient(config: candidate).models()
                testResult = ("\(models.count) models visible.", true)
            } catch {
                testResult = (error.localizedDescription, false)
            }
            if typed { candidate.storeSecret(previous) }
            testing = false
        }
    }
}
