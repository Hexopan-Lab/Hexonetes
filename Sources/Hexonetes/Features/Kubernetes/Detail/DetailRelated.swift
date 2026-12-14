import AppKit
import HexoKit
import SwiftUI

/// One object related to the inspected one.
nonisolated struct DetailRelatedRow: Identifiable, Sendable, Equatable {
    let id: String
    let relation: String
    let order: Int
    let kind: ResourceKind
    /// The feed id to reveal. nil when the reference points at something that does not exist.
    let objectID: String?
    let name: String
    let namespace: String?
    let status: String
    let tone: StatusTone
    let created: Date?

    init(relation: String, order: Int, kind: ResourceKind, object: KubeObject) {
        let status = DetailTraits.status(of: object)
        id = "\(order)|\(kind.id)|\(object.id)"
        self.relation = relation
        self.order = order
        self.kind = kind
        objectID = object.id
        name = object.name
        namespace = object.namespace
        self.status = status?.0 ?? ""
        tone = status?.1 ?? .neutral
        created = object.creationTimestamp
    }

    /// A reference whose target is not in the cluster (or not loaded yet).
    init(relation: String, order: Int, kind: ResourceKind, missing name: String, namespace: String?, loaded: Bool) {
        id = "\(order)|\(kind.id)|missing|\(name)"
        self.relation = relation
        self.order = order
        self.kind = kind
        objectID = nil
        self.name = name
        self.namespace = namespace
        status = loaded ? "Not found" : "Loading"
        tone = loaded ? .warning : .neutral
        created = nil
    }
}

/// Feed snapshots handed to the background derivation. nil means that feed has not loaded yet.
nonisolated struct DetailRelatedInputs: Sendable {
    var pods: [String: KubeObject]?
    var replicaSets: [String: KubeObject]?
    var jobs: [String: KubeObject]?
    var nodes: [String: KubeObject]?
    var services: [String: KubeObject]?
    var configMaps: [String: KubeObject]?
    var secrets: [String: KubeObject]?
    var claims: [String: KubeObject]?
    var serviceAccounts: [String: KubeObject]?
}

nonisolated enum DetailRelations {
    nonisolated struct PodReferences: Sendable {
        var configMaps: Set<String> = []
        var secrets: Set<String> = []
        var claims: Set<String> = []
        var serviceAccount = "default"
    }

    /// Everything a pod spec points at by name.
    static func references(of pod: KubeObject) -> PodReferences {
        var result = PodReferences()
        let spec = pod.spec
        result.serviceAccount = spec["serviceAccountName"]?.string ?? "default"
        for volume in spec["volumes"]?.array ?? [] {
            if let name = volume.path("configMap", "name")?.string { result.configMaps.insert(name) }
            if let name = volume.path("secret", "secretName")?.string { result.secrets.insert(name) }
            if let name = volume.path("persistentVolumeClaim", "claimName")?.string { result.claims.insert(name) }
            for source in volume.path("projected", "sources")?.array ?? [] {
                if let name = source.path("configMap", "name")?.string { result.configMaps.insert(name) }
                if let name = source.path("secret", "name")?.string { result.secrets.insert(name) }
            }
        }
        for secret in spec["imagePullSecrets"]?.array ?? [] {
            if let name = secret["name"]?.string { result.secrets.insert(name) }
        }
        let containers = (spec["initContainers"]?.array ?? []) + (spec["containers"]?.array ?? []) + (spec["ephemeralContainers"]?.array ?? [])
        for container in containers {
            for source in container["envFrom"]?.array ?? [] {
                if let name = source.path("configMapRef", "name")?.string { result.configMaps.insert(name) }
                if let name = source.path("secretRef", "name")?.string { result.secrets.insert(name) }
            }
            for variable in container["env"]?.array ?? [] {
                if let name = variable.path("valueFrom", "configMapKeyRef", "name")?.string { result.configMaps.insert(name) }
                if let name = variable.path("valueFrom", "secretKeyRef", "name")?.string { result.secrets.insert(name) }
            }
        }
        return result
    }

    static func derive(object: KubeObject, kind: ResourceKind, owners: [DetailRelatedRow], inputs: DetailRelatedInputs) -> [DetailRelatedRow] {
        var rows = owners
        let namespace = object.namespace

        func byName(_ objects: [String: KubeObject]?) -> [String: KubeObject] {
            var index: [String: KubeObject] = [:]
            for item in (objects ?? [:]).values where item.namespace == namespace { index[item.name] = item }
            return index
        }

        func named(_ names: Set<String>, in objects: [String: KubeObject]?, relation: String, order: Int, kind: ResourceKind) {
            guard !names.isEmpty else { return }
            let index = byName(objects)
            for name in names.sorted() {
                if let found = index[name] {
                    rows.append(DetailRelatedRow(relation: relation, order: order, kind: kind, object: found))
                } else {
                    rows.append(DetailRelatedRow(relation: relation, order: order, kind: kind, missing: name, namespace: namespace, loaded: objects != nil))
                }
            }
        }

        func add(_ objects: [KubeObject], relation: String, order: Int, kind: ResourceKind) {
            rows += objects.sorted { $0.name < $1.name }.map { DetailRelatedRow(relation: relation, order: order, kind: kind, object: $0) }
        }

        switch (kind.group, kind.plural) {
        case ("", "pods"):
            let nodeName = object.spec["nodeName"]?.string
            if let nodeName {
                if let node = inputs.nodes?.values.first(where: { $0.name == nodeName }) {
                    rows.append(DetailRelatedRow(relation: "Node", order: 2, kind: .node, object: node))
                } else {
                    rows.append(DetailRelatedRow(relation: "Node", order: 2, kind: .node, missing: nodeName, namespace: nil, loaded: inputs.nodes != nil))
                }
            }
            let labels = object.labels
            add((inputs.services ?? [:]).values.filter { $0.namespace == namespace && DetailSelectors.matches(labels, equality: $0.spec["selector"]?.object ?? [:]) }, relation: "Service", order: 3, kind: .service)
            let references = references(of: object)
            named(references.configMaps, in: inputs.configMaps, relation: "ConfigMap", order: 4, kind: .configMap)
            named(references.secrets, in: inputs.secrets, relation: "Secret", order: 5, kind: .secret)
            named(references.claims, in: inputs.claims, relation: "Claim", order: 6, kind: .persistentVolumeClaim)
            named([references.serviceAccount], in: inputs.serviceAccounts, relation: "Account", order: 7, kind: .serviceAccount)
        case ("apps", "deployments"):
            let sets = (inputs.replicaSets ?? [:]).values.filter { $0.namespace == namespace && DetailSelectors.isOwned($0, by: object.uid) }
            add(sets.filter { ($0.spec["replicas"]?.int ?? 0) > 0 || ($0.status["replicas"]?.int ?? 0) > 0 }, relation: "ReplicaSet", order: 2, kind: .replicaSet)
            let uids = Set(sets.compactMap(\.uid))
            add((inputs.pods ?? [:]).values.filter { pod in
                pod.namespace == namespace && pod.ownerReferences.contains { uids.contains($0["uid"]?.string ?? "") }
            }, relation: "Pod", order: 3, kind: .pod)
            add(sets.filter { ($0.spec["replicas"]?.int ?? 0) == 0 && ($0.status["replicas"]?.int ?? 0) == 0 }, relation: "Old revision", order: 4, kind: .replicaSet)
        case ("apps", "replicasets"), ("apps", "statefulsets"), ("apps", "daemonsets"), ("batch", "jobs"), ("", "replicationcontrollers"):
            add((inputs.pods ?? [:]).values.filter { $0.namespace == namespace && DetailSelectors.isOwned($0, by: object.uid) }, relation: "Pod", order: 2, kind: .pod)
        case ("batch", "cronjobs"):
            add((inputs.jobs ?? [:]).values.filter { $0.namespace == namespace && DetailSelectors.isOwned($0, by: object.uid) }, relation: "Job", order: 2, kind: .job)
        case ("", "services"):
            add(DetailSelectors.pods(selectedBy: object, in: inputs.pods ?? [:]), relation: "Selected pod", order: 2, kind: .pod)
        case ("", "nodes"):
            let name = object.name
            add((inputs.pods ?? [:]).values.filter { $0.spec["nodeName"]?.string == name }, relation: "Pod", order: 2, kind: .pod)
        case ("", "configmaps"), ("", "secrets"), ("", "persistentvolumeclaims"), ("", "serviceaccounts"):
            let name = object.name
            let plural = kind.plural
            add((inputs.pods ?? [:]).values.filter { pod in
                guard pod.namespace == namespace else { return false }
                let references = references(of: pod)
                switch plural {
                case "configmaps": return references.configMaps.contains(name)
                case "secrets": return references.secrets.contains(name)
                case "persistentvolumeclaims": return references.claims.contains(name)
                default: return references.serviceAccount == name
                }
            }, relation: "Used by pod", order: 2, kind: .pod)
        default:
            break
        }
        return rows
    }
}

/// Works out which feeds a kind needs, walks owner references, and derives rows off the main actor.
@Observable
final class DetailRelatedModel {
    let session: ClusterSession
    let kind: ResourceKind
    private(set) var rows: [DetailRelatedRow] = []
    private(set) var revision = 0
    private(set) var computed = false
    /// Every feed the rows depend on. The view keeps these live.
    private(set) var feeds: [ResourceFeed] = []
    @ObservationIgnored private var generation = 0

    init(session: ClusterSession, kind: ResourceKind) {
        self.session = session
        self.kind = kind
    }

    private var needs: [ResourceKind] {
        switch (kind.group, kind.plural) {
        case ("", "pods"): [.node, .service, .configMap, .secret, .persistentVolumeClaim, .serviceAccount]
        case ("apps", "deployments"): [.replicaSet, .pod]
        case ("apps", "replicasets"), ("apps", "statefulsets"), ("apps", "daemonsets"), ("batch", "jobs"), ("", "replicationcontrollers"): [.pod]
        case ("batch", "cronjobs"): [.job]
        case ("", "services"), ("", "configmaps"), ("", "secrets"), ("", "persistentvolumeclaims"), ("", "serviceaccounts"): [.pod]
        case ("", "nodes"): [.pod]
        default: []
        }
    }

    private func feed(for needed: ResourceKind) -> ResourceFeed {
        // A node's pods live in every namespace; everything else sits beside the object.
        kind == .node ? session.clusterFeed(needed) : session.feed(needed)
    }

    func recompute(for object: KubeObject) {
        var used: [ResourceFeed] = needs.map { feed(for: $0) }

        // Walk owner references upward. These are dictionary lookups, so they stay on the main actor.
        var owners: [DetailRelatedRow] = []
        var seen = Set<String>()
        var depth = 0
        var frontier = object.ownerReferences
        while depth < 5, !frontier.isEmpty {
            var next: [JSONValue] = []
            for reference in frontier {
                let name = reference["name"]?.string ?? ""
                let uid = reference["uid"]?.string ?? ""
                guard seen.insert(uid.isEmpty ? name : uid).inserted else { continue }
                guard let ownerKind = session.resolveKind(apiVersion: reference["apiVersion"]?.string ?? "", kind: reference["kind"]?.string ?? "") else { continue }
                let ownerFeed = session.feed(ownerKind)
                if !used.contains(where: { $0 === ownerFeed }) { used.append(ownerFeed) }
                let relation = depth == 0 ? "Owner" : "Top owner"
                if let owner = ownerFeed.snapshot[uid] ?? ownerFeed.snapshot.values.first(where: { $0.name == name && (!ownerKind.namespaced || $0.namespace == object.namespace) }) {
                    owners.append(DetailRelatedRow(relation: relation, order: depth == 0 ? 0 : 1, kind: ownerKind, object: owner))
                    next += owner.ownerReferences
                } else {
                    owners.append(DetailRelatedRow(relation: relation, order: depth == 0 ? 0 : 1, kind: ownerKind, missing: name, namespace: ownerKind.namespaced ? object.namespace : nil, loaded: ownerFeed.isLoaded))
                }
            }
            frontier = next
            depth += 1
        }

        if used.count != feeds.count || !zip(used, feeds).allSatisfy({ $0 === $1 }) { feeds = used }

        func snapshot(_ needed: ResourceKind) -> [String: KubeObject]? {
            guard needs.contains(needed) else { return nil }
            let feed = feed(for: needed)
            return feed.isLoaded ? feed.snapshot : nil
        }
        let inputs = DetailRelatedInputs(
            pods: snapshot(.pod), replicaSets: snapshot(.replicaSet), jobs: snapshot(.job), nodes: snapshot(.node), services: snapshot(.service),
            configMaps: snapshot(.configMap), secrets: snapshot(.secret), claims: snapshot(.persistentVolumeClaim), serviceAccounts: snapshot(.serviceAccount)
        )
        generation += 1
        let token = generation
        let kind = kind
        Task.detached(priority: .userInitiated) { [weak self] in
            let derived = DetailRelations.derive(object: object, kind: kind, owners: owners, inputs: inputs)
            await MainActor.run {
                guard let self, self.generation == token else { return }
                if self.rows != derived {
                    self.rows = derived
                    self.revision &+= 1
                }
                self.computed = true
            }
        }
    }

    var isLoading: Bool { !computed || feeds.contains { !$0.isLoaded } }
}

/// Owners, children and references of the inspected object. Clicking a row jumps to it.
struct DetailRelatedTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @ViewState private var model: DetailRelatedModel
    @ViewState private var selection: Set<String> = []

    init(session: ClusterSession, kind: ResourceKind, object: KubeObject) {
        self.session = session
        self.kind = kind
        self.object = object
        _model = ViewState(initialValue: DetailRelatedModel(session: session, kind: kind))
    }

    var body: some View {
        let versions = model.feeds.map(\.version)
        VStack(spacing: 0) {
            if model.rows.isEmpty {
                if model.isLoading {
                    LoadingView(text: "Finding related objects…")
                } else {
                    EmptyState(symbol: "point.3.connected.trianglepath.dotted", title: "Nothing related", message: "This \(object.kind.lowercased()) has no owners, and nothing in \(object.namespace ?? "the cluster") refers to it.")
                }
            } else {
                DataTable(
                    rows: model.rows,
                    revision: model.revision,
                    columns: Self.columns,
                    selection: $selection,
                    autosaveName: "detail.related",
                    allowsMultipleSelection: false,
                    onOpen: { open($0) },
                    menu: { rows in
                        guard let row = rows.first else { return [] }
                        return [
                            .item("Open \(row.kind.kind)", symbol: "arrow.right.circle", disabled: row.objectID == nil) { open(row) },
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(row.name) },
                        ]
                    }
                )
                .background(theme.surface)
                Hairline()
                HStack(spacing: 8) {
                    Text(summary).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    if model.isLoading { ProgressView().controlSize(.mini) }
                    Text("Click a row to open it").font(.hxCaption).foregroundStyle(.tertiary).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 26)
            }
        }
        .keepsLive(model.feeds)
        .onAppear { model.recompute(for: object) }
        .onChange(of: versions) { model.recompute(for: object) }
        .onChange(of: object.resourceVersion) { model.recompute(for: object) }
        .onChange(of: selection) {
            guard let id = selection.first, let row = model.rows.first(where: { $0.id == id }) else { return }
            open(row)
        }
    }

    private var summary: String {
        let missing = model.rows.filter { $0.objectID == nil && $0.status == "Not found" }.count
        return "\(model.rows.count) related object\(model.rows.count == 1 ? "" : "s")" + (missing > 0 ? " · \(missing) missing" : "")
    }

    private static let columns: [TableColumn<DetailRelatedRow>] = [
        TableColumn("Relation", width: 84, compare: { ($0.order, $0.name) < ($1.order, $1.name) }) { .secondary($0.relation) },
        TableColumn("Name", width: 208, minWidth: 100, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { row in
            .symbol(row.kind.symbol, row.name, row.objectID == nil && row.status == "Not found" ? .warning : nil)
        },
        TableColumn("Status", width: 124, compare: { $0.status < $1.status }) { row in
            row.status.isEmpty ? .secondary("-") : .status(row.status, row.tone)
        },
        TableColumn("Age", width: 52, compare: { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }) { row in
            .secondary(row.created.map(KubeDate.age) ?? "-")
        },
    ]

    private func open(_ row: DetailRelatedRow) {
        guard let objectID = row.objectID else {
            state.show("\(row.kind.kind) \(row.name) does not exist in \(row.namespace ?? "the cluster").", tone: .warning)
            selection = []
            return
        }
        // The target list only shows the current namespace filter, so widen it when the object lives elsewhere.
        if row.kind.namespaced, let filter = session.namespace, let namespace = row.namespace, namespace != filter {
            session.namespace = nil
            state.show("Showing all namespaces to open \(row.name)", tone: .info)
        }
        state.reveal(kind: row.kind, objectID: objectID)
    }
}
