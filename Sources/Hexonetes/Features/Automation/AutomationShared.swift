import AppKit
import HexoKit
import SwiftUI

// MARK: - Plan summary

/// The counts Terraform prints at the end of plan, apply and destroy.
struct AutoPlanSummary: Equatable {
    enum Kind: Equatable {
        case plan, noChanges, applied, destroyed
    }

    var kind: Kind
    var add = 0
    var change = 0
    var destroy = 0
    var imports = 0

    private static let planItem = try! NSRegularExpression(pattern: #"(\d+) to (add|change|destroy|import)"#)
    private static let doneItem = try! NSRegularExpression(pattern: #"(\d+) (added|changed|destroyed|imported)"#)

    /// Reads the last summary line in a run's output. Call once when the run ends, never per line.
    static func parse(_ lines: [String]) -> AutoPlanSummary? {
        for raw in lines.reversed() {
            let line = ANSI.strip(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Plan:") {
                var summary = AutoPlanSummary(kind: .plan)
                fill(&summary, from: line, using: planItem)
                return summary
            }
            if line.hasPrefix("Apply complete!") || line.hasPrefix("Destroy complete!") {
                var summary = AutoPlanSummary(kind: line.hasPrefix("Destroy") ? .destroyed : .applied)
                fill(&summary, from: line, using: doneItem)
                return summary
            }
            if line.hasPrefix("No changes.") || line.contains("found no differences, so no changes are needed") {
                return AutoPlanSummary(kind: .noChanges)
            }
        }
        return nil
    }

    private static func fill(_ summary: inout AutoPlanSummary, from line: String, using pattern: NSRegularExpression) {
        let text = line as NSString
        for match in pattern.matches(in: line, range: NSRange(location: 0, length: text.length)) {
            let count = Int(text.substring(with: match.range(at: 1))) ?? 0
            switch text.substring(with: match.range(at: 2)) {
            case "add", "added": summary.add = count
            case "change", "changed": summary.change = count
            case "destroy", "destroyed": summary.destroy = count
            default: summary.imports = count
            }
        }
    }
}

struct AutoPlanSummaryRow: View {
    @Environment(\.theme) private var theme
    let summary: AutoPlanSummary?
    let hasSavedPlan: Bool
    let workspace: String

    var body: some View {
        HStack(spacing: 6) {
            SectionLabel("Plan summary")
            if let summary {
                switch summary.kind {
                case .noChanges:
                    Tag("No changes", color: theme.ok)
                    Text("Infrastructure matches the configuration.").font(.hxCaption).foregroundStyle(.secondary)
                case .plan:
                    counts(summary, add: "to add", change: "to change", destroy: "to destroy", imports: "to import")
                case .applied:
                    Tag("Applied", color: theme.ok)
                    counts(summary, add: "added", change: "changed", destroy: "destroyed", imports: "imported")
                case .destroyed:
                    Tag("Destroyed", color: theme.error)
                    counts(summary, add: "added", change: "changed", destroy: "destroyed", imports: "imported")
                }
            } else {
                Text("Run Plan to see what would be added, changed and destroyed.").font(.hxCaption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if hasSavedPlan {
                Tag("Saved plan ready to apply", color: theme.accent).help("hexonetes.tfplan exists in the project folder. Apply uses it.")
            }
            Tag("workspace: \(workspace)", mono: true)
        }
        .frame(height: 20)
    }

    @ViewBuilder
    private func counts(_ summary: AutoPlanSummary, add: String, change: String, destroy: String, imports: String) -> some View {
        if summary.imports > 0 { Tag("\(summary.imports) \(imports)", color: theme.info) }
        Tag("+\(summary.add) \(add)", color: summary.add > 0 ? theme.ok : nil)
        Tag("~\(summary.change) \(change)", color: summary.change > 0 ? theme.warning : nil)
        Tag("-\(summary.destroy) \(destroy)", color: summary.destroy > 0 ? theme.error : nil)
    }
}

// MARK: - Project row

struct AutoProjectRow: View {
    let name: String
    let detail: String
    var badge: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(detail).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 0)
            if let badge { Tag(badge, mono: true) }
        }
    }
}

enum AutoPaths {
    /// Shortens a path under the home folder to ~/…
    static func display(_ path: String) -> String {
        let home = NSHomeDirectory()
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix(home) ? "~" + expanded.dropFirst(home.count) : expanded
    }

    static func chooseFolders(prompt: String, multiple: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = multiple
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls : []
    }
}

// MARK: - File editor

private struct AutoFile: Identifiable, Sendable {
    let id: String
    var name: String { id }

    var symbol: String {
        switch (id as NSString).pathExtension {
        case "tf", "hcl": "square.3.layers.3d"
        case "tfvars": "slider.horizontal.3"
        case "yml", "yaml": "doc.plaintext"
        case "ini", "cfg", "conf", "toml": "gearshape"
        case "j2": "curlybraces"
        case "sh", "py": "terminal"
        default: "doc"
        }
    }
}

/// Edits the text files of a Terraform or Ansible project in place.
struct AutoFileEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let root: URL
    var newFilePlaceholder = "new-file.tf"
    @ViewState private var files: [AutoFile] = []
    @ViewState private var revision = 0
    @ViewState private var loaded = false
    @ViewState private var current: String?
    @ViewState private var text = ""
    @ViewState private var original = ""
    @ViewState private var pending: String?
    @ViewState private var askingNew = false
    @ViewState private var newFileName = ""

    private nonisolated static let skipped: Set<String> = [".terraform", ".git", "collections", ".DS_Store", "node_modules", ".venv", "__pycache__"]
    private nonisolated static let editable: Set<String> = ["tf", "tfvars", "hcl", "yml", "yaml", "ini", "cfg", "json", "j2", "md", "txt", "sh", "conf", "toml", "py"]
    private nonisolated static let limit = 2_000

    private var dirty: Bool { current != nil && text != original }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    SectionLabel("Files")
                    Spacer()
                    IconButton("arrow.clockwise", help: "Rescan folder") { Task { await reload() } }
                    IconButton("plus", help: "New file") { askingNew = true }
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .frame(height: 34)
                Hairline()
                if loaded, files.isEmpty {
                    Text("No editable files in this folder.")
                        .font(.hxCaption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    DataTable(
                        rows: files,
                        revision: revision,
                        columns: [TableColumn("Name", width: 216, compare: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) { .symbol($0.symbol, $0.name, nil) }],
                        selection: Binding(get: { current.map { [$0] } ?? [] }, set: { ids in
                            guard let file = ids.first, file != current else { return }
                            if dirty { pending = file } else { open(file) }
                        }),
                        allowsMultipleSelection: false,
                        menu: { rows in
                            rows.first.map { file in
                                [
                                    .item("Reveal in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(file.id)]) },
                                    .item("Copy Path", symbol: "doc.on.doc") { Clipboard.copy(root.appendingPathComponent(file.id).path) },
                                ]
                            } ?? []
                        }
                    )
                }
            }
            .frame(width: 250)
            .background(theme.surface)
            Hairline(vertical: true)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(current ?? "No file open").font(.hxMono).foregroundStyle(current == nil ? .secondary : .primary).lineLimit(1).truncationMode(.head)
                    if dirty { Tag("Edited", color: theme.warning) }
                    Spacer(minLength: 8)
                    Button("Revert") { text = original }.disabled(!dirty)
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!dirty)
                        .keyboardShortcut("s", modifiers: .command)
                }
                .controlSize(.small)
                .padding(.horizontal, 12)
                .frame(height: 34)
                Hairline()
                if current == nil {
                    EmptyState(symbol: "doc.text", title: "No file open", message: loaded && files.isEmpty ? "This folder has no editable files yet. Create one with the plus button." : "Pick a file on the left to edit it here.")
                } else {
                    CodeEditor(text: $text, language: languageOfCurrent)
                }
            }
        }
        .task(id: root) { await reload(resetting: true) }
        .alert("New file", isPresented: $askingNew) {
            TextField(newFilePlaceholder, text: $newFileName)
            Button("Create", action: createFile)
            Button("Cancel", role: .cancel) { newFileName = "" }
        } message: {
            Text("Path relative to the project folder.")
        }
        .confirmationDialog("Save changes to \(current ?? "")?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { next in
            Button("Save") {
                if save() { open(next) }
            }
            Button("Discard Changes", role: .destructive) { open(next) }
        } message: { _ in
            Text("The file has edits that are not saved yet.")
        }
    }

    private var languageOfCurrent: CodeLanguage {
        switch ((current ?? "") as NSString).pathExtension {
        case "md", "txt": .plain
        default: .yaml
        }
    }

    private nonisolated static func scan(_ root: URL) -> [String] {
        var found: [String] = []
        let base = root.standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            guard editable.contains(url.pathExtension) || url.lastPathComponent == "hosts" else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            found.append(String(path.dropFirst(base.count + 1)))
            if found.count >= limit { break }
        }
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func reload(resetting: Bool = false) async {
        let root = root
        if resetting {
            current = nil
            text = ""
            original = ""
            loaded = false
        }
        let found = await Task.detached { Self.scan(root) }.value
        guard root == self.root else { return }
        files = found.map { AutoFile(id: $0) }
        revision += 1
        loaded = true
        if current == nil || !found.contains(current ?? "") {
            if let first = found.first(where: { $0 == "main.tf" || $0 == "site.yml" }) ?? found.first {
                open(first)
            } else {
                current = nil
            }
        }
    }

    private func open(_ file: String) {
        pending = nil
        // Opening an unreadable or binary file as empty text would let one Save wipe it.
        guard let contents = try? String(contentsOf: root.appendingPathComponent(file), encoding: .utf8) else {
            state.show("\(file) is not a UTF-8 text file and cannot be edited here.", tone: .warning)
            return
        }
        current = file
        text = contents
        original = text
    }

    @discardableResult
    private func save() -> Bool {
        guard let current else { return false }
        do {
            try text.write(to: root.appendingPathComponent(current), atomically: true, encoding: .utf8)
            original = text
            state.show("Saved \(current)")
            return true
        } catch {
            state.show("Could not save \(current): \(error.localizedDescription)", tone: .error)
            return false
        }
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespaces)
        newFileName = ""
        guard !name.isEmpty, !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else {
            if !name.isEmpty { state.show("Use a path inside the project folder", tone: .error) }
            return
        }
        let url = root.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            state.show("\(name) already exists", tone: .warning)
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "".write(to: url, atomically: true, encoding: .utf8)
        } catch {
            state.show("Could not create \(name): \(error.localizedDescription)", tone: .error)
            return
        }
        Task {
            await reload()
            if !dirty { open(name) }
        }
    }
}

// MARK: - Template sheet

enum AutoTemplateTab: Hashable {
    case templates, remote
}

/// Start a Terraform or Ansible project from a built-in template, a registry module, or install Galaxy content.
struct AutoTemplateSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let tool: ProjectTool
    var installTarget: URL?
    var initialTab: AutoTemplateTab = .templates
    let onCreated: (URL) -> Void

    @ViewState private var tab: AutoTemplateTab = .templates
    @ViewState private var search = ""
    @ViewState private var selected: ProjectTemplate?
    @ViewState private var values: [String: String] = [:]
    @ViewState private var previewFile = ""
    @ViewState private var registryQuery = ""
    @ViewState private var modules: [TerraformModuleSummary] = []
    @ViewState private var module: TerraformModuleSummary?
    @ViewState private var inputs: [TerraformModuleInput] = []
    @ViewState private var loadingInputs = false
    @ViewState private var showOptional = false
    @ViewState private var galaxyItems: [GalaxyItem] = []
    @ViewState private var galaxySelection: Set<String> = []
    @ViewState private var searching = false
    @ViewState private var searched = false
    @ViewState private var runner = CommandRunner()
    @ViewState private var error: String?
    @ViewState private var galaxyInstalled = true

    private var templates: [ProjectTemplate] {
        ProjectTemplateLibrary.all.filter { template in
            template.tool == tool && (search.isEmpty || template.name.localizedCaseInsensitiveContains(search) || template.summary.localizedCaseInsensitiveContains(search) || template.category.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        SheetScaffold(
            tool == .terraform ? "New Terraform project" : "Ansible templates and Galaxy",
            subtitle: tool == .terraform ? "Start from a validated template or scaffold any module from the Terraform Registry." : "Start from a tested playbook project, or install roles and collections from Ansible Galaxy.",
            primaryTitle: nil,
            width: 1040,
            height: 680
        ) {
            VStack(spacing: 0) {
                TabBar(items: [(AutoTemplateTab.templates, "Templates"), (.remote, tool == .terraform ? "Terraform Registry" : "Ansible Galaxy")], selection: $tab)
                Hairline()
                if let error {
                    InlineBanner(tone: .error, title: "Something went wrong", message: error) {
                        IconButton("xmark", help: "Dismiss") { self.error = nil }
                    }
                    .padding(.horizontal, Metrics.pagePadding)
                    .padding(.top, Metrics.gap)
                }
                switch tab {
                case .templates: builtIn
                case .remote:
                    if tool == .terraform { registry } else { galaxy }
                }
            }
        }
        .onAppear {
            tab = initialTab
            galaxyInstalled = Shell.which("ansible-galaxy") != nil
            if selected == nil, let first = templates.first { choose(first) }
        }
    }

    // MARK: Built-in templates

    private var builtIn: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SearchField(prompt: "Search templates", text: $search, width: nil).padding(8)
                Hairline()
                DataTable(
                    rows: templates,
                    columns: [
                        TableColumn("Template", width: 190, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .symbol($0.symbol, $0.name, nil) },
                        .text("Category", width: 90, secondary: true) { $0.category },
                    ],
                    selection: Binding(get: { selected.map { [$0.id] } ?? [] }, set: { ids in
                        if let id = ids.first, id != selected?.id, let template = ProjectTemplateLibrary.all.first(where: { $0.id == id }) { choose(template) }
                    }),
                    allowsMultipleSelection: false
                )
            }
            .frame(width: 310)
            .background(theme.surface)
            Hairline(vertical: true)
            if let template = selected {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(template.name).font(.hxSection)
                            Text(template.summary).font(.hxCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            ForEach(template.parameters) { parameter in
                                AutoParameterField(parameter: parameter, value: binding(parameter))
                            }
                        }
                        .padding(14)
                    }
                    Hairline()
                    HStack(spacing: 8) {
                        if tool == .ansible, !state.workspace.snapshot.vms.isEmpty {
                            Button("Target My VMs") { targetVMs() }
                                .help("Fill the inventory with the hosts from Virtual Machines")
                        }
                        Spacer()
                        Button("Create Project…") { create(template) }.buttonStyle(.borderedProminent)
                    }
                    .padding(10)
                }
                .frame(width: 320)
                Hairline(vertical: true)
                preview(template)
            } else {
                EmptyState(symbol: "doc.on.doc", title: "Pick a template", message: "Every template is validated and stays fully editable after it is created.")
            }
        }
    }

    private func preview(_ template: ProjectTemplate) -> some View {
        let rendered = template.render(values)
        let files = rendered.keys.sorted()
        let shown = rendered[previewFile] != nil ? previewFile : (files.first ?? "")
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                SectionLabel("Preview")
                Picker("File", selection: Binding(get: { shown }, set: { previewFile = $0 })) {
                    ForEach(files, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Spacer()
                Tag("\(files.count) file\(files.count == 1 ? "" : "s")")
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            Hairline()
            CodeEditor(text: .constant(rendered[shown] ?? ""), editable: false)
        }
    }

    // MARK: Terraform Registry

    private var registry: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    SearchField(prompt: "Search modules: vpc, eks, gke, s3, postgres", text: $registryQuery, width: nil, onSubmit: searchRegistry)
                    Button("Search", action: searchRegistry).disabled(registryQuery.isEmpty || searching)
                }
                .padding(8)
                Hairline()
                if searching {
                    LoadingView(text: "Searching the Terraform Registry…")
                } else if modules.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: searched ? "No modules found" : "Search the public Terraform Registry", message: searched ? "Try a broader keyword." : "Pick a module to scaffold a project with its inputs filled in.")
                } else {
                    DataTable(
                        rows: modules,
                        columns: [
                            TableColumn("Module", width: 250, compare: { $0.source < $1.source }) { .symbol($0.verified ? "checkmark.seal.fill" : "shippingbox", $0.source, $0.verified ? .ok : nil) },
                            .text("Version", width: 70, mono: true) { $0.version },
                            .number("Downloads", width: 90, format: { Int($0).formatted(.number.notation(.compactName)) }) { Double($0.downloads) },
                            .text("Description", width: 320, secondary: true) { $0.description },
                        ],
                        selection: Binding(get: { module.map { [$0.id] } ?? [] }, set: { ids in
                            if let id = ids.first, id != module?.id { selectModule(modules.first { $0.id == id }) }
                        }),
                        defaultSort: TableSort(column: "Downloads", ascending: false),
                        allowsMultipleSelection: false
                    )
                }
            }
            .frame(maxWidth: .infinity)
            Hairline(vertical: true)
            Group {
                if let module {
                    moduleInputs(module)
                } else {
                    EmptyState(symbol: "square.3.layers.3d", title: "No module selected", message: "Select a module to see its inputs.")
                }
            }
            .frame(width: 400)
        }
    }

    private func moduleInputs(_ module: TerraformModuleSummary) -> some View {
        let optional = inputs.filter { !$0.required }.count
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(module.source).font(.hxMono)
                Text(module.description).font(.hxCaption).foregroundStyle(.secondary).lineLimit(3)
                Toggle("Show optional inputs (\(optional))", isOn: $showOptional).toggleStyle(.checkbox).controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            Hairline()
            if loadingInputs {
                LoadingView(text: "Reading module inputs…")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        let shown = inputs.filter { $0.required || showOptional }
                        if shown.isEmpty {
                            Text(inputs.isEmpty ? "This module has no inputs." : "No required inputs. Tick the box above to set optional ones.").font(.hxCaption).foregroundStyle(.tertiary)
                        }
                        ForEach(shown) { input in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(input.name).font(.hxMonoSmall)
                                    if input.required { Tag("required", color: theme.warning) }
                                    Text(input.type).font(.hxCaption).foregroundStyle(.tertiary).lineLimit(1)
                                }
                                TextField(input.defaultValue ?? (input.type == "string" ? "value" : "HCL expression"), text: Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 }))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.hxMono)
                                if !input.description.isEmpty {
                                    Text(input.description).font(.hxCaption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                    .padding(12)
                }
            }
            Hairline()
            HStack {
                Spacer()
                Button("Create Project…") { createFromModule(module) }
                    .buttonStyle(.borderedProminent)
                    .disabled(loadingInputs)
            }
            .padding(10)
        }
    }

    // MARK: Ansible Galaxy

    private var galaxy: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    SearchField(prompt: "Search roles and collections: docker, nginx, k3s", text: $registryQuery, width: nil, onSubmit: searchGalaxy)
                    Button("Search", action: searchGalaxy).disabled(registryQuery.isEmpty || searching)
                    Button("Install", action: installSelected)
                        .buttonStyle(.borderedProminent)
                        .disabled(installTarget == nil || !galaxyInstalled || runner.isRunning || galaxySelection.isEmpty)
                }
                .padding(8)
                Hairline()
                if !galaxyInstalled {
                    ToolMissingBanner(tool: "ansible-galaxy", install: "brew install ansible").padding(8)
                } else if installTarget == nil {
                    InlineBanner(tone: .info, title: "Select a project to install into", message: "Roles go to ./roles and collections to ./collections of the selected project. Close this sheet and pick or create a project first.").padding(8)
                }
                if searching {
                    LoadingView(text: "Searching Ansible Galaxy…")
                } else if galaxyItems.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: searched ? "Nothing found" : "Search Ansible Galaxy", message: searched ? "Try a broader keyword." : "Find community roles and collections, then install them into the selected project.")
                } else {
                    DataTable(
                        rows: galaxyItems,
                        columns: [
                            .text("Name", width: 220, mono: true) { $0.fullName },
                            .status("Kind", width: 90) { ($0.kind, $0.kind == "role" ? .info : .neutral) },
                            .text("Version", width: 70, mono: true) { $0.version },
                            .number("Downloads", width: 90, format: { $0 < 0 ? "-" : Int($0).formatted(.number.notation(.compactName)) }) { Double($0.downloads ?? -1) },
                            .text("Description", width: 300, secondary: true) { $0.description },
                        ],
                        selection: $galaxySelection,
                        allowsMultipleSelection: false,
                        onOpen: { install($0) }
                    )
                }
            }
            .frame(maxWidth: .infinity)
            Hairline(vertical: true)
            ConsoleView(runner: runner, placeholder: "Install output appears here.")
                .padding(10)
                .frame(width: 380)
        }
    }

    // MARK: Actions

    private func binding(_ parameter: TemplateParameter) -> Binding<String> {
        Binding(get: { values[parameter.key] ?? parameter.defaultValue }, set: { values[parameter.key] = $0 })
    }

    private func choose(_ template: ProjectTemplate) {
        selected = template
        values = template.defaultValues
        if let profile = state.selectedProfile, template.parameters.contains(where: { $0.key == "context" }) {
            values["context"] = profile.contextName
            values["kubeconfig"] = profile.source.path
        }
        let names = template.files.keys.sorted()
        previewFile = names.first { $0.hasSuffix("main.tf") || $0 == "site.yml" } ?? names.first ?? ""
    }

    private func targetVMs() {
        let vms = state.workspace.snapshot.vms
        values["group"] = "all"
        values["hosts"] = VMInventory.render(vms).split(separator: "\n").filter { !$0.hasPrefix("[") && !$0.isEmpty }.joined(separator: "\n")
    }

    private func chooseFolder(suggested: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = "Create project folder"
        panel.prompt = "Create"
        panel.nameFieldStringValue = suggested
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func create(_ template: ProjectTemplate) {
        guard let url = chooseFolder(suggested: template.id.replacingOccurrences(of: "tf-", with: "").replacingOccurrences(of: "ans-", with: "")) else { return }
        do {
            _ = try ProjectScaffolder.write(template.render(values), to: url)
            onCreated(url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func searchRegistry() {
        let query = registryQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !searching else { return }
        searching = true
        error = nil
        Task {
            do {
                modules = try await TerraformRegistry.search(query)
            } catch {
                self.error = error.localizedDescription
            }
            searched = true
            searching = false
        }
    }

    private func selectModule(_ item: TerraformModuleSummary?) {
        module = item
        inputs = []
        values = [:]
        guard let item else { return }
        loadingInputs = true
        Task {
            let loaded = (try? await TerraformRegistry.inputs(of: item)) ?? []
            guard module?.id == item.id else { return }
            inputs = loaded
            loadingInputs = false
        }
    }

    private func createFromModule(_ module: TerraformModuleSummary) {
        guard let url = chooseFolder(suggested: module.name) else { return }
        do {
            var files = TerraformRegistry.scaffold(module: module, values: values, inputs: inputs)
            files["versions.tf"] = "terraform {\n  required_version = \">= 1.6\"\n}\n"
            _ = try ProjectScaffolder.write(files, to: url)
            onCreated(url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func searchGalaxy() {
        let query = registryQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !searching else { return }
        searching = true
        error = nil
        Task {
            do {
                galaxyItems = try await AnsibleGalaxy.search(query)
                galaxySelection = []
            } catch {
                self.error = error.localizedDescription
            }
            searched = true
            searching = false
        }
    }

    private func installSelected() {
        guard let item = galaxyItems.first(where: { galaxySelection.contains($0.id) }) else { return }
        install(item)
    }

    private func install(_ item: GalaxyItem) {
        guard let installTarget, galaxyInstalled, !runner.isRunning else { return }
        runner.run("ansible-galaxy \(item.kind) install \(item.fullName)", stream: AnsibleGalaxy.install(item, into: installTarget))
    }
}

private struct AutoParameterField: View {
    let parameter: TemplateParameter
    @Binding var value: String

    private var isOn: Bool {
        let lowered = value.trimmingCharacters(in: .whitespaces).lowercased()
        return !(lowered.isEmpty || lowered == "false" || lowered == "0" || lowered == "no")
    }

    var body: some View {
        switch parameter.kind {
        case .bool:
            VStack(alignment: .leading, spacing: 3) {
                Toggle(parameter.label, isOn: Binding(get: { isOn }, set: { value = $0 ? "true" : "false" }))
                    .toggleStyle(.checkbox)
                    .font(.hxBody)
                if let help = parameter.help {
                    Text(help).font(.hxCaption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .choice:
            FormField(parameter.label, help: parameter.help) {
                Picker(parameter.label, selection: $value) {
                    ForEach(parameter.options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
        case .multiline:
            FormField(parameter.label, help: parameter.help) {
                CodeEditor(text: $value, language: .plain, fontSize: 11.5)
                    .frame(height: 84)
                    .card(padding: 0)
            }
        default:
            FormField(parameter.label, help: parameter.help) {
                TextField(parameter.defaultValue, text: $value).textFieldStyle(.roundedBorder)
            }
        }
    }
}
