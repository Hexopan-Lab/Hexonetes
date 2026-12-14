import Foundation
import Security

public struct ResolvedCredentials: @unchecked Sendable {
    public var serverURL: URL
    public var anchors: [SecCertificate]
    public var insecure: Bool
    public var tlsServerName: String?
    public var identity: SecIdentity?
    public var bearerToken: String?
    public var basicAuth: (String, String)?
    public var impersonate: String?
    public var expiresAt: Date?

    public var authorizationHeader: String? {
        if let bearerToken { return "Bearer \(bearerToken)" }
        if let (user, password) = basicAuth {
            return "Basic \(Data("\(user):\(password)".utf8).base64EncodedString())"
        }
        return nil
    }
}

public enum CredentialResolver {
    public static func resolve(profile: ClusterProfile) async throws -> ResolvedCredentials {
        guard let cluster = profile.cluster else {
            throw KubeError.invalidConfig("cluster \"\(profile.context.cluster)\" missing for context \(profile.contextName)")
        }
        guard let serverURL = URL(string: cluster.server) else { throw KubeError.invalidURL(cluster.server) }
        let baseDirectory = profile.source.url.deletingLastPathComponent()

        var anchors: [SecCertificate] = []
        if let data = cluster.certificateAuthorityData.flatMap({ Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }) {
            anchors = try PEM.certificates(from: data)
        } else if let path = cluster.certificateAuthority {
            anchors = try PEM.certificates(from: Data(contentsOf: resolve(path, base: baseDirectory)))
        }

        var credentials = ResolvedCredentials(
            serverURL: serverURL,
            anchors: anchors,
            insecure: cluster.insecureSkipTLSVerify ?? false,
            tlsServerName: cluster.tlsServerName,
            impersonate: profile.user?.impersonate
        )

        guard let user = profile.user else { return credentials }

        if let token = user.token {
            credentials.bearerToken = token
        } else if let tokenFile = user.tokenFile {
            credentials.bearerToken = try String(contentsOf: resolve(tokenFile, base: baseDirectory), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let username = user.username, let password = user.password {
            credentials.basicAuth = (username, password)
        }

        var certData = user.clientCertificateData.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        var keyData = user.clientKeyData.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        if certData == nil, let path = user.clientCertificate {
            certData = try Data(contentsOf: resolve(path, base: baseDirectory))
        }
        if keyData == nil, let path = user.clientKey {
            keyData = try Data(contentsOf: resolve(path, base: baseDirectory))
        }

        if let exec = user.exec {
            let result = try await ExecCredentialProvider.shared.credential(for: exec, cacheKey: profile.id, cluster: cluster)
            if let token = result.token { credentials.bearerToken = token }
            if let cert = result.clientCertificateData, let key = result.clientKeyData {
                certData = Data(cert.utf8)
                keyData = Data(key.utf8)
            }
            credentials.expiresAt = result.expiration
        }

        if let certData, let keyData {
            credentials.identity = try IdentityBuilder.identity(certificatePEM: certData, keyPEM: keyData)
        }
        return credentials
    }

    static func resolve(_ path: String, base: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return base.appendingPathComponent(expanded)
    }
}

public enum PEM {
    public static func blocks(_ data: Data, label: String) -> [Data] {
        let text = String(decoding: data, as: UTF8.self)
        let begin = "-----BEGIN \(label)-----"
        let end = "-----END \(label)-----"
        var result: [Data] = []
        var remainder = text[...]
        while let start = remainder.range(of: begin), let stop = remainder.range(of: end, range: start.upperBound..<remainder.endIndex) {
            let body = remainder[start.upperBound..<stop.lowerBound]
                .components(separatedBy: .whitespacesAndNewlines)
                .joined()
            if let der = Data(base64Encoded: body) { result.append(der) }
            remainder = remainder[stop.upperBound...]
        }
        return result
    }

    public static func certificates(from data: Data) throws -> [SecCertificate] {
        let ders = blocks(data, label: "CERTIFICATE")
        let candidates = ders.isEmpty ? [data] : ders
        let certificates = candidates.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        if certificates.isEmpty { throw KubeError.invalidConfig("could not parse certificate authority") }
        return certificates
    }
}

public enum IdentityBuilder {
    private static let cache = IdentityCache()

    public static func identity(certificatePEM: Data, keyPEM: Data) throws -> SecIdentity {
        let cacheKey = (certificatePEM + keyPEM).hashValue
        if let cached = cache.get(cacheKey) { return cached }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hexonetes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let certURL = directory.appendingPathComponent("cert.pem")
        let keyURL = directory.appendingPathComponent("key.pem")
        let p12URL = directory.appendingPathComponent("identity.p12")
        try certificatePEM.write(to: certURL)
        try keyPEM.write(to: keyURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)

        let password = UUID().uuidString
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = ["pkcs12", "-export", "-inkey", keyURL.path, "-in", certURL.path, "-out", p12URL.path, "-passout", "pass:\(password)"]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errorPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw KubeError.auth("could not build client identity: \(message)")
        }

        let p12 = try Data(contentsOf: p12URL)
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        if #available(macOS 15.0, *) {
            options[kSecImportToMemoryOnly as String] = true
        }
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let identityRef = first[kSecImportItemIdentity as String] else {
            throw KubeError.auth("could not import client certificate (OSStatus \(status))")
        }
        let identity = identityRef as! SecIdentity
        cache.set(cacheKey, identity)
        return identity
    }
}

final class IdentityCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int: SecIdentity] = [:]

    func get(_ key: Int) -> SecIdentity? { lock.withLock { storage[key] } }
    func set(_ key: Int, _ identity: SecIdentity) { lock.withLock { storage[key] = identity } }
}

public struct ExecCredentialResult: Sendable {
    public var token: String?
    public var clientCertificateData: String?
    public var clientKeyData: String?
    public var expiration: Date?
}

public actor ExecCredentialProvider {
    public static let shared = ExecCredentialProvider()
    private var cache: [String: ExecCredentialResult] = [:]

    public func invalidate(_ key: String) {
        cache.removeValue(forKey: key)
    }

    public func credential(for exec: ExecConfig, cacheKey: String, cluster: Cluster) async throws -> ExecCredentialResult {
        if let cached = cache[cacheKey] {
            if let expiration = cached.expiration {
                if expiration.timeIntervalSinceNow > 60 { return cached }
            } else {
                return cached
            }
        }
        let apiVersion = exec.apiVersion ?? "client.authentication.k8s.io/v1beta1"
        var execInfo: JSONValue = [
            "apiVersion": .string(apiVersion),
            "kind": "ExecCredential",
            "spec": ["interactive": false],
        ]
        if exec.provideClusterInfo == true {
            var clusterInfo: JSONValue = ["server": .string(cluster.server)]
            if let ca = cluster.certificateAuthorityData {
                clusterInfo = clusterInfo.setting(["certificate-authority-data"], to: .string(ca))
            }
            execInfo = execInfo.setting(["spec", "cluster"], to: clusterInfo)
        }
        var env = Dictionary((exec.env ?? []).map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        env["KUBERNETES_EXEC_INFO"] = String(decoding: try JSONCoding.encoder.encode(execInfo), as: UTF8.self)

        let result = try await Shell.run(exec.command, exec.args ?? [], extraEnv: env, timeout: 120)
        guard result.succeeded else {
            throw KubeError.auth("exec plugin \(exec.command) failed: \(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let json: JSONValue
        do {
            json = try JSONValue.parse(result.stdout)
        } catch {
            throw KubeError.auth("exec plugin returned invalid JSON")
        }
        let status = json["status"] ?? .object([:])
        let credential = ExecCredentialResult(
            token: status["token"]?.string,
            clientCertificateData: status["clientCertificateData"]?.string,
            clientKeyData: status["clientKeyData"]?.string,
            expiration: status["expirationTimestamp"]?.string.flatMap(KubeDate.parse)
        )
        cache[cacheKey] = credential
        return credential
    }
}
