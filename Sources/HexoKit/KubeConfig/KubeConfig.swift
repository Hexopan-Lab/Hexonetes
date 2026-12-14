import Foundation

public struct KubeConfig: Codable, Sendable, Hashable {
    public var apiVersion: String = "v1"
    public var kind: String = "Config"
    public var clusters: [NamedCluster] = []
    public var users: [NamedUser] = []
    public var contexts: [NamedContext] = []
    public var currentContext: String?
    public var preferences: JSONValue?

    enum CodingKeys: String, CodingKey {
        case apiVersion, kind, clusters, users, contexts, preferences
        case currentContext = "current-context"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        apiVersion = try container.decodeIfPresent(String.self, forKey: .apiVersion) ?? "v1"
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "Config"
        clusters = try container.decodeIfPresent([NamedCluster].self, forKey: .clusters) ?? []
        users = try container.decodeIfPresent([NamedUser].self, forKey: .users) ?? []
        contexts = try container.decodeIfPresent([NamedContext].self, forKey: .contexts) ?? []
        currentContext = try container.decodeIfPresent(String.self, forKey: .currentContext)
        preferences = try container.decodeIfPresent(JSONValue.self, forKey: .preferences)
    }

    public static func parse(yaml: String) throws -> KubeConfig {
        let value = try YAMLCoding.decode(yaml)
        guard case .object = value else { throw KubeError.invalidConfig("kubeconfig is not a YAML mapping") }
        return try JSONCoding.decoder.decode(KubeConfig.self, from: JSONCoding.encoder.encode(value))
    }

    public func yaml() throws -> String {
        let value = try JSONValue.parse(JSONCoding.encoder.encode(self))
        return YAMLCoding.encode(value)
    }

    public func cluster(named name: String) -> Cluster? { clusters.first { $0.name == name }?.cluster }
    public func user(named name: String) -> AuthInfo? { users.first { $0.name == name }?.user }
    public func context(named name: String) -> Context? { contexts.first { $0.name == name }?.context }

    public func extracting(context name: String) -> KubeConfig? {
        guard let context = context(named: name) else { return nil }
        var config = KubeConfig()
        config.contexts = contexts.filter { $0.name == name }
        config.clusters = clusters.filter { $0.name == context.cluster }
        config.users = users.filter { $0.name == context.user }
        config.currentContext = name
        return config
    }

    public mutating func merge(_ other: KubeConfig) {
        for item in other.clusters {
            clusters.removeAll { $0.name == item.name }
            clusters.append(item)
        }
        for item in other.users {
            users.removeAll { $0.name == item.name }
            users.append(item)
        }
        for item in other.contexts {
            contexts.removeAll { $0.name == item.name }
            contexts.append(item)
        }
        if currentContext == nil { currentContext = other.currentContext }
    }

    public mutating func removeContext(_ name: String) {
        guard let context = context(named: name) else { return }
        contexts.removeAll { $0.name == name }
        if !contexts.contains(where: { $0.context.cluster == context.cluster }) {
            clusters.removeAll { $0.name == context.cluster }
        }
        if !contexts.contains(where: { $0.context.user == context.user }) {
            users.removeAll { $0.name == context.user }
        }
        if currentContext == name { currentContext = contexts.first?.name }
    }

    public mutating func renameContext(_ name: String, to newName: String) {
        guard let index = contexts.firstIndex(where: { $0.name == name }) else { return }
        contexts[index].name = newName
        if currentContext == name { currentContext = newName }
    }

    public mutating func setNamespace(_ namespace: String?, forContext name: String) {
        guard let index = contexts.firstIndex(where: { $0.name == name }) else { return }
        contexts[index].context.namespace = namespace
    }
}

public struct NamedCluster: Codable, Sendable, Hashable {
    public var name: String
    public var cluster: Cluster

    public init(name: String, cluster: Cluster) {
        self.name = name
        self.cluster = cluster
    }
}

public struct Cluster: Codable, Sendable, Hashable {
    public var server: String
    public var certificateAuthority: String?
    public var certificateAuthorityData: String?
    public var insecureSkipTLSVerify: Bool?
    public var tlsServerName: String?
    public var proxyURL: String?
    public var extensions: JSONValue?

    public init(server: String, certificateAuthorityData: String? = nil, insecureSkipTLSVerify: Bool? = nil) {
        self.server = server
        self.certificateAuthorityData = certificateAuthorityData
        self.insecureSkipTLSVerify = insecureSkipTLSVerify
    }

    enum CodingKeys: String, CodingKey {
        case server, extensions
        case certificateAuthority = "certificate-authority"
        case certificateAuthorityData = "certificate-authority-data"
        case insecureSkipTLSVerify = "insecure-skip-tls-verify"
        case tlsServerName = "tls-server-name"
        case proxyURL = "proxy-url"
    }
}

public struct NamedUser: Codable, Sendable, Hashable {
    public var name: String
    public var user: AuthInfo

    public init(name: String, user: AuthInfo) {
        self.name = name
        self.user = user
    }
}

public struct AuthInfo: Codable, Sendable, Hashable {
    public var token: String?
    public var tokenFile: String?
    public var clientCertificate: String?
    public var clientCertificateData: String?
    public var clientKey: String?
    public var clientKeyData: String?
    public var username: String?
    public var password: String?
    public var exec: ExecConfig?
    public var authProvider: JSONValue?
    public var impersonate: String?

    public init(token: String? = nil) {
        self.token = token
    }

    enum CodingKeys: String, CodingKey {
        case token, username, password, exec
        /// kubeconfig calls the impersonated user "as".
        case impersonate = "as"
        case tokenFile = "tokenFile"
        case clientCertificate = "client-certificate"
        case clientCertificateData = "client-certificate-data"
        case clientKey = "client-key"
        case clientKeyData = "client-key-data"
        case authProvider = "auth-provider"
    }

    /// Earlier builds wrote the impersonated user under this key.
    private enum LegacyKeys: String, CodingKey {
        case impersonate
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        token = try values.decodeIfPresent(String.self, forKey: .token)
        tokenFile = try values.decodeIfPresent(String.self, forKey: .tokenFile)
        clientCertificate = try values.decodeIfPresent(String.self, forKey: .clientCertificate)
        clientCertificateData = try values.decodeIfPresent(String.self, forKey: .clientCertificateData)
        clientKey = try values.decodeIfPresent(String.self, forKey: .clientKey)
        clientKeyData = try values.decodeIfPresent(String.self, forKey: .clientKeyData)
        username = try values.decodeIfPresent(String.self, forKey: .username)
        password = try values.decodeIfPresent(String.self, forKey: .password)
        exec = try values.decodeIfPresent(ExecConfig.self, forKey: .exec)
        authProvider = try values.decodeIfPresent(JSONValue.self, forKey: .authProvider)
        impersonate = try values.decodeIfPresent(String.self, forKey: .impersonate)
        if impersonate == nil, let legacy = try? decoder.container(keyedBy: LegacyKeys.self) {
            impersonate = try legacy.decodeIfPresent(String.self, forKey: .impersonate)
        }
    }

    public var methodDescription: String {
        if exec != nil { return "exec: \(exec?.command ?? "")" }
        if token != nil || tokenFile != nil { return "bearer token" }
        if clientCertificateData != nil || clientCertificate != nil { return "client certificate" }
        if username != nil { return "basic auth" }
        if authProvider != nil { return "auth provider" }
        return "anonymous"
    }
}

public struct ExecConfig: Codable, Sendable, Hashable {
    public var apiVersion: String?
    public var command: String
    public var args: [String]?
    public var env: [ExecEnvVar]?
    public var interactiveMode: String?
    public var provideClusterInfo: Bool?

    public init(apiVersion: String?, command: String, args: [String]?, env: [ExecEnvVar]?, interactiveMode: String?, provideClusterInfo: Bool?) {
        self.apiVersion = apiVersion
        self.command = command
        self.args = args
        self.env = env
        self.interactiveMode = interactiveMode
        self.provideClusterInfo = provideClusterInfo
    }

    public struct ExecEnvVar: Codable, Sendable, Hashable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }
}

public struct NamedContext: Codable, Sendable, Hashable {
    public var name: String
    public var context: Context

    public init(name: String, context: Context) {
        self.name = name
        self.context = context
    }
}

public struct Context: Codable, Sendable, Hashable {
    public var cluster: String
    public var user: String
    public var namespace: String?

    public init(cluster: String, user: String, namespace: String? = nil) {
        self.cluster = cluster
        self.user = user
        self.namespace = namespace
    }
}

public enum KubeError: LocalizedError, Sendable {
    case invalidConfig(String)
    case missingContext(String)
    case invalidURL(String)
    case http(status: Int, reason: String, message: String)
    case transport(String)
    case auth(String)
    case decoding(String)
    case tool(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfig(let message): "Invalid kubeconfig: \(message)"
        case .missingContext(let name): "Context \"\(name)\" not found"
        case .invalidURL(let url): "Invalid URL: \(url)"
        case .http(let status, let reason, let message): "\(status) \(reason): \(message)"
        case .transport(let message): message
        case .auth(let message): "Authentication failed: \(message)"
        case .decoding(let message): "Decoding failed: \(message)"
        case .tool(let message): message
        }
    }

    public var statusCode: Int? {
        if case .http(let status, _, _) = self { return status }
        return nil
    }
}
