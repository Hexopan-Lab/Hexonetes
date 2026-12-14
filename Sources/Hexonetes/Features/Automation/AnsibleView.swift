import AppKit
import HexoKit
import SwiftUI

private enum AnsTab: Hashable {
    case run, adHoc, inventory, files
}

private struct AnsGroup: Identifiable {
    let id: String
    let count: Int
}

struct AnsibleView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var projects: [AnsibleProject] = []
    @ViewState private var selection: AnsibleProject.ID?
    @ViewState private var runner = CommandRunner()
    @ViewState private var tab: AnsTab = .run
    @ViewState private var installed = true
    @ViewState private var playbooks: [AnsiblePlaybook] = []
    @ViewState private var playbooksLoaded = false
    @ViewState private var playbook: AnsiblePlaybook.ID?
    @ViewState private var options = AnsibleRunOptions()
    @ViewState private var inventory: AnsibleInventory?
    @ViewState private var inventoryRevision = 0
    @ViewState private var inventoryError: String?
    @ViewState private var loadingInventory = false
    @ViewState private var group: String? = "all"
    @ViewState private var hostSelection: Set<String> = []
    @ViewState private var adHocPattern = "all"
    @ViewState private var adHocModule = "ping"
    @ViewState private var adHocArgs = ""
    @ViewState private var adding = false
    @ViewState private var removing: AnsibleProject?
    @ViewState private var templateTab: AutoTemplateTab?
    @ViewState private var useVMInventory = false
    @ViewState private var vmCount = 0
    @ViewState private var pendingTargets: [String] = []

    private static let modules = ["ping", "setup", "shell", "command", "raw", "service", "package", "apt", "dnf", "copy", "reboot"]

    private var project: AnsibleProject? { projects.first { $0.id == selection } }

    /// The selected project, pointed at the generated VM inventory when that is switched on.
    private var effectiveProject: AnsibleProject? {
        guard var project else { return nil }
        if useVMInventory { project.inventory = VMInventory.url.path }
        return project
    }

    private var reloadKey: String { "\(selection?.uuidString ?? "")|\(useVMInventory)" }

    var body: some View {
        Page("Ansible", subtitle: project.map { AutoPaths.display($0.path) } ?? "Run playbooks and ad-hoc modules against your inventories", symbol: "terminal") {
            if project != nil {
                Toggle("Target VMs", isOn: $useVMInventory)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(vmCount == 0)
                    .help(vmCount == 0 ? "Add hosts under Virtual Machines to use them as an inventory" : "Use the inventory generated from Virtual Machines instead of the project's own")
            }
            Button("Galaxy…") { templateTab = .remote }
                .help("Search and install roles and collections from Ansible Galaxy")
            Button("Open Folder…") { adding = true }
            Button("New from Template…") { templateTab = .templates }
                .buttonStyle(.borderedProminent)
        } content: {
            VStack(spacing: 0) {
                if !installed {
                    ToolMissingBanner(tool: "Ansible", install: "brew install ansible")
                        .padding(.horizontal, Metrics.pagePadding)
                        .padding(.vertical, Metrics.gap)
                    Hairline()
                }
                if !pendingTargets.isEmpty, projects.isEmpty {
                    InlineBanner(tone: .info, title: "\(pendingTargets.count) VM\(pendingTargets.count == 1 ? "" : "s") waiting to be targeted", message: "Open or create an Ansible project and the run is limited to: \(pendingTargets.joined(separator: ", "))")
                        .padding(.horizontal, Metrics.pagePadding)
                        .padding(.vertical, Metrics.gap)
                }
                if projects.isEmpty {
                    EmptyState(symbol: "terminal", title: "No Ansible projects", message: "Open a project folder with its inventory (INI, YAML, or a dynamic inventory script or plugin config), or start from a tested template. Hexonetes runs playbooks with check and diff, browses inventories and fires ad-hoc modules.") {
                        Button("New from Template…") { templateTab = .templates }.buttonStyle(.borderedProminent)
                        Button("Open Folder…") { adding = true }
                    }
                } else {
                    HStack(spacing: 0) {
                        ListPane(title: "Projects", items: projects, selection: $selection, onAdd: { adding = true }, menu: { projectMenu($0) }) { item in
                            AutoProjectRow(name: item.name, detail: "inventory: \(item.inventory)")
                        }
                        .frame(width: 240)
                        Hairline(vertical: true)
                        if let project {
                            detail(project)
                        } else {
                            EmptyState(symbol: "terminal", title: "No project selected", message: "Pick a project on the left.")
                        }
                    }
                }
            }
        }
        .onAppear(perform: appear)
        .task(id: reloadKey) { await reload() }
        .sheet(item: Binding(get: { templateTab.map(AnsSheetRequest.init) }, set: { templateTab = $0?.tab })) { request in
            AutoTemplateSheet(tool: .ansible, installTarget: project?.url, initialTab: request.tab) { url in
                let created = AnsibleProject(name: url.lastPathComponent, path: url.path, inventory: "inventory.ini")
                add(created)
                state.show("Created \(url.lastPathComponent)")
            }
        }
        .sheet(isPresented: $adding) {
            AnsAddProjectSheet { add($0) }
        }
        .confirm($removing, title: { "Remove \($0.name) from Hexonetes?" }, message: { _ in "Only the entry in this list is removed. The folder is not touched." }, confirmTitle: "Remove") { remove($0) }
    }

    // MARK: Detail

    private func detail(_ project: AnsibleProject) -> some View {
        VStack(spacing: 0) {
            TabBar(items: [(AnsTab.run, "Run (\(playbooks.count))"), (.adHoc, "Ad-hoc"), (.inventory, "Inventory (\(inventory?.hosts.count ?? 0))"), (.files, "Files")], selection: $tab)
            Hairline()
            switch tab {
            case .run: runTab
            case .adHoc: adHocTab
            case .inventory: inventoryTab
            case .files: AutoFileEditor(root: project.url, newFilePlaceholder: "playbooks/deploy.yml")
            }
        }
    }

    private var runTab: some View {
        HStack(spacing: 0) {
            ListPane(title: "Playbooks", items: playbooks, selection: $playbook) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.path).font(.hxMono).lineLimit(1).truncationMode(.head)
                    Text(item.plays.isEmpty ? "hosts: \(item.hosts.joined(separator: ", "))" : item.plays.joined(separator: " · "))
                        .font(.hxCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .overlay {
                if playbooksLoaded, playbooks.isEmpty {
                    Text("No playbooks found in the project folder or ./playbooks.")
                        .font(.hxCaption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(16)
                }
            }
            .frame(width: 250)
            Hairline(vertical: true)
            VStack(spacing: Metrics.gap) {
                if useVMInventory {
                    InlineBanner(tone: .info, title: "Using the Virtual Machines inventory", message: options.limit.isEmpty ? "All \(vmCount) hosts from Virtual Machines are in scope." : "Limited to: \(options.limit)") {
                        Button("Use Project Inventory") { useVMInventory = false }.controlSize(.small)
                    }
                }
                runOptions
                ConsoleView(runner: runner, placeholder: installed ? "Pick a playbook and run it. Output streams here." : "Install Ansible to run playbooks. Files can still be edited.")
            }
            .padding(Metrics.pagePadding)
        }
    }

    private var runOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                FormField("Limit") { TextField("hosts or groups", text: $options.limit).textFieldStyle(.roundedBorder) }
                FormField("Tags") { TextField("comma separated", text: $options.tags).textFieldStyle(.roundedBorder) }
                FormField("Extra vars") { TextField("key=value or JSON", text: $options.extraVars).textFieldStyle(.roundedBorder) }
                FormField("Verbosity") {
                    Picker("Verbosity", selection: $options.verbosity) {
                        Text("Normal").tag(0)
                        Text("-v").tag(1)
                        Text("-vv").tag(2)
                        Text("-vvv").tag(3)
                        Text("-vvvv").tag(4)
                    }
                    .labelsHidden()
                }
                .frame(width: 100)
            }
            HStack(spacing: 14) {
                Group {
                    Toggle("Check mode (dry run)", isOn: $options.check)
                    Toggle("Show diffs", isOn: $options.diff)
                    Toggle("Become (sudo)", isOn: $options.become)
                }
                .toggleStyle(.checkbox)
                .fixedSize()
                Spacer(minLength: 8)
                Group {
                    Button("Syntax Check", action: syntaxCheck)
                        .disabled(playbook == nil || runner.isRunning || !installed)
                    Button(options.check ? "Run Check" : "Run Playbook", action: runPlaybook)
                        .buttonStyle(.borderedProminent)
                        .disabled(playbook == nil || runner.isRunning || !installed)
                }
                .fixedSize()
            }
            .controlSize(.small)
        }
        .card(padding: 12)
    }

    private var adHocTab: some View {
        VStack(spacing: Metrics.gap) {
            HStack(alignment: .bottom, spacing: 10) {
                FormField("Pattern") { TextField("all", text: $adHocPattern).textFieldStyle(.roundedBorder) }
                    .frame(width: 200)
                FormField("Module") {
                    Picker("Module", selection: $adHocModule) {
                        ForEach(Self.modules, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                }
                .frame(width: 140)
                FormField("Arguments") {
                    TextField("for example: uptime", text: $adHocArgs)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(runAdHoc)
                }
                Button("Run", action: runAdHoc)
                    .buttonStyle(.borderedProminent)
                    .disabled(runner.isRunning || !installed || adHocPattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .card(padding: 12)
            ConsoleView(runner: runner, placeholder: installed ? "Runs one module on every host that matches the pattern." : "Install Ansible to run ad-hoc modules.")
        }
        .padding(Metrics.pagePadding)
    }

    @ViewBuilder
    private var inventoryTab: some View {
        if !installed {
            EmptyState(symbol: "list.bullet.rectangle", title: "Inventory needs Ansible", message: "Install Ansible so Hexonetes can resolve groups, hosts and variables with ansible-inventory.")
        } else if let inventoryError {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not read the inventory", message: inventoryError) {
                Button("Try Again") { Task { await reload() } }
            }
        } else if let inventory {
            let groups = inventory.groups.keys.sorted { $0 == "all" ? true : ($1 == "all" ? false : $0 < $1) }.map { AnsGroup(id: $0, count: inventory.groups[$0]?.count ?? 0) }
            let members = group.flatMap { name in name == "all" ? nil : inventory.groups[name].map(Set.init) }
            let hosts = members.map { set in inventory.hosts.filter { set.contains($0.name) } } ?? inventory.hosts
            HStack(spacing: 0) {
                ListPane(title: "Groups", items: groups, selection: $group, menu: { item in
                    [
                        .item("Use as Ad-hoc Pattern", symbol: "bolt") { useAdHoc(item.id) },
                        .item("Use as Playbook Limit", symbol: "scope") { useLimit(item.id) },
                    ]
                }) { item in
                    HStack {
                        Text(item.id).font(.hxBody).lineLimit(1)
                        Spacer(minLength: 4)
                        Tag("\(item.count)")
                    }
                }
                .frame(width: 220)
                Hairline(vertical: true)
                DataTable(
                    rows: hosts,
                    revision: inventoryRevision &* 31 &+ (group ?? "").hashValue,
                    columns: Self.hostColumns,
                    selection: $hostSelection,
                    defaultSort: TableSort(column: "Host"),
                    autosaveName: "ansible.hosts",
                    onOpen: { useAdHoc($0.name) },
                    menu: { rows in
                        let pattern = rows.map(\.name).joined(separator: ",")
                        return [
                            .item("Use as Ad-hoc Pattern", symbol: "bolt") { useAdHoc(pattern) },
                            .item("Use as Playbook Limit", symbol: "scope") { useLimit(pattern) },
                            .divider,
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(rows.map(\.name).joined(separator: "\n")) },
                        ]
                    }
                )
            }
        } else {
            LoadingView(text: loadingInventory ? "Reading inventory…" : "Waiting for inventory…")
        }
    }

    private static let hostColumns: [TableColumn<AnsibleHost>] = [
        .text("Host", width: 220, mono: true) { $0.name },
        .text("Groups", width: 240, secondary: true) { $0.groups.joined(separator: ", ") },
        .text("Address", width: 170, mono: true) { $0.variables["ansible_host"] ?? "-" },
        .text("User", width: 110) { $0.variables["ansible_user"] ?? "-" },
        .text("Port", width: 60) { $0.variables["ansible_port"] ?? "-" },
    ]

    private func projectMenu(_ item: AnsibleProject) -> [MenuEntry] {
        [
            .item("Reveal in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) },
            .item("Open in Terminal", symbol: "terminal") { state.openInTerminal("cd \(KubeCLI.shellQuote(item.url.path))") },
            .divider,
            .item("Remove…", symbol: "trash", destructive: true) { removing = item },
        ]
    }

    // MARK: Actions

    private func appear() {
        installed = AnsibleClient.isInstalled
        projects = state.workspace.snapshot.ansibleProjects
        vmCount = state.workspace.snapshot.vms.count
        if selection == nil || project == nil { selection = projects.first?.id }
        if !state.ansibleTargets.isEmpty {
            pendingTargets = state.ansibleTargets
            state.ansibleTargets = []
        }
        applyPendingTargets()
        #if DEBUG
        switch ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_TAB"] {
        case "adhoc": tab = .adHoc
        case "inventory": tab = .inventory
        case "files": tab = .files
        default: break
        }
        #endif
    }

    /// Hosts handed over from Virtual Machines become the limit and the ad-hoc pattern.
    private func applyPendingTargets() {
        guard !pendingTargets.isEmpty, project != nil else { return }
        let limit = pendingTargets.joined(separator: ",")
        pendingTargets = []
        useVMInventory = true
        options.limit = limit
        adHocPattern = limit
        tab = .run
    }

    private func reload() async {
        playbooks = []
        playbooksLoaded = false
        inventory = nil
        inventoryError = nil
        hostSelection = []
        guard let target = effectiveProject else { return }
        let key = reloadKey
        if useVMInventory { _ = try? VMInventory.write(state.workspace.snapshot.vms) }
        let client = AnsibleClient(project: target)
        let found = await Task.detached { client.playbooks() }.value
        guard key == reloadKey else { return }
        playbooks = found
        playbooksLoaded = true
        if playbook == nil || !found.contains(where: { $0.id == playbook }) { playbook = found.first?.id }
        guard installed else { return }
        loadingInventory = true
        defer { loadingInventory = false }
        do {
            let loaded = try await client.inventory()
            guard key == reloadKey else { return }
            inventory = loaded
            inventoryRevision += 1
            if let group, loaded.groups[group] == nil { self.group = "all" }
        } catch {
            guard key == reloadKey else { return }
            inventoryError = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func useAdHoc(_ pattern: String) {
        adHocPattern = pattern
        tab = .adHoc
    }

    private func useLimit(_ pattern: String) {
        options.limit = pattern
        tab = .run
    }

    private func runPlaybook() {
        guard let target = effectiveProject, let playbook, installed, !runner.isRunning else { return }
        var title = "ansible-playbook \(playbook)"
        if options.check { title += " --check" }
        if options.diff { title += " --diff" }
        if !options.limit.isEmpty { title += " --limit \(options.limit)" }
        if !options.tags.isEmpty { title += " --tags \(options.tags)" }
        runner.run(title, stream: AnsibleClient(project: target).runPlaybook(playbook, options: options))
    }

    private func syntaxCheck() {
        guard let target = effectiveProject, let playbook, installed, !runner.isRunning else { return }
        runner.run("ansible-playbook \(playbook) --syntax-check", notify: false, stream: AnsibleClient(project: target).syntaxCheck(playbook))
    }

    private func runAdHoc() {
        let pattern = adHocPattern.trimmingCharacters(in: .whitespaces)
        guard let target = effectiveProject, installed, !runner.isRunning, !pattern.isEmpty else { return }
        runner.run("ansible \(pattern) -m \(adHocModule)\(adHocArgs.isEmpty ? "" : " -a '\(adHocArgs)'")", stream: AnsibleClient(project: target).adHoc(pattern: pattern, module: adHocModule, arguments: adHocArgs))
    }

    private func add(_ created: AnsibleProject) {
        state.workspace.update { $0.ansibleProjects.append(created) }
        projects = state.workspace.snapshot.ansibleProjects
        selection = created.id
        applyPendingTargets()
    }

    private func remove(_ item: AnsibleProject) {
        state.workspace.update { $0.ansibleProjects.removeAll { $0.id == item.id } }
        projects = state.workspace.snapshot.ansibleProjects
        if selection == item.id { selection = projects.first?.id }
    }
}

private struct AnsSheetRequest: Identifiable {
    let tab: AutoTemplateTab
    var id: Int { tab == .templates ? 0 : 1 }
}

private struct AnsAddProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (AnsibleProject) -> Void
    @ViewState private var name = ""
    @ViewState private var path = ""
    @ViewState private var inventory = "inventory.ini"

    private static let candidates = ["inventory.ini", "inventory.yml", "inventory.yaml", "hosts", "hosts.ini", "inventory/hosts", "inventory", "inventories/production/hosts"]

    var body: some View {
        SheetScaffold("Add Ansible project", subtitle: "Point Hexonetes at an existing project folder and its inventory.", primaryTitle: "Add", primaryDisabled: path.isEmpty || inventory.isEmpty, onPrimary: add) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Project folder") {
                    HStack(spacing: 6) {
                        TextField("~/code/infra/ansible", text: $path).textFieldStyle(.roundedBorder)
                        Button("Choose…", action: choose)
                    }
                }
                FormField("Name") {
                    TextField(path.isEmpty ? "ansible" : URL(fileURLWithPath: path).lastPathComponent, text: $name).textFieldStyle(.roundedBorder)
                }
                FormField("Inventory", help: "Path relative to the project folder: a file, a directory, or a plugin config.") {
                    TextField("inventory.ini", text: $inventory).textFieldStyle(.roundedBorder)
                }
            }
            .padding(18)
        }
    }

    private func choose() {
        guard let url = AutoPaths.chooseFolders(prompt: "Choose", multiple: false).first else { return }
        path = url.path
        if name.isEmpty { name = url.lastPathComponent }
        if let found = Self.candidates.first(where: { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }) {
            inventory = found
        }
    }

    private func add() {
        let folder = (path.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        onAdd(AnsibleProject(name: name.isEmpty ? URL(fileURLWithPath: folder).lastPathComponent : name, path: folder, inventory: inventory.trimmingCharacters(in: .whitespaces)))
        dismiss()
    }
}
