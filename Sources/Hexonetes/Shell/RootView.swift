import HexoKit
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var state = state
        HStack(spacing: 0) {
            if state.sidebarVisible {
                SidebarView()
                    .frame(width: 236)
                Hairline(vertical: true)
            }
            DetailRouter()
                .environment(\.pageLeadingInset, state.sidebarVisible ? 0 : 74)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.canvas)
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            if let toast = state.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: state.toast)
        .overlay {
            if state.showCommandPalette {
                CommandPalette()
            }
        }
        .sheet(isPresented: $state.showCreateResource, onDismiss: { state.pendingManifest = nil }) {
            CreateResourceView(initialYAML: state.pendingManifest ?? "")
        }
    }
}

struct DetailRouter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        switch state.navigation {
        case .clusters, nil: ClustersView()
        case .templates: TemplatesView()
        case .activity: ActivityView()
        case .portForwards: PortForwardsView()
        case .virtualMachines: VirtualMachinesView()
        case .docker: DockerView()
        case .appleContainers: AppleContainersView()
        case .containerd: ContainerdView()
        case .helmCharts: HelmChartsView()
        case .terraform: TerraformView()
        case .ansible: AnsibleView()
        case .imageRegistries: ImageRegistriesView()
        case .modelRegistries: ModelRegistriesView()
        case .overview, .monitoring, .capacity, .insights, .alerts, .resource, .helm:
            if let session = state.session {
                ClusterGate(session: session).id(session.id)
            } else {
                Page(state.navigation?.title ?? "Cluster") {
                    EmptyState(symbol: "square.stack.3d.up.slash", title: "No cluster selected", message: "Pick a context from the sidebar, or add a kubeconfig to get started.") {
                        Button("Manage Clusters") { state.navigation = .clusters }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}

/// Shows connection progress or failure, and the requested page once the cluster answers.
struct ClusterGate: View {
    @Environment(AppState.self) private var state
    let session: ClusterSession

    var body: some View {
        switch session.state {
        case .connecting:
            Page(state.navigation?.title ?? "Cluster", subtitle: session.profile.displayName) {
                LoadingView(text: "Connecting to \(session.profile.server)…")
            }
        case .failed(let message):
            Page(state.navigation?.title ?? "Cluster", subtitle: session.profile.displayName) {
                EmptyState(symbol: "bolt.horizontal.circle", title: "Cannot reach \(session.profile.displayName)", message: message) {
                    Button("Retry") { Task { await session.reconnect() } }.buttonStyle(.borderedProminent)
                    Button("Manage Clusters") { state.navigation = .clusters }
                }
            }
        case .connected:
            switch state.navigation {
            case .monitoring: MonitoringView(session: session)
            case .capacity: CapacityView(session: session)
            case .insights: InsightsView(session: session)
            case .alerts: AlertsView(session: session)
            case .resource(let kind): ResourceListPage(session: session, kind: kind).id(kind.id)
            case .helm: HelmView(session: session)
            default: OverviewPage(session: session)
            }
        }
    }
}

struct ToastView: View {
    @Environment(\.theme) private var theme
    let toast: Toast

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.tone == .error ? "xmark.octagon.fill" : (toast.tone == .warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                .foregroundStyle(theme.color(for: toast.tone))
            Text(toast.message)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(3)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .frame(maxWidth: 620)
    }
}

struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let session = state.session {
                HStack {
                    StatusDot(tone: session.state.isConnected ? .ok : .warning)
                    Text(session.profile.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    if let version = session.serverVersion { Tag(version, mono: true) }
                }
                if let sample = session.metrics.samples.last, sample.cpuCapacity > 0 {
                    usage("CPU", "\(Quantity.formatCores(sample.cpuUsed)) / \(Quantity.formatCores(sample.cpuCapacity))", sample.cpuUsed / sample.cpuCapacity)
                    usage("Memory", "\(Quantity.formatBytes(sample.memoryUsed)) / \(Quantity.formatBytes(sample.memoryCapacity))", sample.memoryCapacity > 0 ? sample.memoryUsed / sample.memoryCapacity : 0)
                }
                if let alert = session.alerts.alerts.first {
                    HStack(spacing: 6) {
                        StatusDot(tone: alert.severity)
                        Text(alert.title).font(.hxCaption).lineLimit(2)
                    }
                }
                Hairline()
            }
            SectionLabel("Contexts")
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(state.profiles) { profile in
                        Button {
                            state.select(profileID: profile.id)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(profile.id == state.selectedProfileID ? 1 : 0)
                                Text(profile.displayName).font(.hxBody).lineLimit(1)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if state.profiles.isEmpty {
                        Text("No contexts yet").font(.hxCaption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 200)
            Hairline()
            HStack {
                Button("Open Hexonetes") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 290)
    }

    private func usage(_ title: String, _ detail: String, _ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.hxCaption).foregroundStyle(.secondary)
                Spacer()
                Text(detail).font(.hxCaption.monospacedDigit())
            }
            Meter(fraction: fraction)
        }
    }
}
