import Foundation

public struct KubeConfigSource: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String
    public var managed: Bool
    public var addedAt: Date

    public init(id: UUID = UUID(), name: String, path: String, managed: Bool, addedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.path = path
        self.managed = managed
        self.addedAt = addedAt
    }

    public var url: URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
}

public enum ClusterEnvironment: String, Codable, Sendable, CaseIterable, Identifiable {
    case local, development, staging, production, ml

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .local: "Local"
        case .development: "Development"
        case .staging: "Staging"
        case .production: "Production"
        case .ml: "ML / GPU"
        }
    }
}

public struct ClusterPreferences: Codable, Sendable, Hashable {
    public var alias: String?
    public var environment: ClusterEnvironment = .development
    public var favorite: Bool = false
    public var defaultNamespace: String?
    public var colorHex: String?
    public var lastConnected: Date?

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alias = try container.decodeIfPresent(String.self, forKey: .alias)
        environment = try container.decodeIfPresent(ClusterEnvironment.self, forKey: .environment) ?? .development
        favorite = try container.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        defaultNamespace = try container.decodeIfPresent(String.self, forKey: .defaultNamespace)
        colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex)
        lastConnected = try container.decodeIfPresent(Date.self, forKey: .lastConnected)
    }

    enum CodingKeys: String, CodingKey {
        case alias, environment, favorite, defaultNamespace, colorHex, lastConnected
    }
}

public struct ClusterProfile: Sendable, Hashable, Identifiable {
    public let source: KubeConfigSource
    public let contextName: String
    public let context: Context
    public let cluster: Cluster?
    public let user: AuthInfo?
    public var preferences: ClusterPreferences

    public var id: String { "\(source.id.uuidString)::\(contextName)" }
    public var displayName: String { preferences.alias ?? contextName }
    public var server: String { cluster?.server ?? "unknown" }
    public var namespace: String { preferences.defaultNamespace ?? context.namespace ?? "default" }
}

public struct KubeConfigIndex: Codable, Sendable {
    public var sources: [KubeConfigSource] = []
    public var preferences: [String: ClusterPreferences] = [:]
    public var lastProfileID: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sources = try container.decodeIfPresent([KubeConfigSource].self, forKey: .sources) ?? []
        preferences = try container.decodeIfPresent([String: ClusterPreferences].self, forKey: .preferences) ?? [:]
        lastProfileID = try container.decodeIfPresent(String.self, forKey: .lastProfileID)
    }

    enum CodingKeys: String, CodingKey {
        case sources, preferences, lastProfileID
    }
}

public final class KubeConfigStore: @unchecked Sendable {
    public let directory: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var index: KubeConfigIndex

    public init(directory: URL = KubeConfigStore.defaultDirectory) {
        self.directory = directory
        indexURL = directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("kubeconfigs"), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let decoded = try? JSONCoding.decoder.decode(KubeConfigIndex.self, from: data) {
            index = decoded
        } else {
            index = KubeConfigIndex()
        }
        if index.sources.isEmpty {
            let defaultPath = ("~/.kube/config" as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: defaultPath) {
                index.sources.append(KubeConfigSource(name: "Default (~/.kube/config)", path: "~/.kube/config", managed: false))
                persist()
            }
        }
    }

    public static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["HEXONETES_DATA_DIR"] {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hexonetes", isDirectory: true)
    }

    public var sources: [KubeConfigSource] {
        lock.withLock { index.sources }
    }

    public var lastProfileID: String? {
        get { lock.withLock { index.lastProfileID } }
        set {
            lock.withLock { index.lastProfileID = newValue }
            persist()
        }
    }

    public func loadConfig(for source: KubeConfigSource) throws -> KubeConfig {
        let text = try String(contentsOf: source.url, encoding: .utf8)
        return try KubeConfig.parse(yaml: text)
    }

    public func profiles() -> (profiles: [ClusterProfile], errors: [String: String]) {
        var result: [ClusterProfile] = []
        var errors: [String: String] = [:]
        let snapshot = lock.withLock { index }
        for source in snapshot.sources {
            do {
                let config = try loadConfig(for: source)
                for named in config.contexts {
                    let id = "\(source.id.uuidString)::\(named.name)"
                    result.append(ClusterProfile(
                        source: source,
                        contextName: named.name,
                        context: named.context,
                        cluster: config.cluster(named: named.context.cluster),
                        user: config.user(named: named.context.user),
                        preferences: snapshot.preferences[id] ?? ClusterPreferences()
                    ))
                }
            } catch {
                errors[source.id.uuidString] = error.localizedDescription
            }
        }
        return (result, errors)
    }

    @discardableResult
    public func addFile(at url: URL, copy: Bool) throws -> KubeConfigSource {
        let text = try String(contentsOf: url, encoding: .utf8)
        _ = try KubeConfig.parse(yaml: text)
        if copy {
            return try addYAML(text, name: url.lastPathComponent)
        }
        let source = KubeConfigSource(name: url.lastPathComponent, path: url.path, managed: false)
        lock.withLock { index.sources.append(source) }
        persist()
        return source
    }

    @discardableResult
    public func addYAML(_ yaml: String, name: String) throws -> KubeConfigSource {
        let config = try KubeConfig.parse(yaml: yaml)
        guard !config.contexts.isEmpty else { throw KubeError.invalidConfig("no contexts defined") }
        let id = UUID()
        let url = directory.appendingPathComponent("kubeconfigs/\(id.uuidString).yaml")
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let source = KubeConfigSource(id: id, name: name, path: url.path, managed: true)
        lock.withLock { index.sources.append(source) }
        persist()
        return source
    }

    public func save(_ config: KubeConfig, to source: KubeConfigSource) throws {
        let yaml = try config.yaml()
        if !source.managed {
            let backup = source.url.appendingPathExtension("hexonetes-backup")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: source.url, to: backup)
        }
        try yaml.write(to: source.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.url.path)
    }

    public func removeSource(_ source: KubeConfigSource) {
        lock.withLock {
            index.sources.removeAll { $0.id == source.id }
            index.preferences = index.preferences.filter { !$0.key.hasPrefix(source.id.uuidString) }
        }
        if source.managed {
            try? FileManager.default.removeItem(at: source.url)
        }
        persist()
    }

    public func renameSource(_ source: KubeConfigSource, to name: String) {
        lock.withLock {
            guard let index = self.index.sources.firstIndex(where: { $0.id == source.id }) else { return }
            self.index.sources[index].name = name
        }
        persist()
    }

    public func updatePreferences(_ preferences: ClusterPreferences, for profileID: String) {
        lock.withLock { index.preferences[profileID] = preferences }
        persist()
    }

    public func exportYAML(for profile: ClusterProfile) throws -> String {
        let config = try loadConfig(for: profile.source)
        guard let extracted = config.extracting(context: profile.contextName) else {
            throw KubeError.missingContext(profile.contextName)
        }
        return try extracted.yaml()
    }

    private func persist() {
        let snapshot = lock.withLock { index }
        do {
            let data = try JSONCoding.prettyEncoder.encode(snapshot)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            NSLog("Hexonetes: failed to persist kubeconfig index: \(error)")
        }
    }
}
