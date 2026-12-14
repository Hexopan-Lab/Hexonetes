import HexoKit
import SwiftUI

// MARK: - Summary model

nonisolated struct CapNodeRow: Identifiable, Sendable {
    let id: String
    let name: String
    let ready: Bool
    let cordoned: Bool
    let roles: String
    var cpuAllocatable = 0.0
    var cpuRequests = 0.0
    var cpuLimits = 0.0
    var memoryAllocatable = 0.0
    var memoryRequests = 0.0
    var memoryLimits = 0.0
    var gpuAllocatable = 0
    var gpuRequested = 0
    var pods = 0
    var podsAllocatable = 0

    var state: String {
        if !ready { return "NotReady" }
        return cordoned ? "Cordoned" : "Ready"
    }

    var tone: StatusTone { ready ? (cordoned ? .warning : .ok) : .error }
    var gpuFree: Int { max(0, gpuAllocatable - gpuRequested) }
}

nonisolated struct CapGPUPodRow: Identifiable, Sendable {
    let id: String
    let namespace: String
    let name: String
    let node: String
    let gpus: Int
    let resource: String
    let phase: String
    let created: Date?
}

nonisolated enum CapVerdict: Int, Sendable {
    case under, over, right, unknown

    var title: String {
        switch self {
        case .under: "Under-provisioned"
        case .over: "Over-provisioned"
        case .right: "Right-sized"
        case .unknown: "No metrics"
        }
    }

    var tone: StatusTone {
        switch self {
        case .under: .error
        case .over: .warning
        case .right: .ok
        case .unknown: .neutral
        }
    }
}

nonisolated struct CapWorkloadRow: Identifiable, Sendable {
    var id: String { ref.namespace + "/" + ref.kind + "/" + ref.name }
    let ref: ObsWorkloadRef
    let pods: Int
    let measuredPods: Int
    let cpuRequest: Double
    let cpuUsed: Double
    let memoryRequest: Double
    let memoryUsed: Double
    let verdict: CapVerdict
    let reason: String
    let wastedCores: Double
    let wastedBytes: Double
    let firstPodID: String
}

nonisolated struct CapTotals: Sendable {
    var nodes = 0
    var cpuAllocatable = 0.0
    var cpuRequests = 0.0
    var cpuLimits = 0.0
    var memoryAllocatable = 0.0
    var memoryRequests = 0.0
    var memoryLimits = 0.0
    var gpuAllocatable = 0
    var gpuRequested = 0
    var pods = 0
    var podsAllocatable = 0
    var unscheduled = 0
    var wastedCores = 0.0
    var wastedBytes = 0.0
    var over = 0
    var under = 0
}

private nonisolated struct CapNodeUse: Sendable {
    var cpuRequests = 0.0
    var cpuLimits = 0.0
    var memoryRequests = 0.0
    var memoryLimits = 0.0
    var gpus = 0
    var pods = 0

    mutating func add(_ resources: ObsPodResources) {
        cpuRequests += resources.cpuRequest
        cpuLimits += resources.cpuLimit
        memoryRequests += resources.memoryRequest
        memoryLimits += resources.memoryLimit
        gpus += resources.gpus
        pods += 1
    }
}

private nonisolated struct CapWorkloadUse: Sendable {
    let firstPodID: String
    var pods = 0
    var measured = 0
    var cpuRequestAll = 0.0
    var memoryRequestAll = 0.0
    var cpuRequest = 0.0
    var memoryRequest = 0.0
    var cpuUsed = 0.0
    var memoryUsed = 0.0
}

nonisolated struct CapSummary: Sendable {
    var nodes: [CapNodeRow] = []
    var gpuPods: [CapGPUPodRow] = []
    var workloads: [CapWorkloadRow] = []
    var totals = CapTotals()
    var hasUsage = false

    static func build(nodes: [KubeObject], pods: [KubeObject], usage: [ObsPodUsage]) -> CapSummary {
        var summary = CapSummary()
        summary.hasUsage = !usage.isEmpty
        var usageByPod: [String: ObsPodUsage] = [:]
        usageByPod.reserveCapacity(usage.count)
        for entry in usage { usageByPod[entry.id] = entry }

        var perNode: [String: CapNodeUse] = [:]
        var everything = CapNodeUse()
        var workloads: [ObsWorkloadRef: CapWorkloadUse] = [:]

        for pod in pods {
            let phase = pod.status["phase"]?.string ?? "Unknown"
            guard phase == "Running" || phase == "Pending" else { continue }
            let resources = ObsKube.resources(of: pod)
            let namespace = pod.namespace ?? ""
            let node = pod.spec["nodeName"]?.string
            everything.add(resources)
            if let node, !node.isEmpty {
                perNode[node, default: CapNodeUse()].add(resources)
            } else {
                summary.totals.unscheduled += 1
            }
            if resources.gpus > 0 {
                summary.gpuPods.append(CapGPUPodRow(id: pod.id, namespace: namespace, name: pod.name, node: node ?? "", gpus: resources.gpus, resource: resources.gpuResource ?? "gpu", phase: PodInfo(pod).displayStatus, created: pod.creationTimestamp))
            }
            let ref = ObsKube.workload(of: pod)
            var use = workloads[ref] ?? CapWorkloadUse(firstPodID: pod.id)
            use.pods += 1
            use.cpuRequestAll += resources.cpuRequest
            use.memoryRequestAll += resources.memoryRequest
            if let live = usageByPod[namespace + "/" + pod.name] {
                use.measured += 1
                use.cpuRequest += resources.cpuRequest
                use.memoryRequest += resources.memoryRequest
                use.cpuUsed += live.cpu
                use.memoryUsed += live.memory
            }
            workloads[ref] = use
        }

        for node in nodes {
            let info = NodeInfo(node)
            let use = perNode[node.name] ?? CapNodeUse()
            var row = CapNodeRow(id: node.id, name: node.name, ready: info.isReady, cordoned: info.unschedulable, roles: info.roles.joined(separator: ", "))
            row.cpuAllocatable = info.cpuAllocatable
            row.cpuRequests = use.cpuRequests
            row.cpuLimits = use.cpuLimits
            row.memoryAllocatable = info.memoryAllocatable
            row.memoryRequests = use.memoryRequests
            row.memoryLimits = use.memoryLimits
            row.gpuAllocatable = ObsKube.gpuAllocatable(node)
            row.gpuRequested = use.gpus
            row.pods = use.pods
            row.podsAllocatable = info.podsAllocatable
            summary.nodes.append(row)
            summary.totals.cpuAllocatable += row.cpuAllocatable
            summary.totals.memoryAllocatable += row.memoryAllocatable
            summary.totals.gpuAllocatable += row.gpuAllocatable
            summary.totals.podsAllocatable += row.podsAllocatable
        }
        summary.nodes.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        summary.totals.nodes = summary.nodes.count
        summary.totals.cpuRequests = everything.cpuRequests
        summary.totals.cpuLimits = everything.cpuLimits
        summary.totals.memoryRequests = everything.memoryRequests
        summary.totals.memoryLimits = everything.memoryLimits
        summary.totals.gpuRequested = everything.gpus
        summary.totals.pods = everything.pods

        summary.workloads.reserveCapacity(workloads.count)
        for (ref, use) in workloads {
            let row = workloadRow(ref, use)
            summary.workloads.append(row)
            summary.totals.wastedCores += row.wastedCores
            summary.totals.wastedBytes += row.wastedBytes
            if row.verdict == .over { summary.totals.over += 1 }
            if row.verdict == .under { summary.totals.under += 1 }
        }
        summary.workloads.sort { $0.wastedCores == $1.wastedCores ? $0.id < $1.id : $0.wastedCores > $1.wastedCores }
        summary.gpuPods.sort { $0.gpus == $1.gpus ? $0.name < $1.name : $0.gpus > $1.gpus }
        return summary
    }

    private static func workloadRow(_ ref: ObsWorkloadRef, _ use: CapWorkloadUse) -> CapWorkloadRow {
        let measured = use.measured > 0
        let cpuRequest = measured ? use.cpuRequest : use.cpuRequestAll
        let memoryRequest = measured ? use.memoryRequest : use.memoryRequestAll
        var verdict = CapVerdict.right
        var reasons: [String] = []
        if cpuRequest == 0 || memoryRequest == 0 {
            verdict = .under
            if cpuRequest == 0, memoryRequest == 0 {
                reasons.append("No requests set")
            } else {
                reasons.append(cpuRequest == 0 ? "No CPU request" : "No memory request")
            }
        }
        if !measured {
            if verdict != .under { verdict = .unknown }
            reasons.append("No live usage")
        } else {
            let cpu = cpuRequest > 0 ? use.cpuUsed / cpuRequest : 0
            let memory = memoryRequest > 0 ? use.memoryUsed / memoryRequest : 0
            if cpuRequest > 0, cpu > 0.9 {
                verdict = .under
                reasons.append("CPU at \(ObsFormat.percent(cpu)) of request")
            }
            if memoryRequest > 0, memory > 0.9 {
                verdict = .under
                reasons.append("Memory at \(ObsFormat.percent(memory)) of request")
            }
            if verdict == .right {
                if cpuRequest > 0, cpu < 0.3 {
                    verdict = .over
                    reasons.append("CPU at \(ObsFormat.percent(cpu)) of request")
                }
                if memoryRequest > 0, memory < 0.3 {
                    verdict = .over
                    reasons.append("Memory at \(ObsFormat.percent(memory)) of request")
                }
            }
            if verdict == .right { reasons.append("Usage is 30 to 90% of requests") }
        }
        return CapWorkloadRow(
            ref: ref,
            pods: use.pods,
            measuredPods: use.measured,
            cpuRequest: cpuRequest,
            cpuUsed: use.cpuUsed,
            memoryRequest: memoryRequest,
            memoryUsed: use.memoryUsed,
            verdict: verdict,
            reason: reasons.joined(separator: " · "),
            wastedCores: measured ? max(0, cpuRequest - use.cpuUsed) : 0,
            wastedBytes: measured ? max(0, memoryRequest - use.memoryUsed) : 0,
            firstPodID: use.firstPodID
        )
    }
}

/// Builds the capacity summary off the main actor, once per change of the node feed, the pod feed or the usage sample.
@Observable
private final class CapacityModel {
    let session: ClusterSession
    var search = "" { didSet { if search != oldValue { applyFilter() } } }
    private(set) var summary = CapSummary()
    private(set) var nodes: [CapNodeRow] = []
    private(set) var gpuPods: [CapGPUPodRow] = []
    private(set) var workloads: [CapWorkloadRow] = []
    private(set) var revision = 0
    private(set) var ready = false
    @ObservationIgnored private var lastKey = ""
    @ObservationIgnored private var computing = false
    @ObservationIgnored private var dirty = false

    init(session: ClusterSession) {
        self.session = session
    }

    func recompute() {
        let nodeFeed = session.clusterFeed(.node)
        let podFeed = session.clusterFeed(.pod)
        guard nodeFeed.isLoaded, podFeed.isLoaded else { return }
        let key = "\(nodeFeed.version)|\(podFeed.version)|\(session.metrics.samples.last?.id.uuidString ?? "-")"
        guard key != lastKey else { return }
        if computing {
            dirty = true
            return
        }
        lastKey = key
        computing = true
        let nodeItems = Array(nodeFeed.snapshot.values)
        let podItems = Array(podFeed.snapshot.values)
        let usage = session.metrics.available == true ? session.metrics.topPods.map { ObsPodUsage(namespace: $0.namespace, name: $0.name, cpu: $0.cpu, memory: $0.memory) } : []
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = CapSummary.build(nodes: nodeItems, pods: podItems, usage: usage)
            await MainActor.run {
                guard let self else { return }
                self.summary = result
                self.ready = true
                self.computing = false
                self.applyFilter()
                if self.dirty {
                    self.dirty = false
                    self.recompute()
                }
            }
        }
    }

    private func applyFilter() {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        if needle.isEmpty {
            nodes = summary.nodes
            gpuPods = summary.gpuPods
            workloads = summary.workloads
        } else {
            nodes = summary.nodes.filter { $0.name.lowercased().contains(needle) || $0.roles.lowercased().contains(needle) || $0.state.lowercased().contains(needle) }
            gpuPods = summary.gpuPods.filter { $0.name.lowercased().contains(needle) || $0.namespace.lowercased().contains(needle) || $0.node.lowercased().contains(needle) }
            workloads = summary.workloads.filter { $0.ref.name.lowercased().contains(needle) || $0.ref.namespace.lowercased().contains(needle) || $0.verdict.title.lowercased().contains(needle) || $0.ref.kind.lowercased().contains(needle) }
        }
        revision &+= 1
    }
}

// MARK: - Page

struct CapacityView: View {
    enum Section: String, Hashable {
        case nodes, gpu, rightsizing
    }

    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var model: CapacityModel
    @ViewState private var section: Section
    @ViewState private var nodeSelection: Set<String> = []
    @ViewState private var gpuSelection: Set<String> = []
    @ViewState private var workloadSelection: Set<String> = []

    init(session: ClusterSession) {
        self.session = session
        _model = ViewState(initialValue: CapacityModel(session: session))
        var initial = Section.nodes
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_TAB"], let requested = Section(rawValue: raw) { initial = requested }
        #endif
        _section = ViewState(initialValue: initial)
    }

    var body: some View {
        @Bindable var model = model
        let nodeFeed = session.clusterFeed(.node)
        let podFeed = session.clusterFeed(.pod)
        let totals = model.summary.totals
        Page("Capacity", subtitle: subtitle(totals), symbol: "chart.bar.xaxis") {
            SearchField(prompt: searchPrompt, text: $model.search, width: 190)
            IconButton("arrow.clockwise", help: "Reload nodes and pods") {
                nodeFeed.refresh()
                podFeed.refresh()
            }
        } content: {
            if case .failed(let message) = podFeed.phase, !model.ready {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not list pods", message: message) {
                    Button("Retry") { podFeed.refresh() }
                }
            } else if !model.ready {
                LoadingView(text: "Adding up requests and limits…")
            } else {
                VStack(spacing: 0) {
                    tiles(totals)
                        .padding(Metrics.pagePadding)
                    Hairline()
                    TabBar(items: [
                        (Section.nodes, "Nodes  \(model.summary.nodes.count)"),
                        (Section.gpu, "GPUs  \(totals.gpuRequested)/\(totals.gpuAllocatable)"),
                        (Section.rightsizing, "Rightsizing  \(model.summary.workloads.count)"),
                    ], selection: $section)
                    .background(theme.surface)
                    Hairline()
                    Group {
                        switch section {
                        case .nodes: nodesTable
                        case .gpu: gpuSection
                        case .rightsizing: rightsizing
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.surface)
                }
            }
        }
        .keepsLive(nodeFeed, podFeed)
        .onAppear { model.recompute() }
        .onChange(of: nodeFeed.version) { model.recompute() }
        .onChange(of: podFeed.version) { model.recompute() }
        .onChange(of: session.metrics.samples.last?.id) { model.recompute() }
    }

    private var searchPrompt: String {
        switch section {
        case .nodes: "Filter nodes"
        case .gpu: "Filter GPU pods"
        case .rightsizing: "Filter workloads"
        }
    }

    private func subtitle(_ totals: CapTotals) -> String {
        guard model.ready else { return session.profile.displayName }
        return "\(totals.nodes) nodes · \(totals.pods) running and pending pods · requests and limits vs allocatable"
    }

    // MARK: Tiles

    private func tiles(_ totals: CapTotals) -> some View {
        let cpuRequested = ObsFormat.fraction(totals.cpuRequests, of: totals.cpuAllocatable)
        let cpuCommit = ObsFormat.fraction(totals.cpuLimits, of: totals.cpuAllocatable)
        let memoryRequested = ObsFormat.fraction(totals.memoryRequests, of: totals.memoryAllocatable)
        let memoryCommit = ObsFormat.fraction(totals.memoryLimits, of: totals.memoryAllocatable)
        let gpuFree = max(0, totals.gpuAllocatable - totals.gpuRequested)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Metrics.gap)], spacing: Metrics.gap) {
            StatTile(title: "CPU requests", value: ObsFormat.percent(cpuRequested), detail: "\(Quantity.formatCores(totals.cpuRequests)) of \(Quantity.formatCores(totals.cpuAllocatable)) cores", symbol: "cpu", fraction: cpuRequested)
            StatTile(title: "CPU overcommit", value: ObsFormat.ratio(cpuCommit), detail: "limits total \(Quantity.formatCores(totals.cpuLimits)) cores", symbol: "arrow.up.right", tone: cpuCommit > 1 ? .warning : .ok)
            StatTile(title: "Memory requests", value: ObsFormat.percent(memoryRequested), detail: "\(Quantity.formatBytes(totals.memoryRequests)) of \(Quantity.formatBytes(totals.memoryAllocatable))", symbol: "memorychip", fraction: memoryRequested)
            StatTile(title: "Memory overcommit", value: ObsFormat.ratio(memoryCommit), detail: "limits total \(Quantity.formatBytes(totals.memoryLimits))", symbol: "arrow.up.right", tone: memoryCommit > 1 ? .warning : .ok)
            if totals.gpuAllocatable > 0 || totals.gpuRequested > 0 {
                StatTile(title: "GPUs requested", value: "\(totals.gpuRequested)/\(totals.gpuAllocatable)", detail: "\(gpuFree) free · \(model.summary.gpuPods.count) pods", symbol: "bolt.horizontal", fraction: ObsFormat.fraction(Double(totals.gpuRequested), of: Double(totals.gpuAllocatable)))
            }
            StatTile(title: "Pod slots", value: "\(totals.pods)/\(totals.podsAllocatable)", detail: totals.unscheduled > 0 ? "\(totals.unscheduled) not scheduled" : "All scheduled", symbol: "cube", tone: totals.unscheduled > 0 ? .warning : .neutral, fraction: ObsFormat.fraction(Double(totals.pods), of: Double(totals.podsAllocatable)))
        }
    }

    // MARK: Nodes

    private static func share(_ part: Double, _ whole: Double) -> CellValue {
        let fraction = ObsFormat.fraction(part, of: whole)
        return .meter(fraction, ObsFormat.percent(fraction))
    }

    private var nodeColumns: [TableColumn<CapNodeRow>] {
        [
            TableColumn("Node", width: 170, minWidth: 100, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .status($0.ready && !$0.cordoned ? $0.name : "\($0.name) · \($0.state)", $0.tone) },
            .number("CPU", width: 46, format: { Quantity.formatCores($0) }) { $0.cpuAllocatable },
            TableColumn("CPU requests", width: 108, compare: { ObsFormat.fraction($0.cpuRequests, of: $0.cpuAllocatable) < ObsFormat.fraction($1.cpuRequests, of: $1.cpuAllocatable) }) { Self.share($0.cpuRequests, $0.cpuAllocatable) },
            TableColumn("CPU limits", width: 108, compare: { ObsFormat.fraction($0.cpuLimits, of: $0.cpuAllocatable) < ObsFormat.fraction($1.cpuLimits, of: $1.cpuAllocatable) }) { Self.share($0.cpuLimits, $0.cpuAllocatable) },
            .number("Memory", width: 58, format: { Quantity.formatBytes($0) }) { $0.memoryAllocatable },
            TableColumn("Memory requests", width: 108, compare: { ObsFormat.fraction($0.memoryRequests, of: $0.memoryAllocatable) < ObsFormat.fraction($1.memoryRequests, of: $1.memoryAllocatable) }) { Self.share($0.memoryRequests, $0.memoryAllocatable) },
            TableColumn("Memory limits", width: 108, compare: { ObsFormat.fraction($0.memoryLimits, of: $0.memoryAllocatable) < ObsFormat.fraction($1.memoryLimits, of: $1.memoryAllocatable) }) { Self.share($0.memoryLimits, $0.memoryAllocatable) },
            TableColumn("GPUs", width: 96, compare: { $0.gpuRequested < $1.gpuRequested }) { row in
                row.gpuAllocatable > 0 ? .meter(ObsFormat.fraction(Double(row.gpuRequested), of: Double(row.gpuAllocatable)), "\(row.gpuRequested)/\(row.gpuAllocatable)") : .secondary("-")
            },
            TableColumn("Pods", width: 136, compare: { $0.pods < $1.pods }) { row in
                .meter(ObsFormat.fraction(Double(row.pods), of: Double(row.podsAllocatable)), "\(row.pods)/\(row.podsAllocatable)")
            },
        ]
    }

    @ViewBuilder
    private var nodesTable: some View {
        if model.nodes.isEmpty {
            EmptyState(symbol: "server.rack", title: model.search.isEmpty ? "No nodes" : "No matches", message: model.search.isEmpty ? "No nodes are visible with your permissions." : "No node matches “\(model.search)”.")
        } else {
            DataTable(
                rows: model.nodes,
                revision: model.revision,
                columns: nodeColumns,
                selection: $nodeSelection,
                autosaveName: "capacity.nodes",
                onOpen: { row in ObsNavigation.reveal(.node, objectID: row.id, namespace: nil, session: session, state: state) },
                menu: { targets in
                    guard let row = targets.first else { return [] }
                    return [
                        .item("Show in Nodes", symbol: "server.rack") { ObsNavigation.reveal(.node, objectID: row.id, namespace: nil, session: session, state: state) },
                        .item("Copy Name", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                    ]
                }
            )
        }
    }

    // MARK: GPUs

    @ViewBuilder
    private var gpuSection: some View {
        let gpuNodes = model.summary.nodes.filter { $0.gpuAllocatable > 0 }
        if gpuNodes.isEmpty, model.summary.gpuPods.isEmpty {
            EmptyState(symbol: "bolt.horizontal", title: "No GPUs", message: "No node advertises a GPU resource and no pod requests one. GPU resources are any resource name ending in /gpu, such as nvidia.com/gpu.")
        } else {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        SectionLabel("Free GPUs per node")
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    Hairline()
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(gpuNodes) { node in
                                Button {
                                    ObsNavigation.reveal(.node, objectID: node.id, namespace: nil, session: session, state: state)
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            StatusDot(tone: node.tone)
                                            Text(node.name).font(.hxBody).lineLimit(1).truncationMode(.middle)
                                            Spacer(minLength: 6)
                                            Tag("\(node.gpuFree) free", color: node.gpuFree == 0 ? theme.warning : theme.ok)
                                        }
                                        HStack(spacing: 8) {
                                            Meter(fraction: ObsFormat.fraction(Double(node.gpuRequested), of: Double(node.gpuAllocatable)), height: 5)
                                            Text("\(node.gpuRequested)/\(node.gpuAllocatable)").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Hairline().padding(.leading, 12)
                            }
                            if gpuNodes.isEmpty {
                                Text("No node advertises GPUs.").font(.hxBody).foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(width: 260)
                Hairline(vertical: true)
                if model.gpuPods.isEmpty {
                    EmptyState(symbol: "cube", title: model.search.isEmpty ? "No pods request GPUs" : "No matches", message: model.search.isEmpty ? "Every GPU in the cluster is free." : "No GPU pod matches “\(model.search)”.")
                } else {
                    DataTable(
                        rows: model.gpuPods,
                        revision: model.revision,
                        columns: gpuColumns,
                        selection: $gpuSelection,
                        autosaveName: "capacity.gpu",
                        onOpen: { row in ObsNavigation.reveal(.pod, objectID: row.id, namespace: row.namespace, session: session, state: state) },
                        menu: { targets in
                            guard let row = targets.first else { return [] }
                            return [
                                .item("Show in Pods", symbol: "cube") { ObsNavigation.reveal(.pod, objectID: row.id, namespace: row.namespace, session: session, state: state) },
                                .item("Show Node", symbol: "server.rack", disabled: row.node.isEmpty) { ObsNavigation.revealNode(name: row.node, session: session, state: state) },
                                .divider,
                                .item("Copy Name", symbol: "doc.on.doc") { state.copy(targets.map(\.name).joined(separator: "\n")) },
                            ]
                        }
                    )
                }
            }
        }
    }

    private var gpuColumns: [TableColumn<CapGPUPodRow>] {
        [
            .text("Namespace", width: 140, secondary: true) { $0.namespace },
            .text("Pod", width: 300) { $0.name },
            .text("Node", width: 130) { $0.node.isEmpty ? "-" : $0.node },
            .number("GPUs", width: 56) { Double($0.gpus) },
            .text("Resource", width: 130, mono: true) { $0.resource },
            TableColumn("Phase", width: 150, compare: { $0.phase.localizedStandardCompare($1.phase) == .orderedAscending }) { row in
                .status(row.phase, row.phase == "Running" ? .ok : (row.phase == "Pending" || row.phase == "ContainerCreating" ? .warning : .error))
            },
            TableColumn("Age", width: 70, compare: { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }) { .secondary($0.created.map(KubeDate.age) ?? "-") },
        ]
    }

    // MARK: Rightsizing

    private var workloadColumns: [TableColumn<CapWorkloadRow>] {
        [
            TableColumn("Workload", width: 220, minWidth: 100, compare: { $0.ref.name.localizedStandardCompare($1.ref.name) == .orderedAscending }) { .text($0.ref.name) },
            .text("Kind", width: 90, secondary: true) { $0.ref.kind },
            .text("Namespace", width: 110, secondary: true) { $0.ref.namespace },
            .number("Pods", width: 48) { Double($0.pods) },
            TableColumn("Verdict", width: 140, compare: { $0.verdict.rawValue < $1.verdict.rawValue }) { .status($0.verdict.title, $0.verdict.tone) },
            .number("CPU req", width: 66, format: { $0 == 0 ? "-" : Quantity.formatCores($0) }) { $0.cpuRequest },
            TableColumn("CPU used", width: 124, compare: { $0.cpuUsed < $1.cpuUsed }) { row in
                guard row.measuredPods > 0 else { return .secondary("-") }
                return row.cpuRequest > 0 ? .meter(row.cpuUsed / row.cpuRequest, Quantity.formatCores(row.cpuUsed)) : .number(Quantity.formatCores(row.cpuUsed))
            },
            .number("Mem req", width: 66, format: { $0 == 0 ? "-" : Quantity.formatBytes($0) }) { $0.memoryRequest },
            TableColumn("Mem used", width: 124, compare: { $0.memoryUsed < $1.memoryUsed }) { row in
                guard row.measuredPods > 0 else { return .secondary("-") }
                return row.memoryRequest > 0 ? .meter(row.memoryUsed / row.memoryRequest, Quantity.formatBytes(row.memoryUsed)) : .number(Quantity.formatBytes(row.memoryUsed))
            },
            .number("Wasted CPU", width: 84, format: { $0 == 0 ? "-" : Quantity.formatCores($0) }) { $0.wastedCores },
            .number("Wasted mem", width: 84, format: { $0 == 0 ? "-" : Quantity.formatBytes($0) }) { $0.wastedBytes },
            .text("Why", width: 280, secondary: true) { $0.reason },
        ]
    }

    private var rightsizing: some View {
        let totals = model.summary.totals
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if model.summary.hasUsage {
                    StatusBadge(text: "\(totals.over) over-provisioned", tone: totals.over > 0 ? .warning : .neutral)
                    StatusBadge(text: "\(totals.under) under-provisioned", tone: totals.under > 0 ? .error : .neutral)
                    Text("Requested but unused: \(Quantity.formatCores(totals.wastedCores)) cores · \(Quantity.formatBytes(totals.wastedBytes))").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    StatusBadge(text: "No live usage", tone: .warning)
                    Text("Verdicts need metrics-server. Only missing requests are flagged.").font(.hxCaption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Over: usage under 30% of request. Under: usage over 90%, or no request.").font(.hxCaption).foregroundStyle(.tertiary).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            Hairline()
            if model.workloads.isEmpty {
                EmptyState(symbol: "slider.horizontal.3", title: model.search.isEmpty ? "No workloads" : "No matches", message: model.search.isEmpty ? "There are no running or pending pods." : "No workload matches “\(model.search)”.")
            } else {
                DataTable(
                    rows: model.workloads,
                    revision: model.revision,
                    columns: workloadColumns,
                    selection: $workloadSelection,
                    defaultSort: TableSort(column: "Wasted CPU", ascending: false),
                    autosaveName: "capacity.rightsizing",
                    onOpen: { row in ObsNavigation.revealWorkload(row.ref, fallbackPodID: row.firstPodID, session: session, state: state) },
                    menu: { targets in
                        guard let row = targets.first else { return [] }
                        return [
                            .item("Show \(row.ref.kind)", symbol: "square.stack.3d.up") { ObsNavigation.revealWorkload(row.ref, fallbackPodID: row.firstPodID, session: session, state: state) },
                            .item("Show a Pod", symbol: "cube") { ObsNavigation.reveal(.pod, objectID: row.firstPodID, namespace: row.ref.namespace, session: session, state: state) },
                            .divider,
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(targets.map(\.ref.name).joined(separator: "\n")) },
                        ]
                    }
                )
            }
        }
    }
}
