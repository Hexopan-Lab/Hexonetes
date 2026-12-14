import Foundation

public struct ResourceKind: Sendable, Hashable, Identifiable, Codable {
    public let group: String
    public let version: String
    public let plural: String
    public let kind: String
    public let namespaced: Bool
    public var verbs: [String]
    public var shortNames: [String]

    public init(group: String, version: String, plural: String, kind: String, namespaced: Bool, verbs: [String] = ResourceKind.allVerbs, shortNames: [String] = []) {
        self.group = group
        self.version = version
        self.plural = plural
        self.kind = kind
        self.namespaced = namespaced
        self.verbs = verbs
        self.shortNames = shortNames
    }

    public static let allVerbs = ["get", "list", "watch", "create", "update", "patch", "delete", "deletecollection"]

    public var id: String { "\(group)/\(version)/\(plural)" }
    public var apiVersion: String { group.isEmpty ? version : "\(group)/\(version)" }
    public var groupDisplay: String { group.isEmpty ? "core" : group }
    public var isWatchable: Bool { verbs.contains("watch") }
    public var isListable: Bool { verbs.contains("list") }

    public func collectionPath(namespace: String?) -> String {
        let base = group.isEmpty ? "/api/\(version)" : "/apis/\(group)/\(version)"
        if namespaced, let namespace, !namespace.isEmpty {
            return "\(base)/namespaces/\(namespace)/\(plural)"
        }
        return "\(base)/\(plural)"
    }

    public func objectPath(name: String, namespace: String?) -> String {
        "\(collectionPath(namespace: namespace))/\(name)"
    }

    public func matches(_ object: KubeObject) -> Bool {
        object.kind == kind && object.apiVersion == apiVersion
    }
}

public extension ResourceKind {
    static let pod = ResourceKind(group: "", version: "v1", plural: "pods", kind: "Pod", namespaced: true, shortNames: ["po"])
    static let service = ResourceKind(group: "", version: "v1", plural: "services", kind: "Service", namespaced: true, shortNames: ["svc"])
    static let configMap = ResourceKind(group: "", version: "v1", plural: "configmaps", kind: "ConfigMap", namespaced: true, shortNames: ["cm"])
    static let secret = ResourceKind(group: "", version: "v1", plural: "secrets", kind: "Secret", namespaced: true)
    static let namespace = ResourceKind(group: "", version: "v1", plural: "namespaces", kind: "Namespace", namespaced: false, shortNames: ["ns"])
    static let node = ResourceKind(group: "", version: "v1", plural: "nodes", kind: "Node", namespaced: false, shortNames: ["no"])
    static let event = ResourceKind(group: "", version: "v1", plural: "events", kind: "Event", namespaced: true, shortNames: ["ev"])
    static let persistentVolume = ResourceKind(group: "", version: "v1", plural: "persistentvolumes", kind: "PersistentVolume", namespaced: false, shortNames: ["pv"])
    static let persistentVolumeClaim = ResourceKind(group: "", version: "v1", plural: "persistentvolumeclaims", kind: "PersistentVolumeClaim", namespaced: true, shortNames: ["pvc"])
    static let serviceAccount = ResourceKind(group: "", version: "v1", plural: "serviceaccounts", kind: "ServiceAccount", namespaced: true, shortNames: ["sa"])
    static let endpoints = ResourceKind(group: "", version: "v1", plural: "endpoints", kind: "Endpoints", namespaced: true, shortNames: ["ep"])
    static let resourceQuota = ResourceKind(group: "", version: "v1", plural: "resourcequotas", kind: "ResourceQuota", namespaced: true, shortNames: ["quota"])
    static let limitRange = ResourceKind(group: "", version: "v1", plural: "limitranges", kind: "LimitRange", namespaced: true, shortNames: ["limits"])
    static let replicationController = ResourceKind(group: "", version: "v1", plural: "replicationcontrollers", kind: "ReplicationController", namespaced: true, shortNames: ["rc"])

    static let deployment = ResourceKind(group: "apps", version: "v1", plural: "deployments", kind: "Deployment", namespaced: true, shortNames: ["deploy"])
    static let statefulSet = ResourceKind(group: "apps", version: "v1", plural: "statefulsets", kind: "StatefulSet", namespaced: true, shortNames: ["sts"])
    static let daemonSet = ResourceKind(group: "apps", version: "v1", plural: "daemonsets", kind: "DaemonSet", namespaced: true, shortNames: ["ds"])
    static let replicaSet = ResourceKind(group: "apps", version: "v1", plural: "replicasets", kind: "ReplicaSet", namespaced: true, shortNames: ["rs"])
    static let job = ResourceKind(group: "batch", version: "v1", plural: "jobs", kind: "Job", namespaced: true)
    static let cronJob = ResourceKind(group: "batch", version: "v1", plural: "cronjobs", kind: "CronJob", namespaced: true, shortNames: ["cj"])

    static let ingress = ResourceKind(group: "networking.k8s.io", version: "v1", plural: "ingresses", kind: "Ingress", namespaced: true, shortNames: ["ing"])
    static let ingressClass = ResourceKind(group: "networking.k8s.io", version: "v1", plural: "ingressclasses", kind: "IngressClass", namespaced: false)
    static let networkPolicy = ResourceKind(group: "networking.k8s.io", version: "v1", plural: "networkpolicies", kind: "NetworkPolicy", namespaced: true, shortNames: ["netpol"])
    static let endpointSlice = ResourceKind(group: "discovery.k8s.io", version: "v1", plural: "endpointslices", kind: "EndpointSlice", namespaced: true)

    static let storageClass = ResourceKind(group: "storage.k8s.io", version: "v1", plural: "storageclasses", kind: "StorageClass", namespaced: false, shortNames: ["sc"])
    static let csiDriver = ResourceKind(group: "storage.k8s.io", version: "v1", plural: "csidrivers", kind: "CSIDriver", namespaced: false)

    static let role = ResourceKind(group: "rbac.authorization.k8s.io", version: "v1", plural: "roles", kind: "Role", namespaced: true)
    static let roleBinding = ResourceKind(group: "rbac.authorization.k8s.io", version: "v1", plural: "rolebindings", kind: "RoleBinding", namespaced: true)
    static let clusterRole = ResourceKind(group: "rbac.authorization.k8s.io", version: "v1", plural: "clusterroles", kind: "ClusterRole", namespaced: false)
    static let clusterRoleBinding = ResourceKind(group: "rbac.authorization.k8s.io", version: "v1", plural: "clusterrolebindings", kind: "ClusterRoleBinding", namespaced: false)

    static let horizontalPodAutoscaler = ResourceKind(group: "autoscaling", version: "v2", plural: "horizontalpodautoscalers", kind: "HorizontalPodAutoscaler", namespaced: true, shortNames: ["hpa"])
    static let podDisruptionBudget = ResourceKind(group: "policy", version: "v1", plural: "poddisruptionbudgets", kind: "PodDisruptionBudget", namespaced: true, shortNames: ["pdb"])
    static let priorityClass = ResourceKind(group: "scheduling.k8s.io", version: "v1", plural: "priorityclasses", kind: "PriorityClass", namespaced: false, shortNames: ["pc"])
    static let runtimeClass = ResourceKind(group: "node.k8s.io", version: "v1", plural: "runtimeclasses", kind: "RuntimeClass", namespaced: false)
    static let lease = ResourceKind(group: "coordination.k8s.io", version: "v1", plural: "leases", kind: "Lease", namespaced: true)
    static let customResourceDefinition = ResourceKind(group: "apiextensions.k8s.io", version: "v1", plural: "customresourcedefinitions", kind: "CustomResourceDefinition", namespaced: false, shortNames: ["crd", "crds"])
    static let mutatingWebhook = ResourceKind(group: "admissionregistration.k8s.io", version: "v1", plural: "mutatingwebhookconfigurations", kind: "MutatingWebhookConfiguration", namespaced: false)
    static let validatingWebhook = ResourceKind(group: "admissionregistration.k8s.io", version: "v1", plural: "validatingwebhookconfigurations", kind: "ValidatingWebhookConfiguration", namespaced: false)
    static let apiService = ResourceKind(group: "apiregistration.k8s.io", version: "v1", plural: "apiservices", kind: "APIService", namespaced: false)
    static let certificateSigningRequest = ResourceKind(group: "certificates.k8s.io", version: "v1", plural: "certificatesigningrequests", kind: "CertificateSigningRequest", namespaced: false, shortNames: ["csr"])

    static let podMetrics = ResourceKind(group: "metrics.k8s.io", version: "v1beta1", plural: "pods", kind: "PodMetrics", namespaced: true, verbs: ["get", "list"])
    static let nodeMetrics = ResourceKind(group: "metrics.k8s.io", version: "v1beta1", plural: "nodes", kind: "NodeMetrics", namespaced: false, verbs: ["get", "list"])
}

public struct ResourceCategory: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let symbol: String
    public let kinds: [ResourceKind]

    public static let builtIn: [ResourceCategory] = [
        ResourceCategory(id: "workloads", title: "Workloads", symbol: "shippingbox", kinds: [.pod, .deployment, .statefulSet, .daemonSet, .replicaSet, .job, .cronJob, .replicationController]),
        ResourceCategory(id: "network", title: "Network", symbol: "network", kinds: [.service, .ingress, .ingressClass, .networkPolicy, .endpoints, .endpointSlice]),
        ResourceCategory(id: "config", title: "Config", symbol: "slider.horizontal.3", kinds: [.configMap, .secret, .resourceQuota, .limitRange, .horizontalPodAutoscaler, .podDisruptionBudget, .priorityClass, .runtimeClass, .lease]),
        ResourceCategory(id: "storage", title: "Storage", symbol: "externaldrive", kinds: [.persistentVolumeClaim, .persistentVolume, .storageClass, .csiDriver]),
        ResourceCategory(id: "access", title: "Access Control", symbol: "lock.shield", kinds: [.serviceAccount, .role, .roleBinding, .clusterRole, .clusterRoleBinding, .certificateSigningRequest]),
        ResourceCategory(id: "cluster", title: "Cluster", symbol: "server.rack", kinds: [.node, .namespace, .event, .apiService, .mutatingWebhook, .validatingWebhook]),
        ResourceCategory(id: "extensions", title: "Extensions", symbol: "puzzlepiece.extension", kinds: [.customResourceDefinition]),
    ]
}
