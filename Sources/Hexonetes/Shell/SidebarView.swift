import HexoKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @AppStorage("sidebar.collapsed") private var collapsedRaw = "storage,access,cluster,extensions,crds"

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        VStack(spacing: 0) {
            // Clear space for the window buttons; also a drag handle.
            WindowDragArea().frame(height: 40)
            VStack(spacing: 6) {
                ClusterSwitcher()
                if let session = state.session, session.state.isConnected {
                    NamespacePicker(session: session)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let session = state.session, session.state.isConnected {
                        clusterSections(session)
                    }
                    SidebarSection(title: "Workspace") {
                        SidebarRow(item: .clusters, badge: state.profiles.isEmpty ? nil : "\(state.profiles.count)")
                        SidebarRow(item: .templates)
                        SidebarRow(item: .portForwards, badge: state.portForwards.isEmpty ? nil : "\(state.portForwards.count)")
                        SidebarRow(item: .activity)
                    }
                    SidebarSection(title: "Machines & Runtimes") {
                        SidebarRow(item: .virtualMachines, badge: state.workspace.snapshot.vms.isEmpty ? nil : "\(state.workspace.snapshot.vms.count)")
                        SidebarRow(item: .docker)
                        SidebarRow(item: .appleContainers)
                        SidebarRow(item: .containerd)
                    }
                    SidebarSection(title: "Automation") {
                        SidebarRow(item: .helmCharts)
                        SidebarRow(item: .terraform)
                        SidebarRow(item: .ansible)
                    }
                    SidebarSection(title: "Registries") {
                        SidebarRow(item: .imageRegistries)
                        SidebarRow(item: .modelRegistries)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)

            Hairline()
            SidebarFooter()
        }
        .background(theme.sidebar)
    }

    @ViewBuilder
    private func clusterSections(_ session: ClusterSession) -> some View {
        let alertCount = session.alerts.alerts.filter { $0.severity == .error || $0.severity == .warning }.count
        SidebarSection(title: "Cluster") {
            SidebarRow(item: .overview)
            SidebarRow(item: .monitoring)
            SidebarRow(item: .capacity)
            SidebarRow(item: .insights)
            SidebarRow(item: .alerts, badge: alertCount == 0 ? nil : "\(alertCount)", badgeTone: .error)
            SidebarRow(item: .helm)
        }
        ForEach(ResourceCategory.builtIn) { category in
            SidebarSection(title: category.title, collapsed: binding(category.id)) {
                ForEach(category.kinds) { kind in
                    SidebarRow(item: .resource(kind))
                }
            }
        }
        if let groups = session.discovery?.customGroups, !groups.isEmpty {
            SidebarSection(title: "Custom Resources", collapsed: binding("crds")) {
                ForEach(groups, id: \.group) { group in
                    Text(group.group)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 8)
                        .padding(.top, 5)
                        .padding(.bottom, 1)
                    ForEach(group.kinds) { kind in
                        SidebarRow(item: .resource(kind))
                    }
                }
            }
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { collapsed.contains(id) },
            set: { isCollapsed in
                var next = collapsed
                if isCollapsed { next.insert(id) } else { next.remove(id) }
                collapsedRaw = next.sorted().joined(separator: ",")
            }
        )
    }
}

struct SidebarSection<Content: View>: View {
    let title: String
    var collapsed: Binding<Bool>?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Button {
                collapsed?.wrappedValue.toggle()
            } label: {
                HStack(spacing: 4) {
                    SectionLabel(title)
                    Spacer()
                    if let collapsed {
                        Image(systemName: collapsed.wrappedValue ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(collapsed == nil)
            if collapsed?.wrappedValue != true {
                content
            }
        }
    }
}

struct SidebarRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let item: NavigationItem
    var badge: String?
    var badgeTone: StatusTone = .neutral
    @ViewState private var hovering = false

    var body: some View {
        let selected = state.navigation == item
        Button {
            state.navigation = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? theme.accent : .secondary)
                    .frame(width: 18)
                Text(item.title)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(badgeTone == .neutral ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
                        .background(badgeTone == .neutral ? theme.stroke : theme.color(for: badgeTone), in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(selected ? theme.accent.opacity(0.16) : (hovering ? theme.stroke.opacity(0.6) : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct SidebarFooter: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 2) {
            Button {
                state.showCommandPalette = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11))
                    Text("Quick Open").font(.system(size: 12))
                    Spacer()
                    Text("⌘K").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }
}

struct ClusterSwitcher: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var showingPicker = false
    @ViewState private var filter = ""

    var body: some View {
        Button {
            showingPicker.toggle()
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(environmentColor(state.selectedProfile?.preferences.environment))
                    .frame(width: 22, height: 22)
                    .overlay {
                        Text(String((state.selectedProfile?.displayName ?? "?").prefix(1)).uppercased())
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.selectedProfile?.displayName ?? "No cluster")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 4) {
                        StatusDot(tone: statusTone, size: 6)
                        Text(statusText).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showingPicker, arrowEdge: .bottom) { picker }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.profiles.count > 6 {
                SearchField(prompt: "Filter contexts", text: $filter, width: nil).padding(8)
                Hairline()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(grouped, id: \.0) { environment, profiles in
                        SectionLabel(environment.title).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                        ForEach(profiles) { profile in
                            Button {
                                state.select(profileID: profile.id)
                                showingPicker = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(theme.accent)
                                        .opacity(profile.id == state.selectedProfileID ? 1 : 0)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(profile.displayName).font(.hxBody).lineLimit(1)
                                        Text(profile.server).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    if profile.preferences.favorite {
                                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(theme.warning)
                                    }
                                    if state.sessions[profile.id]?.state.isConnected == true {
                                        StatusDot(tone: .ok, size: 6)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if state.profiles.isEmpty {
                        Text("No contexts yet. Add a kubeconfig to begin.").font(.hxCaption).foregroundStyle(.secondary).padding(10)
                    }
                }
                .padding(.bottom, 6)
            }
            .frame(maxHeight: 360)
            Hairline()
            Button {
                state.navigation = .clusters
                showingPicker = false
            } label: {
                Label("Manage Clusters…", systemImage: "slider.horizontal.3").font(.hxBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: 300)
    }

    private var grouped: [(ClusterEnvironment, [ClusterProfile])] {
        let visible = filter.isEmpty ? state.profiles : state.profiles.filter { $0.displayName.localizedCaseInsensitiveContains(filter) || $0.server.localizedCaseInsensitiveContains(filter) }
        let groups = Dictionary(grouping: visible, by: \.preferences.environment)
        return ClusterEnvironment.allCases.compactMap { environment in groups[environment].map { (environment, $0) } }
    }

    private func environmentColor(_ environment: ClusterEnvironment?) -> Color {
        guard let profile = state.selectedProfile else { return .gray }
        if let hex = profile.preferences.colorHex, let color = Color(hexString: hex) { return color }
        return Self.color(for: environment, theme: theme)
    }

    static func color(for environment: ClusterEnvironment?, theme: Theme) -> Color {
        switch environment?.rawValue {
        case "production": theme.error
        case "staging": theme.warning
        case "local": theme.ok
        case "ml": theme.chartColor(3)
        default: theme.info
        }
    }

    private var statusTone: StatusTone {
        switch state.session?.state {
        case .connected: .ok
        case .connecting: .warning
        case .failed: .error
        case nil: .neutral
        }
    }

    private var statusText: String {
        switch state.session?.state {
        case .connected(let version): version
        case .connecting: "Connecting…"
        case .failed: "Connection failed"
        case nil: "Select a context"
        }
    }
}

struct NamespacePicker: View {
    @Environment(\.theme) private var theme
    @Bindable var session: ClusterSession

    var body: some View {
        Menu {
            if session.canListNamespaces {
                Button {
                    session.namespace = nil
                } label: {
                    if session.namespace == nil { Label("All Namespaces", systemImage: "checkmark") } else { Text("All Namespaces") }
                }
                Divider()
            }
            ForEach(session.namespaces, id: \.self) { namespace in
                Button {
                    session.namespace = namespace
                } label: {
                    if session.namespace == namespace { Label(namespace, systemImage: "checkmark") } else { Text(namespace) }
                }
            }
            Divider()
            Button("Reload Namespaces") { Task { await session.loadNamespaces() } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.dashed").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(session.namespace ?? "All namespaces").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}
