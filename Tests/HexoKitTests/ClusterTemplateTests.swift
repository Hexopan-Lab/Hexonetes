import Foundation
import Testing
@testable import HexoKit

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_CLUSTER_CONTEXT"] != nil), .serialized)
struct ClusterTemplateTests {
    static func client() throws -> KubeClient {
        let context = ProcessInfo.processInfo.environment["HEXONETES_CLUSTER_CONTEXT"]!
        let source = KubeConfigSource(name: "test", path: "~/.kube/config", managed: false)
        let config = try KubeConfig.parse(yaml: String(contentsOf: source.url, encoding: .utf8))
        let named = try #require(config.contexts.first { $0.name == context })
        return KubeClient(profile: ClusterProfile(source: source, contextName: context, context: named.context, cluster: config.cluster(named: named.context.cluster), user: config.user(named: named.context.user), preferences: ClusterPreferences()))
    }

    static func variants(_ template: KubeTemplate) -> [[String: String]] {
        var result: [[String: String]] = [[:]]
        for parameter in template.parameters where parameter.kind == .bool {
            result.append([parameter.key: TemplateEngine.isTruthy(parameter.defaultValue) ? "false" : "true"])
        }
        for parameter in template.parameters where parameter.kind == .choice {
            for option in parameter.options where option != parameter.defaultValue {
                result.append([parameter.key: option])
            }
        }
        return result
    }

    @Test func everyTemplateVariantPassesServerDryRun() async throws {
        let client = try Self.client()
        let discovery = try await client.discover()
        for namespace in ["ml", "inference", "team-a"] {
            _ = try? await client.apply(["apiVersion": "v1", "kind": "Namespace", "metadata": ["name": .string(namespace)]], kind: .namespace, namespace: nil)
        }
        var failures: [String] = []
        var checked = 0
        for template in TemplateLibrary.builtIn {
            for values in Self.variants(template) {
                let rendered = template.render(values)
                let documents: [JSONValue]
                do {
                    documents = try YAMLCoding.decodeAll(rendered)
                } catch {
                    failures.append("\(template.id) \(values): YAML \(error)")
                    continue
                }
                for document in documents {
                    let object = KubeObject(document)
                    guard let kind = discovery.kind(forAPIVersion: object.apiVersion, kind: object.kind) else {
                        failures.append("\(template.id) \(values): unknown kind \(object.apiVersion)/\(object.kind)")
                        continue
                    }
                    do {
                        _ = try await client.apply(document, kind: kind, namespace: kind.namespaced ? (object.namespace ?? "default") : nil, dryRun: true)
                        checked += 1
                    } catch {
                        failures.append("\(template.id) \(values) \(object.kind)/\(object.name): \(error.localizedDescription)")
                    }
                }
            }
        }
        print("dry-run checked \(checked) objects")
        for id in (ProcessInfo.processInfo.environment["HEXONETES_CLUSTER_APPLY"] ?? "").split(separator: ",").map(String.init) {
            guard let template = TemplateLibrary.builtIn.first(where: { $0.id == id }) else { continue }
            for document in try YAMLCoding.decodeAll(template.render([:])) {
                let object = KubeObject(document)
                let kind = try #require(discovery.kind(forAPIVersion: object.apiVersion, kind: object.kind))
                _ = try await client.apply(document, kind: kind, namespace: kind.namespaced ? (object.namespace ?? "default") : nil)
            }
            print("applied \(id)")
        }
        for failure in failures { print("FAIL", failure) }
        #expect(failures.isEmpty)
    }
}
