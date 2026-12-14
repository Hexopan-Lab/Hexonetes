import Foundation
import HexoKit
import SwiftUI

/// Facts about kinds that decide which tabs and actions the inspector offers.
nonisolated enum DetailTraits {
    static func ownsPods(_ kind: ResourceKind) -> Bool {
        (kind.group == "apps" && ["deployments", "statefulsets", "daemonsets", "replicasets"].contains(kind.plural)) || (kind.group == "batch" && kind.plural == "jobs")
    }

    static func isScalable(_ kind: ResourceKind) -> Bool {
        kind.group == "apps" && ["deployments", "statefulsets", "replicasets"].contains(kind.plural)
    }

    static func isRestartable(_ kind: ResourceKind) -> Bool {
        kind.group == "apps" && ["deployments", "statefulsets", "daemonsets"].contains(kind.plural)
    }

    static func isForwardable(_ object: KubeObject) -> Bool {
        ["Pod", "Service", "Deployment", "StatefulSet", "ReplicaSet"].contains(object.kind)
    }

    /// A one-line health summary for kinds that have one.
    static func status(of object: KubeObject) -> (String, StatusTone)? {
        if object.deletionTimestamp != nil { return ("Terminating", .warning) }
        switch object.kind {
        case "Pod":
            let info = PodInfo(object)
            return (info.displayStatus, info.tone)
        case "Deployment", "StatefulSet", "ReplicaSet", "DaemonSet", "ReplicationController":
            let info = WorkloadInfo(object)
            if object.spec["paused"]?.bool == true { return ("Paused · \(info.ready)/\(info.desired)", .warning) }
            return ("\(info.ready)/\(info.desired) ready", info.tone)
        case "Node":
            let info = NodeInfo(object)
            return (info.status, info.tone)
        case "Job":
            if (object.status["failed"]?.int ?? 0) > 0, object.condition("Failed")?.status == "True" { return ("Failed", .error) }
            if object.condition("Complete")?.status == "True" || ((object.status["succeeded"]?.int ?? 0) > 0 && (object.status["active"]?.int ?? 0) == 0) { return ("Complete", .info) }
            if (object.status["active"]?.int ?? 0) > 0 { return ("Running", .ok) }
            return ("Pending", .warning)
        case "CronJob":
            return object.spec["suspend"]?.bool == true ? ("Suspended", .warning) : ("Scheduled", .ok)
        case "PersistentVolumeClaim", "PersistentVolume", "Namespace":
            guard let phase = object.status["phase"]?.string else { return nil }
            let healthy = ["Bound", "Active", "Available"].contains(phase)
            return (phase, healthy ? .ok : (phase == "Released" ? .info : .warning))
        case "Event":
            let info = EventInfo(object)
            return (info.type, info.isWarning ? .warning : .info)
        default:
            return nil
        }
    }
}

/// Label selector matching, done locally against objects that a shared feed already holds.
nonisolated enum DetailSelectors {
    /// Evaluates a LabelSelector (matchLabels and matchExpressions). An empty selector matches nothing here.
    static func matches(_ labels: [String: String], selector: JSONValue?) -> Bool {
        guard let selector else { return false }
        let wanted = selector["matchLabels"]?.object ?? [:]
        let expressions = selector["matchExpressions"]?.array ?? []
        if wanted.isEmpty, expressions.isEmpty { return false }
        for (key, value) in wanted where labels[key] != value.string { return false }
        for expression in expressions {
            let key = expression["key"]?.string ?? ""
            let values = (expression["values"]?.array ?? []).compactMap(\.string)
            switch expression["operator"]?.string ?? "" {
            case "In": if let value = labels[key], values.contains(value) { continue } else { return false }
            case "NotIn": if let value = labels[key], values.contains(value) { return false }
            case "Exists": if labels[key] == nil { return false }
            case "DoesNotExist": if labels[key] != nil { return false }
            default: return false
            }
        }
        return true
    }

    /// Evaluates a plain key/value selector, as used by Services.
    static func matches(_ labels: [String: String], equality: [String: JSONValue]) -> Bool {
        guard !equality.isEmpty else { return false }
        for (key, value) in equality where labels[key] != value.string { return false }
        return true
    }

    static func isOwned(_ object: KubeObject, by uid: String?) -> Bool {
        guard let uid else { return false }
        return object.ownerReferences.contains { $0["uid"]?.string == uid }
    }

    /// Pods that belong to a workload: by its selector when it has one, otherwise by ownership.
    static func pods(of workload: KubeObject, in pods: [String: KubeObject]) -> [KubeObject] {
        let namespace = workload.namespace
        let selector = workload.spec["selector"]
        let hasSelector = !(selector?["matchLabels"]?.object ?? [:]).isEmpty || !(selector?["matchExpressions"]?.array ?? []).isEmpty
        let isJob = workload.kind == "Job"
        return pods.values.filter { pod in
            guard pod.namespace == namespace else { return false }
            if hasSelector { return matches(pod.labels, selector: selector) }
            if isJob, pod.labels["job-name"] == workload.name { return true }
            return isOwned(pod, by: workload.uid)
        }
    }

    static func pods(selectedBy service: KubeObject, in pods: [String: KubeObject]) -> [KubeObject] {
        let selector = service.spec["selector"]?.object ?? [:]
        guard !selector.isEmpty else { return [] }
        let namespace = service.namespace
        return pods.values.filter { $0.namespace == namespace && matches($0.labels, equality: selector) }
    }
}

/// A value computed off the main actor from feed snapshots. Only the newest request is published,
/// and only when the result differs, so views do not re-render for unrelated feed churn.
@Observable
final class DetailDerived<Value: Sendable & Equatable> {
    private(set) var value: Value
    /// False until the first result arrives.
    private(set) var ready = false
    @ObservationIgnored private var generation = 0

    init(_ initial: Value) {
        value = initial
    }

    func update(_ work: @escaping @Sendable () -> Value) {
        generation += 1
        let token = generation
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = work()
            await MainActor.run {
                guard let self, self.generation == token else { return }
                if self.value != result { self.value = result }
                if !self.ready { self.ready = true }
            }
        }
    }
}
