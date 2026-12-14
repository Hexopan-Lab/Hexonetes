import Foundation
import Security

public enum PatchType: String, Sendable {
    case merge = "application/merge-patch+json"
    case strategic = "application/strategic-merge-patch+json"
    case json = "application/json-patch+json"
    case apply = "application/apply-patch+yaml"
}

public struct WatchEvent: Sendable {
    public enum EventType: String, Sendable {
        case added = "ADDED", modified = "MODIFIED", deleted = "DELETED", bookmark = "BOOKMARK", error = "ERROR"
    }
    public let type: EventType
    public let object: KubeObject
}

public struct LogOptions: Sendable, Hashable {
    public var container: String?
    public var follow: Bool = true
    public var tailLines: Int? = 500
    public var timestamps: Bool = false
    public var previous: Bool = false
    public var sinceSeconds: Int?

    public init(container: String? = nil, follow: Bool = true, tailLines: Int? = 500, timestamps: Bool = false, previous: Bool = false, sinceSeconds: Int? = nil) {
        self.container = container
        self.follow = follow
        self.tailLines = tailLines
        self.timestamps = timestamps
        self.previous = previous
        self.sinceSeconds = sinceSeconds
    }
}

public struct ServerVersion: Sendable, Hashable {
    public let gitVersion: String
    public let platform: String
    public let goVersion: String
}

public final class KubeClient: NSObject, @unchecked Sendable, URLSessionDataDelegate {
    public static let fieldManager = "hexonetes"

    public let profile: ClusterProfile
    private let lock = NSLock()
    private var credentials: ResolvedCredentials?
    private var session: URLSession!
    private var streamingSession: URLSession!

    public init(profile: ClusterProfile) {
        self.profile = profile
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 12
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let streaming = URLSessionConfiguration.ephemeral
        streaming.timeoutIntervalForRequest = 60 * 60 * 24
        streaming.timeoutIntervalForResource = 60 * 60 * 24 * 7
        streaming.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Every watch and log follow holds a connection open. Over HTTP/1.1 (proxies, some gateways)
        // the default of 6 per host would stall the seventh stream.
        streaming.httpMaximumConnectionsPerHost = 64
        streamingSession = URLSession(configuration: streaming, delegate: self, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
        streamingSession.invalidateAndCancel()
    }

    /// Cancels every request and releases the sessions. A URLSession retains its delegate until it is
    /// invalidated, so without this call the client would never be deallocated.
    public func invalidate() {
        session.invalidateAndCancel()
        streamingSession.invalidateAndCancel()
    }

    private func currentCredentials() async throws -> ResolvedCredentials {
        if let cached = lock.withLock({ credentials }) {
            if let expiry = cached.expiresAt, expiry.timeIntervalSinceNow < 60 {
                lock.withLock { credentials = nil }
            } else {
                return cached
            }
        }
        let resolved = try await CredentialResolver.resolve(profile: profile)
        lock.withLock { credentials = resolved }
        return resolved
    }

    public func resetCredentials() async {
        lock.withLock { credentials = nil }
        await ExecCredentialProvider.shared.invalidate(profile.id)
    }

    func makeRequest(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, contentType: String? = nil, accept: String = "application/json") async throws -> URLRequest {
        let creds = try await currentCredentials()
        var components = URLComponents(url: creds.serverURL, resolvingAgainstBaseURL: false)!
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.percentEncodedPath = basePath + path
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw KubeError.invalidURL(path) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("hexonetes/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        if let auth = creds.authorizationHeader {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        if let impersonate = creds.impersonate {
            request.setValue(impersonate, forHTTPHeaderField: "Impersonate-User")
        }
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    @discardableResult
    public func raw(method: String = "GET", path: String, query: [URLQueryItem] = [], body: Data? = nil, contentType: String? = nil, accept: String = "application/json") async throws -> Data {
        let request = try await makeRequest(method: method, path: path, query: query, body: body, contentType: contentType, accept: accept)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw KubeError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw KubeError.transport("no HTTP response") }
        if http.statusCode == 401 {
            await resetCredentials()
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.error(from: data, status: http.statusCode)
        }
        return data
    }

    static func error(from data: Data, status: Int) -> KubeError {
        if let json = try? JSONValue.parse(data), json["kind"]?.string == "Status" {
            return .http(status: status, reason: json["reason"]?.string ?? HTTPURLResponse.localizedString(forStatusCode: status), message: json["message"]?.string ?? "")
        }
        return .http(status: status, reason: HTTPURLResponse.localizedString(forStatusCode: status), message: String(decoding: data.prefix(500), as: UTF8.self))
    }

    public func json(method: String = "GET", path: String, query: [URLQueryItem] = [], body: JSONValue? = nil, contentType: String? = nil) async throws -> JSONValue {
        let payload = try body.map { try JSONCoding.encoder.encode($0) }
        let data = try await raw(method: method, path: path, query: query, body: payload, contentType: contentType)
        if data.isEmpty { return .null }
        do {
            return try JSONValue.parse(data)
        } catch {
            throw KubeError.decoding(error.localizedDescription)
        }
    }

    public func version() async throws -> ServerVersion {
        let json = try await json(path: "/version")
        return ServerVersion(
            gitVersion: json["gitVersion"]?.string ?? "unknown",
            platform: json["platform"]?.string ?? "",
            goVersion: json["goVersion"]?.string ?? ""
        )
    }

    public func list(_ kind: ResourceKind, namespace: String? = nil, labelSelector: String? = nil, fieldSelector: String? = nil, limit: Int? = nil) async throws -> KubeList {
        var query: [URLQueryItem] = []
        if let labelSelector, !labelSelector.isEmpty { query.append(URLQueryItem(name: "labelSelector", value: labelSelector)) }
        if let fieldSelector, !fieldSelector.isEmpty { query.append(URLQueryItem(name: "fieldSelector", value: fieldSelector)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        return KubeList(try await json(path: kind.collectionPath(namespace: namespace), query: query))
    }

    public func get(_ kind: ResourceKind, name: String, namespace: String?) async throws -> KubeObject {
        KubeObject(try await json(path: kind.objectPath(name: name, namespace: namespace)))
    }

    @discardableResult
    public func create(_ kind: ResourceKind, object: JSONValue, namespace: String?) async throws -> KubeObject {
        KubeObject(try await json(method: "POST", path: kind.collectionPath(namespace: namespace), query: [URLQueryItem(name: "fieldManager", value: Self.fieldManager)], body: object))
    }

    @discardableResult
    public func replace(_ kind: ResourceKind, object: JSONValue) async throws -> KubeObject {
        let item = KubeObject(object)
        return KubeObject(try await json(method: "PUT", path: kind.objectPath(name: item.name, namespace: item.namespace), query: [URLQueryItem(name: "fieldManager", value: Self.fieldManager)], body: object))
    }

    @discardableResult
    public func patch(_ kind: ResourceKind, name: String, namespace: String?, patch: JSONValue, type: PatchType = .merge, subresource: String? = nil) async throws -> KubeObject {
        var path = kind.objectPath(name: name, namespace: namespace)
        if let subresource { path += "/\(subresource)" }
        return KubeObject(try await json(method: "PATCH", path: path, query: [URLQueryItem(name: "fieldManager", value: Self.fieldManager)], body: patch, contentType: type.rawValue))
    }

    @discardableResult
    public func apply(_ object: JSONValue, kind: ResourceKind, namespace: String?, force: Bool = true, dryRun: Bool = false) async throws -> KubeObject {
        let item = KubeObject(object)
        let effectiveNamespace = kind.namespaced ? (item.namespace ?? namespace ?? "default") : nil
        var body = object
        if kind.namespaced, item.namespace == nil, let effectiveNamespace {
            body = body.setting(["metadata", "namespace"], to: .string(effectiveNamespace))
        }
        var query = [
            URLQueryItem(name: "fieldManager", value: Self.fieldManager),
            URLQueryItem(name: "force", value: force ? "true" : "false"),
        ]
        if dryRun { query.append(URLQueryItem(name: "dryRun", value: "All")) }
        let data = try JSONCoding.encoder.encode(body)
        let response = try await raw(method: "PATCH", path: kind.objectPath(name: item.name, namespace: effectiveNamespace), query: query, body: data, contentType: PatchType.apply.rawValue)
        return KubeObject(try JSONValue.parse(response))
    }

    public func delete(_ kind: ResourceKind, name: String, namespace: String?, propagation: String = "Background", gracePeriod: Int? = nil) async throws {
        var body: JSONValue = ["kind": "DeleteOptions", "apiVersion": "v1", "propagationPolicy": .string(propagation)]
        if let gracePeriod { body = body.setting(["gracePeriodSeconds"], to: .number(Double(gracePeriod))) }
        _ = try await json(method: "DELETE", path: kind.objectPath(name: name, namespace: namespace), body: body)
    }

    public func scale(_ kind: ResourceKind, name: String, namespace: String?, replicas: Int) async throws {
        try await patch(kind, name: name, namespace: namespace, patch: ["spec": ["replicas": .number(Double(replicas))]], type: .merge, subresource: "scale")
    }

    public func restartRollout(_ kind: ResourceKind, name: String, namespace: String?) async throws {
        let patch: JSONValue = ["spec": ["template": ["metadata": ["annotations": ["kubectl.kubernetes.io/restartedAt": .string(KubeDate.format(Date()))]]]]]
        try await self.patch(kind, name: name, namespace: namespace, patch: patch, type: .strategic)
    }

    public func setPaused(_ name: String, namespace: String?, paused: Bool) async throws {
        try await patch(.deployment, name: name, namespace: namespace, patch: ["spec": ["paused": .bool(paused)]])
    }

    public func setSuspended(_ kind: ResourceKind, name: String, namespace: String?, suspended: Bool) async throws {
        try await patch(kind, name: name, namespace: namespace, patch: ["spec": ["suspend": .bool(suspended)]])
    }

    public func triggerCronJob(_ name: String, namespace: String) async throws -> KubeObject {
        let cronJob = try await get(.cronJob, name: name, namespace: namespace)
        let jobName = "\(name)-manual-\(Int(Date().timeIntervalSince1970) % 100_000)"
        let template = cronJob.spec.path("jobTemplate") ?? .object([:])
        let job: JSONValue = [
            "apiVersion": "batch/v1",
            "kind": "Job",
            "metadata": [
                "name": .string(jobName),
                "namespace": .string(namespace),
                "annotations": ["cronjob.kubernetes.io/instantiate": "manual"],
                "labels": template.path("metadata", "labels") ?? .object([:]),
                "ownerReferences": [[
                    "apiVersion": "batch/v1",
                    "kind": "CronJob",
                    "name": .string(name),
                    "uid": .string(cronJob.uid ?? ""),
                    "controller": true,
                ]],
            ],
            "spec": template["spec"] ?? .object([:]),
        ]
        return try await create(.job, object: job, namespace: namespace)
    }

    public func cordon(_ node: String, unschedulable: Bool) async throws {
        try await patch(.node, name: node, namespace: nil, patch: ["spec": ["unschedulable": .bool(unschedulable)]])
    }

    public func drain(_ node: String, ignoreDaemonSets: Bool = true, deleteEmptyDir: Bool = true, progress: @Sendable (String) -> Void) async throws {
        try await cordon(node, unschedulable: true)
        progress("Cordoned \(node)")
        let pods = try await list(.pod, fieldSelector: "spec.nodeName=\(node)").items
        for pod in pods {
            let ownerKinds = pod.ownerReferences.compactMap { $0["kind"]?.string }
            if ignoreDaemonSets, ownerKinds.contains("DaemonSet") {
                progress("Skipping DaemonSet pod \(pod.namespace ?? "")/\(pod.name)")
                continue
            }
            if pod.annotations["kubernetes.io/config.mirror"] != nil {
                progress("Skipping mirror pod \(pod.name)")
                continue
            }
            let usesEmptyDir = (pod.spec["volumes"]?.array ?? []).contains { $0["emptyDir"] != nil }
            if usesEmptyDir, !deleteEmptyDir {
                progress("Skipping \(pod.name) (emptyDir)")
                continue
            }
            let label = "\(pod.namespace ?? "")/\(pod.name)"
            var attempts = 0
            while true {
                do {
                    try await evict(pod.name, namespace: pod.namespace ?? "default")
                    progress("Evicted \(label)")
                    break
                } catch KubeError.http(let status, _, _) where status == 404 {
                    progress("Already gone: \(label)")
                    break
                } catch KubeError.http(let status, _, let message) where status == 429 {
                    // A PodDisruptionBudget is holding the pod. Wait and retry, as kubectl does.
                    attempts += 1
                    guard attempts < 12 else {
                        throw KubeError.http(status: 429, reason: "TooManyRequests", message: "\(label) is protected by a PodDisruptionBudget (\(message)). The node stays cordoned.")
                    }
                    progress("Waiting on a PodDisruptionBudget for \(label)")
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
        }
        progress("Drain complete")
    }

    public func evict(_ pod: String, namespace: String) async throws {
        let body: JSONValue = [
            "apiVersion": "policy/v1",
            "kind": "Eviction",
            "metadata": ["name": .string(pod), "namespace": .string(namespace)],
        ]
        _ = try await json(method: "POST", path: ResourceKind.pod.objectPath(name: pod, namespace: namespace) + "/eviction", body: body)
    }

    public func events(for object: KubeObject) async throws -> [KubeObject] {
        var selector = "involvedObject.name=\(object.name),involvedObject.kind=\(object.kind)"
        if let uid = object.uid { selector += ",involvedObject.uid=\(uid)" }
        return try await list(.event, namespace: object.namespace, fieldSelector: selector).items
            .sorted { EventInfo($0).lastSeen > EventInfo($1).lastSeen }
    }

    public func selfSubjectAccessReview(verb: String, kind: ResourceKind, namespace: String?) async throws -> Bool {
        var attributes: JSONValue = ["verb": .string(verb), "group": .string(kind.group), "resource": .string(kind.plural)]
        if let namespace { attributes = attributes.setting(["namespace"], to: .string(namespace)) }
        let body: JSONValue = [
            "apiVersion": "authorization.k8s.io/v1",
            "kind": "SelfSubjectAccessReview",
            "spec": ["resourceAttributes": attributes],
        ]
        let result = try await json(method: "POST", path: "/apis/authorization.k8s.io/v1/selfsubjectaccessreviews", body: body)
        return result.path("status", "allowed")?.bool ?? false
    }

    public func watch(_ kind: ResourceKind, namespace: String?, resourceVersion: String?, labelSelector: String? = nil, fieldSelector: String? = nil) -> AsyncThrowingStream<WatchEvent, Error> {
        var query = [
            URLQueryItem(name: "watch", value: "true"),
            URLQueryItem(name: "allowWatchBookmarks", value: "true"),
            URLQueryItem(name: "timeoutSeconds", value: "1800"),
        ]
        if let resourceVersion { query.append(URLQueryItem(name: "resourceVersion", value: resourceVersion)) }
        if let labelSelector, !labelSelector.isEmpty { query.append(URLQueryItem(name: "labelSelector", value: labelSelector)) }
        if let fieldSelector, !fieldSelector.isEmpty { query.append(URLQueryItem(name: "fieldSelector", value: fieldSelector)) }
        let path = kind.collectionPath(namespace: namespace)
        return lineStream(path: path, query: query).mapLines { line in
            guard let data = line.data(using: .utf8), !data.isEmpty else { return nil }
            let json = try JSONValue.parse(data)
            guard let typeName = json["type"]?.string, let type = WatchEvent.EventType(rawValue: typeName) else { return nil }
            let object = json["object"] ?? .object([:])
            if type == .error {
                let code = object["code"]?.int ?? 500
                throw KubeError.http(status: code, reason: object["reason"]?.string ?? "WatchError", message: object["message"]?.string ?? "")
            }
            return WatchEvent(type: type, object: KubeObject(object))
        }
    }

    public func logs(pod: String, namespace: String, options: LogOptions) -> AsyncThrowingStream<String, Error> {
        var query: [URLQueryItem] = []
        if let container = options.container { query.append(URLQueryItem(name: "container", value: container)) }
        if options.follow { query.append(URLQueryItem(name: "follow", value: "true")) }
        if let tail = options.tailLines { query.append(URLQueryItem(name: "tailLines", value: String(tail))) }
        if options.timestamps { query.append(URLQueryItem(name: "timestamps", value: "true")) }
        if options.previous { query.append(URLQueryItem(name: "previous", value: "true")) }
        if let since = options.sinceSeconds { query.append(URLQueryItem(name: "sinceSeconds", value: String(since))) }
        return lineStream(path: ResourceKind.pod.objectPath(name: pod, namespace: namespace) + "/log", query: query, accept: "*/*")
    }

    public func lineStream(path: String, query: [URLQueryItem], accept: String = "application/json") -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try await makeRequest(method: "GET", path: path, query: query, accept: accept)
                    let (bytes, response) = try await streamingSession.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw KubeError.transport("no HTTP response") }
                    guard (200..<300).contains(http.statusCode) else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 64_000 { break }
                        }
                        if http.statusCode == 401 { await resetCredentials() }
                        throw Self.error(from: data, status: http.statusCode)
                    }
                    var buffer = Data()
                    for try await byte in bytes {
                        if byte == 0x0A {
                            continuation.yield(String(decoding: buffer, as: UTF8.self))
                            buffer.removeAll(keepingCapacity: true)
                        } else {
                            buffer.append(byte)
                        }
                    }
                    if !buffer.isEmpty { continuation.yield(String(decoding: buffer, as: UTF8.self)) }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func webSocket(path: String, query: [URLQueryItem], protocols: [String]) async throws -> URLSessionWebSocketTask {
        var request = try await makeRequest(method: "GET", path: path, query: query)
        if let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = components.scheme == "http" ? "ws" : "wss"
            request.url = components.url
        }
        request.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
        request.timeoutInterval = 60 * 60 * 24
        let task = streamingSession.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        return task
    }

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await handle(challenge)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await handle(challenge)
    }

    private func handle(_ challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let creds = try? await currentCredentials() else { return (.performDefaultHandling, nil) }
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
            if creds.insecure {
                return (.useCredential, URLCredential(trust: trust))
            }
            if let serverName = creds.tlsServerName {
                SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, serverName as CFString))
            }
            if !creds.anchors.isEmpty {
                SecTrustSetAnchorCertificates(trust, creds.anchors as CFArray)
                SecTrustSetAnchorCertificatesOnly(trust, false)
            }
            var error: CFError?
            if SecTrustEvaluateWithError(trust, &error) {
                return (.useCredential, URLCredential(trust: trust))
            }
            return (.cancelAuthenticationChallenge, nil)
        case NSURLAuthenticationMethodClientCertificate:
            guard let identity = creds.identity else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(identity: identity, certificates: nil, persistence: .forSession))
        default:
            return (.performDefaultHandling, nil)
        }
    }
}

extension AsyncThrowingStream where Element == String, Failure == Error {
    func mapLines<T: Sendable>(_ transform: @escaping @Sendable (String) throws -> T?) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream<T, Error> { continuation in
            let task = Task {
                do {
                    for try await line in self {
                        if let value = try transform(line) { continuation.yield(value) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
