import AppKit
import HexoKit
import SwiftUI

/// The overview pane: a kind-specific summary followed by metadata and conditions.
struct DetailOverviewTab: View {
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                specific
                DetailMetadataPanel(object: object)
                if !object.conditions.isEmpty {
                    DetailConditionsPanel(conditions: object.conditions)
                }
            }
            .padding(Metrics.pagePadding)
        }
    }

    @ViewBuilder
    private var specific: some View {
        switch (kind.group, kind.plural) {
        case ("", "pods"):
            DetailPodOverview(session: session, object: object)
        case ("apps", "deployments"), ("apps", "statefulsets"), ("apps", "replicasets"), ("apps", "daemonsets"):
            DetailWorkloadOverview(session: session, kind: kind, object: object)
        case ("", "services"):
            DetailServiceOverview(object: object)
        case ("", "nodes"):
            DetailNodeOverview(session: session, object: object)
        case ("", "secrets"):
            DetailDataOverview(object: object, secret: true)
        case ("", "configmaps"):
            DetailDataOverview(object: object, secret: false)
        case ("", "events"):
            DetailEventOverview(object: object)
        default:
            DetailGenericOverview(object: object)
        }
    }
}

/// A row of equal tiles that folds into two columns when the inspector is narrow.
private struct DetailTiles: View {
    let tiles: [StatTile]

    var body: some View {
        if tiles.count <= 3 {
            row
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.gap) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in tile.frame(minWidth: 108) }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Metrics.gap), GridItem(.flexible(), spacing: Metrics.gap)], spacing: Metrics.gap) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in tile }
                }
            }
        }
    }

    private var row: some View {
        HStack(spacing: Metrics.gap) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in tile }
        }
    }
}

// MARK: - Pods

private struct DetailPodOverview: View {
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let object: KubeObject

    private struct ContainerSpec: Identifiable {
        let id: String
        let name: String
        let spec: JSONValue
        let status: JSONValue?
        let role: String?
    }

    var body: some View {
        let pod = PodInfo(object)
        let namespace = object.namespace ?? ""
        let usage = session.metrics.topPods.first { $0.name == object.name && $0.namespace == namespace }
        DetailTiles(tiles: [
            StatTile(title: "Ready", value: pod.ready, symbol: "checkmark.seal", tone: pod.readyCount == pod.containers.count ? .ok : .warning),
            StatTile(title: "Restarts", value: "\(pod.restarts)", symbol: "arrow.counterclockwise", tone: pod.restarts > 5 ? .warning : .neutral),
            StatTile(title: "CPU", value: usage.map { Quantity.formatCores($0.cpu) } ?? "–", detail: usage == nil ? "No metrics" : "in use", symbol: "cpu"),
            StatTile(title: "Memory", value: usage.map { Quantity.formatBytes($0.memory) } ?? "–", detail: usage == nil ? "No metrics" : "in use", symbol: "memorychip"),
        ])
        if let message = object.status["message"]?.string, !message.isEmpty {
            InlineBanner(tone: pod.tone == .error ? .error : .warning, title: object.status["reason"]?.string ?? pod.displayStatus, message: message)
        }
        Panel("Placement", symbol: "server.rack") {
            KeyValueList(pairs: [
                ("Node", pod.nodeName),
                ("Pod IP", pod.podIP),
                ("Host IP", object.status["hostIP"]?.string ?? "-"),
                ("QoS", pod.qosClass),
                ("Service account", object.spec["serviceAccountName"]?.string ?? "default"),
                ("Priority", object.spec["priorityClassName"]?.string ?? "-"),
                ("Restart policy", object.spec["restartPolicy"]?.string ?? "-"),
                ("Started", object.status["startTime"]?.string.flatMap(KubeDate.parse).map { "\(KubeDate.age($0)) ago" } ?? "-"),
            ])
        }
        Panel("Containers", symbol: "shippingbox", padding: 0) {
            let containers = containerSpecs(pod)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(containers.enumerated()), id: \.element.id) { index, container in
                    if index > 0 { Hairline() }
                    containerRow(container)
                }
                if containers.isEmpty {
                    Text("No containers in the pod spec.").font(.hxBody).foregroundStyle(.secondary).padding(14)
                }
            }
        }
    }

    private func containerSpecs(_ pod: PodInfo) -> [ContainerSpec] {
        let statuses = pod.containerStatuses + pod.initContainerStatuses + (object.status["ephemeralContainerStatuses"]?.array ?? [])
        func build(_ key: String, role: String?) -> [ContainerSpec] {
            (object.spec[key]?.array ?? []).map { spec in
                let name = spec["name"]?.string ?? ""
                return ContainerSpec(id: "\(key)/\(name)", name: name, spec: spec, status: statuses.first { $0["name"]?.string == name }, role: role)
            }
        }
        return build("initContainers", role: "init") + build("containers", role: nil) + build("ephemeralContainers", role: "debug")
    }

    private func containerRow(_ container: ContainerSpec) -> some View {
        let state = Self.state(container.status)
        let limits = container.spec.path("resources", "limits")?.object ?? [:]
        let requests = container.spec.path("resources", "requests")?.object ?? [:]
        let ports = (container.spec["ports"]?.array ?? []).map { "\($0["containerPort"]?.int ?? 0)/\($0["protocol"]?.string ?? "TCP")" }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: container.role == "init" ? "hourglass" : "shippingbox")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(container.name).font(.hxSection).lineLimit(1).textSelection(.enabled)
                if let role = container.role { Tag(role, color: theme.info) }
                Spacer(minLength: 8)
                StatusBadge(text: state.0, tone: state.1)
            }
            Text(container.spec["image"]?.string ?? "")
                .font(.hxMonoSmall)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            FlowLayout(spacing: 5) {
                Tag("cpu \(requests["cpu"]?.string ?? "–") / \(limits["cpu"]?.string ?? "–")", mono: true)
                Tag("mem \(requests["memory"]?.string ?? "–") / \(limits["memory"]?.string ?? "–")", mono: true)
                ForEach(limits.keys.filter { $0.contains("gpu") }.sorted(), id: \.self) { key in
                    Tag("\(key) \(limits[key]?.string ?? "")", color: theme.chartColor(3), mono: true)
                }
                ForEach(ports, id: \.self) { Tag("port \($0)", mono: true) }
                Tag("restarts \(container.status?["restartCount"]?.int ?? 0)", mono: true)
            }
            .help("Resources are shown as request / limit")
            if let detail = state.2 {
                Text(detail).font(.hxCaption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
            if let terminated = container.status?.path("lastState", "terminated") {
                Text("Last exit: \(terminated["reason"]?.string ?? "Unknown") (code \(terminated["exitCode"]?.int ?? 0))\(terminated["finishedAt"]?.string.flatMap(KubeDate.parse).map { ", \(KubeDate.age($0)) ago" } ?? "")")
                    .font(.hxCaption)
                    .foregroundStyle(theme.warning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Text, tone and an optional detail line for a container status.
    private static func state(_ status: JSONValue?) -> (String, StatusTone, String?) {
        guard let state = status?["state"] else { return ("Unknown", .neutral, nil) }
        if let running = state["running"] {
            let since = running["startedAt"]?.string.flatMap(KubeDate.parse).map { "Running for \(KubeDate.age($0))" }
            return status?["ready"]?.bool == true ? ("Running", .ok, since) : ("Not ready", .warning, since)
        }
        if let waiting = state["waiting"] {
            let reason = waiting["reason"]?.string ?? "Waiting"
            let calm = reason == "ContainerCreating" || reason == "PodInitializing"
            return (reason, calm ? .warning : .error, waiting["message"]?.string)
        }
        if let terminated = state["terminated"] {
            let code = terminated["exitCode"]?.int ?? 0
            return (terminated["reason"]?.string ?? "Terminated", code == 0 ? .info : .error, terminated["message"]?.string ?? "Exit code \(code)")
        }
        return ("Unknown", .neutral, nil)
    }
}

// MARK: - Workloads

private struct DetailWorkloadOverview: View {
    @Environment(AppState.self) private var state
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @ViewState private var replicas = 1
    @ViewState private var loadedReplicas = false

    var body: some View {
        let info = WorkloadInfo(object)
        DetailTiles(tiles: [
            StatTile(title: "Ready", value: "\(info.ready)/\(info.desired)", symbol: "checkmark.seal", tone: info.tone),
            StatTile(title: "Up to date", value: "\(info.updated)", symbol: "arrow.triangle.2.circlepath"),
            StatTile(title: "Available", value: "\(info.available)", symbol: "bolt.heart", tone: info.available >= info.desired ? .ok : .warning),
        ])
        Panel("Scale and rollout", symbol: "slider.horizontal.3") {
            actions(info)
        }
        Panel("Spec", symbol: "doc.plaintext") {
            KeyValueList(pairs: specPairs(info))
        }
        if kind == .deployment {
            DetailRolloutHistory(session: session, deployment: object)
        }
    }

    private func actions(_ info: WorkloadInfo) -> some View {
        let client = session.client
        let kind = kind
        let name = object.name
        let namespace = object.namespace
        return HStack(spacing: 8) {
            if kind != .daemonSet {
                Stepper("Replicas: \(replicas)", value: $replicas, in: 0...1000)
                    .font(.hxBody)
                    .fixedSize()
                Button("Scale") {
                    let target = replicas
                    state.perform("Scaled \(name) to \(target)") {
                        try await client.scale(kind, name: name, namespace: namespace, replicas: target)
                    }
                }
                .disabled(replicas == info.desired)
            } else {
                Text("DaemonSets run one pod per matching node.").font(.hxCaption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if kind == .deployment {
                let paused = object.spec["paused"]?.bool == true
                Button(paused ? "Resume" : "Pause") {
                    state.perform(paused ? "Resumed \(name)" : "Paused \(name)") { try await client.setPaused(name, namespace: namespace, paused: !paused) }
                }
            }
            if kind != .replicaSet {
                Button("Restart") {
                    state.perform("Restarted \(name)") { try await client.restartRollout(kind, name: name, namespace: namespace) }
                }
                .help("Rolls every pod by stamping the pod template")
            }
        }
        .controlSize(.small)
        .onAppear {
            if !loadedReplicas {
                replicas = info.desired
                loadedReplicas = true
            }
        }
        .onChange(of: info.desired) { replicas = info.desired }
    }

    private func specPairs(_ info: WorkloadInfo) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("Selector", info.selector.isEmpty ? "-" : info.selector),
            ("Strategy", object.spec.path("strategy", "type")?.string ?? object.spec.path("updateStrategy", "type")?.string ?? "-"),
            ("Images", info.images.joined(separator: "\n")),
        ]
        if kind == .deployment {
            pairs.append(("Paused", object.spec["paused"]?.bool == true ? "Yes" : "No"))
            pairs.append(("Revision", object.annotations["deployment.kubernetes.io/revision"] ?? "-"))
        }
        if kind == .statefulSet {
            pairs.append(("Service", object.spec["serviceName"]?.string ?? "-"))
        }
        if let surge = object.spec.path("strategy", "rollingUpdate", "maxSurge")?.string, let unavailable = object.spec.path("strategy", "rollingUpdate", "maxUnavailable")?.string {
            pairs.append(("Rolling update", "max surge \(surge), max unavailable \(unavailable)"))
        }
        return pairs
    }
}

// MARK: - Rollout history

nonisolated struct DetailRevision: Identifiable, Sendable, Equatable {
    let id: String
    let revision: Int
    let name: String
    let images: [String]
    let created: Date?
    let replicas: Int
    let ready: Int
    let changeCause: String?
    let template: JSONValue
    let isCurrent: Bool

    /// ReplicaSets owned by the deployment, newest revision first.
    static func list(replicaSets: [String: KubeObject], deployment: KubeObject) -> [DetailRevision] {
        let current = deployment.annotations["deployment.kubernetes.io/revision"]
        let namespace = deployment.namespace
        return replicaSets.values.compactMap { set -> DetailRevision? in
            guard set.namespace == namespace, DetailSelectors.isOwned(set, by: deployment.uid) else { return nil }
            let annotations = set.annotations
            let revision = annotations["deployment.kubernetes.io/revision"]
            let template = set.spec["template"] ?? .object([:])
            return DetailRevision(
                id: set.id,
                revision: revision.flatMap(Int.init) ?? 0,
                name: set.name,
                images: (template.path("spec", "containers")?.array ?? []).compactMap { $0["image"]?.string },
                created: set.creationTimestamp,
                replicas: set.spec["replicas"]?.int ?? 0,
                ready: set.status["readyReplicas"]?.int ?? 0,
                changeCause: annotations["kubernetes.io/change-cause"],
                template: template,
                isCurrent: revision != nil ? revision == current : (set.spec["replicas"]?.int ?? 0) > 0
            )
        }
        .sorted { ($0.revision, $0.created ?? .distantPast) > ($1.revision, $1.created ?? .distantPast) }
    }

    /// The pod template to restore, without the hash label the controller adds per ReplicaSet.
    var rollbackTemplate: JSONValue {
        template.removing(["metadata", "labels", "pod-template-hash"])
    }
}

private struct DetailRolloutHistory: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let deployment: KubeObject
    @ViewState private var revisions = DetailDerived<[DetailRevision]>([])
    @ViewState private var rollbackTarget: DetailRevision?

    var body: some View {
        let feed = session.feed(.replicaSet)
        Panel("Rollout history", symbol: "clock.arrow.circlepath", padding: 0) {
            if revisions.ready { Tag("\(revisions.value.count) revision\(revisions.value.count == 1 ? "" : "s")") }
        } content: {
            if !revisions.ready {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading ReplicaSets…").font(.hxCaption).foregroundStyle(.secondary)
                }
                .padding(14)
            } else if revisions.value.isEmpty {
                Text("No ReplicaSets are owned by this deployment yet.").font(.hxBody).foregroundStyle(.secondary).padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(revisions.value.prefix(20).enumerated()), id: \.element.id) { index, revision in
                        if index > 0 { Hairline() }
                        row(revision)
                    }
                }
            }
        }
        .keepsLive(feed)
        .onAppear { refresh(feed) }
        .onChange(of: feed.version) { refresh(feed) }
        .onChange(of: deployment.resourceVersion) { refresh(feed) }
        .confirm($rollbackTarget, title: { "Roll back \(deployment.name) to revision \($0.revision)?" }, message: { revision in
            "The pod template is replaced with the one from \(revision.name) (\(revision.images.joined(separator: ", "))). Pods are replaced using the deployment strategy."
        }, confirmTitle: "Roll Back") { revision in
            rollBack(to: revision)
        }
    }

    private func refresh(_ feed: ResourceFeed) {
        guard feed.isLoaded else { return }
        let sets = feed.snapshot
        let deployment = deployment
        revisions.update { DetailRevision.list(replicaSets: sets, deployment: deployment) }
    }

    private func row(_ revision: DetailRevision) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(verbatim: revision.revision > 0 ? "#\(String(revision.revision))" : "–")
                .font(.hxMono)
                .foregroundStyle(revision.isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(revision.images.isEmpty ? "No images" : revision.images.joined(separator: ", "))
                    .font(.hxMonoSmall)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text("\(revision.name) · \(revision.created.map(KubeDate.age) ?? "-") old · \(revision.ready)/\(revision.replicas) pods\(revision.changeCause.map { " · \($0)" } ?? "")")
                    .font(.hxCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if revision.isCurrent {
                Tag("Current", color: theme.ok)
            } else {
                Button("Roll Back…") { rollbackTarget = revision }
                    .controlSize(.small)
                    .help("Roll back to this revision")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func rollBack(to revision: DetailRevision) {
        let client = session.client
        let name = deployment.name
        let namespace = deployment.namespace
        let patch: JSONValue = .array([.object(["op": "replace", "path": "/spec/template", "value": revision.rollbackTemplate])])
        state.perform("Rolled back \(name) to revision \(revision.revision)") {
            try await client.patch(.deployment, name: name, namespace: namespace, patch: patch, type: .json)
        }
    }
}

// MARK: - Services

private struct DetailServiceOverview: View {
    let object: KubeObject

    var body: some View {
        let ports = object.spec["ports"]?.array ?? []
        Panel("Service", symbol: "point.3.connected.trianglepath.dotted") {
            KeyValueList(pairs: [
                ("Type", object.spec["type"]?.string ?? "ClusterIP"),
                ("Cluster IP", clusterIPs),
                ("Selector", (object.spec["selector"]?.object ?? [:]).map { "\($0.key)=\($0.value.string ?? "")" }.sorted().joined(separator: ", ")),
                ("Session affinity", object.spec["sessionAffinity"]?.string ?? "None"),
                ("External traffic", object.spec["externalTrafficPolicy"]?.string ?? "-"),
                ("Load balancer", (object.status.path("loadBalancer", "ingress")?.array ?? []).compactMap { $0["ip"]?.string ?? $0["hostname"]?.string }.joined(separator: ", ")),
                ("External name", object.spec["externalName"]?.string ?? "-"),
            ])
        }
        Panel("Ports", symbol: "arrow.left.arrow.right", padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(ports.enumerated()), id: \.offset) { index, port in
                    if index > 0 { Hairline() }
                    HStack(spacing: 8) {
                        Text(port["name"]?.string ?? "-").font(.hxBody).frame(width: 90, alignment: .leading).lineLimit(1)
                        Text(verbatim: "\(port["port"]?.string ?? "0") → \(port["targetPort"]?.string ?? port["port"]?.string ?? "")").font(.hxMono)
                        if let nodePort = port["nodePort"]?.int { Tag("nodePort \(nodePort)", mono: true) }
                        Spacer(minLength: 8)
                        Text(port["protocol"]?.string ?? "TCP").font(.hxCaption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                }
                if ports.isEmpty {
                    Text("This service exposes no ports.").font(.hxBody).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
            }
        }
    }

    private var clusterIPs: String {
        let many = (object.spec["clusterIPs"]?.array ?? []).compactMap(\.string)
        return many.isEmpty ? (object.spec["clusterIP"]?.string ?? "") : many.joined(separator: ", ")
    }
}

// MARK: - Nodes

private struct DetailNodeOverview: View {
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let object: KubeObject

    var body: some View {
        let node = NodeInfo(object)
        let usage = session.metrics.nodes.first { $0.name == object.name }
        DetailTiles(tiles: [
            StatTile(title: "CPU", value: usage.map { Quantity.formatCores($0.cpu) } ?? "–", detail: "of \(Quantity.formatCores(node.cpuAllocatable))", symbol: "cpu", fraction: usage.map { $0.cpuCapacity > 0 ? $0.cpu / $0.cpuCapacity : 0 }),
            StatTile(title: "Memory", value: usage.map { Quantity.formatBytes($0.memory) } ?? "–", detail: "of \(Quantity.formatBytes(node.memoryAllocatable))", symbol: "memorychip", fraction: usage.map { $0.memoryCapacity > 0 ? $0.memory / $0.memoryCapacity : 0 }),
            StatTile(title: "GPUs", value: "\(node.gpuAllocatable)", detail: node.gpuVendor ?? "None allocatable", symbol: "cpu.fill", tone: node.gpuAllocatable > 0 ? .ok : .neutral),
        ])
        Panel("System", symbol: "desktopcomputer") {
            KeyValueList(pairs: [
                ("Status", node.status),
                ("Roles", node.roles.joined(separator: ", ")),
                ("Internal IP", node.internalIP),
                ("Kubelet", node.kubeletVersion),
                ("Runtime", node.containerRuntime),
                ("OS", node.osImage),
                ("Architecture", node.architecture),
                ("Kernel", object.status.path("nodeInfo", "kernelVersion")?.string ?? "-"),
                ("Pod capacity", "\(node.podsAllocatable)"),
                ("Pod CIDR", object.spec["podCIDR"]?.string ?? "-"),
                ("Provider ID", object.spec["providerID"]?.string ?? "-"),
            ])
        }
        Panel("Taints", symbol: "exclamationmark.shield") {
            if node.taints.isEmpty {
                Text("none").font(.hxBody).foregroundStyle(.tertiary)
            } else {
                FlowLayout(spacing: 5) {
                    ForEach(node.taints, id: \.self) { Tag($0, color: theme.warning, mono: true) }
                }
            }
        }
    }
}

// MARK: - Secrets and config maps

private struct DetailDataOverview: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let object: KubeObject
    let secret: Bool
    @ViewState private var revealed: Set<String> = []

    private static let maxKeys = 60
    private static let maxPreview = 4_000

    var body: some View {
        let data = object.raw["data"]?.object ?? [:]
        let binary = object.raw["binaryData"]?.object ?? [:]
        let keys = data.keys.sorted()
        Panel(secret ? "Secret data" : "Data", symbol: secret ? "key" : "doc.text", padding: 0) {
            HStack(spacing: 8) {
                if secret { Tag(object.raw["type"]?.string ?? "Opaque", mono: true) }
                Tag("\(keys.count) key\(keys.count == 1 ? "" : "s")")
                if secret, !keys.isEmpty {
                    Button(revealed.count == keys.count ? "Hide All" : "Reveal All") {
                        revealed = revealed.count == keys.count ? [] : Set(keys)
                    }
                    .controlSize(.small)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if keys.isEmpty, binary.isEmpty {
                    Text("No data.").font(.hxBody).foregroundStyle(.secondary).padding(14)
                }
                ForEach(Array(keys.prefix(Self.maxKeys).enumerated()), id: \.element) { index, key in
                    if index > 0 { Hairline() }
                    entry(key: key, raw: data[key]?.string ?? "")
                }
                if keys.count > Self.maxKeys {
                    Hairline()
                    Text("\(keys.count - Self.maxKeys) more keys. Open the YAML tab to see them all.").font(.hxCaption).foregroundStyle(.secondary).padding(14)
                }
                ForEach(binary.keys.sorted(), id: \.self) { key in
                    Hairline()
                    HStack {
                        Text(key).font(.hxMono).lineLimit(1)
                        Spacer()
                        Tag("binary", mono: true)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                }
            }
        }
    }

    private func decode(_ raw: String) -> (text: String, binary: Bool) {
        guard secret else { return (raw, false) }
        guard let data = Data(base64Encoded: raw) else { return (raw, false) }
        if let text = String(data: data, encoding: .utf8) { return (text, false) }
        return ("Binary value, \(data.count) bytes", true)
    }

    private func entry(key: String, raw: String) -> some View {
        let decoded = decode(raw)
        let hidden = secret && !revealed.contains(key)
        let shown = hidden ? String(repeating: "•", count: min(24, max(8, decoded.text.count))) : String(decoded.text.prefix(Self.maxPreview))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(key).font(.system(size: 12, weight: .semibold, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer(minLength: 8)
                if secret {
                    Button(hidden ? "Reveal" : "Hide") {
                        if hidden { revealed.insert(key) } else { revealed.remove(key) }
                    }
                    .controlSize(.small)
                }
                Button("Copy") {
                    state.copy(decoded.binary ? raw : decoded.text, message: "Copied \(key)")
                }
                .controlSize(.small)
                .help(decoded.binary ? "Copies the base64 value" : "Copies the decoded value")
            }
            Text(shown.isEmpty ? "(empty)" : shown)
                .font(.hxMonoSmall)
                .foregroundStyle(hidden || shown.isEmpty ? .secondary : .primary)
                .textSelection(.enabled)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(theme.code, in: RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            if !hidden, decoded.text.count > Self.maxPreview {
                Text("Showing the first \(Self.maxPreview) characters. Copy to get the full value.").font(.hxCaption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Events and everything else

private struct DetailEventOverview: View {
    let object: KubeObject

    var body: some View {
        let event = EventInfo(object)
        Panel("\(event.type): \(event.reason)", symbol: event.isWarning ? "exclamationmark.triangle" : "info.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text(event.message).font(.hxBody).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                KeyValueList(pairs: [
                    ("Object", "\(event.involvedKind)/\(event.involvedName)"),
                    ("Source", event.source),
                    ("Count", "\(event.count)"),
                    ("Last seen", event.lastSeen == .distantPast ? "-" : "\(KubeDate.age(event.lastSeen)) ago"),
                ])
            }
        }
    }
}

private struct DetailGenericOverview: View {
    let object: KubeObject

    var body: some View {
        let spec = object.spec.object
        let keys = spec.keys.sorted()
        if !keys.isEmpty {
            Panel("Spec", symbol: "doc.plaintext") {
                KeyValueList(pairs: keys.prefix(30).map { ($0, Self.summarize(spec[$0])) })
            }
        }
        let status = object.status.object.filter { $0.key != "conditions" }
        if !status.isEmpty {
            Panel("Status", symbol: "waveform.path.ecg") {
                KeyValueList(pairs: status.keys.sorted().prefix(20).map { ($0, Self.summarize(status[$0])) })
            }
        }
    }

    private static func summarize(_ value: JSONValue?) -> String {
        switch value {
        case .string(let text)?: return text
        case .number?, .bool?: return value?.string ?? ""
        case .array(let items)?:
            if items.isEmpty { return "-" }
            return items.allSatisfy { $0.string != nil } ? items.compactMap(\.string).joined(separator: ", ") : "\(items.count) item\(items.count == 1 ? "" : "s")"
        case .object(let dict)?:
            if dict.isEmpty { return "-" }
            let scalars = dict.allSatisfy { $0.value.string != nil }
            if scalars, dict.count <= 4 { return dict.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.string ?? "")" }.joined(separator: ", ") }
            return "{ \(dict.keys.sorted().prefix(6).joined(separator: ", "))\(dict.count > 6 ? ", …" : "") }"
        default: return "-"
        }
    }
}

// MARK: - Metadata and conditions

private struct DetailMetadataPanel: View {
    let object: KubeObject
    @ViewState private var showAnnotations = false

    var body: some View {
        let annotations = object.annotations.filter { $0.key != "kubectl.kubernetes.io/last-applied-configuration" }
        Panel("Metadata", symbol: "info.circle") {
            VStack(alignment: .leading, spacing: 10) {
                KeyValueList(pairs: pairs)
                SectionLabel("Labels")
                LabelChips(labels: object.labels)
                Button {
                    showAnnotations.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showAnnotations ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).frame(width: 10)
                        SectionLabel("Annotations (\(annotations.count))")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showAnnotations {
                    if annotations.isEmpty {
                        Text("none").font(.hxBody).foregroundStyle(.tertiary)
                    } else {
                        KeyValueList(pairs: annotations.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }, mono: true)
                    }
                }
            }
        }
    }

    private var pairs: [(String, String)] {
        var pairs: [(String, String)] = [
            ("API version", object.apiVersion),
            ("UID", object.uid ?? "-"),
            ("Created", object.creationTimestamp.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "-"),
            ("Resource version", object.resourceVersion ?? "-"),
        ]
        if let generation = object.metadata["generation"]?.string {
            pairs.append(("Generation", generation))
        }
        if !object.ownerReferences.isEmpty {
            pairs.append(("Owners", object.ownerReferences.map { "\($0["kind"]?.string ?? "")/\($0["name"]?.string ?? "")" }.joined(separator: ", ")))
        }
        let finalizers = (object.metadata["finalizers"]?.array ?? []).compactMap(\.string)
        if !finalizers.isEmpty {
            pairs.append(("Finalizers", finalizers.joined(separator: ", ")))
        }
        if let deletion = object.deletionTimestamp {
            pairs.append(("Deleting since", "\(KubeDate.age(deletion)) ago"))
        }
        return pairs
    }
}

private struct DetailConditionsPanel: View {
    @Environment(\.theme) private var theme
    let conditions: [KubeObject.Condition]

    private static let negative: Set<String> = ["MemoryPressure", "DiskPressure", "PIDPressure", "NetworkUnavailable", "Failed", "ReplicaFailure", "Stalled", "Degraded"]

    var body: some View {
        Panel("Conditions", symbol: "checklist", padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(conditions.enumerated()), id: \.offset) { index, condition in
                    if index > 0 { Hairline() }
                    row(condition)
                }
            }
        }
    }

    private func row(_ condition: KubeObject.Condition) -> some View {
        let negative = Self.negative.contains(condition.type)
        let healthy = negative ? condition.status != "True" : condition.status == "True"
        return HStack(alignment: .top, spacing: 8) {
            StatusDot(tone: healthy ? .ok : .warning).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(condition.type).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(condition.status).font(.hxCaption).foregroundStyle(.secondary)
                    if let reason = condition.reason, !reason.isEmpty {
                        Text(reason).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let date = condition.lastTransition {
                        Text(KubeDate.age(date)).font(.hxCaption).foregroundStyle(.secondary)
                    }
                }
                if let message = condition.message, !message.isEmpty {
                    Text(message).font(.hxCaption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
