import AppKit
import HexoKit
import SwiftUI

enum NavigationItem: Hashable {
    case clusters
    case overview, monitoring, capacity, insights, alerts
    case resource(ResourceKind)
    case helm, portForwards
    case templates, activity
    case virtualMachines
    case helmCharts, terraform, ansible
    case imageRegistries, modelRegistries
    case docker, appleContainers, containerd

    var title: String {
        switch self {
        case .clusters: "Clusters"
        case .overview: "Overview"
        case .monitoring: "Monitoring"
        case .capacity: "Capacity"
        case .insights: "Insights"
        case .alerts: "Alerts"
        case .resource(let kind): kind.pluralTitle
        case .helm: "Helm Releases"
        case .portForwards: "Port Forwards"
        case .templates: "Templates"
        case .activity: "Activity"
        case .virtualMachines: "Virtual Machines"
        case .helmCharts: "Helm Charts"
        case .terraform: "Terraform"
        case .ansible: "Ansible"
        case .imageRegistries: "Image Registries"
        case .modelRegistries: "Model Registries"
        case .docker: "Docker"
        case .appleContainers: "Apple Containers"
        case .containerd: "containerd"
        }
    }

    var symbol: String {
        switch self {
        case .clusters: "square.stack.3d.up"
        case .overview: "gauge.with.dots.needle.50percent"
        case .monitoring: "waveform.path.ecg"
        case .capacity: "chart.bar.xaxis"
        case .insights: "stethoscope"
        case .alerts: "bell"
        case .resource(let kind): kind.symbol
        case .helm: "shippingbox"
        case .portForwards: "arrow.left.arrow.right"
        case .templates: "doc.on.doc"
        case .activity: "clock.arrow.circlepath"
        case .virtualMachines: "desktopcomputer"
        case .helmCharts: "books.vertical"
        case .terraform: "square.3.layers.3d"
        case .ansible: "terminal"
        case .imageRegistries: "archivebox"
        case .modelRegistries: "brain"
        case .docker: "shippingbox.fill"
        case .appleContainers: "apple.logo"
        case .containerd: "cube.box"
        }
    }

    /// Pages that show data from the selected cluster.
    var needsCluster: Bool {
        switch self {
        case .overview, .monitoring, .capacity, .insights, .alerts, .resource, .helm: true
        default: false
        }
    }
}

struct TemplateLaunch: Identifiable {
    let id = UUID()
    let template: KubeTemplate
    var values: [String: String] = [:]
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let tone: StatusTone
}

/// Asks the resource list to select and open one object after navigating to its kind.
struct RevealTarget: Equatable {
    let kindID: String
    let objectID: String
    var tab: String?
}

@Observable
final class AppState {
    let configStore = KubeConfigStore()
    let templateStore = TemplateStore()
    let workspace = WorkspaceStore()

    private(set) var profiles: [ClusterProfile] = []
    private(set) var sourceErrors: [String: String] = [:]
    private(set) var sessions: [String: ClusterSession] = [:]
    var selectedProfileID: String?

    /// The current page. Assigning records history; use back() and forward() to walk it.
    var navigation: NavigationItem? = .clusters {
        didSet {
            guard navigation != oldValue, !walkingHistory, let oldValue else { return }
            backStack.append(oldValue)
            if backStack.count > 50 { backStack.removeFirst() }
            forwardStack.removeAll()
        }
    }
    private(set) var backStack: [NavigationItem] = []
    private(set) var forwardStack: [NavigationItem] = []
    @ObservationIgnored private var walkingHistory = false

    var toast: Toast?
    var portForwards: [PortForward] = []
    var showCommandPalette = false
    var showCreateResource = false
    var sidebarVisible = true
    var pendingTemplate: TemplateLaunch?
    var pendingManifest: String?
    var reveal: RevealTarget?
    var ansibleTargets: [String] = []
    var requestNewPortForward = false
    var vmMonitors: [UUID: VMMonitor] = [:]
    /// SSH port forwards to VMs, running or exited (an exited one stays listed so its error can be read).
    var vmForwards: [SSHPortForward] = []
    /// Bumped when a forward starts or exits, so views re-read running states.
    private(set) var vmForwardsRevision = 0

    var accent: AccentChoice {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "accent") }
    }

    var appearance: AppearanceChoice {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
    }

    var theme: Theme { Theme(accentChoice: accent) }

    init() {
        accent = UserDefaults.standard.string(forKey: "accent").flatMap(AccentChoice.init(rawValue:)) ?? .blue
        appearance = UserDefaults.standard.string(forKey: "appearance").flatMap(AppearanceChoice.init(rawValue:)) ?? .system
        reloadProfiles()
        if let last = configStore.lastProfileID, profiles.contains(where: { $0.id == last }) {
            select(profileID: last)
        }
    }

    // MARK: Navigation

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func back() {
        guard let previous = backStack.popLast() else { return }
        walkingHistory = true
        if let navigation { forwardStack.append(navigation) }
        navigation = previous
        walkingHistory = false
    }

    func forward() {
        guard let next = forwardStack.popLast() else { return }
        walkingHistory = true
        if let navigation { backStack.append(navigation) }
        navigation = next
        walkingHistory = false
    }

    /// Opens the list for a kind and selects one object in it.
    func reveal(kind: ResourceKind, objectID: String, tab: String? = nil) {
        reveal = RevealTarget(kindID: kind.id, objectID: objectID, tab: tab)
        navigation = .resource(kind)
    }

    func launchTemplate(id: String, values: [String: String]) {
        guard let template = templateStore.all.first(where: { $0.id == id }) else { return }
        pendingTemplate = TemplateLaunch(template: template, values: values)
        navigation = .templates
    }

    // MARK: Clusters

    var session: ClusterSession? {
        selectedProfileID.flatMap { sessions[$0] }
    }

    var selectedProfile: ClusterProfile? {
        profiles.first { $0.id == selectedProfileID }
    }

    func reloadProfiles() {
        let result = configStore.profiles()
        profiles = result.profiles.sorted { lhs, rhs in
            if lhs.preferences.favorite != rhs.preferences.favorite { return lhs.preferences.favorite }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
        sourceErrors = result.errors
        for (id, session) in sessions where !profiles.contains(where: { $0.id == id }) {
            session.shutdown()
            sessions.removeValue(forKey: id)
        }
        if let selectedProfileID, !profiles.contains(where: { $0.id == selectedProfileID }) {
            self.selectedProfileID = nil
        }
    }

    func select(profileID: String) {
        guard let profile = profiles.first(where: { $0.id == profileID }) else { return }
        if let previous = session, previous.id != profileID {
            previous.deactivate()
        }
        selectedProfileID = profileID
        configStore.lastProfileID = profileID
        var preferences = profile.preferences
        preferences.lastConnected = Date()
        configStore.updatePreferences(preferences, for: profileID)
        if let existing = sessions[profileID] {
            if existing.state.isConnected {
                existing.activate()
            } else if existing.state != .connecting {
                Task { await existing.connect() }
            }
        } else {
            let session = ClusterSession(profile: profile)
            sessions[profileID] = session
            Task { await session.connect() }
        }
        if navigation == .clusters || navigation == nil {
            navigation = .overview
        }
    }

    /// Opens a session for a context without switching to it.
    func connectInBackground(profileID: String) {
        guard sessions[profileID] == nil, let profile = profiles.first(where: { $0.id == profileID }) else { return }
        let session = ClusterSession(profile: profile)
        sessions[profileID] = session
        Task {
            await session.connect()
            // Only the selected cluster samples metrics and raises alerts.
            if self.selectedProfileID != profileID { session.deactivate() }
        }
    }

    func disconnect(profileID: String) {
        sessions[profileID]?.shutdown()
        sessions.removeValue(forKey: profileID)
        if selectedProfileID == profileID {
            selectedProfileID = nil
            if navigation?.needsCluster == true { navigation = .clusters }
        }
    }

    func updatePreferences(_ preferences: ClusterPreferences, for profile: ClusterProfile) {
        configStore.updatePreferences(preferences, for: profile.id)
        reloadProfiles()
    }

    // MARK: Feedback

    func show(_ message: String, tone: StatusTone = .ok) {
        let toast = Toast(message: message, tone: tone)
        self.toast = toast
        Task {
            try? await Task.sleep(nanoseconds: tone == .error ? 6_000_000_000 : 3_000_000_000)
            if self.toast == toast { self.toast = nil }
        }
    }

    /// Runs an action, then reports success or failure as a toast (and a notification on success).
    func perform(_ title: String, notify: Bool = true, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                show(title)
                if notify {
                    NotificationManager.shared.post(title: title, body: selectedProfile.map { "Cluster: \($0.displayName)" } ?? "", category: .operation)
                }
            } catch {
                show("\(title) failed: \(error.localizedDescription)", tone: .error)
            }
        }
    }

    func copy(_ text: String, message: String = "Copied to clipboard") {
        Clipboard.copy(text)
        show(message)
    }

    // MARK: Port forwards, terminal, VMs

    @discardableResult
    func startPortForward(namespace: String, target: String, localPort: Int, remotePort: Int) -> PortForward? {
        guard let session else { return nil }
        let forward = PortForward(profileName: session.profile.displayName, namespace: namespace, target: target, localPort: localPort, remotePort: remotePort)
        do {
            try forward.start(cli: session.cli) { status in
                Task { @MainActor in
                    // 0 and SIGTERM (15) are a stop the user asked for.
                    if status != 0, status != 15 {
                        NotificationManager.shared.post(title: "Port-forward stopped", body: "\(target) \(localPort)→\(remotePort) exited with status \(status)", category: .operation)
                    }
                }
            }
            portForwards.append(forward)
            show("Forwarding localhost:\(localPort) → \(target):\(remotePort)")
            return forward
        } catch {
            show(error.localizedDescription, tone: .error)
            return nil
        }
    }

    func stopPortForward(_ forward: PortForward) {
        forward.stop()
        portForwards.removeAll { $0.id == forward.id }
    }

    @discardableResult
    func startVMForward(host: SSHHost, localPort: Int, remoteHost: String, remotePort: Int, openBrowser: Bool = false) -> Bool {
        let forward = SSHPortForward(host: host, localPort: localPort, remoteHost: remoteHost, remotePort: remotePort)
        let name = host.name
        do {
            try forward.start { [weak forward] status in
                Task { @MainActor in
                    self.vmForwardsRevision &+= 1
                    // 0 and SIGTERM (15) are a stop the user asked for.
                    guard status != 0, status != 15, let forward else { return }
                    let reason = forward.output.last ?? "ssh exited with status \(status)"
                    self.show("Forward to \(name) stopped: \(reason)", tone: .error)
                    NotificationManager.shared.post(title: "Port forward stopped", body: "\(name) \(forward.localAddress) → \(forward.destination): \(reason)", category: .operation)
                }
            }
        } catch {
            show(error.localizedDescription, tone: .error)
            return false
        }
        vmForwards.append(forward)
        vmForwardsRevision &+= 1
        show("Forwarding \(forward.localAddress) → \(name) \(forward.destination)")
        if openBrowser, let url = forward.url {
            // Give ssh a moment to authenticate and bind before the browser connects.
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if forward.isRunning { NSWorkspace.shared.open(url) }
            }
        }
        return true
    }

    func stopVMForward(_ forward: SSHPortForward) {
        forward.stop()
        vmForwards.removeAll { $0.id == forward.id }
        vmForwardsRevision &+= 1
    }

    func openInTerminal(_ command: String) {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Terminal\"\n activate\n do script \"\(escaped)\"\nend tell"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("hexonetes-\(UUID().uuidString.prefix(6)).command")
            try? "#!/bin/zsh -l\n\(command)\n".write(to: fallback, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fallback.path)
            if !NSWorkspace.shared.open(fallback) {
                show("Could not open Terminal: \(error)", tone: .error)
            }
        }
    }

    func monitor(for host: SSHHost) -> VMMonitor {
        if let existing = vmMonitors[host.id], existing.host == host { return existing }
        vmMonitors[host.id]?.disconnect()
        let monitor = VMMonitor(host: host)
        vmMonitors[host.id] = monitor
        return monitor
    }

    func shutdown() {
        for monitor in vmMonitors.values { monitor.disconnect() }
        for forward in portForwards { forward.stop() }
        for forward in vmForwards { forward.stop() }
        for session in sessions.values { session.shutdown() }
    }
}
