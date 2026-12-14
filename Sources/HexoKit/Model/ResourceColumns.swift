import Foundation

public struct ResourceColumn: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let width: Double?
    public let value: @Sendable (KubeObject) -> String
    public let sortKey: @Sendable (KubeObject) -> SortKey
    public let tone: (@Sendable (KubeObject) -> StatusTone)?

    public enum SortKey: Comparable, Sendable {
        case text(String)
        case number(Double)

        public static func < (lhs: SortKey, rhs: SortKey) -> Bool {
            switch (lhs, rhs) {
            case (.number(let a), .number(let b)): a < b
            case (.text(let a), .text(let b)): a.localizedStandardCompare(b) == .orderedAscending
            case (.number, .text): true
            case (.text, .number): false
            }
        }
    }

    public init(_ title: String, width: Double? = nil, tone: (@Sendable (KubeObject) -> StatusTone)? = nil, sort: (@Sendable (KubeObject) -> SortKey)? = nil, value: @escaping @Sendable (KubeObject) -> String) {
        id = title
        self.title = title
        self.width = width
        self.value = value
        self.tone = tone
        sortKey = sort ?? { .text(value($0)) }
    }

    static func number(_ title: String, width: Double? = 70, _ extract: @escaping @Sendable (KubeObject) -> Double) -> ResourceColumn {
        ResourceColumn(title, width: width, sort: { .number(extract($0)) }) { object in
            let number = extract(object)
            return number.rounded() == number ? String(Int(number)) : String(format: "%.2f", number)
        }
    }
}

public enum ResourceColumns {
    public static let age = ResourceColumn("Age", width: 70, sort: { .number(-($0.creationTimestamp?.timeIntervalSince1970 ?? 0)) }) { $0.age }

    public static func columns(for kind: ResourceKind) -> [ResourceColumn] {
        let specific: [ResourceColumn]
        switch (kind.group, kind.plural) {
        case ("", "pods"):
            specific = [
                ResourceColumn("Ready", width: 60) { PodInfo($0).ready },
                ResourceColumn("Status", width: 170, tone: { PodInfo($0).tone }) { PodInfo($0).displayStatus },
                .number("Restarts", width: 70) { Double(PodInfo($0).restarts) },
                ResourceColumn("Node", width: 160) { PodInfo($0).nodeName },
                ResourceColumn("IP", width: 110) { PodInfo($0).podIP },
                ResourceColumn("QoS", width: 90) { PodInfo($0).qosClass },
            ]
        case ("apps", "deployments"), ("apps", "statefulsets"), ("apps", "replicasets"), ("", "replicationcontrollers"):
            specific = [
                ResourceColumn("Ready", width: 70, tone: { WorkloadInfo($0).tone }, sort: { .number(Double(WorkloadInfo($0).ready)) }) { "\(WorkloadInfo($0).ready)/\(WorkloadInfo($0).desired)" },
                .number("Up-to-date") { Double(WorkloadInfo($0).updated) },
                .number("Available") { Double(WorkloadInfo($0).available) },
                ResourceColumn("Images") { WorkloadInfo($0).images.joined(separator: ", ") },
            ]
        case ("apps", "daemonsets"):
            specific = [
                .number("Desired") { Double(WorkloadInfo($0).desired) },
                ResourceColumn("Ready", width: 70, tone: { WorkloadInfo($0).tone }) { String(WorkloadInfo($0).ready) },
                .number("Up-to-date") { Double(WorkloadInfo($0).updated) },
                .number("Available") { Double(WorkloadInfo($0).available) },
                ResourceColumn("Node Selector") { ($0.spec.path("template", "spec", "nodeSelector")?.object ?? [:]).map { "\($0.key)=\($0.value.string ?? "")" }.joined(separator: ",") },
            ]
        case ("batch", "jobs"):
            specific = [
                ResourceColumn("Completions", width: 90, tone: { job in
                    if job.condition("Failed")?.status == "True" { return .error }
                    if job.condition("Complete")?.status == "True" { return .ok }
                    return .warning
                }) { "\($0.status["succeeded"]?.int ?? 0)/\($0.spec["completions"]?.int ?? 1)" },
                ResourceColumn("Duration", width: 80) { job in
                    guard let start = job.status["startTime"]?.string.flatMap(KubeDate.parse) else { return "-" }
                    let end = job.status["completionTime"]?.string.flatMap(KubeDate.parse) ?? Date()
                    return KubeDate.duration(end.timeIntervalSince(start))
                },
                .number("Active") { Double($0.status["active"]?.int ?? 0) },
                .number("Failed") { Double($0.status["failed"]?.int ?? 0) },
            ]
        case ("batch", "cronjobs"):
            specific = [
                ResourceColumn("Schedule", width: 110) { $0.spec["schedule"]?.string ?? "" },
                ResourceColumn("Suspend", width: 70, tone: { $0.spec["suspend"]?.bool == true ? .warning : .ok }) { $0.spec["suspend"]?.bool == true ? "True" : "False" },
                .number("Active") { Double($0.status["active"]?.array.count ?? 0) },
                ResourceColumn("Last Schedule", width: 100) { $0.status["lastScheduleTime"]?.string.flatMap(KubeDate.parse).map(KubeDate.age) ?? "-" },
            ]
        case ("", "services"):
            specific = [
                ResourceColumn("Type", width: 100) { $0.spec["type"]?.string ?? "ClusterIP" },
                ResourceColumn("Cluster IP", width: 110) { $0.spec["clusterIP"]?.string ?? "-" },
                ResourceColumn("External IP", width: 130) { service in
                    let ingress = (service.status.path("loadBalancer", "ingress")?.array ?? []).compactMap { $0["ip"]?.string ?? $0["hostname"]?.string }
                    let external = (service.spec["externalIPs"]?.array ?? []).compactMap(\.string)
                    let all = ingress + external
                    return all.isEmpty ? "-" : all.joined(separator: ",")
                },
                ResourceColumn("Ports") { service in
                    (service.spec["ports"]?.array ?? []).map { port in
                        let node = port["nodePort"]?.int.map { ":\($0)" } ?? ""
                        return "\(port["port"]?.int ?? 0)\(node)/\(port["protocol"]?.string ?? "TCP")"
                    }.joined(separator: ", ")
                },
            ]
        case ("networking.k8s.io", "ingresses"):
            specific = [
                ResourceColumn("Class", width: 90) { $0.spec["ingressClassName"]?.string ?? "-" },
                ResourceColumn("Hosts") { ($0.spec["rules"]?.array ?? []).compactMap { $0["host"]?.string }.joined(separator: ", ") },
                ResourceColumn("Address", width: 130) { ($0.status.path("loadBalancer", "ingress")?.array ?? []).compactMap { $0["ip"]?.string ?? $0["hostname"]?.string }.joined(separator: ",") },
                ResourceColumn("TLS", width: 50) { ($0.spec["tls"]?.array.isEmpty ?? true) ? "No" : "Yes" },
            ]
        case ("", "configmaps"), ("", "secrets"):
            specific = [
                ResourceColumn("Type", width: 180) { $0.raw["type"]?.string ?? "-" },
                .number("Data") { Double(($0.raw["data"]?.object.count ?? 0) + ($0.raw["binaryData"]?.object.count ?? 0)) },
            ]
        case ("", "nodes"):
            specific = [
                ResourceColumn("Status", width: 140, tone: { NodeInfo($0).tone }) { NodeInfo($0).status },
                ResourceColumn("Roles", width: 110) { NodeInfo($0).roles.joined(separator: ",") },
                ResourceColumn("Version", width: 100) { NodeInfo($0).kubeletVersion },
                ResourceColumn("Internal IP", width: 110) { NodeInfo($0).internalIP },
                ResourceColumn("CPU", width: 60, sort: { .number(NodeInfo($0).cpuAllocatable) }) { Quantity.formatCores(NodeInfo($0).cpuAllocatable) },
                ResourceColumn("Memory", width: 80, sort: { .number(NodeInfo($0).memoryAllocatable) }) { Quantity.formatBytes(NodeInfo($0).memoryAllocatable) },
                .number("GPU", width: 50) { Double(NodeInfo($0).gpuAllocatable) },
                ResourceColumn("Runtime", width: 160) { NodeInfo($0).containerRuntime },
            ]
        case ("", "namespaces"):
            specific = [
                ResourceColumn("Status", width: 100, tone: { $0.status["phase"]?.string == "Active" ? .ok : .warning }) { $0.status["phase"]?.string ?? "-" },
            ]
        case ("", "events"):
            specific = [
                ResourceColumn("Type", width: 70, tone: { EventInfo($0).isWarning ? .warning : .info }) { EventInfo($0).type },
                ResourceColumn("Reason", width: 130) { EventInfo($0).reason },
                ResourceColumn("Object", width: 200) { "\(EventInfo($0).involvedKind)/\(EventInfo($0).involvedName)" },
                ResourceColumn("Message") { EventInfo($0).message },
                .number("Count", width: 50) { Double(EventInfo($0).count) },
                ResourceColumn("Last Seen", width: 80, sort: { .number(-EventInfo($0).lastSeen.timeIntervalSince1970) }) { KubeDate.age(EventInfo($0).lastSeen) },
            ]
            return specific
        case ("", "persistentvolumeclaims"):
            specific = [
                ResourceColumn("Status", width: 80, tone: { $0.status["phase"]?.string == "Bound" ? .ok : .warning }) { $0.status["phase"]?.string ?? "-" },
                ResourceColumn("Volume", width: 200) { $0.spec["volumeName"]?.string ?? "-" },
                ResourceColumn("Capacity", width: 80) { $0.status.path("capacity", "storage")?.string ?? "-" },
                ResourceColumn("Access", width: 100) { ($0.spec["accessModes"]?.array ?? []).compactMap(\.string).map(accessModeShort).joined(separator: ",") },
                ResourceColumn("Storage Class", width: 120) { $0.spec["storageClassName"]?.string ?? "-" },
            ]
        case ("", "persistentvolumes"):
            specific = [
                ResourceColumn("Capacity", width: 80) { $0.spec.path("capacity", "storage")?.string ?? "-" },
                ResourceColumn("Access", width: 100) { ($0.spec["accessModes"]?.array ?? []).compactMap(\.string).map(accessModeShort).joined(separator: ",") },
                ResourceColumn("Reclaim", width: 80) { $0.spec["persistentVolumeReclaimPolicy"]?.string ?? "-" },
                ResourceColumn("Status", width: 80, tone: { $0.status["phase"]?.string == "Bound" ? .ok : .info }) { $0.status["phase"]?.string ?? "-" },
                ResourceColumn("Claim", width: 200) { pv in
                    guard let claim = pv.spec["claimRef"] else { return "-" }
                    return "\(claim["namespace"]?.string ?? "")/\(claim["name"]?.string ?? "")"
                },
                ResourceColumn("Storage Class", width: 120) { $0.spec["storageClassName"]?.string ?? "-" },
            ]
        case ("storage.k8s.io", "storageclasses"):
            specific = [
                ResourceColumn("Provisioner", width: 200) { $0.raw["provisioner"]?.string ?? "-" },
                ResourceColumn("Reclaim", width: 80) { $0.raw["reclaimPolicy"]?.string ?? "Delete" },
                ResourceColumn("Binding Mode", width: 140) { $0.raw["volumeBindingMode"]?.string ?? "Immediate" },
                ResourceColumn("Default", width: 60) { $0.annotations["storageclass.kubernetes.io/is-default-class"] == "true" ? "Yes" : "" },
            ]
        case ("autoscaling", "horizontalpodautoscalers"):
            specific = [
                ResourceColumn("Reference", width: 180) { "\($0.spec.path("scaleTargetRef", "kind")?.string ?? "")/\($0.spec.path("scaleTargetRef", "name")?.string ?? "")" },
                .number("Min") { Double($0.spec["minReplicas"]?.int ?? 1) },
                .number("Max") { Double($0.spec["maxReplicas"]?.int ?? 0) },
                .number("Replicas") { Double($0.status["currentReplicas"]?.int ?? 0) },
            ]
        case ("rbac.authorization.k8s.io", "rolebindings"), ("rbac.authorization.k8s.io", "clusterrolebindings"):
            specific = [
                ResourceColumn("Role", width: 200) { "\($0.raw.path("roleRef", "kind")?.string ?? "")/\($0.raw.path("roleRef", "name")?.string ?? "")" },
                ResourceColumn("Subjects") { ($0.raw["subjects"]?.array ?? []).map { "\($0["kind"]?.string ?? ""):\($0["name"]?.string ?? "")" }.joined(separator: ", ") },
            ]
        case ("apiextensions.k8s.io", "customresourcedefinitions"):
            specific = [
                ResourceColumn("Group", width: 200) { $0.spec["group"]?.string ?? "" },
                ResourceColumn("Kind", width: 160) { $0.spec.path("names", "kind")?.string ?? "" },
                ResourceColumn("Scope", width: 90) { $0.spec["scope"]?.string ?? "" },
                ResourceColumn("Versions", width: 120) { ($0.spec["versions"]?.array ?? []).compactMap { $0["name"]?.string }.joined(separator: ",") },
            ]
        case ("policy", "poddisruptionbudgets"):
            specific = [
                ResourceColumn("Min Available", width: 100) { $0.spec["minAvailable"]?.string ?? "-" },
                ResourceColumn("Max Unavailable", width: 110) { $0.spec["maxUnavailable"]?.string ?? "-" },
                .number("Allowed") { Double($0.status["disruptionsAllowed"]?.int ?? 0) },
            ]
        case ("", "serviceaccounts"):
            specific = [.number("Secrets") { Double($0.raw["secrets"]?.array.count ?? 0) }]
        case ("", "endpoints"):
            specific = [
                ResourceColumn("Endpoints") { endpoints in
                    (endpoints.raw["subsets"]?.array ?? []).flatMap { subset in
                        let ports = (subset["ports"]?.array ?? []).compactMap { $0["port"]?.int }
                        return (subset["addresses"]?.array ?? []).compactMap { $0["ip"]?.string }.flatMap { ip in ports.map { "\(ip):\($0)" } }
                    }.prefix(6).joined(separator: ", ")
                },
            ]
        case ("networking.k8s.io", "networkpolicies"):
            specific = [
                ResourceColumn("Pod Selector") { ($0.spec.path("podSelector", "matchLabels")?.object ?? [:]).map { "\($0.key)=\($0.value.string ?? "")" }.joined(separator: ",") },
                ResourceColumn("Policy Types", width: 140) { ($0.spec["policyTypes"]?.array ?? []).compactMap(\.string).joined(separator: ",") },
            ]
        default:
            specific = genericColumns(for: kind)
        }
        return specific + [age]
    }

    private static func genericColumns(for kind: ResourceKind) -> [ResourceColumn] {
        [
            ResourceColumn("Status", width: 120, tone: { object in
                if let ready = object.condition("Ready") { return ready.status == "True" ? .ok : .warning }
                if let phase = object.status["phase"]?.string { return ["Running", "Active", "Bound", "Succeeded", "Ready"].contains(phase) ? .ok : .warning }
                return .neutral
            }) { object in
                if let ready = object.condition("Ready") { return ready.status == "True" ? "Ready" : (ready.reason ?? "NotReady") }
                if let phase = object.status["phase"]?.string { return phase }
                if let state = object.status["state"]?.string { return state }
                return "-"
            },
        ]
    }

    private static func accessModeShort(_ mode: String) -> String {
        switch mode {
        case "ReadWriteOnce": "RWO"
        case "ReadOnlyMany": "ROX"
        case "ReadWriteMany": "RWX"
        case "ReadWriteOncePod": "RWOP"
        default: mode
        }
    }
}
