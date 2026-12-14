import Foundation
import HexoKit
import SwiftUI

/// Effective resource figures of one pod or container.
nonisolated struct ObsPodResources: Sendable {
    var cpuRequest = 0.0
    var cpuLimit = 0.0
    var memoryRequest = 0.0
    var memoryLimit = 0.0
    var gpus = 0
    var gpuResource: String?
}

/// The controller a pod belongs to (a Deployment for ReplicaSet-owned pods).
nonisolated struct ObsWorkloadRef: Sendable, Hashable {
    let namespace: String
    let kind: String
    let name: String
}

/// One pod's live usage from metrics-server, copied out of MetricsSampler so it can cross actors.
nonisolated struct ObsPodUsage: Identifiable, Sendable {
    var id: String { namespace + "/" + name }
    let namespace: String
    let name: String
    let cpu: Double
    let memory: Double
}

nonisolated enum ObsKube {
    static let systemNamespaces: Set<String> = ["kube-system", "kube-public", "kube-node-lease"]

    static func containerResources(_ container: JSONValue) -> ObsPodResources {
        let requests = container.path("resources", "requests")?.object ?? [:]
        let limits = container.path("resources", "limits")?.object ?? [:]
        var result = ObsPodResources()
        result.cpuLimit = Quantity.cores(limits["cpu"]) ?? 0
        result.memoryLimit = Quantity.bytes(limits["memory"]) ?? 0
        // Kubernetes defaults a missing request to the limit.
        result.cpuRequest = Quantity.cores(requests["cpu"]) ?? result.cpuLimit
        result.memoryRequest = Quantity.bytes(requests["memory"]) ?? result.memoryLimit
        for (key, value) in limits where key.hasSuffix("/gpu") {
            result.gpus += Int(Quantity.parse(value.string) ?? 0)
            result.gpuResource = key
        }
        if result.gpus == 0 {
            for (key, value) in requests where key.hasSuffix("/gpu") {
                result.gpus += Int(Quantity.parse(value.string) ?? 0)
                result.gpuResource = key
            }
        }
        return result
    }

    /// What the scheduler reserves for a pod: the sum of its containers, or the largest init container if that is bigger.
    static func resources(of pod: KubeObject) -> ObsPodResources {
        var total = ObsPodResources()
        for container in pod.spec["containers"]?.array ?? [] {
            let part = containerResources(container)
            total.cpuRequest += part.cpuRequest
            total.cpuLimit += part.cpuLimit
            total.memoryRequest += part.memoryRequest
            total.memoryLimit += part.memoryLimit
            total.gpus += part.gpus
            if let name = part.gpuResource { total.gpuResource = name }
        }
        for container in pod.spec["initContainers"]?.array ?? [] {
            let part = containerResources(container)
            total.cpuRequest = max(total.cpuRequest, part.cpuRequest)
            total.cpuLimit = max(total.cpuLimit, part.cpuLimit)
            total.memoryRequest = max(total.memoryRequest, part.memoryRequest)
            total.memoryLimit = max(total.memoryLimit, part.memoryLimit)
            if part.gpus > total.gpus {
                total.gpus = part.gpus
                total.gpuResource = part.gpuResource
            }
        }
        return total
    }

    static func workload(of pod: KubeObject) -> ObsWorkloadRef {
        let namespace = pod.namespace ?? ""
        let owners = pod.ownerReferences
        let owner = owners.first { $0["controller"]?.bool == true } ?? owners.first
        let hash = pod.metadata.path("labels", "pod-template-hash")?.string
        guard let owner, let ownerName = owner["name"]?.string else {
            if let hash, let range = pod.name.range(of: "-" + hash, options: .backwards) {
                return ObsWorkloadRef(namespace: namespace, kind: "Deployment", name: String(pod.name[..<range.lowerBound]))
            }
            return ObsWorkloadRef(namespace: namespace, kind: "Pod", name: pod.name)
        }
        let kind = owner["kind"]?.string ?? "Pod"
        if kind == "ReplicaSet", let hash, ownerName.hasSuffix("-" + hash) {
            return ObsWorkloadRef(namespace: namespace, kind: "Deployment", name: String(ownerName.dropLast(hash.count + 1)))
        }
        return ObsWorkloadRef(namespace: namespace, kind: kind, name: ownerName)
    }

    static func gpuAllocatable(_ node: KubeObject) -> Int {
        var total = 0
        for (key, value) in node.status["allocatable"]?.object ?? [:] where key.hasSuffix("/gpu") {
            total += Int(Quantity.parse(value.string) ?? 0)
        }
        return total
    }

    static func resourceKind(forWorkloadKind kind: String) -> ResourceKind? {
        switch kind {
        case "Deployment": .deployment
        case "StatefulSet": .statefulSet
        case "DaemonSet": .daemonSet
        case "ReplicaSet": .replicaSet
        case "Job": .job
        case "Pod": .pod
        default: nil
        }
    }
}

nonisolated enum ObsFormat {
    static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "-" }
        return "\(Int((fraction * 100).rounded()))%"
    }

    static func ratio(_ value: Double) -> String {
        guard value.isFinite else { return "-" }
        return String(format: "%.2f×", value)
    }

    static func fraction(_ part: Double, of whole: Double) -> Double {
        whole > 0 ? part / whole : 0
    }
}

/// Click-through helpers shared by the observability pages.
enum ObsNavigation {
    static func reveal(_ kind: ResourceKind, objectID: String, namespace: String?, session: ClusterSession, state: AppState) {
        // The resource list is scoped to the namespace filter, so widen it when the target lives elsewhere.
        if kind.namespaced, let current = session.namespace, let namespace, current != namespace {
            session.namespace = namespace
        }
        state.reveal(kind: kind, objectID: objectID)
    }

    static func revealPod(namespace: String?, name: String, session: ClusterSession, state: AppState) {
        guard let pod = session.clusterFeed(.pod).snapshot.values.first(where: { $0.name == name && ($0.namespace ?? "") == (namespace ?? "") }) else {
            state.show("Pod \(name) no longer exists.", tone: .warning)
            return
        }
        reveal(.pod, objectID: pod.id, namespace: pod.namespace, session: session, state: state)
    }

    static func revealNode(name: String, session: ClusterSession, state: AppState) {
        guard let node = session.clusterFeed(.node).snapshot.values.first(where: { $0.name == name }) else {
            state.show("Node \(name) is no longer part of the cluster.", tone: .warning)
            return
        }
        reveal(.node, objectID: node.id, namespace: nil, session: session, state: state)
    }

    /// Opens the workload itself when its list is loaded, otherwise one of its pods.
    static func revealWorkload(_ ref: ObsWorkloadRef, fallbackPodID: String, session: ClusterSession, state: AppState) {
        if let kind = ObsKube.resourceKind(forWorkloadKind: ref.kind), kind != .pod,
           let object = session.clusterFeed(kind).snapshot.values.first(where: { $0.name == ref.name && ($0.namespace ?? "") == ref.namespace }) {
            reveal(kind, objectID: object.id, namespace: ref.namespace, session: session, state: state)
        } else {
            reveal(.pod, objectID: fallbackPodID, namespace: ref.namespace, session: session, state: state)
        }
    }
}

/// A coloured swatch with a label, used as a chart legend.
struct ObsLegend: View {
    let items: [(String, Color)]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1).fill(item.1).frame(width: 9, height: 3)
                    Text(item.0).font(.hxCaption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
