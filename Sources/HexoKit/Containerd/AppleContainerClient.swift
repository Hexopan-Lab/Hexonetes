import Foundation

public struct AppleContainer: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { raw["id"]?.string ?? "" }
    public var image: String { raw.path("configuration", "image", "reference")?.string ?? "" }
    public var state: String { raw.path("status", "state")?.string ?? "unknown" }
    public var isRunning: Bool { state == "running" }
    public var address: String {
        (raw.path("status", "networks")?.array ?? []).compactMap { $0["ipv4Address"]?.string?.components(separatedBy: "/").first }.joined(separator: ", ")
    }
    public var cpus: Int { raw.path("configuration", "resources", "cpus")?.int ?? 0 }
    public var memory: Double { raw.path("configuration", "resources", "memoryInBytes")?.double ?? 0 }
    public var platform: String {
        "\(raw.path("configuration", "platform", "os")?.string ?? "")/\(raw.path("configuration", "platform", "architecture")?.string ?? "")"
    }
    public var command: String {
        let process = raw.path("configuration", "initProcess")
        return ([process?["executable"]?.string ?? ""] + (process?["arguments"]?.array ?? []).compactMap(\.string)).joined(separator: " ")
    }
    public var ports: String {
        (raw.path("configuration", "publishedPorts")?.array ?? []).map { port in
            "\(port["hostAddress"]?.string ?? "0.0.0.0"):\(port["hostPort"]?.int ?? 0)→\(port["containerPort"]?.int ?? 0)/\(port["proto"]?.string ?? "tcp")"
        }.joined(separator: ", ")
    }
    public var started: Date? { raw.path("status", "startedDate")?.string.flatMap(KubeDate.parse) }
    public var tone: StatusTone {
        switch state {
        case "running": .ok
        case "stopped": .neutral
        default: .warning
        }
    }
}

public struct AppleImage: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { raw["id"]?.string ?? reference }
    public var reference: String { raw.path("configuration", "name")?.string ?? "" }
    public var digest: String { raw.path("configuration", "descriptor", "digest")?.string ?? "" }
    public var size: Double { (raw["variants"]?.array ?? []).compactMap { $0["size"]?.double }.max() ?? 0 }
    public var platforms: [String] {
        (raw["variants"]?.array ?? []).compactMap { variant in
            guard let os = variant.path("platform", "os")?.string, os != "unknown" else { return nil }
            return "\(os)/\(variant.path("platform", "architecture")?.string ?? "")"
        }
    }
    public var created: Date? { raw.path("configuration", "creationDate")?.string.flatMap(KubeDate.parse) }
}

public struct AppleContainerStats: Sendable, Identifiable {
    public let id: String
    public let cpuUsec: Double
    public let memory: Double
    public let memoryLimit: Double
    public let rx: Double
    public let tx: Double
    public let processes: Int
}

public struct AppleRunRequest: Sendable {
    public var image: String
    public var name = ""
    public var ports: [String] = []
    public var env: [String] = []
    public var cpus = ""
    public var memory = ""
    public var volumes: [String] = []
    public var command: [String] = []
    public var rosetta = false
    public var remove = false

    public init(image: String) {
        self.image = image
    }

    var arguments: [String] {
        var arguments = ["run", "--detach"]
        if !name.isEmpty { arguments += ["--name", name] }
        for port in ports where !port.isEmpty { arguments += ["--publish", port] }
        for item in env where !item.isEmpty { arguments += ["--env", item] }
        for volume in volumes where !volume.isEmpty { arguments += ["--volume", volume] }
        if !cpus.isEmpty { arguments += ["--cpus", cpus] }
        if !memory.isEmpty { arguments += ["--memory", memory] }
        if rosetta { arguments.append("--rosetta") }
        if remove { arguments.append("--rm") }
        return arguments + [image] + command
    }
}

public struct AppleContainerClient: Sendable {
    public let host: SSHHost?

    public init(host: SSHHost? = nil) {
        self.host = host
    }

    public static var isInstalled: Bool { Shell.which("container") != nil }

    private func stream(_ arguments: [String]) -> AsyncThrowingStream<String, Error> {
        RemoteExec.stream("container", arguments, on: host)
    }

    private func run(_ arguments: [String], timeout: TimeInterval = 60) async throws -> ShellResult {
        let result = try await RemoteExec.run("container", arguments, on: host, timeout: timeout)
        guard result.succeeded else {
            throw KubeError.tool(result.errorOutput.isEmpty ? result.output : result.errorOutput)
        }
        return result
    }

    private func json(_ arguments: [String]) async throws -> JSONValue {
        let result = try await run(arguments + ["--format", "json"])
        return (try? JSONValue.parse(result.stdout)) ?? .array([])
    }

    public func systemRunning() async -> Bool {
        guard let result = try? await RemoteExec.run("container", ["system", "status"], on: host, timeout: 15) else { return false }
        return result.succeeded && result.output.contains("running")
    }

    public func startSystem() -> AsyncThrowingStream<String, Error> {
        stream(["system", "start", "--enable-kernel-install"])
    }

    public func stopSystem() async throws {
        _ = try await run(["system", "stop"], timeout: 120)
    }

    public func containers() async throws -> [AppleContainer] {
        try await json(["list", "--all"]).array.map(AppleContainer.init).sorted { $0.id < $1.id }
    }

    public func images() async throws -> [AppleImage] {
        try await json(["image", "list"]).array.map(AppleImage.init).sorted { $0.reference < $1.reference }
    }

    public func stats() async throws -> [AppleContainerStats] {
        try await json(["stats", "--no-stream"]).array.map { item in
            AppleContainerStats(
                id: item["id"]?.string ?? "",
                cpuUsec: item["cpuUsageUsec"]?.double ?? 0,
                memory: item["memoryUsageBytes"]?.double ?? 0,
                memoryLimit: item["memoryLimitBytes"]?.double ?? 0,
                rx: item["networkRxBytes"]?.double ?? 0,
                tx: item["networkTxBytes"]?.double ?? 0,
                processes: item["numProcesses"]?.int ?? 0
            )
        }
    }

    public func action(_ verb: String, _ id: String) async throws {
        _ = try await run([verb, id], timeout: 120)
    }

    public func delete(_ id: String) async throws {
        _ = try await run(["delete", "--force", id], timeout: 120)
    }

    public func deleteImage(_ reference: String) async throws {
        _ = try await run(["image", "delete", reference], timeout: 120)
    }

    public func inspect(_ id: String) async throws -> String {
        try await run(["inspect", id]).output
    }

    public func logs(_ id: String) -> AsyncThrowingStream<String, Error> {
        stream(["logs", "--follow", id])
    }

    public func exec(_ id: String, command: String) -> AsyncThrowingStream<String, Error> {
        stream(["exec", id, "sh", "-c", command])
    }

    public func pull(_ reference: String) -> AsyncThrowingStream<String, Error> {
        stream(["image", "pull", reference])
    }

    public func runContainer(_ request: AppleRunRequest) -> AsyncThrowingStream<String, Error> {
        stream(request.arguments)
    }

    public func build(context: URL, tag: String, file: String?) -> AsyncThrowingStream<String, Error> {
        var arguments = ["build", "--tag", tag]
        if let file, !file.isEmpty { arguments += ["--file", file] }
        return stream(arguments + [context.path])
    }

    public func prune() async throws -> String {
        try await run(["prune"], timeout: 300).output
    }
}
