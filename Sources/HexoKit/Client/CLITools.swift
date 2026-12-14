import Foundation

public struct KubeCLI: Sendable {
    public let profile: ClusterProfile

    public init(profile: ClusterProfile) {
        self.profile = profile
    }

    public var baseArguments: [String] {
        ["--kubeconfig", profile.source.url.path, "--context", profile.contextName]
    }

    public static var kubectlAvailable: Bool { Shell.which("kubectl") != nil }
    public static var helmAvailable: Bool { Shell.which("helm") != nil }

    public func kubectl(_ arguments: [String], input: String? = nil) async throws -> ShellResult {
        try await Shell.run("kubectl", baseArguments + arguments, input: input.map { Data($0.utf8) })
    }

    public func helm(_ arguments: [String]) async throws -> ShellResult {
        try await Shell.run("helm", ["--kubeconfig", profile.source.url.path, "--kube-context", profile.contextName] + arguments, timeout: 600)
    }

    public func helmReleases() async throws -> [HelmRelease] {
        let result = try await helm(["list", "--all-namespaces", "--deployed", "--failed", "--pending", "--superseded", "--uninstalling", "-o", "json"])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return try JSONDecoder().decode([HelmRelease].self, from: result.stdout)
    }

    public func helmValues(release: String, namespace: String) async throws -> String {
        let result = try await helm(["get", "values", release, "-n", namespace, "--all", "-o", "yaml"])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }

    public func helmManifest(release: String, namespace: String) async throws -> String {
        let result = try await helm(["get", "manifest", release, "-n", namespace])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }

    public func helmHistory(release: String, namespace: String) async throws -> [HelmRevision] {
        let result = try await helm(["history", release, "-n", namespace, "-o", "json"])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return try JSONDecoder().decode([HelmRevision].self, from: result.stdout)
    }

    public func helmRollback(release: String, namespace: String, revision: Int) async throws {
        let result = try await helm(["rollback", release, String(revision), "-n", namespace])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
    }

    public func helmUninstall(release: String, namespace: String) async throws {
        let result = try await helm(["uninstall", release, "-n", namespace])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
    }

    public func helmInstall(release: String, chart: String, namespace: String, values: String?, repo: String?, version: String?) async throws -> String {
        var arguments = ["upgrade", "--install", release, chart, "-n", namespace, "--create-namespace"]
        if let repo, !repo.isEmpty { arguments += ["--repo", repo] }
        if let version, !version.isEmpty { arguments += ["--version", version] }
        var valuesURL: URL?
        if let values, !values.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("hexonetes-values-\(UUID().uuidString).yaml")
            try values.write(to: url, atomically: true, encoding: .utf8)
            arguments += ["-f", url.path]
            valuesURL = url
        }
        defer { valuesURL.map { try? FileManager.default.removeItem(at: $0) } }
        let result = try await helm(arguments)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }

    public func helmInstallArguments(release: String, chart: String, namespace: String, valuesFile: URL?, repo: String?, version: String?, dryRun: Bool, wait: Bool, createNamespace: Bool) -> [String] {
        var arguments = ["--kubeconfig", profile.source.url.path, "--kube-context", profile.contextName, "upgrade", "--install", release, chart, "-n", namespace]
        if createNamespace { arguments.append("--create-namespace") }
        if let repo, !repo.isEmpty, !chart.hasPrefix("oci://") { arguments += ["--repo", repo] }
        if let version, !version.isEmpty { arguments += ["--version", version] }
        if let valuesFile { arguments += ["-f", valuesFile.path] }
        if dryRun { arguments.append("--dry-run=server") }
        if wait, !dryRun { arguments += ["--wait", "--timeout", "10m"] }
        return arguments
    }

    public func helmNamespaces() async throws -> [String] {
        let result = try await kubectl(["get", "namespaces", "-o", "jsonpath={.items[*].metadata.name}"])
        guard result.succeeded else { return [] }
        return result.output.split(separator: " ").map(String.init).sorted()
    }

    public func terminalCommand(_ arguments: [String]) -> String {
        (["kubectl"] + baseArguments + arguments).map(Self.shellQuote).joined(separator: " ")
    }

    public var shellAliasCommand: String {
        let prefix = (["kubectl"] + baseArguments).map(Self.shellQuote).joined(separator: " ")
        return "alias kubectl=\(Self.shellQuote(prefix)); alias k=kubectl; alias helm=\(Self.shellQuote("helm --kubeconfig \(Self.shellQuote(profile.source.url.path)) --kube-context \(Self.shellQuote(profile.contextName))"))"
    }

    public static func shellQuote(_ value: String) -> String {
        if value.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@".contains($0) }) { return value }
        return "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

public struct HelmRelease: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(namespace)/\(name)" }
    public let name: String
    public let namespace: String
    public let revision: String
    public let updated: String
    public let status: String
    public let chart: String
    public let appVersion: String

    enum CodingKeys: String, CodingKey {
        case name, namespace, revision, updated, status, chart
        case appVersion = "app_version"
    }
}

public struct HelmRevision: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { revision }
    public let revision: Int
    public let updated: String
    public let status: String
    public let chart: String
    public let appVersion: String?
    public let description: String?

    enum CodingKeys: String, CodingKey {
        case revision, updated, status, chart, description
        case appVersion = "app_version"
    }
}

public final class PortForward: @unchecked Sendable, Identifiable {
    public let id = UUID()
    public let profileName: String
    public let namespace: String
    public let target: String
    public let localPort: Int
    public let remotePort: Int
    private var process: Process?
    private let lock = NSLock()
    private var log: [String] = []

    public init(profileName: String, namespace: String, target: String, localPort: Int, remotePort: Int) {
        self.profileName = profileName
        self.namespace = namespace
        self.target = target
        self.localPort = localPort
        self.remotePort = remotePort
    }

    public var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }
    public var output: [String] { lock.withLock { log } }
    public var url: URL? { URL(string: "http://localhost:\(localPort)") }

    public func start(cli: KubeCLI, onExit: @escaping @Sendable (Int32) -> Void) throws {
        guard let kubectl = Shell.which("kubectl") else { throw KubeError.tool("kubectl not found in PATH") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: kubectl)
        process.arguments = cli.baseArguments + ["port-forward", "-n", namespace, target, "\(localPort):\(remotePort)", "--address", "127.0.0.1"]
        process.environment = Shell.environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let buffer = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let lines = buffer.append(handle.availableData)
            guard let self, !lines.isEmpty else { return }
            lock.withLock {
                log.append(contentsOf: lines)
                if log.count > 200 { log.removeFirst(log.count - 200) }
            }
        }
        process.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            // The reason for the exit is usually the last thing written.
            var lines = buffer.append(Shell.drain(pipe.fileHandleForReading))
            if let rest = buffer.flush() { lines.append(rest) }
            if let self, !lines.isEmpty {
                self.lock.withLock { self.log.append(contentsOf: lines) }
            }
            onExit(process.terminationStatus)
        }
        try process.run()
        lock.withLock { self.process = process }
    }

    public func stop() {
        lock.withLock { process?.terminate() }
    }
}
