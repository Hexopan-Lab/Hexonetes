import AppKit
import HexoKit
import SwiftUI

private enum TFTab: Hashable {
    case run, state, outputs, files
}

struct TerraformView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var projects: [TerraformProject] = []
    @ViewState private var selection: TerraformProject.ID?
    @ViewState private var runner = CommandRunner()
    @ViewState private var tab: TFTab = .run
    @ViewState private var binaries: [String] = []
    @ViewState private var checkedTools = false
    @ViewState private var workspaces: [String] = []
    @ViewState private var currentWorkspace = "default"
    @ViewState private var varFile = ""
    @ViewState private var varFiles: [String] = []
    @ViewState private var hasSavedPlan = false
    @ViewState private var resources: [TerraformResource] = []
    @ViewState private var outputs: [TerraformOutput] = []
    @ViewState private var stateRevision = 0
    @ViewState private var loadingState = false
    @ViewState private var stateError: String?
    @ViewState private var summary: AutoPlanSummary?
    @ViewState private var confirm: String?
    @ViewState private var removing: TerraformProject?
    @ViewState private var askingWorkspace = false
    @ViewState private var newWorkspace = ""
    @ViewState private var resourceFilter = ""
    @ViewState private var resourceSelection: Set<String> = []
    @ViewState private var outputSelection: Set<String> = []
    @ViewState private var showingTemplates = false

    private var project: TerraformProject? { projects.first { $0.id == selection } }
    private var toolReady: Bool { project.map { binaries.contains($0.binary) } ?? false }

    var body: some View {
        Page("Terraform", subtitle: project.map { AutoPaths.display($0.path) } ?? "Plan and apply infrastructure with Terraform or OpenTofu", symbol: "square.3.layers.3d") {
            Button("Open Folder…", action: addProject)
            Button("New from Template…") { showingTemplates = true }
                .buttonStyle(.borderedProminent)
        } content: {
            VStack(spacing: 0) {
                if checkedTools, binaries.isEmpty {
                    ToolMissingBanner(tool: "Terraform or OpenTofu", install: "brew install opentofu")
                        .padding(.horizontal, Metrics.pagePadding)
                        .padding(.vertical, Metrics.gap)
                    Hairline()
                }
                if projects.isEmpty {
                    EmptyState(symbol: "square.3.layers.3d", title: "No Terraform projects", message: "Open a folder that contains .tf files, or start from a template or a Terraform Registry module. Hexonetes runs init, validate, plan, apply and destroy, and shows state resources and outputs.") {
                        Button("New from Template…") { showingTemplates = true }.buttonStyle(.borderedProminent)
                        Button("Open Folder…", action: addProject)
                    }
                } else {
                    HStack(spacing: 0) {
                        ListPane(title: "Projects", items: projects, selection: $selection, onAdd: addProject, menu: { projectMenu($0) }) { item in
                            AutoProjectRow(name: item.name, detail: AutoPaths.display(item.path), badge: item.binary)
                        }
                        .frame(width: 240)
                        Hairline(vertical: true)
                        if let project {
                            detail(project)
                        } else {
                            EmptyState(symbol: "square.3.layers.3d", title: "No project selected", message: "Pick a project on the left.")
                        }
                    }
                }
            }
        }
        .onAppear(perform: appear)
        .task(id: selection) { await refresh(resetting: true) }
        .sheet(isPresented: $showingTemplates) {
            AutoTemplateSheet(tool: .terraform) { url in register(url) }
        }
        .confirm($removing, title: { "Remove \($0.name) from Hexonetes?" }, message: { _ in "Only the entry in this list is removed. The folder, its state and the real infrastructure are not touched." }, confirmTitle: "Remove") { remove($0) }
        .confirmationDialog(confirm.map { "Run \(project?.binary ?? "terraform") \($0)?" } ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { action in
            Button(action == "destroy" ? "Destroy" : (hasSavedPlan ? "Apply Saved Plan" : "Apply"), role: action == "destroy" ? .destructive : nil) { run(action) }
        } message: { action in
            Text(action == "destroy" ? "Every resource managed in workspace \"\(currentWorkspace)\" will be destroyed. This cannot be undone." : "Changes are applied to real infrastructure in workspace \"\(currentWorkspace)\"\(hasSavedPlan ? " using the saved plan" : " without a saved plan").")
        }
        .alert("New workspace", isPresented: $askingWorkspace) {
            TextField("staging", text: $newWorkspace)
            Button("Create", action: createWorkspace)
            Button("Cancel", role: .cancel) { newWorkspace = "" }
        } message: {
            Text("Creates the workspace and switches to it.")
        }
    }

    // MARK: Detail

    private func detail(_ project: TerraformProject) -> some View {
        VStack(spacing: 0) {
            controls(project)
            Hairline()
            TabBar(items: [(TFTab.run, "Run"), (.state, "State (\(resources.count))"), (.outputs, "Outputs (\(outputs.count))"), (.files, "Files")], selection: $tab)
            Hairline()
            switch tab {
            case .run:
                VStack(spacing: Metrics.gap) {
                    if checkedTools, !binaries.isEmpty, !toolReady {
                        InlineBanner(tone: .warning, title: "\(project.binary) is not installed", message: "This project is set to run with \(project.binary). Switch it to \(binaries.joined(separator: " or ")) from the project's context menu.")
                    }
                    AutoPlanSummaryRow(summary: summary, hasSavedPlan: hasSavedPlan, workspace: currentWorkspace)
                    ConsoleView(runner: runner, placeholder: toolReady ? "Run Init first, then Plan. Output streams here." : "Install Terraform or OpenTofu to run commands. Files can still be edited.")
                }
                .padding(Metrics.pagePadding)
            case .state:
                stateTab
            case .outputs:
                outputsTab
            case .files:
                AutoFileEditor(root: project.url, newFilePlaceholder: "variables.tf")
            }
        }
    }

    private func controls(_ project: TerraformProject) -> some View {
        HStack(spacing: 6) {
            Text("Workspace").font(.hxCaption).foregroundStyle(.secondary)
            Picker("Workspace", selection: Binding(get: { currentWorkspace }, set: { switchWorkspace($0) })) {
                ForEach(workspaces.isEmpty ? [currentWorkspace] : workspaces, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            .disabled(!toolReady || runner.isRunning)
            IconButton("plus", help: "New workspace") { askingWorkspace = true }
                .disabled(!toolReady || runner.isRunning)
            Text("Vars").font(.hxCaption).foregroundStyle(.secondary).padding(.leading, 6)
            Picker("Var file", selection: $varFile) {
                Text("None").tag("")
                ForEach(varFiles, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
            .help("Passed as -var-file to plan, apply and destroy")
            Spacer(minLength: 8)
            Group {
                Button("Init") { run("init") }
                Button("Validate") { run("validate") }
                Button("Format") { run("fmt") }
                Button("Plan") { run("plan") }.buttonStyle(.borderedProminent)
                Button(hasSavedPlan ? "Apply Plan" : "Apply") { confirm = "apply" }
                Button("Destroy", role: .destructive) { confirm = "destroy" }
            }
            .disabled(runner.isRunning || !toolReady)
            IconButton("terminal", help: "Open the project folder in Terminal") {
                state.openInTerminal("cd \(KubeCLI.shellQuote(project.url.path))")
            }
            IconButton("folder", help: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
        }
        .controlSize(.small)
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: 44)
    }

    @ViewBuilder
    private var stateTab: some View {
        let filtered = resourceFilter.isEmpty ? resources : resources.filter { $0.address.localizedCaseInsensitiveContains(resourceFilter) || $0.type.localizedCaseInsensitiveContains(resourceFilter) }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(prompt: "Filter resources", text: $resourceFilter, width: 240)
                if !resources.isEmpty {
                    Text(filtered.count == resources.count ? "\(resources.count) resource\(resources.count == 1 ? "" : "s")" : "\(filtered.count) of \(resources.count)").font(.hxCaption).foregroundStyle(.secondary)
                }
                Spacer()
                if loadingState { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", help: "Read state again") { Task { await refresh() } }
                    .disabled(!toolReady || loadingState)
            }
            .padding(.horizontal, Metrics.pagePadding)
            .frame(height: 40)
            Hairline()
            if !toolReady {
                EmptyState(symbol: "square.3.layers.3d", title: "State needs Terraform", message: "Install Terraform or OpenTofu to read the resources in this project's state.")
            } else if let stateError, resources.isEmpty {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not read state", message: stateError + "\n\nA new project needs Init before its state can be read.") {
                    Button("Run Init") { run("init") }.buttonStyle(.borderedProminent).disabled(runner.isRunning)
                    Button("Try Again") { Task { await refresh() } }
                }
            } else if resources.isEmpty {
                if loadingState {
                    LoadingView(text: "Reading state…")
                } else {
                    EmptyState(symbol: "tray", title: "No resources in state", message: "Nothing has been applied in workspace \"\(currentWorkspace)\" yet.")
                }
            } else {
                DataTable(
                    rows: filtered,
                    revision: stateRevision &* 31 &+ resourceFilter.hashValue,
                    columns: Self.resourceColumns,
                    selection: $resourceSelection,
                    defaultSort: TableSort(column: "Address"),
                    autosaveName: "terraform.resources",
                    menu: { rows in
                        [
                            .item(rows.count == 1 ? "Copy Address" : "Copy \(rows.count) Addresses", symbol: "doc.on.doc") { state.copy(rows.map(\.address).joined(separator: "\n")) },
                        ]
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var outputsTab: some View {
        if !toolReady {
            EmptyState(symbol: "square.3.layers.3d", title: "Outputs need Terraform", message: "Install Terraform or OpenTofu to read the outputs in this project's state.")
        } else if outputs.isEmpty {
            if loadingState {
                LoadingView(text: "Reading outputs…")
            } else {
                EmptyState(symbol: "tray", title: "No outputs in state", message: "Outputs appear here after an apply. Sensitive values stay masked.") {
                    Button("Read Again") { Task { await refresh() } }
                }
            }
        } else {
            DataTable(
                rows: outputs,
                revision: stateRevision,
                columns: Self.outputColumns,
                selection: $outputSelection,
                defaultSort: TableSort(column: "Name"),
                autosaveName: "terraform.outputs",
                onOpen: { copyOutput($0) },
                menu: { rows in
                    guard let output = rows.first, rows.count == 1 else { return [] }
                    return [
                        .item("Copy Value", symbol: "doc.on.doc", disabled: output.sensitive) { copyOutput(output) },
                        .item("Copy Name", symbol: "doc.on.doc") { state.copy(output.name) },
                    ]
                }
            )
        }
    }

    private static let resourceColumns: [TableColumn<TerraformResource>] = [
        .text("Address", width: 340, mono: true) { $0.address },
        .text("Type", width: 200) { $0.type },
        .text("Name", width: 160) { $0.name },
        .text("Provider", width: 110, secondary: true) { $0.provider },
        .status("Mode", width: 100) { ($0.mode, $0.mode == "managed" ? .ok : .info) },
    ]

    private static let outputColumns: [TableColumn<TerraformOutput>] = [
        .text("Name", width: 220, mono: true) { $0.name },
        TableColumn("Value", width: 520, compare: { $0.value < $1.value }) { $0.sensitive ? .secondary("Hidden") : .mono($0.value.replacingOccurrences(of: "\n", with: " ")) },
        .status("Sensitivity", width: 110) { $0.sensitive ? ("Sensitive", .warning) : ("Plain", .neutral) },
    ]

    private func projectMenu(_ item: TerraformProject) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("Reveal in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) },
            .item("Open in Terminal", symbol: "terminal") { state.openInTerminal("cd \(KubeCLI.shellQuote(item.url.path))") },
        ]
        let choices = ["terraform", "tofu"].filter { $0 != item.binary }
        entries.append(.submenu("Run With", choices.map { binary in
            .item(binary + (binaries.contains(binary) ? "" : " (not installed)")) { setBinary(binary, for: item) }
        }))
        entries += [.divider, .item("Remove…", symbol: "trash", destructive: true) { removing = item }]
        return entries
    }

    // MARK: Actions

    private func appear() {
        projects = state.workspace.snapshot.terraformProjects
        if selection == nil || project == nil { selection = projects.first?.id }
        #if DEBUG
        switch ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_TAB"] {
        case "state": tab = .state
        case "outputs": tab = .outputs
        case "files": tab = .files
        default: break
        }
        #endif
        Task {
            let found = await Task.detached { TerraformClient.availableBinaries }.value
            binaries = found
            checkedTools = true
            await refresh()
        }
    }

    private func run(_ command: String) {
        guard let project, toolReady, !runner.isRunning else { return }
        let client = TerraformClient(project: project)
        tab = .run
        var extra: [String] = []
        if command == "apply", hasSavedPlan { extra = ["hexonetes.tfplan"] }
        if command == "fmt" { extra = ["-recursive"] }
        let arguments = client.command(command, varFile: varFile.isEmpty ? nil : varFile, extra: extra)
        let reportsChanges = ["plan", "apply", "destroy"].contains(command)
        if reportsChanges { summary = nil }
        let projectID = project.id
        let runner = runner
        runner.run("\(project.binary) \(arguments.joined(separator: " "))  [\(project.name)/\(currentWorkspace)]", stream: client.stream(arguments)) {
            // A saved plan is spent once it is applied, and stale after a destroy.
            if ["apply", "destroy"].contains(command), runner.status == .succeeded {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: project.path).appendingPathComponent("hexonetes.tfplan"))
            }
            guard selection == projectID else { return }
            if reportsChanges {
                // Only the tail matters, and it is read once after the run.
                summary = AutoPlanSummary.parse(runner.buffer.lines.suffix(400).map(\.text))
            }
            Task { await refresh() }
        }
    }

    private func refresh(resetting: Bool = false) async {
        if resetting {
            workspaces = []
            currentWorkspace = "default"
            resources = []
            outputs = []
            stateError = nil
            summary = nil
            varFile = ""
            varFiles = []
            hasSavedPlan = false
            resourceSelection = []
            outputSelection = []
            stateRevision += 1
        }
        guard let project else { return }
        let client = TerraformClient(project: project)
        let local = await Task.detached { (client.varFiles(), client.hasSavedPlan) }.value
        guard selection == project.id else { return }
        varFiles = local.0
        hasSavedPlan = local.1
        if !varFiles.contains(varFile) { varFile = "" }
        guard binaries.contains(project.binary) else { return }
        loadingState = true
        defer { loadingState = false }
        let list = try? await client.workspaces()
        guard selection == project.id else { return }
        if let list {
            workspaces = list.all
            currentWorkspace = list.current
        }
        var failure: String?
        var nextResources: [TerraformResource] = []
        do {
            nextResources = try await client.resources()
        } catch {
            failure = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let nextOutputs = (try? await client.outputs()) ?? []
        guard selection == project.id else { return }
        resources = nextResources
        outputs = nextOutputs
        stateError = failure
        stateRevision += 1
    }

    private func copyOutput(_ output: TerraformOutput) {
        guard !output.sensitive else {
            state.show("Sensitive values are not copied. Use terraform output -raw \(output.name) in a terminal.", tone: .warning)
            return
        }
        state.copy(output.value, message: "Copied \(output.name)")
    }

    private func switchWorkspace(_ name: String) {
        guard let project, name != currentWorkspace else { return }
        let client = TerraformClient(project: project)
        Task {
            do {
                try await client.selectWorkspace(name, create: false)
                summary = nil
                await refresh()
            } catch {
                state.show("Could not switch workspace: \(error.localizedDescription)", tone: .error)
            }
        }
    }

    private func createWorkspace() {
        let name = newWorkspace.trimmingCharacters(in: .whitespaces)
        newWorkspace = ""
        guard let project, !name.isEmpty else { return }
        let client = TerraformClient(project: project)
        Task {
            do {
                try await client.selectWorkspace(name, create: true)
                summary = nil
                await refresh()
                state.show("Created workspace \(name)")
            } catch {
                state.show("Could not create workspace: \(error.localizedDescription)", tone: .error)
            }
        }
    }

    private func addProject() {
        let urls = AutoPaths.chooseFolders(prompt: "Add Project", multiple: true)
        guard !urls.isEmpty else { return }
        let binary = binaries.first ?? "terraform"
        let known = Set(projects.map(\.url.standardizedFileURL.path))
        let added = urls.filter { !known.contains($0.standardizedFileURL.path) }.map { TerraformProject(name: $0.lastPathComponent, path: $0.path, binary: binary) }
        if added.isEmpty {
            selection = projects.first { $0.url.standardizedFileURL.path == urls[0].standardizedFileURL.path }?.id ?? selection
            state.show("That folder is already in the list", tone: .info)
            return
        }
        state.workspace.update { $0.terraformProjects += added }
        projects = state.workspace.snapshot.terraformProjects
        selection = added.first?.id ?? selection
    }

    private func register(_ url: URL) {
        let created = TerraformProject(name: url.lastPathComponent, path: url.path, binary: binaries.first ?? "terraform")
        state.workspace.update { $0.terraformProjects.append(created) }
        projects = state.workspace.snapshot.terraformProjects
        selection = created.id
        tab = .files
        state.show("Created \(url.lastPathComponent). Run Init, then Plan.")
    }

    private func setBinary(_ binary: String, for item: TerraformProject) {
        state.workspace.update { data in
            if let index = data.terraformProjects.firstIndex(where: { $0.id == item.id }) { data.terraformProjects[index].binary = binary }
        }
        projects = state.workspace.snapshot.terraformProjects
        if selection == item.id { Task { await refresh(resetting: true) } }
    }

    private func remove(_ item: TerraformProject) {
        state.workspace.update { $0.terraformProjects.removeAll { $0.id == item.id } }
        projects = state.workspace.snapshot.terraformProjects
        if selection == item.id { selection = projects.first?.id }
    }
}
