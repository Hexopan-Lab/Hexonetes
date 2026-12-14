import Foundation
import HexoKit

nonisolated enum InsightSeverity: Int, Sendable, CaseIterable, Hashable {
    case critical = 0
    case warning
    case info

    var title: String {
        switch self {
        case .critical: "Critical"
        case .warning: "Warning"
        case .info: "Info"
        }
    }

    var tone: StatusTone {
        switch self {
        case .critical: .error
        case .warning: .warning
        case .info: .info
        }
    }
}

/// One rule of the cluster doctor: what it looks for, why it matters and how to fix it.
nonisolated struct InsightCheck: Sendable, Identifiable {
    let id: String
    let title: String
    let severity: InsightSeverity
    /// Plural resource names this check needs. It is skipped while any of them is not loaded.
    let needs: [String]
    let why: String
    let fix: String
    /// A kubectl starting point. {ns}, {name} and {kind} are replaced with the finding's object.
    var command: String?
}

nonisolated struct InsightFinding: Identifiable, Sendable {
    let id: String
    let check: InsightCheck
    let severity: InsightSeverity
    /// Where click-through goes.
    let kind: ResourceKind
    let objectID: String
    let objectKind: String
    let objectName: String
    let namespace: String?
    let detail: String
}

nonisolated struct InsightInput: Sendable {
    var pods: [KubeObject] = []
    var nodes: [KubeObject] = []
    var deployments: [KubeObject] = []
    var statefulSets: [KubeObject] = []
    var daemonSets: [KubeObject] = []
    var services: [KubeObject] = []
    var claims: [KubeObject] = []
    var autoscalers: [KubeObject] = []
    var budgets: [KubeObject] = []
    var ingresses: [KubeObject] = []
    /// Plural names of the kinds whose list has arrived.
    var loaded: Set<String> = []
    var now = Date()
}

nonisolated struct InsightReport: Sendable {
    var findings: [InsightFinding] = []
    var checksRun = 0
    var checksPassed = 0
    var skipped: [String] = []
    var objects = 0
    var critical = 0
    var warning = 0
    var info = 0
}

private nonisolated struct InsightGroup: Sendable {
    let check: InsightCheck
    let ref: ObsWorkloadRef
    let firstPod: KubeObject
    var pods = 0
    var notes: Set<String> = []
}

nonisolated enum InsightEngine {
    // MARK: Catalogue

    static let crashLoop = InsightCheck(id: "pod.crashloop", title: "CrashLoopBackOff", severity: .critical, needs: ["pods"],
        why: "The container starts, exits and is restarted with a growing delay. The pod serves no traffic while it is in back-off.",
        fix: "Read the logs of the previous run to find the exit reason. Typical causes are a missing config value or secret, a failing dependency at startup, a bad command, or a liveness probe that fires before the app is up.",
        command: "kubectl -n {ns} logs {name} --previous --tail=100")
    static let imagePull = InsightCheck(id: "pod.imagepull", title: "Image pull failing", severity: .critical, needs: ["pods"],
        why: "The kubelet cannot download the image, so the container never starts.",
        fix: "Check the image name and tag, that the registry is reachable from the node, and that the pod has an imagePullSecret with access to a private registry.",
        command: "kubectl -n {ns} describe pod {name}")
    static let oomKilled = InsightCheck(id: "pod.oomkilled", title: "OOMKilled", severity: .critical, needs: ["pods"],
        why: "The kernel killed the container because it used more memory than its limit. In-flight work is lost on every kill.",
        fix: "Raise the memory limit to cover the real peak (see Capacity, Rightsizing), or fix the leak. Keep the request close to the limit for memory so the scheduler reserves what the container needs.",
        command: "kubectl -n {ns} describe pod {name}")
    static let pending = InsightCheck(id: "pod.pending", title: "Pending for over 5 minutes", severity: .warning, needs: ["pods"],
        why: "The pod has not started. Either no node can fit it, or it is waiting for a volume, an image or an init container.",
        fix: "Look at the pod events. For scheduling failures compare its requests, node selector, affinity and tolerations with the free capacity on the Capacity page. For volume waits check the PersistentVolumeClaim.",
        command: "kubectl -n {ns} describe pod {name}")
    static let restarts = InsightCheck(id: "pod.restarts", title: "Frequent restarts", severity: .warning, needs: ["pods"],
        why: "A container that restarted more than 5 times is unstable even if it is running now. Each restart drops connections and warm caches.",
        fix: "Check the previous logs and the last termination reason. Look for OOM kills, failing liveness probes and crashes under load.",
        command: "kubectl -n {ns} logs {name} --previous --tail=100")
    static let noRequests = InsightCheck(id: "resources.requests", title: "No resource requests", severity: .warning, needs: ["pods"],
        why: "Without CPU and memory requests the scheduler cannot reserve room for the pod. It gets BestEffort or Burstable QoS and is evicted first when a node runs short.",
        fix: "Set resources.requests.cpu and resources.requests.memory on every container, based on observed usage (Capacity, Rightsizing).",
        command: "kubectl -n {ns} set resources {kind}/{name} --requests=cpu=100m,memory=128Mi")
    static let noLimits = InsightCheck(id: "resources.limits", title: "No memory limit", severity: .info, needs: ["pods"],
        why: "A container without a memory limit can grow until the node itself runs out of memory, which takes down unrelated pods.",
        fix: "Set resources.limits.memory on every container. CPU limits are optional, because CPU is throttled instead of killed.",
        command: "kubectl -n {ns} set resources {kind}/{name} --limits=memory=256Mi")
    static let latestTag = InsightCheck(id: "image.latest", title: "Image uses :latest or no tag", severity: .warning, needs: ["pods"],
        why: "A floating tag means two pods of the same workload can run different code, rollbacks do not roll anything back, and a node restart can silently deploy a new version.",
        fix: "Pin every image to an immutable version tag or a digest (image@sha256:...).")
    static let unavailable = InsightCheck(id: "workload.unavailable", title: "Unavailable replicas", severity: .warning, needs: ["deployments"],
        why: "Fewer replicas are available than desired. With none available the workload is down; otherwise it runs with reduced capacity.",
        fix: "Open the workload's pods and look for crash loops, pending pods or failing readiness probes. Check the rollout status if a deploy is in progress.",
        command: "kubectl -n {ns} rollout status {kind}/{name}")
    static let singleReplica = InsightCheck(id: "deployment.single", title: "Single replica", severity: .info, needs: ["deployments"],
        why: "A Deployment with one replica has a short outage on every node drain, eviction and rollout.",
        fix: "Run at least two replicas for anything that serves traffic, and spread them across nodes with topology spread constraints or pod anti-affinity.",
        command: "kubectl -n {ns} scale deployment/{name} --replicas=2")
    static let noProbes = InsightCheck(id: "workload.probes", title: "No liveness or readiness probe", severity: .info, needs: ["pods"],
        why: "Without a readiness probe traffic reaches pods before they can serve it. Without a liveness probe a hung process is never restarted.",
        fix: "Add a readinessProbe to every container that receives traffic, and a livenessProbe (or startupProbe) that reflects whether the process is really stuck.")
    static let nodeNotReady = InsightCheck(id: "node.notready", title: "Node NotReady", severity: .critical, needs: ["nodes"],
        why: "The kubelet stopped reporting. Pods on the node are evicted after the toleration period and its capacity is lost.",
        fix: "Check the machine, the kubelet and the container runtime, and the network path to the API server. Cordon and drain the node if it will not come back soon.",
        command: "kubectl describe node {name}")
    static let nodeCordoned = InsightCheck(id: "node.cordoned", title: "Node cordoned", severity: .info, needs: ["nodes"],
        why: "The node is marked unschedulable, so its capacity is not used for new pods. That is expected during maintenance and easy to forget afterwards.",
        fix: "Uncordon the node when maintenance is over.",
        command: "kubectl uncordon {name}")
    static let nodePressure = InsightCheck(id: "node.pressure", title: "Node under pressure", severity: .warning, needs: ["nodes"],
        why: "The kubelet reports memory, disk or PID pressure. It stops accepting pods and starts evicting running ones.",
        fix: "Free the resource on the node (unused images, logs, runaway processes) or move workloads away. Requests that match real usage prevent memory pressure.",
        command: "kubectl describe node {name}")
    static let claimUnbound = InsightCheck(id: "pvc.unbound", title: "PersistentVolumeClaim not bound", severity: .warning, needs: ["persistentvolumeclaims"],
        why: "The claim has no volume, so every pod that mounts it stays Pending.",
        fix: "Check that the storage class exists and has a working provisioner, that the requested size and access mode can be satisfied, and read the claim's events.",
        command: "kubectl -n {ns} describe pvc {name}")
    static let serviceNoPods = InsightCheck(id: "service.selector", title: "Service selects no pods", severity: .warning, needs: ["services", "pods"],
        why: "No pod carries the labels in the Service selector, so the Service has no endpoints and every request to it fails.",
        fix: "Compare the selector with the labels on the pods you expect behind it. A typo or a renamed label is the usual cause. Delete the Service if the workload is gone.",
        command: "kubectl -n {ns} get endpoints {name}")
    static let autoscalerAtMax = InsightCheck(id: "hpa.max", title: "Autoscaler at max replicas", severity: .warning, needs: ["horizontalpodautoscalers"],
        why: "The HorizontalPodAutoscaler has scaled as far as it is allowed to. More load cannot be absorbed.",
        fix: "Raise maxReplicas if the cluster has room (see Capacity), or raise the per-pod requests so each replica handles more.",
        command: "kubectl -n {ns} describe hpa {name}")
    static let noBudget = InsightCheck(id: "pdb.missing", title: "No PodDisruptionBudget", severity: .info, needs: ["deployments", "poddisruptionbudgets"],
        why: "Without a PodDisruptionBudget a node drain or cluster upgrade may evict every replica of this Deployment at the same time.",
        fix: "Create a PodDisruptionBudget that selects the Deployment's pods with minAvailable or maxUnavailable.",
        command: "kubectl -n {ns} create poddisruptionbudget {name} --selector=app={name} --max-unavailable=1")
    static let privileged = InsightCheck(id: "security.privileged", title: "Privileged container", severity: .warning, needs: ["pods"],
        why: "A privileged container has full access to the host's devices and kernel. Compromising it compromises the node.",
        fix: "Remove securityContext.privileged and grant only the specific capabilities the container needs.")
    static let hostNetwork = InsightCheck(id: "security.hostnetwork", title: "Pod uses the host network", severity: .warning, needs: ["pods"],
        why: "With hostNetwork the pod shares the node's network namespace. It can reach node-local services and bypasses NetworkPolicy.",
        fix: "Remove hostNetwork unless the workload is a network plugin or node agent that needs it.")
    static let defaultAccount = InsightCheck(id: "security.serviceaccount", title: "Uses the default service account", severity: .info, needs: ["pods"],
        why: "Every workload on the default service account shares one identity, so a role granted to one is granted to all of them.",
        fix: "Create a ServiceAccount per workload and set spec.serviceAccountName. Set automountServiceAccountToken: false where the API is not needed.",
        command: "kubectl -n {ns} create serviceaccount {name}")
    static let ingressBackend = InsightCheck(id: "ingress.backend", title: "Ingress points to a missing Service", severity: .warning, needs: ["ingresses", "services"],
        why: "The Ingress routes to a Service that does not exist in its namespace, so the route returns 503.",
        fix: "Create the Service, or correct the backend service name in the Ingress rule.",
        command: "kubectl -n {ns} describe ingress {name}")

    static let checks: [InsightCheck] = [
        crashLoop, imagePull, oomKilled, pending, restarts, noRequests, noLimits, latestTag, unavailable, singleReplica, noProbes,
        nodeNotReady, nodeCordoned, nodePressure, claimUnbound, serviceNoPods, autoscalerAtMax, noBudget, privileged, hostNetwork,
        defaultAccount, ingressBackend,
    ]

    // MARK: Analysis

    static func usesFloatingTag(_ image: String) -> Bool {
        if image.isEmpty || image.contains("@") { return false }
        let last = image.split(separator: "/").last.map(String.init) ?? image
        guard let colon = last.lastIndex(of: ":") else { return true }
        return last[last.index(after: colon)...] == "latest"
    }

    static func analyze(_ input: InsightInput) -> InsightReport {
        var report = InsightReport()
        var findings: [InsightFinding] = []
        let active = checks.filter { check in check.needs.allSatisfy { input.loaded.contains($0) } }
        let activeIDs = Set(active.map(\.id))
        report.skipped = checks.filter { !activeIDs.contains($0.id) }.map(\.title)
        report.objects = input.pods.count + input.nodes.count + input.deployments.count + input.statefulSets.count + input.daemonSets.count
            + input.services.count + input.claims.count + input.autoscalers.count + input.budgets.count + input.ingresses.count

        func add(_ check: InsightCheck, _ object: KubeObject, kind: ResourceKind, objectKind: String, detail: String, severity: InsightSeverity? = nil, suffix: String = "") {
            guard activeIDs.contains(check.id) else { return }
            findings.append(InsightFinding(
                id: check.id + "|" + object.id + "|" + suffix,
                check: check,
                severity: severity ?? check.severity,
                kind: kind,
                objectID: object.id,
                objectKind: objectKind,
                objectName: object.name,
                namespace: object.namespace,
                detail: detail
            ))
        }

        // Workloads by reference, so pod-level configuration findings point at the object that has to change.
        var workloadIndex: [ObsWorkloadRef: (KubeObject, ResourceKind)] = [:]
        for object in input.deployments { workloadIndex[ObsWorkloadRef(namespace: object.namespace ?? "", kind: "Deployment", name: object.name)] = (object, .deployment) }
        for object in input.statefulSets { workloadIndex[ObsWorkloadRef(namespace: object.namespace ?? "", kind: "StatefulSet", name: object.name)] = (object, .statefulSet) }
        for object in input.daemonSets { workloadIndex[ObsWorkloadRef(namespace: object.namespace ?? "", kind: "DaemonSet", name: object.name)] = (object, .daemonSet) }

        var groups: [String: InsightGroup] = [:]
        func group(_ check: InsightCheck, _ pod: KubeObject, _ ref: ObsWorkloadRef, _ note: String) {
            guard activeIDs.contains(check.id) else { return }
            let key = check.id + "|" + ref.namespace + "|" + ref.kind + "|" + ref.name
            var entry = groups[key] ?? InsightGroup(check: check, ref: ref, firstPod: pod)
            if entry.notes.isEmpty || entry.notes.count < 6 { entry.notes.insert(note) }
            groups[key] = entry
        }
        func count(_ check: InsightCheck, _ ref: ObsWorkloadRef) {
            let key = check.id + "|" + ref.namespace + "|" + ref.kind + "|" + ref.name
            groups[key]?.pods += 1
        }

        var podLabels: [String: [[String: String]]] = [:]

        // MARK: Pods
        for pod in input.pods {
            let phase = pod.status["phase"]?.string ?? "Unknown"
            let namespace = pod.namespace ?? ""
            if phase != "Succeeded", phase != "Failed", pod.deletionTimestamp == nil {
                podLabels[namespace, default: []].append(pod.labels)
            }
            guard phase != "Succeeded" else { continue }

            let statuses = (pod.status["containerStatuses"]?.array ?? []) + (pod.status["initContainerStatuses"]?.array ?? [])
            for status in statuses {
                let container = status["name"]?.string ?? ""
                let restartCount = status["restartCount"]?.int ?? 0
                let waiting = status.path("state", "waiting", "reason")?.string
                if waiting == "CrashLoopBackOff" {
                    add(crashLoop, pod, kind: .pod, objectKind: "Pod", detail: "Container \(container) is in back-off after \(restartCount) restart\(restartCount == 1 ? "" : "s")", suffix: container)
                } else if let waiting, ["ImagePullBackOff", "ErrImagePull", "InvalidImageName"].contains(waiting) {
                    add(imagePull, pod, kind: .pod, objectKind: "Pod", detail: "\(waiting): container \(container) cannot pull \(status["image"]?.string ?? "its image")", suffix: container)
                } else if restartCount > 5 {
                    add(restarts, pod, kind: .pod, objectKind: "Pod", detail: "Container \(container) restarted \(restartCount) times", suffix: container)
                }
                if status.path("lastState", "terminated", "reason")?.string == "OOMKilled" || status.path("state", "terminated", "reason")?.string == "OOMKilled" {
                    add(oomKilled, pod, kind: .pod, objectKind: "Pod", detail: "Container \(container) exceeded its memory limit (restart \(restartCount))", suffix: container)
                }
            }
            if phase == "Pending", let created = pod.creationTimestamp, input.now.timeIntervalSince(created) > 300 {
                let scheduled = (pod.status["conditions"]?.array ?? []).first { $0["type"]?.string == "PodScheduled" }
                var reason = "Waiting for \(KubeDate.duration(input.now.timeIntervalSince(created)))"
                if scheduled?["status"]?.string == "False", let message = scheduled?["message"]?.string {
                    reason += ": " + message
                } else if pod.spec["nodeName"]?.string == nil {
                    reason += ", not scheduled to a node"
                }
                add(pending, pod, kind: .pod, objectKind: "Pod", detail: reason)
            }

            guard phase == "Running" || phase == "Pending" else { continue }
            let system = ObsKube.systemNamespaces.contains(namespace)
            let ref = ObsKube.workload(of: pod)
            let managed = ref.kind != "Pod" && ref.kind != "Job"
            var hit: Set<String> = []
            for container in pod.spec["containers"]?.array ?? [] {
                let name = container["name"]?.string ?? ""
                let requests = container.path("resources", "requests")?.object ?? [:]
                let limits = container.path("resources", "limits")?.object ?? [:]
                let hasCPU = requests["cpu"] != nil || limits["cpu"] != nil
                let hasMemory = requests["memory"] != nil || limits["memory"] != nil
                if !hasCPU || !hasMemory {
                    group(noRequests, pod, ref, name + (hasCPU ? ": no memory request" : (hasMemory ? ": no CPU request" : ": no requests")))
                    hit.insert(noRequests.id)
                }
                if limits["memory"] == nil {
                    group(noLimits, pod, ref, name)
                    hit.insert(noLimits.id)
                }
                if let image = container["image"]?.string, usesFloatingTag(image) {
                    group(latestTag, pod, ref, image)
                    hit.insert(latestTag.id)
                }
                if !system, container.path("securityContext", "privileged")?.bool == true {
                    group(privileged, pod, ref, name)
                    hit.insert(privileged.id)
                }
                if managed, container["livenessProbe"] == nil, container["readinessProbe"] == nil {
                    group(noProbes, pod, ref, name)
                    hit.insert(noProbes.id)
                }
            }
            if !system {
                if pod.spec["hostNetwork"]?.bool == true {
                    group(hostNetwork, pod, ref, "hostNetwork: true")
                    hit.insert(hostNetwork.id)
                }
                let account = pod.spec["serviceAccountName"]?.string ?? "default"
                if account == "default" {
                    group(defaultAccount, pod, ref, "serviceAccountName: default")
                    hit.insert(defaultAccount.id)
                }
            }
            for check in checks where hit.contains(check.id) { count(check, ref) }
        }

        for entry in groups.values {
            let notes = entry.notes.sorted()
            var detail = entry.ref.kind == "Pod" ? "" : "\(entry.pods) pod\(entry.pods == 1 ? "" : "s") · "
            detail += notes.prefix(3).joined(separator: ", ")
            if notes.count > 3 { detail += ", …" }
            if let (object, kind) = workloadIndex[entry.ref] {
                add(entry.check, object, kind: kind, objectKind: entry.ref.kind, detail: detail)
            } else if activeIDs.contains(entry.check.id) {
                findings.append(InsightFinding(
                    id: entry.check.id + "|" + entry.ref.namespace + "|" + entry.ref.kind + "|" + entry.ref.name,
                    check: entry.check,
                    severity: entry.check.severity,
                    kind: .pod,
                    objectID: entry.firstPod.id,
                    objectKind: entry.ref.kind,
                    objectName: entry.ref.name,
                    namespace: entry.ref.namespace,
                    detail: detail
                ))
            }
        }

        // MARK: Workloads
        for deployment in input.deployments {
            let namespace = deployment.namespace ?? ""
            let desired = deployment.spec["replicas"]?.int ?? 1
            let available = deployment.status["availableReplicas"]?.int ?? 0
            if desired > 0, available < desired {
                add(unavailable, deployment, kind: .deployment, objectKind: "Deployment", detail: "\(available) of \(desired) replicas available", severity: available == 0 ? .critical : .warning)
            }
            if desired == 1 {
                add(singleReplica, deployment, kind: .deployment, objectKind: "Deployment", detail: "spec.replicas is 1")
            }
            if desired > 1, !ObsKube.systemNamespaces.contains(namespace) {
                let labels = deployment.spec.path("template", "metadata", "labels")?.object.compactMapValues(\.string) ?? [:]
                let covered = input.budgets.contains { budget in
                    guard (budget.namespace ?? "") == namespace else { return false }
                    let match = budget.spec.path("selector", "matchLabels")?.object.compactMapValues(\.string) ?? [:]
                    let expressions = budget.spec.path("selector", "matchExpressions")?.array ?? []
                    if match.isEmpty { return !expressions.isEmpty }
                    return match.allSatisfy { labels[$0.key] == $0.value }
                }
                if !covered {
                    add(noBudget, deployment, kind: .deployment, objectKind: "Deployment", detail: "\(desired) replicas, no budget selects them")
                }
            }
        }
        for set in input.statefulSets {
            let desired = set.spec["replicas"]?.int ?? 1
            let ready = set.status["readyReplicas"]?.int ?? 0
            if desired > 0, ready < desired {
                add(unavailable, set, kind: .statefulSet, objectKind: "StatefulSet", detail: "\(ready) of \(desired) replicas ready", severity: ready == 0 ? .critical : .warning)
            }
        }
        for set in input.daemonSets {
            let desired = set.status["desiredNumberScheduled"]?.int ?? 0
            let ready = set.status["numberReady"]?.int ?? 0
            if desired > 0, ready < desired {
                add(unavailable, set, kind: .daemonSet, objectKind: "DaemonSet", detail: "Ready on \(ready) of \(desired) nodes", severity: ready == 0 ? .critical : .warning)
            }
        }

        // MARK: Nodes
        for node in input.nodes {
            let conditions = node.conditions
            let ready = conditions.first { $0.type == "Ready" }
            if ready?.status != "True" {
                add(nodeNotReady, node, kind: .node, objectKind: "Node", detail: ready?.message ?? ready?.reason ?? "The kubelet is not reporting Ready")
            }
            if node.spec["unschedulable"]?.bool == true {
                add(nodeCordoned, node, kind: .node, objectKind: "Node", detail: "Scheduling is disabled")
            }
            for pressure in ["MemoryPressure", "DiskPressure", "PIDPressure"] {
                if let condition = conditions.first(where: { $0.type == pressure }), condition.status == "True" {
                    add(nodePressure, node, kind: .node, objectKind: "Node", detail: condition.message ?? pressure, suffix: pressure)
                }
            }
        }

        // MARK: Storage, network, autoscaling
        for claim in input.claims {
            let phase = claim.status["phase"]?.string ?? "Unknown"
            if phase != "Bound" {
                let size = claim.spec.path("resources", "requests", "storage")?.string ?? "?"
                let storageClass = claim.spec["storageClassName"]?.string ?? "default class"
                add(claimUnbound, claim, kind: .persistentVolumeClaim, objectKind: "PersistentVolumeClaim", detail: "\(phase) · \(size) from \(storageClass)", severity: phase == "Lost" ? .critical : .warning)
            }
        }
        var serviceNames = Set<String>()
        for service in input.services {
            let namespace = service.namespace ?? ""
            serviceNames.insert(namespace + "/" + service.name)
            let selector = service.spec["selector"]?.object.compactMapValues(\.string) ?? [:]
            guard !selector.isEmpty, service.spec["type"]?.string != "ExternalName" else { continue }
            let matched = (podLabels[namespace] ?? []).contains { labels in selector.allSatisfy { labels[$0.key] == $0.value } }
            if !matched {
                let text = selector.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
                add(serviceNoPods, service, kind: .service, objectKind: "Service", detail: "Selector \(text) matches no running pod")
            }
        }
        for autoscaler in input.autoscalers {
            let maximum = autoscaler.spec["maxReplicas"]?.int ?? 0
            let current = autoscaler.status["currentReplicas"]?.int ?? 0
            if maximum > 0, current >= maximum {
                let target = autoscaler.spec.path("scaleTargetRef", "name")?.string ?? "its target"
                add(autoscalerAtMax, autoscaler, kind: .horizontalPodAutoscaler, objectKind: "HorizontalPodAutoscaler", detail: "\(current) of \(maximum) replicas for \(target)")
            }
        }
        for ingress in input.ingresses {
            let namespace = ingress.namespace ?? ""
            var backends: [String] = []
            if let name = ingress.spec.path("defaultBackend", "service", "name")?.string { backends.append(name) }
            for rule in ingress.spec["rules"]?.array ?? [] {
                for path in rule.path("http", "paths")?.array ?? [] {
                    if let name = path.path("backend", "service", "name")?.string { backends.append(name) }
                }
            }
            let missing = Set(backends).filter { !serviceNames.contains(namespace + "/" + $0) }.sorted()
            if !missing.isEmpty {
                add(ingressBackend, ingress, kind: .ingress, objectKind: "Ingress", detail: "Missing Service: \(missing.joined(separator: ", "))")
            }
        }

        findings.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity.rawValue < rhs.severity.rawValue }
            if lhs.check.title != rhs.check.title { return lhs.check.title < rhs.check.title }
            if lhs.namespace != rhs.namespace { return (lhs.namespace ?? "") < (rhs.namespace ?? "") }
            return lhs.objectName < rhs.objectName
        }
        let failing = Set(findings.map(\.check.id))
        report.checksRun = active.count
        report.checksPassed = active.filter { !failing.contains($0.id) }.count
        for finding in findings {
            switch finding.severity {
            case .critical: report.critical += 1
            case .warning: report.warning += 1
            case .info: report.info += 1
            }
        }
        report.findings = findings
        return report
    }
}
