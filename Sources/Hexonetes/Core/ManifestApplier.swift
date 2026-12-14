import Foundation
import HexoKit

/// Applies multi-document YAML with server-side apply, in dependency order (namespaces and CRDs first).
enum ManifestApplier {
    struct Outcome: Identifiable {
        let id = UUID()
        let message: String
        let succeeded: Bool
    }

    static func apply(_ yaml: String, session: ClusterSession, dryRun: Bool, namespaceOverride: String? = nil) async -> [Outcome] {
        let documents: [JSONValue]
        do {
            documents = try YAMLCoding.decodeAll(yaml)
        } catch {
            return [Outcome(message: "YAML parse error: \(error.localizedDescription)", succeeded: false)]
        }
        let expanded = documents.flatMap { document -> [JSONValue] in
            if document["kind"]?.string?.hasSuffix("List") == true, let items = document["items"]?.array { return items }
            return [document]
        }.filter { !$0.isNull && $0["kind"] != nil }
        if expanded.isEmpty {
            return [Outcome(message: "Nothing to apply: no documents with a kind.", succeeded: false)]
        }
        var results: [Outcome] = []
        for document in expanded.sorted(by: { priority($0) < priority($1) }) {
            let object = KubeObject(document)
            let label = "\(object.kind)/\(object.name)"
            guard let kind = session.resolveKind(apiVersion: object.apiVersion, kind: object.kind) else {
                results.append(Outcome(message: "\(label): unknown kind \(object.apiVersion) \(object.kind). Is the CRD installed?", succeeded: false))
                continue
            }
            do {
                let namespace = namespaceOverride ?? object.namespace ?? session.namespace ?? session.profile.namespace
                var body = document
                if let namespaceOverride, kind.namespaced {
                    body = body.setting(["metadata", "namespace"], to: .string(namespaceOverride))
                }
                let applied = try await session.client.apply(body, kind: kind, namespace: kind.namespaced ? namespace : nil, dryRun: dryRun)
                results.append(Outcome(message: "\(label) \(dryRun ? "validated" : "applied")\(applied.namespace.map { " in \($0)" } ?? "")", succeeded: true))
            } catch {
                results.append(Outcome(message: "\(label): \(error.localizedDescription)", succeeded: false))
            }
        }
        return results
    }

    private static func priority(_ document: JSONValue) -> Int {
        switch document["kind"]?.string ?? "" {
        case "Namespace": 0
        case "CustomResourceDefinition": 1
        case "ServiceAccount", "Role", "ClusterRole", "RoleBinding", "ClusterRoleBinding", "PriorityClass", "StorageClass": 2
        case "Secret", "ConfigMap", "PersistentVolume", "PersistentVolumeClaim", "ResourceQuota", "LimitRange": 3
        case "Service": 4
        default: 5
        }
    }
}
