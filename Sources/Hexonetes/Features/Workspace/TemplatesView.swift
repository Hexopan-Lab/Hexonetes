import AppKit
import HexoKit
import SwiftUI

fileprivate struct TemplateCategoryItem: Identifiable {
    let id: String
    let category: TemplateCategory?
    let title: String
    let symbol: String
    let count: Int
}

struct TemplatesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var search = ""
    @ViewState private var categoryID: String? = "all"
    @ViewState private var all: [KubeTemplate] = []
    @ViewState private var selection: Set<String> = []
    @ViewState private var launch: TemplateLaunch?
    @ViewState private var authoring: TemplateAuthoringRequest?
    @ViewState private var deleting: KubeTemplate?

    private var category: TemplateCategory? {
        TemplateCategory.allCases.first { $0.id == categoryID }
    }

    private var categories: [TemplateCategoryItem] {
        let counts = Dictionary(grouping: all, by: \.category).mapValues(\.count)
        return [TemplateCategoryItem(id: "all", category: nil, title: "All templates", symbol: "square.grid.2x2", count: all.count)]
            + TemplateCategory.allCases.map { TemplateCategoryItem(id: $0.id, category: $0, title: $0.rawValue, symbol: $0.symbol, count: counts[$0] ?? 0) }
    }

    private var visible: [KubeTemplate] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        let category = category
        return all.filter { template in
            (category == nil || template.category == category)
                && (needle.isEmpty || template.name.lowercased().contains(needle) || template.summary.lowercased().contains(needle) || template.tags.contains { $0.lowercased().contains(needle) })
        }
    }

    var body: some View {
        let visible = visible
        Page("Templates", subtitle: "\(visible.count == all.count ? "\(all.count)" : "\(visible.count) of \(all.count)") blueprints · fill in, preview, dry run, apply", symbol: "doc.on.doc") {
            SearchField(prompt: "Search templates", text: $search, width: 200)
            Button {
                authoring = TemplateAuthoringRequest(template: nil)
            } label: {
                Label("New Template", systemImage: "plus")
            }
        } content: {
            HStack(spacing: 0) {
                ListPane(title: "Categories", items: categories, selection: $categoryID) { item in
                    HStack(spacing: 7) {
                        Image(systemName: item.symbol).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16)
                        Text(item.title).font(.hxBody).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(item.count)").font(.hxCaption).monospacedDigit().foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 186)
                Hairline(vertical: true)
                VStack(spacing: 0) {
                    if visible.isEmpty {
                        if category == .custom, search.isEmpty {
                            EmptyState(symbol: "star", title: "No templates of your own", message: "Write one from scratch, or save a filled-in built-in template as your own.") {
                                Button("New Template") { authoring = TemplateAuthoringRequest(template: nil) }
                            }
                        } else {
                            EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No template matches the current search.") {
                                Button("Clear Search") { search = "" }
                            }
                        }
                    } else {
                        DataTable(
                            rows: visible,
                            columns: columns,
                            selection: $selection,
                            defaultSort: nil,
                            autosaveName: "templates.browser",
                            allowsMultipleSelection: false,
                            menu: { rows in
                                guard let template = rows.first else { return [] }
                                return menu(for: template)
                            }
                        )
                    }
                }
                .frame(width: 330)
                .background(theme.surface)
                Hairline(vertical: true)
                if let launch {
                    TemplateWorkbench(
                        template: launch.template,
                        initialValues: launch.values,
                        onEdit: { authoring = TemplateAuthoringRequest(template: launch.template) },
                        onDelete: { deleting = launch.template },
                        onSaved: { reload(select: $0) }
                    )
                    .id(launch.id)
                } else {
                    EmptyState(symbol: "doc.on.doc", title: "Pick a template", message: "Choose a blueprint on the left to fill in its parameters and preview the manifest.")
                }
            }
        }
        .onAppear {
            reload(select: nil)
            consumePending()
            if launch == nil, let first = self.visible.first {
                selection = [first.id]
            }
        }
        .onChange(of: state.pendingTemplate?.id) { consumePending() }
        .onChange(of: selection) {
            guard let id = selection.first, launch?.template.id != id, let template = all.first(where: { $0.id == id }) else { return }
            launch = TemplateLaunch(template: template)
        }
        .sheet(item: $authoring) { request in
            TemplateAuthoringSheet(template: request.template) { saved in reload(select: saved) }
        }
        .confirm($deleting, title: { "Delete template \($0.name)?" }, message: { _ in "The template is removed from My Templates. Resources already applied from it are not touched." }) { template in
            do {
                try state.templateStore.delete(template.id)
                launch = nil
                selection = []
                reload(select: nil)
                state.show("Deleted \(template.name)")
            } catch {
                state.show("Could not delete: \(error.localizedDescription)", tone: .error)
            }
        }
    }

    private var columns: [TableColumn<KubeTemplate>] {
        [
            TableColumn("Template", width: 200, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .symbol($0.symbol, $0.name, nil) },
            .text("Category", width: 92, secondary: true) { $0.category.rawValue },
            .number("Params", width: 56) { Double($0.parameters.count) },
            .text("Summary", width: 320, secondary: true) { $0.summary },
        ]
    }

    private func menu(for template: KubeTemplate) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("Copy rendered YAML", symbol: "doc.on.doc") { state.copy(template.render([:]), message: "Copied YAML") },
            .item("Duplicate as my template", symbol: "plus.square.on.square") {
                var copy = template
                copy.id = "custom-\(UUID().uuidString.prefix(8))"
                copy.name = "\(template.name) (copy)"
                do {
                    try state.templateStore.save(copy)
                    reload(select: copy)
                } catch {
                    state.show("Could not save: \(error.localizedDescription)", tone: .error)
                }
            },
        ]
        if !template.builtIn {
            entries += [
                .divider,
                .item("Edit template…", symbol: "pencil") { authoring = TemplateAuthoringRequest(template: template) },
                .item("Delete…", symbol: "trash", destructive: true) { deleting = template },
            ]
        }
        return entries
    }

    private func reload(select template: KubeTemplate?) {
        all = state.templateStore.all
        if let template, let fresh = all.first(where: { $0.id == template.id }) {
            if categoryID != "all", category != fresh.category { categoryID = fresh.category.id }
            search = ""
            launch = TemplateLaunch(template: fresh)
            selection = [fresh.id]
        } else if let current = launch, let fresh = all.first(where: { $0.id == current.template.id }), fresh != current.template {
            launch = TemplateLaunch(template: fresh)
        }
    }

    private func consumePending() {
        guard let pending = state.pendingTemplate else { return }
        state.pendingTemplate = nil
        if all.isEmpty { all = state.templateStore.all }
        categoryID = "all"
        search = ""
        launch = pending
        selection = [pending.template.id]
    }
}

fileprivate struct TemplateAuthoringRequest: Identifiable {
    let id = UUID()
    let template: KubeTemplate?
}

// MARK: - Workbench

fileprivate struct TemplateWorkbench: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let template: KubeTemplate
    let initialValues: [String: String]
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onSaved: (KubeTemplate) -> Void

    @ViewState private var values: [String: String] = [:]
    @ViewState private var rendered = ""
    @ViewState private var manualEdit = false
    @ViewState private var outcomes: [ManifestApplier.Outcome] = []
    @ViewState private var lastRunDry = true
    @ViewState private var busy = false
    @ViewState private var targetProfileID: String?
    @ViewState private var namespaceOverride = ""
    @ViewState private var confirmingApply = false
    @ViewState private var prepared = false

    private var targetProfile: ClusterProfile? { state.profiles.first { $0.id == targetProfileID } }
    private var targetSession: ClusterSession? { targetProfileID.flatMap { state.sessions[$0] } }
    private var ready: Bool { targetSession?.state.isConnected == true && !busy && !rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            HStack(spacing: 0) {
                parameterForm
                    .frame(width: 290)
                Hairline(vertical: true)
                VStack(spacing: 0) {
                    previewBar
                    Hairline()
                    CodeEditor(text: $rendered, editable: manualEdit)
                    if !outcomes.isEmpty || busy {
                        Hairline()
                        results
                    }
                }
            }
            Hairline()
            applyBar
        }
        .background(theme.canvas)
        .onAppear {
            guard !prepared else { return }
            prepared = true
            var start = template.defaultValues.merging(initialValues) { $1 }
            if initialValues["namespace"] == nil, start["namespace"] == "default", let namespace = state.session?.namespace {
                start["namespace"] = namespace
            }
            values = start
            targetProfileID = state.selectedProfileID
            rendered = template.render(start)
        }
        .onChange(of: values) { if !manualEdit { rendered = template.render(values) } }
        .onChange(of: manualEdit) { if !manualEdit { rendered = template.render(values) } }
        .confirmationDialog("Apply \(template.name) to \(targetProfile?.displayName ?? "the cluster")?", isPresented: $confirmingApply) {
            Button("Apply") { run(dryRun: false) }
        } message: {
            Text("The manifest is sent with server-side apply\(namespaceOverride.isEmpty ? "" : " into namespace \(namespaceOverride)"). Existing objects with the same names are updated.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: template.symbol)
                .font(.system(size: 15))
                .foregroundStyle(theme.accent)
                .frame(width: 30, height: 30)
                .background(theme.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(template.name).font(.hxSection).lineLimit(1)
                    Tag(template.category.rawValue)
                    ForEach(template.tags.prefix(4), id: \.self) { Tag($0, mono: true) }
                }
                Text(template.summary).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).help(template.summary)
            }
            Spacer(minLength: 8)
            Button("Save as My Template") { saveAsCustom() }
                .controlSize(.small)
                .help("Saves a copy with the current values as its defaults")
            if !template.builtIn {
                Button("Edit…", action: onEdit).controlSize(.small)
                Button("Delete…", role: .destructive, action: onDelete).controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(theme.surface)
    }

    private var parameterForm: some View {
        VStack(spacing: 0) {
            HStack {
                SectionLabel("Parameters")
                Spacer()
                Button("Reset") { values = template.defaultValues }
                    .controlSize(.small)
                    .disabled(values == template.defaultValues)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            Hairline()
            if template.parameters.isEmpty {
                Text("This template has no parameters.").font(.hxCaption).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(template.parameters) { parameter in
                            field(parameter)
                        }
                    }
                    .padding(12)
                }
                .disabled(manualEdit)
                .opacity(manualEdit ? 0.5 : 1)
            }
        }
        .background(theme.surface)
    }

    @ViewBuilder
    private func field(_ parameter: TemplateParameter) -> some View {
        let binding = Binding(get: { values[parameter.key] ?? parameter.defaultValue }, set: { values[parameter.key] = $0 })
        switch parameter.kind {
        case .bool:
            VStack(alignment: .leading, spacing: 3) {
                Toggle(parameter.label, isOn: Binding(get: { Self.isTruthy(binding.wrappedValue) }, set: { binding.wrappedValue = $0 ? "true" : "false" }))
                    .font(.hxBody)
                if let help = parameter.help {
                    Text(help).font(.hxCaption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .choice:
            FormField(parameter.label, help: parameter.help) {
                Picker("", selection: binding) {
                    ForEach(parameter.options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
        case .multiline:
            FormField(parameter.label, help: parameter.help) {
                TextEditor(text: binding)
                    .font(.hxMonoSmall)
                    .scrollContentBackground(.hidden)
                    .frame(height: 72)
                    .card(padding: 4)
            }
        case .number:
            FormField(parameter.label, help: parameter.help) {
                TextField(parameter.defaultValue, text: binding).textFieldStyle(.roundedBorder).font(.hxMono)
            }
        case .text:
            FormField(parameter.label, help: parameter.help) {
                HStack(spacing: 6) {
                    TextField(parameter.defaultValue, text: binding).textFieldStyle(.roundedBorder)
                    if parameter.key == "namespace", let namespaces = targetSession?.namespaces, !namespaces.isEmpty {
                        Menu {
                            ForEach(namespaces, id: \.self) { namespace in
                                Button(namespace) { binding.wrappedValue = namespace }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Pick a namespace from the target cluster")
                    }
                }
            }
        }
    }

    private var previewBar: some View {
        HStack(spacing: 8) {
            SectionLabel("Preview")
            Tag("\(documentCount) \(documentCount == 1 ? "document" : "documents")")
            Toggle("Edit by hand", isOn: $manualEdit)
                .toggleStyle(.checkbox)
                .font(.hxCaption)
                .fixedSize()
                .help("Stops the form from regenerating the manifest so you can change it freely")
            Spacer(minLength: 8)
            IconButton("square.and.arrow.down", help: "Export YAML to a file") { export() }
            CopyButton(text: rendered, help: "Copy YAML")
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(theme.surface)
    }

    private var documentCount: Int {
        max(1, rendered.components(separatedBy: "\n---").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)
    }

    private var results: some View {
        let failed = outcomes.filter { !$0.succeeded }.count
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small)
                    Text(lastRunDry ? "Validating on the server…" : "Applying…").font(.hxCaption).foregroundStyle(.secondary)
                } else {
                    StatusBadge(text: "\(lastRunDry ? "Dry run" : "Apply"): \(outcomes.count - failed) ok\(failed > 0 ? ", \(failed) failed" : "")", tone: failed > 0 ? .error : .ok)
                }
                Spacer()
                if !busy {
                    CopyButton(text: outcomes.map { ($0.succeeded ? "ok  " : "ERR ") + $0.message }.joined(separator: "\n"), help: "Copy results")
                    IconButton("xmark", help: "Dismiss results") { outcomes = [] }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            Hairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(outcomes) { outcome in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(outcome.succeeded ? theme.ok : theme.error)
                            Text(outcome.message).font(.hxMonoSmall).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: 110)
        }
        .background(theme.surface)
    }

    private var applyBar: some View {
        HStack(spacing: 8) {
            Text("Target").font(.hxCaption).foregroundStyle(.secondary)
            Picker("", selection: $targetProfileID) {
                Text("Choose a cluster").tag(String?.none)
                ForEach(state.profiles) { profile in
                    Text(profile.displayName).tag(String?.some(profile.id))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
            Picker("", selection: $namespaceOverride) {
                Text("Namespace as written").tag("")
                ForEach(targetSession?.namespaces ?? [], id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 180)
            .disabled(targetSession?.state.isConnected != true)
            .help("Force every namespaced object into one namespace")
            targetStatus
            Spacer(minLength: 8)
            Button("Dry Run") { run(dryRun: true) }
                .disabled(!ready)
                .help("Validates on the server without changing anything")
            Button("Apply…") { confirmingApply = true }
                .buttonStyle(.borderedProminent)
                .disabled(!ready)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(theme.surface)
    }

    @ViewBuilder
    private var targetStatus: some View {
        if let profile = targetProfile {
            switch targetSession?.state {
            case .connected?:
                if profile.preferences.environment == .production {
                    StatusBadge(text: "Production", tone: .error)
                } else {
                    StatusBadge(text: "Connected", tone: .ok)
                }
            case .connecting?:
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Connecting…").font(.hxCaption).foregroundStyle(.secondary)
                }
            case .failed(let message)?:
                StatusBadge(text: "Unreachable", tone: .error).help(message)
            case nil:
                Button("Connect") { state.wsConnectInBackground(profileID: profile.id) }.controlSize(.small)
            }
        }
    }

    static func isTruthy(_ value: String) -> Bool {
        let lowered = value.trimmingCharacters(in: .whitespaces).lowercased()
        return !(lowered.isEmpty || lowered == "false" || lowered == "0" || lowered == "no")
    }

    private func run(dryRun: Bool) {
        guard let session = targetSession, session.state.isConnected else { return }
        let yaml = rendered
        let override = namespaceOverride.isEmpty ? nil : namespaceOverride
        busy = true
        lastRunDry = dryRun
        outcomes = []
        Task {
            let result = await ManifestApplier.apply(yaml, session: session, dryRun: dryRun, namespaceOverride: override)
            outcomes = result
            busy = false
            guard !dryRun, !result.isEmpty else { return }
            if result.allSatisfy(\.succeeded) {
                state.show("Applied \(template.name)")
                NotificationManager.shared.post(title: "Template applied: \(template.name)", body: "\(result.count) \(result.count == 1 ? "resource" : "resources") on \(session.profile.displayName)", category: .operation)
            } else {
                state.show("\(template.name): \(result.filter { !$0.succeeded }.count) of \(result.count) resources failed", tone: .error)
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(values["name"] ?? template.id).yaml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try rendered.write(to: url, atomically: true, encoding: .utf8)
            state.show("Saved \(url.lastPathComponent)")
        } catch {
            state.show("Could not save: \(error.localizedDescription)", tone: .error)
        }
    }

    private func saveAsCustom() {
        var copy = template
        copy.id = "custom-\(UUID().uuidString.prefix(8))"
        copy.name = template.builtIn ? "\(template.name) (custom)" : "\(template.name) (copy)"
        copy.parameters = template.parameters.map { parameter in
            var updated = parameter
            updated.defaultValue = values[parameter.key] ?? parameter.defaultValue
            return updated
        }
        do {
            try state.templateStore.save(copy)
            state.show("Saved to My Templates with the current values as defaults")
            onSaved(copy)
        } catch {
            state.show("Could not save: \(error.localizedDescription)", tone: .error)
        }
    }
}

// MARK: - Authoring

fileprivate struct TemplateAuthoringSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let template: KubeTemplate?
    let onSaved: (KubeTemplate) -> Void
    @ViewState private var name = "My template"
    @ViewState private var summary = ""
    @ViewState private var symbol = "doc.text"
    @ViewState private var tags = ""
    @ViewState private var source = """
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: {{name:example}}
      namespace: {{namespace:default}}
    data:
      greeting: {{greeting:hello}}
    """
    @ViewState private var detected: [String] = []
    @ViewState private var error: String?

    var body: some View {
        SheetScaffold(template == nil ? "New template" : "Edit template", subtitle: "Write {{key}} or {{key:default}} for parameters and {{#if key}} … {{/if}} for optional blocks. Parameters are detected from the body.", primaryTitle: "Save", primaryDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, width: 860, height: 660, onPrimary: save) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    FormField("Name") {
                        TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    }
                    FormField("SF Symbol") {
                        HStack(spacing: 6) {
                            TextField("doc.text", text: $symbol).textFieldStyle(.roundedBorder).font(.hxMono)
                            Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "questionmark.square.dashed" : symbol)
                                .frame(width: 20)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 220)
                }
                HStack(alignment: .top, spacing: 10) {
                    FormField("Summary") {
                        TextField("What this template creates", text: $summary).textFieldStyle(.roundedBorder)
                    }
                    FormField("Tags, comma separated") {
                        TextField("web, ingress", text: $tags).textFieldStyle(.roundedBorder)
                    }
                    .frame(width: 220)
                }
                CodeEditor(text: $source)
                    .card(padding: 0)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Parameters").font(.hxCaption).foregroundStyle(.secondary)
                    if detected.isEmpty {
                        Text("none detected").font(.hxCaption).foregroundStyle(.tertiary)
                    } else {
                        FlowLayout(spacing: 4) {
                            ForEach(detected, id: \.self) { Tag($0, mono: true) }
                        }
                    }
                }
                if let error {
                    InlineBanner(tone: .error, title: "Not saved", message: error)
                }
            }
            .padding(16)
        }
        .onAppear {
            if let template {
                name = template.name
                summary = template.summary
                symbol = template.symbol
                tags = template.tags.joined(separator: ", ")
                source = template.body
            }
            detect()
        }
        .onChange(of: source) { detect() }
    }

    private func detect() {
        detected = TemplateEngine.detectParameters(in: source).map(\.key)
    }

    private func save() {
        let found = TemplateEngine.detectParameters(in: source)
        let existing = Dictionary((template?.parameters ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let item = KubeTemplate(
            id: template?.id ?? "custom-\(UUID().uuidString.prefix(8))",
            name: name.trimmingCharacters(in: .whitespaces),
            summary: summary,
            category: .custom,
            symbol: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "doc.text" : symbol,
            tags: tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            parameters: found.map { existing[$0.key] ?? $0 },
            body: source,
            builtIn: false
        )
        do {
            try state.templateStore.save(item)
            state.show("Saved \(item.name)")
            onSaved(item)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
