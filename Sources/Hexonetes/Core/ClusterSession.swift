import Foundation
import HexoKit

/// One connected cluster: its client, shared resource feeds, metrics and alerts.
@Observable
final class ClusterSession: Identifiable {
    enum ConnectionState: Equatable {
        case connecting
        case connected(String)
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }
    }

    let profile: ClusterProfile
    let client: KubeClient
    let cli: KubeCLI
    let store: ResourceStore
    let metrics: MetricsSampler
    let alerts: AlertMonitor

    var id: String { profile.id }
    private(set) var state: ConnectionState = .connecting
    private(set) var discovery: DiscoveryResult?
    private(set) var namespaces: [String] = []
    /// The namespace filter. nil means all namespaces.
    var namespace: String?
    private(set) var canListNamespaces = true
    /// Set once the session is discarded, so a connect still in flight cannot bring it back.
    @ObservationIgnored private var isShutDown = false

    init(profile: ClusterProfile) {
        self.profile = profile
        client = KubeClient(profile: profile)
        cli = KubeCLI(profile: profile)
        store = ResourceStore(client: client)
        metrics = MetricsSampler(client: client, store: store)
        alerts = AlertMonitor(store: store, clusterName: profile.displayName)
        namespace = profile.preferences.defaultNamespace ?? profile.context.namespace
    }

    var serverVersion: String? {
        if case .connected(let version) = state { return version }
        return nil
    }

    /// The shared feed for a kind, scoped to the current namespace filter.
    func feed(_ kind: ResourceKind) -> ResourceFeed {
        store.feed(kind, namespace: namespace)
    }

    /// The shared feed for a kind across every namespace.
    func clusterFeed(_ kind: ResourceKind) -> ResourceFeed {
        store.feed(kind, namespace: nil)
    }

    func connect() async {
        state = .connecting
        do {
            let version = try await client.version()
            guard !isShutDown else { return }
            state = .connected(version.gitVersion)
            async let discovered = try? client.discover()
            await loadNamespaces()
            discovery = await discovered
            activate()
        } catch {
            guard !isShutDown else { return }
            state = .failed(error.localizedDescription)
        }
    }

    func reconnect() async {
        deactivate()
        await client.resetCredentials()
        await connect()
    }

    /// Starts background sampling. Called when this session becomes the selected one.
    func activate() {
        guard !isShutDown, state.isConnected else { return }
        metrics.start()
        alerts.start()
    }

    func deactivate() {
        metrics.stop()
        alerts.stop()
    }

    func loadNamespaces() async {
        do {
            namespaces = try await client.list(.namespace).items.map(\.name).sorted()
            canListNamespaces = true
            if let current = namespace, !namespaces.contains(current) { namespace = nil }
        } catch {
            canListNamespaces = false
            namespaces = [profile.context.namespace ?? "default"]
            if namespace == nil { namespace = profile.context.namespace ?? "default" }
        }
    }

    func resolveKind(apiVersion: String, kind: String) -> ResourceKind? {
        if let found = discovery?.kind(forAPIVersion: apiVersion, kind: kind) { return found }
        return ResourceCategory.builtIn.flatMap(\.kinds).first { $0.apiVersion == apiVersion && $0.kind == kind }
            ?? ResourceCategory.builtIn.flatMap(\.kinds).first { $0.kind == kind }
    }

    func shutdown() {
        isShutDown = true
        deactivate()
        store.shutdown()
        client.invalidate()
    }
}

/// Samples cluster usage from metrics-server. Node and pod inventory comes from the shared feeds.
@Observable
final class MetricsSampler {
    struct Sample: Identifiable {
        let id = UUID()
        let date: Date
        let cpuUsed: Double
        let cpuCapacity: Double
        let memoryUsed: Double
        let memoryCapacity: Double
        let podCount: Int
    }

    struct PodUsage: Identifiable {
        var id: String { "\(namespace)/\(name)" }
        let namespace: String
        let name: String
        let cpu: Double
        let memory: Double
    }

    struct NodeUsage: Identifiable {
        var id: String { name }
        let name: String
        let cpu: Double
        let memory: Double
        let cpuCapacity: Double
        let memoryCapacity: Double
        let gpus: Int
        let ready: Bool
    }

    let client: KubeClient
    private let nodeFeed: ResourceFeed
    private let podFeed: ResourceFeed
    private(set) var samples: [Sample] = []
    private(set) var topPods: [PodUsage] = []
    private(set) var nodes: [NodeUsage] = []
    /// nil until the first attempt; false when metrics-server is missing.
    private(set) var available: Bool?
    private(set) var lastError: String?
    var interval: TimeInterval = 15
    @ObservationIgnored private var task: Task<Void, Never>?

    init(client: KubeClient, store: ResourceStore) {
        self.client = client
        nodeFeed = store.feed(.node, namespace: nil)
        podFeed = store.feed(.pod, namespace: nil)
        let stored = UserDefaults.standard.double(forKey: "metricsInterval")
        if stored >= 5 { interval = stored }
    }

    func start() {
        guard task == nil else { return }
        nodeFeed.retain()
        podFeed.retain()
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            while !Task.isCancelled {
                await self?.sample()
                let delay = self?.interval ?? 15
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    func stop() {
        guard task != nil else { return }
        task?.cancel()
        task = nil
        nodeFeed.release()
        podFeed.release()
    }

    func sample() async {
        var nodeMetrics: [String: (Double, Double)] = [:]
        var pods: [PodUsage] = []
        do {
            async let nodeRequest = client.list(.nodeMetrics)
            async let podRequest = client.list(.podMetrics)
            for item in try await nodeRequest.items {
                nodeMetrics[item.name] = (Quantity.cores(item.raw.path("usage", "cpu")) ?? 0, Quantity.bytes(item.raw.path("usage", "memory")) ?? 0)
            }
            pods = try await podRequest.items.map { item in
                let containers = item.raw["containers"]?.array ?? []
                return PodUsage(
                    namespace: item.namespace ?? "",
                    name: item.name,
                    cpu: containers.reduce(0) { $0 + (Quantity.cores($1.path("usage", "cpu")) ?? 0) },
                    memory: containers.reduce(0) { $0 + (Quantity.bytes($1.path("usage", "memory")) ?? 0) }
                )
            }
            available = true
            lastError = nil
        } catch {
            available = false
            lastError = error.localizedDescription
        }
        if Task.isCancelled { return }
        nodes = nodeFeed.snapshot.values.map { node in
            let info = NodeInfo(node)
            let usage = nodeMetrics[node.name]
            return NodeUsage(name: node.name, cpu: usage?.0 ?? 0, memory: usage?.1 ?? 0, cpuCapacity: info.cpuAllocatable, memoryCapacity: info.memoryAllocatable, gpus: info.gpuAllocatable, ready: info.isReady)
        }.sorted { $0.name < $1.name }
        topPods = pods
        let running = podFeed.snapshot.values.reduce(0) { $0 + ($1.status["phase"]?.string == "Running" ? 1 : 0) }
        samples.append(Sample(
            date: Date(),
            cpuUsed: nodes.reduce(0) { $0 + $1.cpu },
            cpuCapacity: nodes.reduce(0) { $0 + $1.cpuCapacity },
            memoryUsed: nodes.reduce(0) { $0 + $1.memory },
            memoryCapacity: nodes.reduce(0) { $0 + $1.memoryCapacity },
            podCount: running
        ))
        if samples.count > 480 { samples.removeFirst(samples.count - 480) }
    }
}

/// Turns pod and node changes into alerts (CrashLoopBackOff, OOMKilled, NotReady, ...).
@Observable
final class AlertMonitor {
    struct Alert: Identifiable {
        let id = UUID()
        let date = Date()
        let severity: StatusTone
        let title: String
        let detail: String
        let namespace: String?
        let objectName: String
        let kind: String
    }

    let clusterName: String
    private let podFeed: ResourceFeed
    private let nodeFeed: ResourceFeed
    private(set) var alerts: [Alert] = []
    @ObservationIgnored private var subscriptions: [(ResourceFeed, UUID)] = []
    @ObservationIgnored private var seen = Set<String>()
    @ObservationIgnored private var nodeReady: [String: Bool] = [:]
    @ObservationIgnored private var seededPods = false
    @ObservationIgnored private var seededNodes = false

    init(store: ResourceStore, clusterName: String) {
        self.clusterName = clusterName
        podFeed = store.feed(.pod, namespace: nil)
        nodeFeed = store.feed(.node, namespace: nil)
    }

    func start() {
        guard subscriptions.isEmpty else { return }
        // The lists may have loaded before anyone subscribed (another page started the feeds). Take
        // what is there as the baseline, or every existing problem would be announced as new.
        if !seededPods, podFeed.isLoaded {
            for pod in podFeed.snapshot.values { for issue in issues(for: pod) { seen.insert(issue.key) } }
            seededPods = true
        }
        if !seededNodes, nodeFeed.isLoaded {
            for node in nodeFeed.snapshot.values { nodeReady[node.name] = NodeInfo(node).isReady }
            seededNodes = true
        }
        let podID = podFeed.subscribe { [weak self] change in
            guard let self else { return }
            switch change {
            case .reset(let pods, let first):
                // What is already broken when we connect is not news; the Insights page lists it.
                let baseline = first || !self.seededPods
                self.seededPods = true
                for pod in pods {
                    if baseline { for issue in self.issues(for: pod) { self.seen.insert(issue.key) } } else { self.inspect(pod: pod) }
                }
            case .events(let events):
                for event in events where event.type != .deleted { self.inspect(pod: event.object) }
            }
        }
        let nodeID = nodeFeed.subscribe { [weak self] change in
            guard let self else { return }
            switch change {
            case .reset(let nodes, let first):
                let baseline = first || !self.seededNodes
                self.seededNodes = true
                for node in nodes {
                    if baseline { self.nodeReady[node.name] = NodeInfo(node).isReady } else { self.inspect(node: node, deleted: false) }
                }
            case .events(let events):
                for event in events { self.inspect(node: event.object, deleted: event.type == .deleted) }
            }
        }
        subscriptions = [(podFeed, podID), (nodeFeed, nodeID)]
        podFeed.retain()
        nodeFeed.retain()
    }

    func stop() {
        guard !subscriptions.isEmpty else { return }
        for (feed, id) in subscriptions {
            feed.unsubscribe(id)
            feed.release()
        }
        subscriptions = []
    }

    func clear() {
        alerts.removeAll()
    }

    private struct Issue {
        let key: String
        let title: String
        let detail: String
        let severity: StatusTone
    }

    private func issues(for pod: KubeObject) -> [Issue] {
        var issues: [Issue] = []
        let info = PodInfo(pod)
        let namespace = pod.namespace ?? ""
        for status in info.containerStatuses + info.initContainerStatuses {
            let container = status["name"]?.string ?? ""
            let restarts = status["restartCount"]?.int ?? 0
            if let reason = status.path("state", "waiting", "reason")?.string,
               ["CrashLoopBackOff", "ImagePullBackOff", "ErrImagePull", "CreateContainerConfigError", "InvalidImageName"].contains(reason) {
                let message = status.path("state", "waiting", "message")?.string ?? "restarts: \(restarts)"
                issues.append(Issue(key: "\(pod.id)|\(container)|\(reason)|\(restarts)", title: "\(reason): \(pod.name)", detail: "Container \(container) in \(namespace): \(message)", severity: .error))
            }
            if status.path("lastState", "terminated", "reason")?.string == "OOMKilled" {
                issues.append(Issue(key: "\(pod.id)|\(container)|OOM|\(restarts)", title: "OOMKilled: \(pod.name)", detail: "Container \(container) in \(namespace) exceeded its memory limit (restart #\(restarts))", severity: .error))
            }
        }
        if info.phase == "Failed" {
            let evicted = pod.status["reason"]?.string == "Evicted"
            issues.append(Issue(key: "\(pod.id)|failed", title: "\(evicted ? "Pod evicted" : "Pod failed"): \(pod.name)", detail: pod.status["message"]?.string ?? info.displayStatus, severity: .warning))
        }
        return issues
    }

    private func inspect(pod: KubeObject) {
        for issue in issues(for: pod) where !seen.contains(issue.key) {
            seen.insert(issue.key)
            raise(Alert(severity: issue.severity, title: issue.title, detail: issue.detail, namespace: pod.namespace, objectName: pod.name, kind: "Pod"))
        }
    }

    private func inspect(node: KubeObject, deleted: Bool) {
        if deleted {
            nodeReady.removeValue(forKey: node.name)
            raise(Alert(severity: .warning, title: "Node removed: \(node.name)", detail: "The node left the cluster.", namespace: nil, objectName: node.name, kind: "Node"))
            return
        }
        let ready = NodeInfo(node).isReady
        let previous = nodeReady[node.name]
        nodeReady[node.name] = ready
        if previous == nil {
            raise(Alert(severity: .info, title: "Node joined: \(node.name)", detail: ready ? "Ready" : "Not ready yet", namespace: nil, objectName: node.name, kind: "Node"))
        } else if previous == true, !ready {
            raise(Alert(severity: .error, title: "Node NotReady: \(node.name)", detail: node.condition("Ready")?.message ?? "The kubelet stopped reporting.", namespace: nil, objectName: node.name, kind: "Node"))
        } else if previous == false, ready {
            raise(Alert(severity: .ok, title: "Node recovered: \(node.name)", detail: "Ready again", namespace: nil, objectName: node.name, kind: "Node"))
        }
    }

    private func raise(_ alert: Alert) {
        alerts.insert(alert, at: 0)
        if alerts.count > 300 { alerts.removeLast(alerts.count - 300) }
        if alert.severity == .error || alert.severity == .warning {
            NotificationManager.shared.post(title: alert.title, body: "\(clusterName): \(alert.detail)", category: .clusterAlert)
        }
    }
}
