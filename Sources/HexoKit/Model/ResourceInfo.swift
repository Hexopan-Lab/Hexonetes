import Foundation

public enum StatusTone: String, Sendable, Hashable {
    case ok, warning, error, info, neutral
}

public struct PodInfo: Sendable {
    public let object: KubeObject

    public init(_ object: KubeObject) {
        self.object = object
    }

    public var containerStatuses: [JSONValue] { object.status["containerStatuses"]?.array ?? [] }
    public var initContainerStatuses: [JSONValue] { object.status["initContainerStatuses"]?.array ?? [] }
    public var containers: [String] { (object.spec["containers"]?.array ?? []).compactMap { $0["name"]?.string } }
    public var initContainers: [String] { (object.spec["initContainers"]?.array ?? []).compactMap { $0["name"]?.string } }
    public var allContainers: [String] { initContainers + containers + ephemeralContainers }
    public var ephemeralContainers: [String] { (object.spec["ephemeralContainers"]?.array ?? []).compactMap { $0["name"]?.string } }
    public var nodeName: String { object.spec["nodeName"]?.string ?? "-" }
    public var podIP: String { object.status["podIP"]?.string ?? "-" }
    public var phase: String { object.status["phase"]?.string ?? "Unknown" }
    public var qosClass: String { object.status["qosClass"]?.string ?? "-" }

    public var readyCount: Int { containerStatuses.filter { $0["ready"]?.bool == true }.count }
    public var ready: String { "\(readyCount)/\(containers.count)" }
    public var restarts: Int { containerStatuses.reduce(0) { $0 + ($1["restartCount"]?.int ?? 0) } }

    public var requestsGPU: Bool {
        (object.spec["containers"]?.array ?? []).contains { container in
            let limits = container.path("resources", "limits")?.object ?? [:]
            return limits.keys.contains { $0.contains("gpu") }
        }
    }

    public var displayStatus: String {
        if object.deletionTimestamp != nil { return "Terminating" }
        if let reason = object.status["reason"]?.string { return reason }
        let sidecars = Set((object.spec["initContainers"]?.array ?? []).filter { $0["restartPolicy"]?.string == "Always" }.compactMap { $0["name"]?.string })
        for (index, status) in initContainerStatuses.enumerated() {
            // A native sidecar is an init container that keeps running; once started it is not "initialising".
            if let name = status["name"]?.string, sidecars.contains(name), status["started"]?.bool == true { continue }
            if let terminated = status.path("state", "terminated"), terminated["exitCode"]?.int != 0 {
                return "Init:\(terminated["reason"]?.string ?? "Error")"
            }
            if let waiting = status.path("state", "waiting"), let reason = waiting["reason"]?.string, reason != "PodInitializing" {
                return "Init:\(reason)"
            }
            if status.path("state", "terminated") == nil {
                return "Init:\(index)/\(initContainers.count)"
            }
        }
        for status in containerStatuses {
            if let reason = status.path("state", "waiting", "reason")?.string { return reason }
            if let reason = status.path("state", "terminated", "reason")?.string, phase != "Succeeded" { return reason }
        }
        if phase == "Running", readyCount < containers.count { return "NotReady" }
        return phase
    }

    public var tone: StatusTone {
        let status = displayStatus
        switch status {
        case "Running": return readyCount == containers.count ? .ok : .warning
        case "Succeeded", "Completed": return .info
        case "Pending", "ContainerCreating", "PodInitializing", "Terminating", "NotReady": return .warning
        default:
            if status.hasPrefix("Init:"), !status.contains("Err"), !status.contains("Back") { return .warning }
            return .error
        }
    }
}

public struct EventInfo: Sendable {
    public let object: KubeObject

    public init(_ object: KubeObject) {
        self.object = object
    }

    public var type: String { object.raw["type"]?.string ?? "Normal" }
    public var reason: String { object.raw["reason"]?.string ?? "" }
    public var message: String { object.raw["message"]?.string ?? object.raw["note"]?.string ?? "" }
    public var count: Int { object.raw["count"]?.int ?? object.raw.path("series", "count")?.int ?? 1 }
    public var involvedKind: String { object.raw.path("involvedObject", "kind")?.string ?? object.raw.path("regarding", "kind")?.string ?? "" }
    public var involvedName: String { object.raw.path("involvedObject", "name")?.string ?? object.raw.path("regarding", "name")?.string ?? "" }
    public var source: String { object.raw.path("source", "component")?.string ?? object.raw["reportingComponent"]?.string ?? "" }
    public var isWarning: Bool { type == "Warning" }

    public var lastSeen: Date {
        let candidates = [
            object.raw["lastTimestamp"]?.string,
            object.raw["eventTime"]?.string,
            object.raw.path("series", "lastObservedTime")?.string,
            object.raw["firstTimestamp"]?.string,
            object.metadata["creationTimestamp"]?.string,
        ]
        return candidates.compactMap { $0.flatMap(KubeDate.parse) }.first ?? .distantPast
    }
}

public struct NodeInfo: Sendable {
    public let object: KubeObject

    public init(_ object: KubeObject) {
        self.object = object
    }

    public var isReady: Bool { object.condition("Ready")?.status == "True" }
    public var unschedulable: Bool { object.spec["unschedulable"]?.bool ?? false }
    public var roles: [String] {
        let roles = object.labels.keys.compactMap { key -> String? in
            guard key.hasPrefix("node-role.kubernetes.io/") else { return nil }
            return String(key.dropFirst("node-role.kubernetes.io/".count))
        }
        return roles.isEmpty ? ["worker"] : roles.sorted()
    }
    public var status: String {
        var parts = [isReady ? "Ready" : "NotReady"]
        if unschedulable { parts.append("SchedulingDisabled") }
        for pressure in ["MemoryPressure", "DiskPressure", "PIDPressure"] where object.condition(pressure)?.status == "True" {
            parts.append(pressure)
        }
        return parts.joined(separator: ",")
    }
    public var tone: StatusTone { isReady ? (unschedulable ? .warning : .ok) : .error }
    public var kubeletVersion: String { object.status.path("nodeInfo", "kubeletVersion")?.string ?? "-" }
    public var containerRuntime: String { object.status.path("nodeInfo", "containerRuntimeVersion")?.string ?? "-" }
    public var osImage: String { object.status.path("nodeInfo", "osImage")?.string ?? "-" }
    public var architecture: String { object.status.path("nodeInfo", "architecture")?.string ?? "-" }
    public var internalIP: String {
        (object.status["addresses"]?.array ?? []).first { $0["type"]?.string == "InternalIP" }?["address"]?.string ?? "-"
    }
    public var cpuCapacity: Double { Quantity.cores(object.status.path("capacity", "cpu")) ?? 0 }
    public var cpuAllocatable: Double { Quantity.cores(object.status.path("allocatable", "cpu")) ?? 0 }
    public var memoryAllocatable: Double { Quantity.bytes(object.status.path("allocatable", "memory")) ?? 0 }
    public var podsAllocatable: Int { object.status.path("allocatable", "pods")?.int ?? 0 }
    public var gpuAllocatable: Int {
        (object.status["allocatable"]?.object ?? [:]).filter { $0.key.contains("gpu") }.compactMap { Int($0.value.string ?? "") }.reduce(0, +)
    }
    public var gpuVendor: String? {
        (object.status["allocatable"]?.object ?? [:]).keys.first { $0.contains("gpu") }
    }
    public var taints: [String] {
        (object.spec["taints"]?.array ?? []).map { taint in
            let value = taint["value"]?.string.map { "=\($0)" } ?? ""
            return "\(taint["key"]?.string ?? "")\(value):\(taint["effect"]?.string ?? "")"
        }
    }
}

public struct WorkloadInfo: Sendable {
    public let object: KubeObject

    public init(_ object: KubeObject) {
        self.object = object
    }

    public var desired: Int {
        switch object.kind {
        case "DaemonSet": object.status["desiredNumberScheduled"]?.int ?? 0
        default: object.spec["replicas"]?.int ?? 1
        }
    }
    public var ready: Int {
        switch object.kind {
        case "DaemonSet": object.status["numberReady"]?.int ?? 0
        default: object.status["readyReplicas"]?.int ?? 0
        }
    }
    public var updated: Int {
        switch object.kind {
        case "DaemonSet": object.status["updatedNumberScheduled"]?.int ?? 0
        default: object.status["updatedReplicas"]?.int ?? 0
        }
    }
    public var available: Int {
        switch object.kind {
        case "DaemonSet": object.status["numberAvailable"]?.int ?? 0
        default: object.status["availableReplicas"]?.int ?? 0
        }
    }
    public var tone: StatusTone {
        if desired == 0 { return .neutral }
        if ready >= desired { return .ok }
        return ready == 0 ? .error : .warning
    }
    public var images: [String] {
        (object.spec.path("template", "spec", "containers")?.array ?? []).compactMap { $0["image"]?.string }
    }
    public var selector: String {
        (object.spec.path("selector", "matchLabels")?.object ?? [:])
            .compactMapValues(\.string)
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")
    }
}
