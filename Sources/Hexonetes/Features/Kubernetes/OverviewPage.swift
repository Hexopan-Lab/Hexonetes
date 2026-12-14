import HexoKit
import SwiftUI

/// Cluster health at a glance. Everything here is derived from shared feeds, so opening it costs no extra requests.
struct OverviewPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession

    @ViewState private var derived = Derived(Summary())
    @ViewState private var warningEvents = Derived<[EventInfo]>([])

    private struct Summary: Sendable {
        var nodesReady = 0
        var nodesTotal = 0
        var podsRunning = 0
        var podsPending = 0
        var podsFailed = 0
        var podsTotal = 0
        var restarts = 0
        var gpuAllocatable = 0
        var gpuRequested = 0
        var deploymentsReady = 0
        var deploymentsTotal = 0
        var troubled: [KubeObject] = []
        var troubledCount = 0
        var namespaces: [(name: String, pods: Int, troubled: Int)] = []
        var podsByNode: [String: Int] = [:]
    }

    var body: some View {
        let nodes = session.clusterFeed(.node)
        let pods = session.clusterFeed(.pod)
        let deployments = session.clusterFeed(.deployment)
        let events = session.clusterFeed(.event)
        let summary = derived.value
        Page("Overview", subtitle: "\(session.profile.displayName) · \(session.serverVersion ?? "") · \(session.profile.server)", symbol: "gauge.with.dots.needle.50percent") {
            healthBadge(summary)
            IconButton("arrow.clockwise", help: "Reload") {
                nodes.refresh()
                pods.refresh()
                deployments.refresh()
                events.refresh()
            }
        } content: {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    tiles(summary)
                    HStack(alignment: .top, spacing: Metrics.gap) {
                        attention(summary)
                        warnings(events)
                    }
                    HStack(alignment: .top, spacing: Metrics.gap) {
                        nodePanel(nodes, summary)
                        namespacePanel(summary)
                    }
                }
                .padding(Metrics.pagePadding)
            }
        }
        .keepsLive(nodes, pods, deployments, events)
        .onAppear {
            refresh(nodes, pods, deployments, interval: 0)
            refreshEvents(events, interval: 0)
        }
        .onChange(of: nodes.version) { refresh(nodes, pods, deployments, interval: 1) }
        .onChange(of: pods.version) { refresh(nodes, pods, deployments, interval: derived.revision < 2 ? 0 : 1) }
        .onChange(of: deployments.version) { refresh(nodes, pods, deployments, interval: 1) }
        .onChange(of: events.version) { refreshEvents(events, interval: warningEvents.revision < 2 ? 0 : 2) }
    }

    private func refresh(_ nodes: ResourceFeed, _ pods: ResourceFeed, _ deployments: ResourceFeed, interval: TimeInterval) {
        let nodeItems = Array(nodes.snapshot.values)
        let podItems = Array(pods.snapshot.values)
        let deploymentItems = Array(deployments.snapshot.values)
        derived.update(minInterval: interval) {
            Self.summarize(nodes: nodeItems, pods: podItems, deployments: deploymentItems)
        }
    }

    private func refreshEvents(_ events: ResourceFeed, interval: TimeInterval) {
        let items = Array(events.snapshot.values)
        warningEvents.update(minInterval: interval) {
            Array(items.map(EventInfo.init).filter(\.isWarning).sorted { $0.lastSeen > $1.lastSeen }.prefix(8))
        }
    }

    private nonisolated static func summarize(nodes: [KubeObject], pods: [KubeObject], deployments: [KubeObject]) -> Summary {
        var summary = Summary()
        for node in nodes {
            let info = NodeInfo(node)
            summary.nodesTotal += 1
            if info.isReady { summary.nodesReady += 1 }
            summary.gpuAllocatable += info.gpuAllocatable
        }
        var perNamespace: [String: (Int, Int)] = [:]
        for pod in pods {
            let info = PodInfo(pod)
            summary.podsTotal += 1
            summary.restarts += info.restarts
            summary.podsByNode[info.nodeName, default: 0] += 1
            let namespace = pod.namespace ?? ""
            var entry = perNamespace[namespace] ?? (0, 0)
            entry.0 += 1
            switch info.phase {
            case "Running": summary.podsRunning += 1
            case "Pending": summary.podsPending += 1
            case "Failed": summary.podsFailed += 1
            default: break
            }
            if info.tone == .error || info.tone == .warning {
                summary.troubled.append(pod)
                entry.1 += 1
            }
            perNamespace[namespace] = entry
            if info.requestsGPU, info.phase == "Running" || info.phase == "Pending" {
                summary.gpuRequested += Self.gpuRequest(pod)
            }
        }
        for deployment in deployments {
            let info = WorkloadInfo(deployment)
            summary.deploymentsTotal += 1
            if info.ready >= info.desired { summary.deploymentsReady += 1 }
        }
        summary.troubledCount = summary.troubled.count
        summary.troubled.sort { ($0.creationTimestamp ?? .distantPast) > ($1.creationTimestamp ?? .distantPast) }
        summary.troubled = Array(summary.troubled.prefix(8))
        summary.namespaces = perNamespace.map { (name: $0.key, pods: $0.value.0, troubled: $0.value.1) }.sorted { $0.pods > $1.pods }
        return summary
    }

    private nonisolated static func gpuRequest(_ pod: KubeObject) -> Int {
        (pod.spec["containers"]?.array ?? []).reduce(0) { total, container in
            let limits = container.path("resources", "limits")?.object ?? [:]
            return total + limits.filter { $0.key.hasSuffix("/gpu") }.reduce(0) { $0 + ($1.value.int ?? Int($1.value.string ?? "") ?? 0) }
        }
    }

    @ViewBuilder
    private func healthBadge(_ summary: Summary) -> some View {
        let nodesDown = summary.nodesTotal - summary.nodesReady
        if summary.nodesTotal == 0 {
            EmptyView()
        } else if nodesDown > 0 {
            StatusBadge(text: "\(nodesDown) node\(nodesDown == 1 ? "" : "s") not ready", tone: .error)
        } else if summary.troubledCount > 0 {
            StatusBadge(text: "\(summary.troubledCount) pod\(summary.troubledCount == 1 ? "" : "s") need attention", tone: .warning)
        } else {
            StatusBadge(text: "Healthy", tone: .ok)
        }
    }

    private func tiles(_ summary: Summary) -> some View {
        let sample = session.metrics.samples.last
        let history = session.metrics.samples.suffix(60)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Metrics.gap)], spacing: Metrics.gap) {
            StatTile(title: "Nodes", value: "\(summary.nodesReady)/\(summary.nodesTotal)", detail: summary.nodesReady == summary.nodesTotal ? "All ready" : "\(summary.nodesTotal - summary.nodesReady) not ready", symbol: "server.rack", tone: summary.nodesReady == summary.nodesTotal ? .ok : .error)
            StatTile(title: "Pods", value: "\(summary.podsRunning)", detail: "\(summary.podsPending) pending · \(summary.podsFailed) failed · \(summary.podsTotal) total", symbol: "cube", tone: summary.podsFailed > 0 ? .error : (summary.podsPending > 0 ? .warning : .ok))
            StatTile(title: "Deployments", value: "\(summary.deploymentsReady)/\(summary.deploymentsTotal)", detail: summary.deploymentsReady == summary.deploymentsTotal ? "All available" : "\(summary.deploymentsTotal - summary.deploymentsReady) degraded", symbol: "square.stack.3d.up", tone: summary.deploymentsReady == summary.deploymentsTotal ? .ok : .warning)
            if let sample, session.metrics.available == true, sample.cpuCapacity > 0 {
                StatTile(title: "CPU", value: Quantity.formatCores(sample.cpuUsed), detail: "of \(Quantity.formatCores(sample.cpuCapacity)) allocatable", symbol: "cpu", fraction: sample.cpuUsed / sample.cpuCapacity, trend: history.map(\.cpuUsed))
                StatTile(title: "Memory", value: Quantity.formatBytes(sample.memoryUsed), detail: "of \(Quantity.formatBytes(sample.memoryCapacity)) allocatable", symbol: "memorychip", fraction: sample.memoryCapacity > 0 ? sample.memoryUsed / sample.memoryCapacity : 0, trend: history.map(\.memoryUsed))
            } else {
                StatTile(title: "CPU / Memory", value: "-", detail: session.metrics.available == false ? "metrics-server not found" : "Sampling…", symbol: "cpu")
            }
            if summary.gpuAllocatable > 0 {
                StatTile(title: "GPUs", value: "\(summary.gpuRequested)/\(summary.gpuAllocatable)", detail: "requested of allocatable", symbol: "bolt.horizontal", fraction: Double(summary.gpuRequested) / Double(summary.gpuAllocatable))
            } else {
                StatTile(title: "Restarts", value: "\(summary.restarts)", detail: "across all containers", symbol: "arrow.counterclockwise", tone: .neutral)
            }
        }
    }

    private func attention(_ summary: Summary) -> some View {
        Panel("Needs Attention", symbol: "exclamationmark.triangle", padding: 0) {
            if summary.troubledCount > 0 { Tag("\(summary.troubledCount)") }
        } content: {
            if summary.troubled.isEmpty {
                Text("Every pod is healthy.").font(.hxBody).foregroundStyle(.secondary).padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(summary.troubled.prefix(8)) { pod in
                        let info = PodInfo(pod)
                        Button {
                            ObsNavigation.reveal(.pod, objectID: pod.id, namespace: pod.namespace, session: session, state: state)
                        } label: {
                            HStack(spacing: 8) {
                                StatusDot(tone: info.tone)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(pod.name).font(.hxBody).lineLimit(1).truncationMode(.middle)
                                    Text(pod.namespace ?? "").font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(info.displayStatus).font(.hxCaption).foregroundStyle(theme.color(for: info.tone)).lineLimit(1)
                                if info.restarts > 0 { Tag("\(info.restarts)↻") }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Hairline().padding(.leading, 14)
                    }
                    if summary.troubledCount > 8 {
                        Button("Show all \(summary.troubledCount) in Pods") { state.navigation = .resource(.pod) }
                            .buttonStyle(.link)
                            .font(.hxCaption)
                            .padding(10)
                    }
                }
            }
        }
    }

    private func warnings(_ events: ResourceFeed) -> some View {
        let recent = warningEvents.value
        return Panel("Recent Warnings", symbol: "bell", padding: 0) {
            Button("All Events") { state.navigation = .resource(.event) }.buttonStyle(.link).font(.hxCaption)
        } content: {
            if recent.isEmpty {
                Text(events.isLoaded ? "No warning events." : "Loading events…").font(.hxBody).foregroundStyle(.secondary).padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(recent, id: \.object.id) { event in
                        HStack(alignment: .top, spacing: 8) {
                            StatusDot(tone: .warning).padding(.top, 4)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(event.reason).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                    Text("\(event.involvedKind)/\(event.involvedName)").font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Text(event.message).font(.hxCaption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Text(KubeDate.age(event.lastSeen)).font(.hxCaption.monospacedDigit()).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        Hairline().padding(.leading, 14)
                    }
                }
            }
        }
    }

    private func nodePanel(_ nodes: ResourceFeed, _ summary: Summary) -> some View {
        let usage = Dictionary(session.metrics.nodes.map { ($0.name, $0) }, uniquingKeysWith: { $1 })
        let sorted = nodes.objects.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Panel("Nodes", symbol: "server.rack", padding: 0) {
            Button("All Nodes") { state.navigation = .resource(.node) }.buttonStyle(.link).font(.hxCaption)
        } content: {
            VStack(spacing: 0) {
                ForEach(sorted.prefix(12)) { node in
                    let info = NodeInfo(node)
                    let metrics = usage[node.name]
                    Button {
                        state.reveal(kind: .node, objectID: node.id)
                    } label: {
                        HStack(spacing: 10) {
                            StatusDot(tone: info.tone)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(node.name).font(.hxBody).lineLimit(1).truncationMode(.middle)
                                Text("\(info.roles.joined(separator: ", ")) · \(info.kubeletVersion) · \(summary.podsByNode[node.name] ?? 0) pods").font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let metrics, metrics.cpuCapacity > 0 {
                                nodeMeter("CPU", metrics.cpu / metrics.cpuCapacity)
                                nodeMeter("Mem", metrics.memoryCapacity > 0 ? metrics.memory / metrics.memoryCapacity : 0)
                            }
                            if info.gpuAllocatable > 0 { Tag("\(info.gpuAllocatable) GPU", color: theme.chartColor(3)) }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Hairline().padding(.leading, 14)
                }
                if sorted.isEmpty {
                    Text(nodes.isLoaded ? "No nodes visible with your permissions." : "Loading nodes…").font(.hxBody).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func nodeMeter(_ label: String, _ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((fraction * 100).rounded()))%").monospacedDigit()
            }
            .font(.system(size: 10.5))
            Meter(fraction: fraction, height: 4)
        }
        .frame(width: 84)
    }

    private func namespacePanel(_ summary: Summary) -> some View {
        let top = summary.namespaces.prefix(10)
        let most = max(top.first?.pods ?? 1, 1)
        return Panel("Namespaces by Pods", symbol: "square.dashed", padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(top), id: \.name) { entry in
                    Button {
                        session.namespace = entry.name
                        state.navigation = .resource(.pod)
                    } label: {
                        HStack(spacing: 10) {
                            Text(entry.name).font(.hxBody).lineLimit(1).truncationMode(.middle).frame(width: 150, alignment: .leading)
                            Meter(fraction: Double(entry.pods) / Double(most), height: 4, color: theme.accent)
                            Text("\(entry.pods)").font(.hxCaption.monospacedDigit()).frame(width: 34, alignment: .trailing)
                            if entry.troubled > 0 { StatusDot(tone: .warning) } else { Color.clear.frame(width: 7, height: 7) }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Hairline().padding(.leading, 14)
                }
                if top.isEmpty {
                    Text("No pods yet.").font(.hxBody).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: 420)
    }
}
