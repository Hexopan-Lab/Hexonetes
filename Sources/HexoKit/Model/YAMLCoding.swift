import Foundation
import Yams

public enum YAMLCoding {
    private static let topOrder = ["apiVersion", "kind", "metadata", "spec", "data", "stringData", "type", "rules", "roleRef", "subjects", "status"]
    private static let metadataOrder = ["name", "generateName", "namespace", "labels", "annotations", "ownerReferences", "finalizers", "uid", "resourceVersion", "generation", "creationTimestamp", "deletionTimestamp"]
    private static let containerOrder = ["name", "image", "imagePullPolicy", "command", "args", "ports", "env", "envFrom", "resources", "volumeMounts"]

    public static func decodeAll(_ yaml: String) throws -> [JSONValue] {
        try Yams.load_all(yaml: yaml).compactMap { document in
            let value = JSONValue(foundation: document)
            return value.isNull ? nil : value
        }
    }

    public static func decode(_ yaml: String) throws -> JSONValue {
        JSONValue(foundation: try Yams.load(yaml: yaml))
    }

    public static func encode(_ value: JSONValue) -> String {
        do {
            return try Yams.serialize(node: node(for: value, parentKey: nil), indent: 2, width: -1, allowUnicode: true)
        } catch {
            return "# failed to render YAML: \(error.localizedDescription)"
        }
    }

    public static func encodeAll(_ values: [JSONValue]) -> String {
        values.map(encode).joined(separator: "---\n")
    }

    private static func node(for value: JSONValue, parentKey: String?) -> Node {
        switch value {
        case .null:
            return Node("null", Tag(.null))
        case .bool(let flag):
            return Node(flag ? "true" : "false", Tag(.bool))
        case .number(let number):
            if number.rounded() == number, abs(number) < 1e15 {
                return Node(String(Int64(number)), Tag(.int))
            }
            return Node(String(number), Tag(.float))
        case .string(let text):
            if text.contains("\n") {
                return Node(text, Tag(.str), .literal)
            }
            let ambiguous = Resolver.default.resolveTag(of: Node(text)) != .str || text.isEmpty
            return Node(text, Tag(.str), ambiguous ? .singleQuoted : .any)
        case .array(let items):
            return Node(items.map { node(for: $0, parentKey: parentKey) })
        case .object(let dict):
            let pairs = orderedKeys(dict.keys, parentKey: parentKey).map { key in
                (Node(key), node(for: dict[key]!, parentKey: key))
            }
            return Node(pairs)
        }
    }

    private static func orderedKeys(_ keys: Dictionary<String, JSONValue>.Keys, parentKey: String?) -> [String] {
        let preferred: [String] = switch parentKey {
        case nil: topOrder
        case "metadata": metadataOrder
        case "containers", "initContainers": containerOrder
        default: []
        }
        return keys.sorted { lhs, rhs in
            let left = preferred.firstIndex(of: lhs) ?? Int.max
            let right = preferred.firstIndex(of: rhs) ?? Int.max
            return left == right ? lhs < rhs : left < right
        }
    }
}
