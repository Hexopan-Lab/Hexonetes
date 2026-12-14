import AppKit
import HexoArt
import HexoKit
import SwiftUI

fileprivate enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, notifications, tools, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .notifications: "Notifications"
        case .tools: "Tools"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .notifications: "bell"
        case .tools: "terminal"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Environment(\.theme) private var theme
    @ViewState private var section: SettingsSection

    init() {
        // The snapshot driver can name a section so every pane can be checked offscreen.
        let requested = ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_SETTINGS"].flatMap(SettingsSection.init(rawValue:))
        _section = ViewState(initialValue: requested ?? .general)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(SettingsSection.allCases) { item in
                    let selected = item == section
                    Button {
                        section = item
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12))
                                .foregroundStyle(selected ? theme.accent : .secondary)
                                .frame(width: 18)
                            Text(item.title).font(.hxBody)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(selected ? theme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(width: 180)
            .background(theme.sidebar)
            Hairline(vertical: true)
            VStack(spacing: 0) {
                HStack {
                    Text(section.title).font(.hxTitle)
                    Spacer()
                }
                .padding(.horizontal, Metrics.pagePadding)
                .frame(height: 44)
                Hairline()
                ScrollView {
                    Group {
                        switch section {
                        case .general: GeneralSettingsPane()
                        case .appearance: AppearanceSettingsPane()
                        case .notifications: NotificationSettingsPane()
                        case .tools: ToolsSettingsPane()
                        case .about: AboutSettingsPane()
                        }
                    }
                    .padding(Metrics.pagePadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .background(theme.canvas)
        }
        .frame(width: 720, height: 520)
    }
}

/// A settings line: label and explanation on the left, the control on the right.
fileprivate struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.hxBody)
                if let detail {
                    Text(detail).font(.hxCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .frame(minHeight: 30)
    }
}

// MARK: - General

fileprivate struct GeneralSettingsPane: View {
    @Environment(AppState.self) private var state
    @AppStorage("metricsInterval") private var metricsInterval = 15.0
    @ViewState private var dockMessage: String?
    @ViewState private var pinned = AppIconManager.shared.isInDock

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Panel("Monitoring", symbol: "waveform.path.ecg") {
                SettingRow("Metrics sampling interval", detail: "How often CPU and memory usage is read from metrics-server for the selected cluster.") {
                    Picker("", selection: $metricsInterval) {
                        Text("5 seconds").tag(5.0)
                        Text("15 seconds").tag(15.0)
                        Text("30 seconds").tag(30.0)
                        Text("60 seconds").tag(60.0)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Panel("Dock", symbol: "dock.rectangle") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingRow("Keep in Dock", detail: dockMessage ?? (AppIconManager.shared.isRunningFromBundle ? "Pins Hexonetes to the Dock. The Dock restarts once to pick it up." : "Available when Hexonetes runs from its .app bundle.")) {
                        Button(pinned ? "Pinned" : "Keep in Dock") {
                            do {
                                try AppIconManager.shared.keepInDock()
                                pinned = true
                                dockMessage = "Hexonetes is pinned to your Dock."
                            } catch {
                                dockMessage = error.localizedDescription
                            }
                        }
                        .disabled(pinned || !AppIconManager.shared.isRunningFromBundle)
                    }
                }
            }
            Panel("Data", symbol: "folder") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingRow("Data folder", detail: "Kubeconfig index, managed kubeconfig copies, templates, registries and hosts.") {
                        Button("Reveal in Finder") { NSWorkspace.shared.open(KubeConfigStore.defaultDirectory) }
                    }
                    HStack(spacing: 6) {
                        Text(KubeConfigStore.defaultDirectory.path)
                            .font(.hxMonoSmall)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        CopyButton(text: KubeConfigStore.defaultDirectory.path, help: "Copy path")
                    }
                }
            }
        }
        .onChange(of: metricsInterval) {
            for session in state.sessions.values { session.metrics.interval = metricsInterval }
        }
    }
}

// MARK: - Appearance

fileprivate struct AppearanceSettingsPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    private let iconColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)

    var body: some View {
        @Bindable var state = state
        let icons = AppIconManager.shared
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Panel("Look", symbol: "circle.lefthalf.filled") {
                VStack(alignment: .leading, spacing: 10) {
                    SettingRow("Appearance", detail: "System follows the macOS light and dark setting.") {
                        Picker("", selection: $state.appearance) {
                            ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }
                    Hairline()
                    SettingRow("Accent colour", detail: state.accent.title) {
                        HStack(spacing: 7) {
                            ForEach(AccentChoice.allCases) { choice in
                                Button {
                                    state.accent = choice
                                } label: {
                                    Circle()
                                        .fill(Color(nsColor: choice.nsColor))
                                        .frame(width: 18, height: 18)
                                        .overlay {
                                            if state.accent == choice {
                                                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                            }
                                        }
                                        .padding(3)
                                        .overlay(Circle().strokeBorder(state.accent == choice ? Color(nsColor: choice.nsColor) : .clear, lineWidth: 1.5))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(choice.title)
                            }
                        }
                    }
                }
            }
            Panel("App icon", symbol: "app.dashed") {
                Text(icons.current.displayName).font(.hxCaption).foregroundStyle(.secondary)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: iconColumns, spacing: 8) {
                        ForEach(IconStyle.allCases) { style in
                            let selected = icons.current == style
                            Button {
                                icons.select(style)
                            } label: {
                                VStack(spacing: 4) {
                                    Image(nsImage: icons.image(for: style, size: 128))
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 46, height: 46)
                                    Text(style.displayName)
                                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(selected ? theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous).strokeBorder(selected ? theme.accent : .clear, lineWidth: 1))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(style.subtitle)
                        }
                    }
                    Text(icons.isRunningFromBundle
                        ? "The icon is used in the Dock, Finder and notifications, and stays after quitting."
                        : "The icon changes in the Dock now. Run Hexonetes from its .app bundle to keep it in Finder after quitting.")
                        .font(.hxCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Notifications

fileprivate struct NotificationSettingsPane: View {
    @ViewState private var toggles: [NotificationManager.Category: Bool] = [:]

    private func detail(_ category: NotificationManager.Category) -> String {
        switch category {
        case .appearance: "App icon changes."
        case .clusterAlert: "CrashLoopBackOff, OOMKilled, failed pods and nodes going NotReady."
        case .operation: "Apply, scale, delete, drain, Helm and long-running commands finishing."
        case .container: "Docker, Apple container and containerd actions."
        }
    }

    var body: some View {
        let manager = NotificationManager.shared
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Panel("Deliver macOS notifications for", symbol: "bell.badge") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(NotificationManager.Category.allCases.enumerated()), id: \.element) { index, category in
                        if index > 0 { Hairline() }
                        SettingRow(ActivityView.title(category), detail: detail(category)) {
                            Toggle("", isOn: Binding(
                                get: { toggles[category] ?? manager.isEnabled(category) },
                                set: {
                                    toggles[category] = $0
                                    manager.setEnabled(category, $0)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }
                }
            }
            Panel("System permission", symbol: "lock") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingRow("macOS permission", detail: manager.authorized ? "Hexonetes may show notifications." : "Not granted. Everything is still recorded on the Activity page.") {
                        StatusBadge(text: manager.authorized ? "Granted" : "Not granted", tone: manager.authorized ? .ok : .warning)
                    }
                    HStack(spacing: 8) {
                        Button("Open Notification Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                        }
                        Button("Send Test Notification") {
                            manager.post(title: "Notification preview", body: "This is how Hexonetes alerts look.", category: .operation)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Tools

fileprivate struct ToolProbe: Identifiable, Sendable {
    let name: String
    let purpose: String
    var path: String?
    var id: String { name }

    nonisolated static func detect() -> [ToolProbe] {
        let catalogue: [(String, String)] = [
            ("kubectl", "Port forwarding, Terminal shells, debug nodes"),
            ("helm", "Helm releases, install, rollback"),
            ("docker", "Docker engine and Terminal shells into containers"),
            ("container", "Apple containers"),
            ("nerdctl", "containerd management"),
            ("terraform", "Terraform projects"),
            ("tofu", "OpenTofu projects"),
            ("ansible-playbook", "Ansible playbooks"),
            ("ssh", "Virtual machines over SSH"),
            ("aws", "EKS exec authentication"),
            ("gke-gcloud-auth-plugin", "GKE exec authentication"),
            ("kubelogin", "AKS and OIDC exec authentication"),
        ]
        return catalogue.map { ToolProbe(name: $0.0, purpose: $0.1, path: Shell.which($0.0)) }
    }
}

fileprivate struct ToolsSettingsPane: View {
    @Environment(\.theme) private var theme
    @ViewState private var probes: [ToolProbe] = []
    @ViewState private var loading = true

    var body: some View {
        let found = probes.filter { $0.path != nil }.count
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Panel("Detected tools", symbol: "terminal", padding: 0) {
                HStack(spacing: 8) {
                    if !loading { Text("\(found) of \(probes.count) found").font(.hxCaption).foregroundStyle(.secondary) }
                    IconButton("arrow.clockwise", help: "Check again") { refresh() }
                }
            } content: {
                if loading, probes.isEmpty {
                    LoadingView(text: "Looking on your PATH…").frame(height: 120)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(probes.enumerated()), id: \.element.id) { index, probe in
                            if index > 0 { Hairline() }
                            HStack(spacing: 10) {
                                StatusDot(tone: probe.path == nil ? .neutral : .ok)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(probe.name).font(.hxMono)
                                    Text(probe.purpose).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 12)
                                Text(probe.path ?? "not found")
                                    .font(.hxMonoSmall)
                                    .foregroundStyle(probe.path == nil ? .tertiary : .secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                        }
                    }
                }
            }
            Text("Hexonetes talks to Kubernetes, Docker and registries directly. These tools are only needed for the features listed, and are picked up from your login shell PATH.")
                .font(.hxCaption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { refresh() }
    }

    private func refresh() {
        loading = true
        Task.detached(priority: .userInitiated) {
            let result = ToolProbe.detect()
            await MainActor.run {
                probes = result
                loading = false
            }
        }
    }
}

// MARK: - About

fileprivate struct AboutSettingsPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case (let short?, let build?): return "Version \(short) (\(build))"
        case (let short?, nil): return "Version \(short)"
        default: return "Development build"
        }
    }

    var body: some View {
        let icons = AppIconManager.shared
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(spacing: 14) {
                Image(nsImage: icons.image(for: icons.current, size: 128))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hexonetes").font(.system(size: 15, weight: .semibold))
                    Text(version).font(.hxBody).foregroundStyle(.secondary)
                    Text("A native Mac workbench for Kubernetes, containers, VMs and MLOps infrastructure.").font(.hxCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            Panel("System", symbol: "desktopcomputer") {
                KeyValueList(pairs: [
                    ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
                    ("Architecture", Self.architecture),
                    ("Bundle", Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundlePath : "Running outside an .app bundle"),
                    ("Data folder", KubeConfigStore.defaultDirectory.path),
                ])
            }
            Panel("What it covers", symbol: "list.bullet") {
                KeyValueList(pairs: [
                    ("Kubernetes", "Multi-cluster fleet, live resources, logs, exec, monitoring, insights, templates"),
                    ("Containers", "Docker, Apple containers, containerd"),
                    ("Automation", "Helm, Terraform and OpenTofu, Ansible, VMs over SSH"),
                    ("Registries", "OCI image registries and model registries"),
                ])
            }
        }
    }

    private static var architecture: String {
        #if arch(arm64)
        "Apple silicon (arm64)"
        #else
        "Intel (x86_64)"
        #endif
    }
}
