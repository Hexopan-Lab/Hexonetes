import Foundation

public struct KubeObject: Sendable, Hashable, Identifiable {
    public var raw: JSONValue

    public init(_ raw: JSONValue) {
        self.raw = raw
    }

    public var id: String { uid ?? "\(namespace ?? "_")/\(name)" }
    public var apiVersion: String { raw["apiVersion"]?.string ?? "" }
    public var kind: String { raw["kind"]?.string ?? "" }
    public var metadata: JSONValue { raw["metadata"] ?? .object([:]) }
    public var name: String { metadata["name"]?.string ?? "" }
    public var namespace: String? { metadata["namespace"]?.string }
    public var uid: String? { metadata["uid"]?.string }
    public var resourceVersion: String? { metadata["resourceVersion"]?.string }
    public var labels: [String: String] { metadata["labels"]?.object.compactMapValues(\.string) ?? [:] }
    public var annotations: [String: String] { metadata["annotations"]?.object.compactMapValues(\.string) ?? [:] }
    public var spec: JSONValue { raw["spec"] ?? .object([:]) }
    public var status: JSONValue { raw["status"] ?? .object([:]) }
    public var creationTimestamp: Date? { metadata["creationTimestamp"]?.string.flatMap(KubeDate.parse) }
    public var deletionTimestamp: Date? { metadata["deletionTimestamp"]?.string.flatMap(KubeDate.parse) }
    public var ownerReferences: [JSONValue] { metadata["ownerReferences"]?.array ?? [] }

    public var age: String { creationTimestamp.map(KubeDate.age) ?? "-" }

    public subscript(path: String...) -> JSONValue? {
        raw.path(path)
    }

    public var conditions: [Condition] {
        (status["conditions"]?.array ?? []).map { item in
            Condition(
                type: item["type"]?.string ?? "",
                status: item["status"]?.string ?? "",
                reason: item["reason"]?.string,
                message: item["message"]?.string,
                lastTransition: item["lastTransitionTime"]?.string.flatMap(KubeDate.parse)
            )
        }
    }

    public func condition(_ type: String) -> Condition? {
        conditions.first { $0.type == type }
    }

    public var cleanedForEditing: JSONValue {
        raw
            .removing(["metadata", "managedFields"])
            .removing(["metadata", "uid"])
            .removing(["metadata", "creationTimestamp"])
            .removing(["metadata", "generation"])
            .removing(["metadata", "selfLink"])
            .removing(["status"])
    }

    public var withoutManagedFields: JSONValue {
        raw.removing(["metadata", "managedFields"])
    }

    public struct Condition: Sendable, Hashable, Identifiable {
        public var id: String { type }
        public let type: String
        public let status: String
        public let reason: String?
        public let message: String?
        public let lastTransition: Date?
    }
}

public struct KubeList: Sendable {
    public let items: [KubeObject]
    public let resourceVersion: String?
    public let continueToken: String?

    public init(_ raw: JSONValue) {
        let listKind = raw["kind"]?.string.map { $0.hasSuffix("List") ? String($0.dropLast(4)) : $0 }
        let listAPIVersion = raw["apiVersion"]?.string
        items = (raw["items"]?.array ?? []).map { item in
            var object = item
            if object["kind"] == nil, let listKind {
                object = object.setting(["kind"], to: .string(listKind))
            }
            if object["apiVersion"] == nil, let listAPIVersion {
                object = object.setting(["apiVersion"], to: .string(listAPIVersion))
            }
            return KubeObject(object)
        }
        resourceVersion = raw.path("metadata", "resourceVersion")?.string
        continueToken = raw.path("metadata", "continue")?.string
    }
}

public enum KubeDate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()

    public static func parse(_ text: String) -> Date? {
        plain.date(from: text) ?? fractional.date(from: text)
    }

    public static func format(_ date: Date) -> String {
        plain.string(from: date)
    }

    public static func age(_ date: Date) -> String {
        duration(Date().timeIntervalSince(date))
    }

    public static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days >= 365 { return "\(days / 365)y\((days % 365))d" }
        if days >= 2 { return "\(days)d" }
        if days >= 1 { return "\(days)d\(hours)h" }
        if hours >= 1 { return minutes > 0 ? "\(hours)h\(minutes)m" : "\(hours)h" }
        if minutes >= 1 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}
