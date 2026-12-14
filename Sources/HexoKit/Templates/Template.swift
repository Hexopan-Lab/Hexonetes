import Foundation

public struct TemplateParameter: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case text, number, bool, choice, multiline
    }

    public var id: String { key }
    public var key: String
    public var label: String
    public var defaultValue: String
    public var kind: Kind
    public var options: [String]
    public var help: String?

    public init(_ key: String, _ label: String, _ defaultValue: String, kind: Kind = .text, options: [String] = [], help: String? = nil) {
        self.key = key
        self.label = label
        self.defaultValue = defaultValue
        self.kind = kind
        self.options = options
        self.help = help
    }
}

public enum TemplateCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case workloads = "Workloads"
    case networking = "Networking"
    case config = "Config & Storage"
    case security = "Security & RBAC"
    case mlops = "MLOps & AI"
    case operations = "Operations"
    case custom = "My Templates"

    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .workloads: "shippingbox"
        case .networking: "network"
        case .config: "externaldrive"
        case .security: "lock.shield"
        case .mlops: "brain"
        case .operations: "wrench.and.screwdriver"
        case .custom: "star"
        }
    }
}

public struct KubeTemplate: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var category: TemplateCategory
    public var symbol: String
    public var parameters: [TemplateParameter]
    public var body: String
    public var builtIn: Bool
    public var tags: [String]

    public init(id: String, name: String, summary: String, category: TemplateCategory, symbol: String, tags: [String] = [], parameters: [TemplateParameter], body: String, builtIn: Bool = true) {
        self.id = id
        self.name = name
        self.summary = summary
        self.category = category
        self.symbol = symbol
        self.tags = tags
        self.parameters = parameters
        self.body = body
        self.builtIn = builtIn
    }

    public var defaultValues: [String: String] {
        Dictionary(parameters.map { ($0.key, $0.defaultValue) }, uniquingKeysWith: { first, _ in first })
    }

    public func render(_ values: [String: String]) -> String {
        TemplateEngine.render(body, values: defaultValues.merging(values) { $1 })
    }
}

public enum TemplateEngine {
    public struct Syntax: Sendable {
        let conditional: NSRegularExpression
        let placeholder: NSRegularExpression

        init(open: String, close: String) {
            let o = NSRegularExpression.escapedPattern(for: open)
            let c = NSRegularExpression.escapedPattern(for: close)
            let firstClose = NSRegularExpression.escapedPattern(for: String(close.prefix(1)))
            conditional = try! NSRegularExpression(pattern: o + #"#if\s+(!?)([A-Za-z0-9_]+)\s*"# + c + #"\n?(.*?)"# + o + "/if" + c + #"\n?"#, options: [.dotMatchesLineSeparators])
            placeholder = try! NSRegularExpression(pattern: o + #"\s*([A-Za-z0-9_]+)(?::([^"# + firstClose + #"]*))?\s*"# + c)
        }

        public static let braces = Syntax(open: "{{", close: "}}")
        public static let brackets = Syntax(open: "[[", close: "]]")
    }

    public static func render(_ body: String, values: [String: String], syntax: Syntax = .braces) -> String {
        var output = body
        while let match = syntax.conditional.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)) {
            let negate = Range(match.range(at: 1), in: output).map { !output[$0].isEmpty } ?? false
            let key = Range(match.range(at: 2), in: output).map { String(output[$0]) } ?? ""
            let inner = Range(match.range(at: 3), in: output).map { String(output[$0]) } ?? ""
            let replacement = isTruthy(values[key]) != negate ? inner : ""
            output.replaceSubrange(Range(match.range, in: output)!, with: replacement)
        }
        for match in syntax.placeholder.matches(in: output, range: NSRange(output.startIndex..., in: output)).reversed() {
            guard let whole = Range(match.range, in: output), let keyRange = Range(match.range(at: 1), in: output) else { continue }
            let key = String(output[keyRange])
            let fallback = Range(match.range(at: 2), in: output).map { String(output[$0]) }
            output.replaceSubrange(whole, with: values[key] ?? fallback ?? "")
        }
        return output
    }

    public static func detectParameters(in body: String, syntax: Syntax = .braces) -> [TemplateParameter] {
        var seen = Set<String>()
        var parameters: [TemplateParameter] = []
        for match in syntax.placeholder.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let keyRange = Range(match.range(at: 1), in: body) else { continue }
            let key = String(body[keyRange])
            guard seen.insert(key).inserted else { continue }
            let fallback = Range(match.range(at: 2), in: body).map { String(body[$0]) } ?? ""
            parameters.append(TemplateParameter(key, key.replacingOccurrences(of: "_", with: " ").capitalized, fallback))
        }
        for match in syntax.conditional.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let keyRange = Range(match.range(at: 2), in: body) else { continue }
            let key = String(body[keyRange])
            guard seen.insert(key).inserted else { continue }
            parameters.append(TemplateParameter(key, key.replacingOccurrences(of: "_", with: " ").capitalized, "false", kind: .bool))
        }
        return parameters
    }

    static func isTruthy(_ value: String?) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return !(value.isEmpty || value == "false" || value == "0" || value == "no")
    }
}

public final class TemplateStore: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var custom: [KubeTemplate]

    public init(directory: URL = KubeConfigStore.defaultDirectory) {
        url = directory.appendingPathComponent("templates.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        custom = (try? JSONCoding.decoder.decode([KubeTemplate].self, from: Data(contentsOf: url))) ?? []
    }

    public var all: [KubeTemplate] { TemplateLibrary.builtIn + lock.withLock { custom } }
    public var customTemplates: [KubeTemplate] { lock.withLock { custom } }

    public func save(_ template: KubeTemplate) throws {
        var item = template
        item.builtIn = false
        item.category = .custom
        lock.withLock {
            custom.removeAll { $0.id == item.id }
            custom.append(item)
        }
        try persist()
    }

    public func delete(_ id: String) throws {
        lock.withLock { custom.removeAll { $0.id == id } }
        try persist()
    }

    private func persist() throws {
        let snapshot = lock.withLock { custom }
        try JSONCoding.prettyEncoder.encode(snapshot).write(to: url, options: .atomic)
    }
}
