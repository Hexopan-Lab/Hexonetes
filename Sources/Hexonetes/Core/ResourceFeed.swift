import Foundation
import HexoKit
import SwiftUI

/// A live, shared cache of one resource kind (list + watch).
///
/// Watch events are buffered and applied in batches a few times per second, so a noisy cluster
/// costs one view update per batch instead of one per event. Feeds are shared through
/// ResourceStore and only run while someone holds a lease.
@Observable
final class ResourceFeed {
    enum Phase: Equatable {
        case idle, loading, live, polling, failed(String)
    }

    enum Change {
        /// The cache was replaced by a fresh list. first is true for the initial load.
        case reset([KubeObject], first: Bool)
        case events([WatchEvent])
    }

    let client: KubeClient
    let kind: ResourceKind
    let namespace: String?
    let labelSelector: String?
    let fieldSelector: String?

    /// Bumped once per applied batch. Observe this to react to data changes.
    private(set) var version = 0
    private(set) var phase: Phase = .idle
    private(set) var lastUpdated: Date?

    @ObservationIgnored private var storage: [String: KubeObject] = [:]
    @ObservationIgnored private var pending: [WatchEvent] = []
    @ObservationIgnored private var flushScheduled = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var idleStop: Task<Void, Never>?
    @ObservationIgnored private var subscribers: [UUID: (Change) -> Void] = [:]
    @ObservationIgnored private var leases = 0
    @ObservationIgnored private var loadedOnce = false
    @ObservationIgnored var pollInterval: TimeInterval = 10

    init(client: KubeClient, kind: ResourceKind, namespace: String?, labelSelector: String? = nil, fieldSelector: String? = nil) {
        self.client = client
        self.kind = kind
        self.namespace = namespace
        self.labelSelector = labelSelector
        self.fieldSelector = fieldSelector
    }

    /// Objects by id. Reading this from a view body tracks changes.
    var objects: [String: KubeObject] {
        _ = version
        return storage
    }

    var items: [KubeObject] { Array(objects.values) }
    var count: Int { objects.count }
    var isLoaded: Bool { _ = version; return loadedOnce }

    func object(id: String) -> KubeObject? { objects[id] }

    /// Unobserved read for code that runs outside view bodies.
    var snapshot: [String: KubeObject] { storage }

    @discardableResult
    func subscribe(_ handler: @escaping (Change) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    /// Keeps the feed running. Balance every retain with a release.
    func retain() {
        leases += 1
        idleStop?.cancel()
        idleStop = nil
        start()
    }

    func release() {
        leases = max(0, leases - 1)
        guard leases == 0, idleStop == nil else { return }
        // Stay warm briefly so flipping between pages does not relist.
        idleStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, let self, self.leases == 0 else { return }
            self.idleStop = nil
            self.stop()
        }
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.run()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        idleStop?.cancel()
        idleStop = nil
        pending.removeAll()
        phase = .idle
    }

    func refresh() {
        task?.cancel()
        task = nil
        pending.removeAll()
        start()
    }

    private func run() async {
        var backoff: UInt64 = 1
        if !loadedOnce { phase = .loading }
        while !Task.isCancelled {
            do {
                let list = try await client.list(kind, namespace: namespace, labelSelector: labelSelector, fieldSelector: fieldSelector)
                if Task.isCancelled { return }
                replace(list.items)
                backoff = 1
                if kind.isWatchable {
                    phase = .live
                    try await watch(from: list.resourceVersion)
                } else {
                    phase = .polling
                    try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                if let kubeError = error as? KubeError, kubeError.statusCode == 410 { continue }
                phase = .failed(error.localizedDescription)
                try? await Task.sleep(nanoseconds: min(backoff, 30) * 1_000_000_000)
                backoff *= 2
            }
        }
    }

    private func watch(from resourceVersion: String?) async throws {
        var version = resourceVersion
        while !Task.isCancelled {
            for try await event in client.watch(kind, namespace: namespace, resourceVersion: version, labelSelector: labelSelector, fieldSelector: fieldSelector) {
                if Task.isCancelled { return }
                if let next = event.object.resourceVersion { version = next }
                guard event.type != .bookmark, event.type != .error else { continue }
                pending.append(event)
                if !flushScheduled {
                    flushScheduled = true
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        self?.flush()
                    }
                }
            }
        }
        throw CancellationError()
    }

    private func flush() {
        flushScheduled = false
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        for event in batch {
            switch event.type {
            case .added, .modified:
                storage[event.object.id] = event.object
            case .deleted:
                storage.removeValue(forKey: event.object.id)
            case .bookmark, .error:
                break
            }
        }
        lastUpdated = Date()
        version &+= 1
        for handler in subscribers.values { handler(.events(batch)) }
    }

    private func replace(_ list: [KubeObject]) {
        pending.removeAll()
        storage = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let first = !loadedOnce
        loadedOnce = true
        lastUpdated = Date()
        version &+= 1
        for handler in subscribers.values { handler(.reset(list, first: first)) }
    }
}

/// Hands out shared feeds for one cluster connection.
final class ResourceStore {
    let client: KubeClient
    private var feeds: [String: ResourceFeed] = [:]

    init(client: KubeClient) {
        self.client = client
    }

    func feed(_ kind: ResourceKind, namespace: String?, labelSelector: String? = nil, fieldSelector: String? = nil) -> ResourceFeed {
        let scope = kind.namespaced ? namespace : nil
        let key = "\(kind.id)|\(scope ?? "*")|\(labelSelector ?? "")|\(fieldSelector ?? "")"
        if let existing = feeds[key] { return existing }
        let feed = ResourceFeed(client: client, kind: kind, namespace: scope, labelSelector: labelSelector?.isEmpty == true ? nil : labelSelector, fieldSelector: fieldSelector)
        feeds[key] = feed
        return feed
    }

    /// Feeds that have data right now, for search across whatever is already loaded.
    var loadedFeeds: [ResourceFeed] { feeds.values.filter { $0.snapshot.isEmpty == false } }

    func shutdown() {
        for feed in feeds.values { feed.stop() }
        feeds.removeAll()
    }
}

private struct FeedLeaseModifier: ViewModifier {
    let feeds: [ResourceFeed]
    @ViewState private var held: [ResourceFeed] = []

    func body(content: Content) -> some View {
        content
            .onAppear { swap() }
            .onDisappear {
                for feed in held { feed.release() }
                held = []
            }
            .onChange(of: feeds.map { ObjectIdentifier($0) }) { swap() }
    }

    private func swap() {
        for feed in feeds { feed.retain() }
        for feed in held { feed.release() }
        held = feeds
    }
}

extension View {
    /// Keeps these feeds live while the view is on screen.
    func keepsLive(_ feeds: ResourceFeed...) -> some View {
        modifier(FeedLeaseModifier(feeds: feeds))
    }

    func keepsLive(_ feeds: [ResourceFeed]) -> some View {
        modifier(FeedLeaseModifier(feeds: feeds))
    }
}
