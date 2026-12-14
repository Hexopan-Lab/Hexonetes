import AppKit
import HexoKit
import SwiftUI

private enum VMTab: Hashable {
    case dashboard, processes, containers, forwards, console
}

struct VirtualMachinesView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var hosts: [SSHHost] = []
    @ViewState private var selection: SSHHost.ID?
    @ViewState private var editing: SSHHost?
    @ViewState private var removing: SSHHost?
    @ViewState private var keyTarget: SSHHost?
    @ViewState private var forwardTarget: SSHHost?
    @ViewState private var runner = CommandRunner()
    @ViewState private var command = "uptime && df -h / && free -h"
    @ViewState private var tab: VMTab = .dashboard
    @ViewState private var marked: Set<UUID> = []
    @ViewState private var filter = ""
    @ViewState private var sshInstalled = true

    private var host: SSHHost? { hosts.first { $0.id == selection } }

    private var filteredHosts: [SSHHost] {
        filter.isEmpty ? hosts : hosts.filter { $0.name.localizedCaseInsensitiveContains(filter) || $0.host.localizedCaseInsensitiveContains(filter) || $0.group.localizedCaseInsensitiveContains(filter) }
    }

    private var connectedCount: Int {
        hosts.reduce(0) { $0 + (state.vmMonitors[$1.id]?.isConnected == true ? 1 : 0) }
    }

    var body: some View {
        Page("Virtual Machines", subtitle: hosts.isEmpty ? "Monitor and operate hosts over SSH" : "\(connectedCount) of \(hosts.count) connected", symbol: "desktopcomputer") {
            if !hosts.isEmpty {
                SearchField(prompt: "Filter hosts", text: $filter, width: 170)
                ansibleMenu
            }
            Button("Import SSH Config") { importSSHConfig() }
                .help("Add the hosts defined in ~/.ssh/config")
            Button("Add VM") { addHost() }
                .buttonStyle(.borderedProminent)
        } content: {
            VStack(spacing: 0) {
                if !sshInstalled {
                    ToolMissingBanner(tool: "ssh", install: "xcode-select --install")
                        .padding(.horizontal, Metrics.pagePadding)
                        .padding(.top, Metrics.gap)
                }
                if hosts.isEmpty {
                    EmptyState(symbol: "desktopcomputer", title: "No virtual machines", message: "Add a host with its address and login, or import the hosts already defined in ~/.ssh/config. Hexonetes uses your system ssh, keys and agent, and only talks to a host while you are connected.") {
                        Button("Add VM") { addHost() }.buttonStyle(.borderedProminent)
                        Button("Import SSH Config") { importSSHConfig() }
                    }
                } else {
                    HStack(spacing: 0) {
                        hostList.frame(width: 240)
                        Hairline(vertical: true)
                        detail
                    }
                }
            }
        }
        .onAppear(perform: appear)
        .sheet(item: $forwardTarget) { host in
            NewVMForwardSheet(host: host)
        }
        .onChange(of: state.vmForwards.count) { old, new in
            if new > old, let last = state.vmForwards.last, last.host.id == selection { tab = .forwards }
        }
        .sheet(item: $editing) { host in
            VMEditor(host: host) { saved in
                state.workspace.update { data in
                    if let index = data.vms.firstIndex(where: { $0.id == saved.id }) {
                        data.vms[index] = saved
                    } else {
                        data.vms.append(saved)
                    }
                }
                load()
                selection = saved.id
            }
        }
        .confirm($removing, title: { "Remove \($0.name)?" }, message: { _ in "The host is removed from Hexonetes and its stored password is deleted. Nothing changes on the machine itself." }, confirmTitle: "Remove") { remove($0) }
        .confirm($keyTarget, title: { "Switch \($0.name) to key login?" }, message: { _ in "Your public key is added to ~/.ssh/authorized_keys on the host (a key is generated if you have none), then the stored password is removed." }, confirmTitle: "Install Key") { useKey($0) }
    }

    // MARK: Header

    private var ansibleMenu: some View {
        Menu {
            if let host {
                Button("Run on \(host.name)") { openAnsible([host]) }
            }
            Button("Run on marked hosts (\(marked.count))") { openAnsible(hosts.filter { marked.contains($0.id) }) }
                .disabled(marked.isEmpty)
            Button("Run on connected hosts (\(connectedCount))") { openAnsible(hosts.filter { state.vmMonitors[$0.id]?.isConnected == true }) }
                .disabled(connectedCount == 0)
            Button("Run on all hosts (\(hosts.count))") { openAnsible(hosts) }
            Divider()
            if let host {
                Button(marked.contains(host.id) ? "Unmark \(host.name)" : "Mark \(host.name)") { toggleMark(host) }
            }
            Button("Mark all") { marked = Set(hosts.map(\.id)) }
            Button("Clear marks") { marked = [] }.disabled(marked.isEmpty)
        } label: {
            Label(marked.isEmpty ? "Ansible" : "Ansible (\(marked.count))", systemImage: "terminal")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Run Ansible against these hosts using the generated VM inventory")
    }

    // MARK: List

    private var hostList: some View {
        ListPane(title: "Hosts", items: filteredHosts, selection: $selection, onAdd: addHost, menu: { hostMenu($0) }) { item in
            VMHostRow(host: item, monitor: state.vmMonitors[item.id], marked: marked.contains(item.id))
        }
        .overlay {
            if filteredHosts.isEmpty {
                Text("No hosts match the filter.").font(.hxCaption).foregroundStyle(.tertiary)
            }
        }
    }

    private func hostMenu(_ item: SSHHost) -> [MenuEntry] {
        let active = state.vmMonitors[item.id]?.isActive == true
        return [
            .item(active ? "Disconnect" : "Connect", symbol: active ? "bolt.slash" : "bolt.horizontal") { toggleConnection(item) },
            .item("Open SSH in Terminal", symbol: "terminal") { state.openInTerminal(SSHClient(host: item).terminalCommand) },
            .item("Port Forward…", symbol: "arrow.left.arrow.right") { forwardTarget = item },
            .item("Copy SSH Command", symbol: "doc.on.doc") { state.copy((["ssh"] + SSHClient(host: item).arguments(batch: false)).map(KubeCLI.shellQuote).joined(separator: " ")) },
            .divider,
            .item(marked.contains(item.id) ? "Unmark for Ansible" : "Mark for Ansible", symbol: "checkmark.circle") { toggleMark(item) },
            .item("Run Ansible on This Host", symbol: "play") { openAnsible([item]) },
            .divider,
            .item("Edit…", symbol: "slider.horizontal.3") { editing = item },
            .item("Remove…", symbol: "trash", destructive: true) { removing = item },
        ]
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let host, let monitor = state.vmMonitors[host.id] {
            VStack(spacing: 0) {
                VMDetailHeader(
                    host: host,
                    monitor: monitor,
                    onToggle: { toggleConnection(host) },
                    onTerminal: { state.openInTerminal(SSHClient(host: host).terminalCommand) },
                    onRunCommand: { tab = .console },
                    onPortForward: { forwardTarget = host },
                    onUseKey: { keyTarget = host },
                    onEdit: { editing = host }
                )
                Hairline()
                VMFleetSummary(hosts: hosts, monitors: state.vmMonitors, selection: $selection)
                TabBar(items: [(VMTab.dashboard, "Dashboard"), (.processes, "Processes"), (.containers, "Containers"), (.forwards, forwardsTitle(host)), (.console, "Console")], selection: $tab)
                Hairline()
                VMTabContent(host: host, monitor: monitor, tab: tab, runner: runner, command: $command, onRun: { runCommand(host) }, onPortForward: { forwardTarget = host }, onTerminal: { state.openInTerminal(SSHClient(host: host).terminalCommand) })
            }
        } else {
            EmptyState(symbol: "desktopcomputer", title: "No host selected", message: "Pick a host on the left to connect and see its live dashboard.")
        }
    }

    private func forwardsTitle(_ host: SSHHost) -> String {
        let _ = state.vmForwardsRevision
        let running = state.vmForwards.filter { $0.host.id == host.id && $0.isRunning }.count
        return running > 0 ? "Forwards \(running)" : "Forwards"
    }

    // MARK: Actions

    private func appear() {
        sshInstalled = SSHClient.isInstalled
        load()
        #if DEBUG
        installDemoMonitors()
        #endif
    }

    private func load() {
        hosts = state.workspace.snapshot.vms.sorted { ($0.group, $0.name) < ($1.group, $1.name) }
        for host in hosts { _ = state.monitor(for: host) }
        if selection == nil || !hosts.contains(where: { $0.id == selection }) { selection = hosts.first?.id }
        marked.formIntersection(hosts.map(\.id))
        _ = try? VMInventory.write(hosts)
    }

    #if DEBUG
    private func installDemoMonitors() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["HEXONETES_VM_DEMO"] != nil else { return }
        for (index, host) in hosts.enumerated() where index < 3 && state.vmMonitors[host.id]?.isActive != true {
            state.vmMonitors[host.id] = VMMonitor.demo(host: host, seed: Double(index) * 0.35)
        }
        switch environment["HEXONETES_SNAPSHOT_TAB"] {
        case "processes": tab = .processes
        case "containers": tab = .containers
        case "console": tab = .console
        case "forwards": tab = .forwards
        default: break
        }
    }
    #endif

    private func addHost() {
        editing = SSHHost(name: "", host: "", user: "", authMethod: .password)
    }

    private func toggleConnection(_ host: SSHHost) {
        let monitor = state.monitor(for: host)
        if monitor.isActive { monitor.disconnect() } else { monitor.connect() }
    }

    private func toggleMark(_ host: SSHHost) {
        if marked.contains(host.id) { marked.remove(host.id) } else { marked.insert(host.id) }
    }

    private func openAnsible(_ targets: [SSHHost]) {
        guard !targets.isEmpty else { return }
        _ = try? VMInventory.write(hosts)
        state.ansibleTargets = targets.map(\.inventoryName)
        state.navigation = .ansible
    }

    private func runCommand(_ host: SSHHost) {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        runner.run("ssh \(host.name): \(text)", notify: false, stream: SSHClient(host: host).stream(text))
    }

    private func useKey(_ host: SSHHost) {
        state.perform("Installed SSH key on \(host.name)", notify: false) {
            let key = try await SSHClient.localPublicKey(generateIfMissing: true)
            try await SSHClient(host: host).installPublicKey(key.publicKey)
            var updated = host
            updated.authMethod = .key
            updated.identityFile = key.privateKey
            _ = try await SSHClient(host: updated).test()
            host.storePassword(nil)
            state.workspace.update { data in
                if let index = data.vms.firstIndex(where: { $0.id == host.id }) { data.vms[index] = updated }
            }
            load()
        }
    }

    private func importSSHConfig() {
        let imported = SSHConfigImporter.importHosts()
        let existing = Set(hosts.map(\.host))
        let fresh = imported.filter { !existing.contains($0.host) }
        guard !fresh.isEmpty else {
            state.show(imported.isEmpty ? "No hosts found in ~/.ssh/config" : "All hosts from ~/.ssh/config are already added", tone: .info)
            return
        }
        state.workspace.update { $0.vms += fresh }
        load()
        state.show("Imported \(fresh.count) host\(fresh.count == 1 ? "" : "s") from ~/.ssh/config")
    }

    private func remove(_ host: SSHHost) {
        for forward in state.vmForwards where forward.host.id == host.id { state.stopVMForward(forward) }
        state.vmMonitors[host.id]?.disconnect()
        state.vmMonitors.removeValue(forKey: host.id)
        host.storePassword(nil)
        state.workspace.update { $0.vms.removeAll { $0.id == host.id } }
        marked.remove(host.id)
        load()
    }
}

// MARK: - Rows and header

private struct VMHostRow: View {
    @Environment(\.theme) private var theme
    let host: SSHHost
    let monitor: VMMonitor?
    let marked: Bool

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(tone: monitor?.tone ?? .neutral)
            VStack(alignment: .leading, spacing: 1) {
                Text(host.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(host.display).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if marked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.accent)
                    .help("Marked for Ansible")
            }
        }
    }
}

private struct VMDetailHeader: View {
    let host: SSHHost
    let monitor: VMMonitor
    let onToggle: () -> Void
    let onTerminal: () -> Void
    let onRunCommand: () -> Void
    let onPortForward: () -> Void
    let onUseKey: () -> Void
    let onEdit: () -> Void

    private var infoLine: String {
        var parts = [host.display]
        if let snapshot = monitor.snapshot, monitor.isActive {
            if !snapshot.os.isEmpty { parts.append(snapshot.os) }
            if snapshot.uptime > 0 { parts.append("up \(KubeDate.duration(snapshot.uptime))") }
        } else if !host.jumpHost.isEmpty, !host.usesSSHConfig {
            parts.append("via \(host.jumpHost)")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(host.name).font(.hxSection).lineLimit(1)
                    statusBadge
                    Tag(host.group)
                    ForEach(host.tags.prefix(3), id: \.self) { Tag($0) }
                }
                Text(infoLine).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .layoutPriority(0)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if monitor.isActive {
                    Button("Disconnect", action: onToggle)
                } else {
                    Button("Connect", action: onToggle).buttonStyle(.borderedProminent)
                }
                Button("Terminal", action: onTerminal).help("Open an SSH session in Terminal")
                Button("Run Command", action: onRunCommand)
                Button("Port Forward", action: onPortForward).help("Tunnel a port on this Mac to a service on this host")
                if host.authMethod == .password, !host.usesSSHConfig {
                    Button("Use SSH Key", action: onUseKey).help("Install your public key on this host and switch to key login")
                }
                if monitor.isActive {
                    IconButton("arrow.clockwise", help: "Sample now") { monitor.refresh() }
                }
                IconButton("slider.horizontal.3", help: "Edit host", action: onEdit)
            }
            .controlSize(.small)
            .fixedSize()
            .layoutPriority(1)
        }
        .padding(.horizontal, Metrics.pagePadding)
        .frame(height: 48)
    }

    @ViewBuilder
    private var statusBadge: some View {
        if case .failed(let message) = monitor.status {
            StatusBadge(text: monitor.statusText, tone: .error).help(message)
        } else {
            StatusBadge(text: monitor.statusText, tone: monitor.tone)
        }
    }
}

// MARK: - Fleet summary

private struct VMFleetRow: Identifiable {
    let id: UUID
    let name: String
    let os: String
    let cpu: Double
    let memory: Double
    let disk: Double
    let load: Double
    let gpus: Int
}

/// One line per connected host. Shown only when two or more are live, so a single VM keeps the full height.
private struct VMFleetSummary: View {
    let hosts: [SSHHost]
    let monitors: [UUID: VMMonitor]
    @Binding var selection: SSHHost.ID?

    var body: some View {
        var rows: [VMFleetRow] = []
        var revision = 0
        for host in hosts {
            guard let monitor = monitors[host.id], monitor.isConnected, let snapshot = monitor.frame.snapshot else { continue }
            revision = revision &* 31 &+ monitor.frame.revision &+ rows.count
            rows.append(VMFleetRow(id: host.id, name: host.name, os: snapshot.os, cpu: snapshot.cpuPercent / 100, memory: snapshot.memoryFraction, disk: snapshot.diskFraction, load: snapshot.load.first ?? 0, gpus: snapshot.gpus.count))
        }
        return Group {
            if rows.count >= 2 {
                DataTable(
                    rows: rows,
                    revision: revision,
                    columns: Self.columns,
                    selection: Binding(get: { selection.map { [$0] } ?? [] }, set: { if let first = $0.first { selection = first } }),
                    allowsMultipleSelection: false
                )
                .frame(height: CGFloat(min(rows.count, 4)) * Metrics.rowHeight + 34)
                Hairline()
            }
        }
    }

    private static let columns: [TableColumn<VMFleetRow>] = [
        TableColumn("Connected host", id: "host", width: 180, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .status($0.name, .ok) },
        TableColumn("CPU", width: 150, compare: { $0.cpu < $1.cpu }) { .meter($0.cpu, "\(Int(($0.cpu * 100).rounded()))%") },
        TableColumn("Memory", width: 150, compare: { $0.memory < $1.memory }) { .meter($0.memory, "\(Int(($0.memory * 100).rounded()))%") },
        TableColumn("Disk /", id: "disk", width: 150, compare: { $0.disk < $1.disk }) { .meter($0.disk, "\(Int(($0.disk * 100).rounded()))%") },
        .number("Load", width: 60, format: { String(format: "%.2f", $0) }) { $0.load },
        .number("GPUs", width: 50) { Double($0.gpus) },
        .text("OS", width: 200, secondary: true) { $0.os },
    ]
}

// MARK: - Tabs

private struct VMTabContent: View {
    let host: SSHHost
    let monitor: VMMonitor
    let tab: VMTab
    let runner: CommandRunner
    @Binding var command: String
    let onRun: () -> Void
    let onPortForward: () -> Void
    let onTerminal: () -> Void

    var body: some View {
        if tab == .console {
            VMConsoleTab(host: host, runner: runner, command: $command, onRun: onRun)
        } else if tab == .forwards {
            VMForwardsTab(host: host, onNew: onPortForward)
        } else if !monitor.isActive {
            EmptyState(symbol: "powerplug", title: "Not connected", message: "Hexonetes only talks to \(host.name) while you are connected. Connect to sample it every \(Int(monitor.interval)) seconds over SSH. You can disconnect at any time.") {
                Button("Connect") { monitor.connect() }.buttonStyle(.borderedProminent)
                Button("Open SSH in Terminal", action: onTerminal)
            }
        } else if let snapshot = monitor.frame.snapshot {
            switch tab {
            case .processes: VMProcessesTab(snapshot: snapshot, revision: monitor.frame.revision)
            case .containers: VMContainersTab(snapshot: snapshot, revision: monitor.frame.revision)
            default: VMDashboard(monitor: monitor, snapshot: snapshot)
            }
        } else if case .failed(let message) = monitor.status {
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not reach \(host.name)", message: message + "\n\nHexonetes keeps retrying every \(Int(monitor.interval)) seconds. Check the address, login and network, or open a terminal session to see the full SSH output.") {
                Button("Retry Now") { monitor.refresh() }.buttonStyle(.borderedProminent)
                Button("Open SSH in Terminal", action: onTerminal)
                Button("Disconnect") { monitor.disconnect() }
            }
        } else {
            LoadingView(text: "Connecting to \(host.name) over SSH…")
        }
    }
}

private struct VMConsoleTab: View {
    @Environment(\.theme) private var theme
    let host: SSHHost
    let runner: CommandRunner
    @Binding var command: String
    let onRun: () -> Void

    private static let presets = ["uptime", "df -h", "free -h", "sudo systemctl --failed", "journalctl -p err -n 50 --no-pager", "docker ps", "nvidia-smi", "ss -tulpn", "sudo apt list --upgradable"]

    var body: some View {
        VStack(spacing: Metrics.gap) {
            HStack(spacing: 8) {
                Text("$").font(.hxMono).foregroundStyle(theme.accent)
                TextField("Command to run on \(host.name)", text: $command)
                    .textFieldStyle(.plain)
                    .font(.hxMono)
                    .onSubmit(onRun)
                Menu("Presets") {
                    ForEach(Self.presets, id: \.self) { preset in
                        Button(preset) { command = preset }
                    }
                }
                .menuStyle(.button)
                .controlSize(.small)
                .fixedSize()
                Button("Run", action: onRun)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(runner.isRunning || command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .card(padding: 8)
            ConsoleView(runner: runner, placeholder: "Commands run over SSH on \(host.name). Output streams here.")
        }
        .padding(Metrics.pagePadding)
    }
}

private struct VMProcessesTab: View {
    let snapshot: VMSnapshot
    let revision: Int
    @ViewState private var cpuSelection: Set<String> = []
    @ViewState private var memorySelection: Set<String> = []

    var body: some View {
        if snapshot.processes.isEmpty, snapshot.memoryProcesses.isEmpty {
            EmptyState(symbol: "list.number", title: "No process data", message: "The host did not return a process list. This needs a procps-style ps on the remote machine.")
        } else {
            HStack(alignment: .top, spacing: Metrics.gap) {
                Panel("Top by CPU", symbol: "cpu", padding: 0) {
                    DataTable(rows: snapshot.processes, revision: revision, columns: VMColumns.processes, selection: $cpuSelection, defaultSort: TableSort(column: "CPU %", ascending: false))
                }
                Panel("Top by memory", symbol: "memorychip", padding: 0) {
                    DataTable(rows: snapshot.memoryProcesses, revision: revision, columns: VMColumns.processes, selection: $memorySelection, defaultSort: TableSort(column: "Mem %", ascending: false))
                }
            }
            .padding(Metrics.pagePadding)
        }
    }
}

private struct VMContainersTab: View {
    let snapshot: VMSnapshot
    let revision: Int
    @ViewState private var selection: Set<String> = []

    var body: some View {
        if snapshot.containers == nil {
            EmptyState(symbol: "shippingbox", title: "Docker not found", message: "The docker command is not available on this host, or the login user cannot reach the Docker socket.")
        } else if snapshot.dockerContainers.isEmpty {
            EmptyState(symbol: "shippingbox", title: "No running containers", message: "Docker is installed on this host but nothing is running.")
        } else {
            DataTable(rows: snapshot.dockerContainers, revision: revision, columns: VMColumns.containers, selection: $selection, autosaveName: "vm.containers", menu: { rows in
                rows.count == 1 ? [
                    .item("Copy Name", symbol: "doc.on.doc") { Clipboard.copy(rows[0].name) },
                    .item("Copy Image", symbol: "doc.on.doc") { Clipboard.copy(rows[0].image) },
                ] : []
            })
        }
    }
}

enum VMColumns {
    static let processes: [TableColumn<VMProcess>] = [
        .text("PID", width: 56, mono: true) { $0.pid },
        .text("Command", width: 170) { $0.command },
        .number("CPU %", width: 70, format: { String(format: "%.1f", $0) }) { $0.cpu },
        .number("Mem %", width: 70, format: { String(format: "%.1f", $0) }) { $0.memory },
    ]

    static let containers: [TableColumn<VMContainer>] = [
        .status("Name", width: 220) { ($0.name, $0.status.hasPrefix("Up") ? .ok : .warning) },
        .text("Status", width: 220) { $0.status },
        .text("Image", width: 420, mono: true) { $0.image },
    ]

    static let filesystems: [TableColumn<VMFilesystem>] = [
        .text("Mount", width: 140, mono: true) { $0.mount },
        TableColumn("Used", width: 120, compare: { $0.fraction < $1.fraction }) { .meter($0.fraction, "\(Int(($0.fraction * 100).rounded()))%") },
        .number("Free", width: 64, format: { Quantity.formatBytes($0) }) { max(0, $0.total - $0.used) },
        .number("Size", width: 64, format: { Quantity.formatBytes($0) }) { $0.total },
    ]
}
