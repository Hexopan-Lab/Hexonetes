import AppKit
import HexoKit
import SwiftUI

/// The inspector beside a resource list: a compact header with quick actions, tabs, and one pane per tab.
struct ResourceDetailView: View {
    enum Tab: String, CaseIterable {
        case overview, yaml, events, related, logs, shell

        var title: String {
            switch self {
            case .overview: "Overview"
            case .yaml: "YAML"
            case .events: "Events"
            case .related: "Related"
            case .logs: "Logs"
            case .shell: "Shell"
            }
        }
    }

    private enum ActiveSheet: String, Identifiable {
        case scale, forward, drain
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @Binding var tab: Tab
    @ViewState private var sheet: ActiveSheet?
    @ViewState private var deleteTarget: KubeObject?

    init(session: ClusterSession, kind: ResourceKind, object: KubeObject, tab: Binding<Tab>) {
        self.session = session
        self.kind = kind
        self.object = object
        _tab = tab
    }

    /// The tabs that make sense for a kind.
    static func tabs(for kind: ResourceKind) -> [Tab] {
        var tabs: [Tab] = [.overview, .yaml]
        if kind != .event { tabs += [.events, .related] }
        if kind == .pod || DetailTraits.ownsPods(kind) { tabs.append(.logs) }
        if kind == .pod { tabs.append(.shell) }
        return tabs
    }

    private var tabs: [Tab] { Self.tabs(for: kind) }
    private var activeTab: Tab { tabs.contains(tab) ? tab : .overview }

    var body: some View {
        VStack(spacing: 0) {
            header
            TabBar(items: tabs.map { ($0, $0 == .logs && kind != .pod ? "Logs (all pods)" : $0.title) }, selection: Binding(get: { activeTab }, set: { tab = $0 }))
            Hairline()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.canvas)
        .sheet(item: $sheet) { which in
            switch which {
            case .scale: ScaleSheet(session: session, kind: kind, object: object)
            case .forward: PortForwardSheet(object: object)
            case .drain: DrainSheet(session: session, node: object)
            }
        }
        .confirm($deleteTarget, title: { "Delete \($0.kind) \($0.name)?" }, message: { target in
            "\(target.namespace.map { "Namespace \($0). " } ?? "")This cannot be undone."
        }) { target in
            let client = session.client
            let kind = kind
            state.perform("Deleted \(target.kind) \(target.name)") {
                try await client.delete(kind, name: target.name, namespace: target.namespace)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 20)
                Text(object.name)
                    .font(.hxTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(object.name)
                    .layoutPriority(0)
                Spacer(minLength: 8)
                HStack(spacing: 2) { actions }
                    .layoutPriority(1)
            }
            HStack(spacing: 8) {
                Tag(object.kind.isEmpty ? kind.kind : object.kind)
                if let namespace = object.namespace {
                    Tag(namespace, color: theme.accent)
                }
                if let status = DetailTraits.status(of: object) {
                    StatusBadge(text: status.0, tone: status.1)
                }
                Spacer(minLength: 0)
                Text("Age \(object.age)")
                    .font(.hxCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(object.creationTimestamp.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var actions: some View {
        let client = session.client
        let name = object.name
        let namespace = object.namespace
        if DetailTraits.isScalable(kind) {
            IconButton("arrow.up.and.down", help: "Scale…") { sheet = .scale }
        }
        if DetailTraits.isRestartable(kind) {
            IconButton("arrow.clockwise", help: "Restart rollout") {
                let kind = kind
                state.perform("Restarted \(name)") { try await client.restartRollout(kind, name: name, namespace: namespace) }
            }
        }
        if kind == .deployment {
            let paused = object.spec["paused"]?.bool == true
            IconButton(paused ? "play" : "pause", help: paused ? "Resume rollout" : "Pause rollout") {
                state.perform(paused ? "Resumed \(name)" : "Paused \(name)") { try await client.setPaused(name, namespace: namespace, paused: !paused) }
            }
        }
        if kind == .cronJob {
            let suspended = object.spec["suspend"]?.bool == true
            IconButton("play", help: "Trigger now") {
                state.perform("Triggered \(name)") { _ = try await client.triggerCronJob(name, namespace: namespace ?? "default") }
            }
            IconButton(suspended ? "clock.badge.checkmark" : "pause", help: suspended ? "Resume schedule" : "Suspend schedule") {
                state.perform(suspended ? "Resumed \(name)" : "Suspended \(name)") { try await client.setSuspended(.cronJob, name: name, namespace: namespace, suspended: !suspended) }
            }
        }
        if kind == .node {
            let unschedulable = NodeInfo(object).unschedulable
            IconButton(unschedulable ? "checkmark.circle" : "nosign", help: unschedulable ? "Uncordon" : "Cordon") {
                state.perform(unschedulable ? "Uncordoned \(name)" : "Cordoned \(name)") { try await client.cordon(name, unschedulable: !unschedulable) }
            }
            IconButton("arrow.down.to.line", help: "Drain…") { sheet = .drain }
        }
        if kind == .namespace {
            IconButton("square.dashed", help: "Switch to this namespace") { session.namespace = name }
        }
        if DetailTraits.isForwardable(object) {
            IconButton("arrow.left.arrow.right", help: "Port forward…") { sheet = .forward }
        }
        IconButton("doc.on.doc", help: "Copy name") { state.copy(name, message: "Copied \(name)") }
        IconButton("trash", help: "Delete…", tint: theme.error) { deleteTarget = object }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch activeTab {
        case .overview:
            DetailOverviewTab(session: session, kind: kind, object: object)
        case .yaml:
            DetailYAMLTab(session: session, kind: kind, object: object)
        case .events:
            DetailEventsTab(session: session, object: object)
        case .related:
            DetailRelatedTab(session: session, kind: kind, object: object)
        case .logs:
            DetailLogsTab(session: session, kind: kind, object: object)
        case .shell:
            DetailShellTab(session: session, pod: object)
        }
    }
}
