import Foundation

public enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if value.rounded() == value, abs(value) < 1e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public subscript(key: String) -> JSONValue? {
        guard case .object(let dict) = self else { return nil }
        return dict[key]
    }

    public subscript(index: Int) -> JSONValue? {
        guard case .array(let items) = self, items.indices.contains(index) else { return nil }
        return items[index]
    }

    public func path(_ keys: String...) -> JSONValue? {
        path(keys)
    }

    public func path(_ keys: [String]) -> JSONValue? {
        var current: JSONValue? = self
        for key in keys {
            current = current?[key]
        }
        return current
    }

    public var string: String? {
        switch self {
        case .string(let value): value
        case .number(let value): value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        case .bool(let value): String(value)
        default: nil
        }
    }

    public var int: Int? {
        switch self {
        case .number(let value): Int(exactly: value.rounded(.towardZero))
        case .string(let value): Int(value)
        default: nil
        }
    }

    public var double: Double? {
        switch self {
        case .number(let value): value
        case .string(let value): Double(value)
        default: nil
        }
    }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var array: [JSONValue] {
        if case .array(let value) = self { return value }
        return []
    }

    public var object: [String: JSONValue] {
        if case .object(let value) = self { return value }
        return [:]
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public func setting(_ keys: [String], to value: JSONValue) -> JSONValue {
        guard let first = keys.first else { return value }
        var dict = object
        dict[first] = (dict[first] ?? .object([:])).setting(Array(keys.dropFirst()), to: value)
        return .object(dict)
    }

    public func removing(_ keys: [String]) -> JSONValue {
        guard let first = keys.first else { return self }
        var dict = object
        if keys.count == 1 {
            dict.removeValue(forKey: first)
        } else if let child = dict[first] {
            dict[first] = child.removing(Array(keys.dropFirst()))
        }
        return .object(dict)
    }

    public var foundationValue: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): value.rounded() == value && abs(value) < 1e15 ? Int(value) as Any : value as Any
        case .string(let value): value
        case .array(let value): value.map(\.foundationValue)
        case .object(let value): value.mapValues(\.foundationValue)
        }
    }

    public init(foundation value: Any?) {
        switch value {
        case nil, is NSNull: self = .null
        case let value as Bool where type(of: value) == Bool.self: self = .bool(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else {
                self = .number(value.doubleValue)
            }
        case let value as Int: self = .number(Double(value))
        case let value as Double: self = .number(value)
        case let value as String: self = .string(value)
        case let value as Date: self = .string(ISO8601DateFormatter().string(from: value))
        case let value as [Any?]: self = .array(value.map { JSONValue(foundation: $0) })
        case let value as [String: Any?]: self = .object(value.mapValues { JSONValue(foundation: $0) })
        case let value as [AnyHashable: Any?]:
            self = .object(Dictionary(value.map { ("\($0.key)", JSONValue(foundation: $0.value)) }, uniquingKeysWith: { $1 }))
        default: self = .string("\(value!)")
        }
    }
}

public extension JSONValue {
    /// Parses JSON data. Several times faster than decoding through Codable, which matters for
    /// large lists and busy watch streams.
    static func parse(_ data: Data) throws -> JSONValue {
        convert(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    private static let booleanTypeID = CFBooleanGetTypeID()

    private static func convert(_ value: Any) -> JSONValue {
        if let dictionary = value as? NSDictionary {
            var result = [String: JSONValue](minimumCapacity: dictionary.count)
            for (key, child) in dictionary {
                if let key = key as? String { result[key] = convert(child) }
            }
            return .object(result)
        }
        if let array = value as? NSArray {
            var result: [JSONValue] = []
            result.reserveCapacity(array.count)
            for child in array { result.append(convert(child)) }
            return .array(result)
        }
        if let string = value as? NSString { return .string(string as String) }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == booleanTypeID ? .bool(number.boolValue) : .number(number.doubleValue)
        }
        return .null
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

public enum JSONCoding {
    public static let decoder = JSONDecoder()
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    public static let prettyEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return encoder
    }()
}
