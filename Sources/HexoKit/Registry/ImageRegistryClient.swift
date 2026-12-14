import Foundation

public struct RegistryRepository: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public var description: String?
    public var pullCount: Int?
    public var starCount: Int?
    public var updated: Date?
    public var isPrivate: Bool?

    public init(name: String, description: String? = nil, pullCount: Int? = nil, starCount: Int? = nil, updated: Date? = nil, isPrivate: Bool? = nil) {
        self.name = name
        self.description = description
        self.pullCount = pullCount
        self.starCount = starCount
        self.updated = updated
        self.isPrivate = isPrivate
    }
}

public struct RegistryTag: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public var digest: String?
    public var size: Double?
    public var updated: Date?
    public var platforms: [String] = []
    public var mediaType: String?

    public init(name: String, digest: String? = nil, size: Double? = nil, updated: Date? = nil, platforms: [String] = [], mediaType: String? = nil) {
        self.name = name
        self.digest = digest
        self.size = size
        self.updated = updated
        self.platforms = platforms
        self.mediaType = mediaType
    }
}

public actor ImageRegistryClient {
    public let config: ImageRegistryConfig
    private let session: URLSession
    private var bearerTokens: [String: String] = [:]
    private var hubToken: String?
    private var resolvedPassword: String?
    private var resolvedAt = Date.distantPast

    private static let manifestAccept = [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ].joined(separator: ", ")

    public init(config: ImageRegistryConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration, delegate: config.insecure ? InsecureTrustDelegate() : nil, delegateQueue: nil)
    }

    private var base: String {
        config.url.hasSuffix("/") ? String(config.url.dropLast()) : config.url
    }

    private func credentials() async throws -> (String, String)? {
        // ECR passwords last 12 hours and gcloud access tokens about one; ask again well before that.
        let shortLived = config.kind == .ecr || (config.kind == .gar && (config.secret ?? "").isEmpty)
        if let resolvedPassword, !shortLived || Date().timeIntervalSince(resolvedAt) < 45 * 60 {
            return (effectiveUsername, resolvedPassword)
        }
        resolvedAt = Date()
        switch config.kind {
        case .ecr:
            let region = config.host.split(separator: ".").dropFirst(3).first.map(String.init) ?? "us-east-1"
            let result = try await Shell.run("aws", ["ecr", "get-login-password", "--region", region], timeout: 60)
            guard result.succeeded else { throw KubeError.auth("aws ecr get-login-password failed: \(result.errorOutput)") }
            resolvedPassword = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        case .gar where (config.secret ?? "").isEmpty:
            let result = try await Shell.run("gcloud", ["auth", "print-access-token"], timeout: 60)
            guard result.succeeded else { throw KubeError.auth("gcloud auth print-access-token failed: \(result.errorOutput)") }
            resolvedPassword = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            if let secret = config.secret, !secret.isEmpty {
                resolvedPassword = secret
            } else if let fromDocker = DockerConfigAuth.lookup(host: config.host) {
                resolvedPassword = fromDocker.password
                return (fromDocker.username, fromDocker.password)
            } else {
                return nil
            }
        }
        return resolvedPassword.map { (effectiveUsername, $0) }
    }

    private var effectiveUsername: String {
        switch config.kind {
        case .ecr: "AWS"
        case .gar where (config.secret ?? "").isEmpty: "oauth2accesstoken"
        default: config.username
        }
    }

    public func ping() async throws -> Bool {
        if config.kind == .dockerHub {
            _ = try await repositories()
        } else {
            _ = try await request("/v2/", scope: nil)
        }
        return true
    }

    public func repositories() async throws -> [RegistryRepository] {
        if config.kind == .dockerHub { return try await hubRepositories() }
        var names = Set(config.repositories)
        var catalogError: Error?
        do {
            var path = "/v2/_catalog?n=1000"
            for _ in 0..<20 {
                let (data, response) = try await request(path, scope: "registry:catalog:*")
                let json = try JSONValue.parse(data)
                for name in (json["repositories"]?.array ?? []).compactMap(\.string) { names.insert(name) }
                guard let link = response.value(forHTTPHeaderField: "Link"), let next = Self.nextLink(link) else { break }
                path = next
            }
        } catch {
            catalogError = error
        }
        if names.isEmpty, let catalogError {
            throw KubeError.tool("Catalog listing is not available on this registry (\(catalogError.localizedDescription)). Add repository names to the registry settings to browse them.")
        }
        let prefix = config.namespace.trimmingCharacters(in: .whitespaces)
        return names
            .filter { prefix.isEmpty || $0.hasPrefix(prefix) }
            .sorted()
            .map { RegistryRepository(name: $0) }
    }

    public func tags(for repository: String) async throws -> [RegistryTag] {
        if config.kind == .dockerHub { return try await hubTags(repository) }
        var all: [String] = []
        var path = "/v2/\(repository)/tags/list?n=1000"
        for _ in 0..<20 {
            let (data, response) = try await request(path, scope: "repository:\(repository):pull")
            let json = try JSONValue.parse(data)
            all.append(contentsOf: (json["tags"]?.array ?? []).compactMap(\.string))
            guard let link = response.value(forHTTPHeaderField: "Link"), let next = Self.nextLink(link) else { break }
            path = next
        }
        return all.sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { RegistryTag(name: $0) }
    }

    public func describe(repository: String, tag: String) async throws -> RegistryTag {
        let (data, response) = try await request("/v2/\(repository)/manifests/\(tag)", scope: "repository:\(repository):pull", accept: Self.manifestAccept)
        let json = try JSONValue.parse(data)
        let mediaType = json["mediaType"]?.string ?? response.value(forHTTPHeaderField: "Content-Type")
        var result = RegistryTag(name: tag, digest: response.value(forHTTPHeaderField: "Docker-Content-Digest"), mediaType: mediaType)
        if let manifests = json["manifests"]?.array {
            result.platforms = manifests.compactMap { item in
                guard let os = item.path("platform", "os")?.string, os != "unknown" else { return nil }
                let arch = item.path("platform", "architecture")?.string ?? ""
                let variant = item.path("platform", "variant")?.string.map { "/\($0)" } ?? ""
                return "\(os)/\(arch)\(variant)"
            }
            if let first = manifests.first(where: { $0.path("platform", "architecture")?.string == "arm64" }) ?? manifests.first,
               let digest = first["digest"]?.string,
               let (child, _) = try? await request("/v2/\(repository)/manifests/\(digest)", scope: "repository:\(repository):pull", accept: Self.manifestAccept),
               let childJSON = try? JSONValue.parse(child) {
                result.size = (childJSON["layers"]?.array ?? []).reduce(0) { $0 + ($1["size"]?.double ?? 0) }
            }
        } else {
            result.size = (json["layers"]?.array ?? []).reduce(0) { $0 + ($1["size"]?.double ?? 0) } + (json.path("config", "size")?.double ?? 0)
        }
        return result
    }

    public func delete(repository: String, digest: String) async throws {
        _ = try await request("/v2/\(repository)/manifests/\(digest)", scope: "repository:\(repository):delete,pull", method: "DELETE")
    }

    public func pullReference(repository: String, tag: String) -> String {
        if config.kind == .dockerHub {
            return repository.hasPrefix("library/") ? "\(repository.dropFirst(8)):\(tag)" : "\(repository):\(tag)"
        }
        return "\(config.host)/\(repository):\(tag)"
    }

    private static func nextLink(_ header: String) -> String? {
        guard let start = header.firstIndex(of: "<"), let end = header.firstIndex(of: ">") else { return nil }
        return String(header[header.index(after: start)..<end])
    }

    private func request(_ path: String, scope: String?, accept: String = "application/json", method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: path.hasPrefix("http") ? path : base + path) else { throw KubeError.invalidURL(path) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let tokenKey = scope ?? "_"
        if let token = bearerTokens[tokenKey] {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        var (data, response) = try await send(request)
        if response.statusCode == 401, let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate") {
            if challenge.lowercased().hasPrefix("bearer") {
                let token = try await fetchToken(challenge: challenge, scope: scope)
                bearerTokens[tokenKey] = token
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            } else if let (user, password) = try await credentials() {
                request.setValue("Basic \(Data("\(user):\(password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
            }
            (data, response) = try await send(request)
        }
        guard (200..<300).contains(response.statusCode) else {
            let message = (try? JSONValue.parse(data))?["errors"]?[0]?["message"]?.string ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw KubeError.http(status: response.statusCode, reason: HTTPURLResponse.localizedString(forStatusCode: response.statusCode), message: message)
        }
        return (data, response)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw KubeError.transport("no HTTP response") }
            return (data, http)
        } catch let error as KubeError {
            throw error
        } catch {
            throw KubeError.transport(error.localizedDescription)
        }
    }

    private func fetchToken(challenge: String, scope: String?) async throws -> String {
        let parameters = Self.parseChallenge(challenge)
        guard let realm = parameters["realm"], var components = URLComponents(string: realm) else {
            throw KubeError.auth("unsupported registry auth challenge")
        }
        var query = components.queryItems ?? []
        if let service = parameters["service"] { query.append(URLQueryItem(name: "service", value: service)) }
        if let scope = parameters["scope"] ?? scope { query.append(URLQueryItem(name: "scope", value: scope)) }
        components.queryItems = query
        guard let url = components.url else { throw KubeError.invalidURL(realm) }
        var request = URLRequest(url: url)
        if let (user, password) = try await credentials() {
            request.setValue("Basic \(Data("\(user):\(password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw KubeError.auth("token endpoint returned \(response.statusCode)")
        }
        let json = try JSONValue.parse(data)
        guard let token = json["token"]?.string ?? json["access_token"]?.string else { throw KubeError.auth("token missing in response") }
        return token
    }

    static func parseChallenge(_ header: String) -> [String: String] {
        var result: [String: String] = [:]
        let body = header.drop { $0 != " " }
        let pattern = try! NSRegularExpression(pattern: #"(\w+)="([^"]*)""#)
        let text = String(body)
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let key = Range(match.range(at: 1), in: text), let value = Range(match.range(at: 2), in: text) {
                result[String(text[key])] = String(text[value])
            }
        }
        return result
    }

    private func hubAuthorization() async throws -> String? {
        if let hubToken { return hubToken }
        guard let (user, password) = try await credentials(), !user.isEmpty else { return nil }
        var request = URLRequest(url: URL(string: "https://hub.docker.com/v2/users/login")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCoding.encoder.encode(JSONValue.object(["username": .string(user), "password": .string(password)]))
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else { throw KubeError.auth("Docker Hub login failed (\(response.statusCode))") }
        hubToken = (try JSONValue.parse(data))["token"]?.string
        return hubToken
    }

    private func hubGet(_ urlString: String) async throws -> JSONValue {
        guard let url = URL(string: urlString) else { throw KubeError.invalidURL(urlString) }
        var request = URLRequest(url: url)
        if let token = try await hubAuthorization() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw KubeError.http(status: response.statusCode, reason: "Docker Hub", message: String(decoding: data.prefix(300), as: UTF8.self))
        }
        return try JSONValue.parse(data)
    }

    private func hubRepositories() async throws -> [RegistryRepository] {
        let namespace = config.namespace.isEmpty ? (config.username.isEmpty ? "library" : config.username) : config.namespace
        var next: String? = "https://hub.docker.com/v2/repositories/\(namespace)/?page_size=100"
        var result: [RegistryRepository] = []
        var pages = 0
        while let url = next, pages < 10 {
            let json: JSONValue
            do {
                json = try await hubGet(url)
            } catch {
                if pages > 0 { break }
                throw error
            }
            result += (json["results"]?.array ?? []).map { item in
                RegistryRepository(
                    name: "\(item["namespace"]?.string ?? namespace)/\(item["name"]?.string ?? "")",
                    description: item["description"]?.string,
                    pullCount: item["pull_count"]?.int,
                    starCount: item["star_count"]?.int,
                    updated: item["last_updated"]?.string.flatMap(KubeDate.parse),
                    isPrivate: item["is_private"]?.bool
                )
            }
            next = json["next"]?.string
            pages += 1
        }
        let extra = config.repositories.filter { name in !result.contains { $0.name == name } }.map { RegistryRepository(name: $0) }
        return result + extra
    }

    private func hubTags(_ repository: String) async throws -> [RegistryTag] {
        let json = try await hubGet("https://hub.docker.com/v2/repositories/\(repository)/tags/?page_size=100&ordering=last_updated")
        return (json["results"]?.array ?? []).map { item in
            RegistryTag(
                name: item["name"]?.string ?? "",
                digest: item["digest"]?.string,
                size: item["full_size"]?.double,
                updated: item["last_updated"]?.string.flatMap(KubeDate.parse),
                platforms: (item["images"]?.array ?? []).compactMap { image in
                    guard let os = image["os"]?.string, os != "unknown" else { return nil }
                    return "\(os)/\(image["architecture"]?.string ?? "")\(image["variant"]?.string.map { "/\($0)" } ?? "")"
                }
            )
        }
    }
}

public enum DockerConfigAuth {
    public static func lookup(host: String) -> (username: String, password: String)? {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".docker/config.json")
        guard let data = try? Data(contentsOf: url), let json = try? JSONValue.parse(data) else { return nil }
        let auths = json["auths"]?.object ?? [:]
        let candidates = [host, "https://\(host)", "https://\(host)/v1/", host == "registry-1.docker.io" ? "https://index.docker.io/v1/" : ""]
        for key in candidates where !key.isEmpty {
            guard let encoded = auths[key]?["auth"]?.string, let decoded = Data(base64Encoded: encoded) else { continue }
            let text = String(decoding: decoded, as: UTF8.self)
            guard let colon = text.firstIndex(of: ":") else { continue }
            return (String(text[..<colon]), String(text[text.index(after: colon)...]))
        }
        return nil
    }
}

final class InsecureTrustDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }
}
