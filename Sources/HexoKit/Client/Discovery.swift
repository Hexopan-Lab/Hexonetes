import Foundation

public struct DiscoveryResult: Sendable {
    public let kinds: [ResourceKind]

    public var customGroups: [(group: String, kinds: [ResourceKind])] {
        let builtInIDs = Set(ResourceCategory.builtIn.flatMap(\.kinds).map(\.id))
        let builtInGroups: Set<String> = [
            "", "apps", "batch", "autoscaling", "policy", "networking.k8s.io", "storage.k8s.io", "rbac.authorization.k8s.io",
            "apiextensions.k8s.io", "admissionregistration.k8s.io", "apiregistration.k8s.io", "certificates.k8s.io",
            "coordination.k8s.io", "discovery.k8s.io", "events.k8s.io", "flowcontrol.apiserver.k8s.io", "node.k8s.io",
            "scheduling.k8s.io", "authentication.k8s.io", "authorization.k8s.io", "metrics.k8s.io", "resource.k8s.io",
            "internal.apiserver.k8s.io", "storagemigration.k8s.io",
        ]
        let custom = kinds.filter { !builtInIDs.contains($0.id) && !builtInGroups.contains($0.group) && $0.isListable }
        return Dictionary(grouping: custom, by: \.group)
            .map { (group: $0.key, kinds: $0.value.sorted { $0.kind < $1.kind }) }
            .sorted { $0.group < $1.group }
    }

    public func kind(forAPIVersion apiVersion: String, kind: String) -> ResourceKind? {
        let group = apiVersion.contains("/") ? String(apiVersion.split(separator: "/")[0]) : ""
        return kinds.first { $0.apiVersion == apiVersion && $0.kind == kind }
            ?? kinds.first { $0.kind == kind && $0.group == group }
    }

    public func search(_ term: String) -> [ResourceKind] {
        let needle = term.lowercased()
        return kinds.filter {
            $0.plural.contains(needle) || $0.kind.lowercased().contains(needle) || $0.shortNames.contains(needle)
        }
    }
}

public extension KubeClient {
    func discover() async throws -> DiscoveryResult {
        var kinds: [ResourceKind] = []
        let core = try await json(path: "/api/v1")
        kinds.append(contentsOf: Self.parseResources(core, group: "", version: "v1"))

        let groups = try await json(path: "/apis")
        let versions: [(String, String)] = (groups["groups"]?.array ?? []).compactMap { group in
            guard let name = group["name"]?.string,
                  let version = group.path("preferredVersion", "version")?.string ?? group["versions"]?[0]?["version"]?.string else { return nil }
            return (name, version)
        }
        try await withThrowingTaskGroup(of: [ResourceKind].self) { taskGroup in
            for (group, version) in versions {
                taskGroup.addTask {
                    do {
                        let resources = try await self.json(path: "/apis/\(group)/\(version)")
                        return Self.parseResources(resources, group: group, version: version)
                    } catch {
                        return []
                    }
                }
            }
            for try await batch in taskGroup {
                kinds.append(contentsOf: batch)
            }
        }
        return DiscoveryResult(kinds: kinds.sorted { $0.id < $1.id })
    }

    private static func parseResources(_ json: JSONValue, group: String, version: String) -> [ResourceKind] {
        (json["resources"]?.array ?? []).compactMap { resource in
            guard let name = resource["name"]?.string, !name.contains("/"), let kind = resource["kind"]?.string else { return nil }
            return ResourceKind(
                group: group,
                version: version,
                plural: name,
                kind: kind,
                namespaced: resource["namespaced"]?.bool ?? false,
                verbs: (resource["verbs"]?.array ?? []).compactMap(\.string),
                shortNames: (resource["shortNames"]?.array ?? []).compactMap(\.string)
            )
        }
    }
}
