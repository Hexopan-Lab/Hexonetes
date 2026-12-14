import Foundation

public struct ContainerdRuntime: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let command: String
    public let prefix: [String]
    public var host: SSHHost?
    public var sudo = false

    public init(name: String, command: String, prefix: [String], host: SSHHost? = nil, sudo: Bool = false) {
        self.name = name
        self.command = command
        self.prefix = prefix
        self.host = host
        self.sudo = sudo
    }

    public static func remote(_ host: SSHHost, sudo: Bool) -> ContainerdRuntime {
        ContainerdRuntime(name: "nerdctl @ \(host.name)\(sudo ? " (sudo)" : "")", command: "nerdctl", prefix: [], host: host, sudo: sudo)
    }

    public static func detect() -> [ContainerdRuntime] {
        var runtimes: [ContainerdRuntime] = []
        if Shell.which("nerdctl") != nil {
            runtimes.append(ContainerdRuntime(name: "nerdctl", command: "nerdctl", prefix: []))
        }
        if Shell.which("colima") != nil {
            runtimes.append(ContainerdRuntime(name: "Colima (containerd)", command: "colima", prefix: ["nerdctl", "--"]))
        }
        if Shell.which("lima") != nil {
            runtimes.append(ContainerdRuntime(name: "Lima", command: "lima", prefix: ["nerdctl"]))
        }
        if Shell.which("finch") != nil {
            runtimes.append(ContainerdRuntime(name: "Finch", command: "finch", prefix: []))
        }
        return runtimes
    }
}

public struct ContainerdContainer: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { raw["ID"]?.string ?? "" }
    public var name: String { raw["Names"]?.string ?? id }
    public var image: String { raw["Image"]?.string ?? "" }
    public var status: String { raw["Status"]?.string ?? "" }
    public var command: String { raw["Command"]?.string ?? "" }
    public var ports: String { raw["Ports"]?.string ?? "" }
    public var created: String { raw["CreatedAt"]?.string ?? "" }
    public var isRunning: Bool { status.lowercased().hasPrefix("up") }
}

public struct ContainerdImage: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { "\(repository):\(tag)@\(raw["ID"]?.string ?? "")" }
    public var repository: String { raw["Repository"]?.string ?? "" }
    public var tag: String { raw["Tag"]?.string ?? "" }
    public var size: String { raw["Size"]?.string ?? "" }
    public var platform: String { raw["Platform"]?.string ?? "" }
    public var created: String { raw["CreatedSince"]?.string ?? raw["CreatedAt"]?.string ?? "" }
}

public struct ContainerdClient: Sendable {
    public let runtime: ContainerdRuntime
    public var namespace: String

    public init(runtime: ContainerdRuntime, namespace: String = "default") {
        self.runtime = runtime
        self.namespace = namespace
    }

    private func run(_ arguments: [String], timeout: TimeInterval = 60) async throws -> ShellResult {
        let result = try await RemoteExec.run(runtime.command, runtime.prefix + ["--namespace", namespace] + arguments, on: runtime.host, sudo: runtime.sudo, timeout: timeout)
        guard result.succeeded else {
            throw KubeError.tool(result.errorOutput.isEmpty ? "\(runtime.name) failed" : result.errorOutput)
        }
        return result
    }

    private func jsonLines(_ output: String) -> [JSONValue] {
        output.split(separator: "\n").compactMap { try? JSONValue.parse(Data($0.utf8)) }
    }

    public func namespaces() async throws -> [String] {
        let result = try await RemoteExec.run(runtime.command, runtime.prefix + ["namespace", "ls", "-q"], on: runtime.host, sudo: runtime.sudo)
        guard result.succeeded else { return ["default", "k8s.io", "buildkit"] }
        let names = result.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return names.isEmpty ? ["default"] : names
    }

    public func containers() async throws -> [ContainerdContainer] {
        jsonLines(try await run(["ps", "-a", "--format", "{{json .}}"]).output).map(ContainerdContainer.init)
    }

    public func images() async throws -> [ContainerdImage] {
        jsonLines(try await run(["images", "--format", "{{json .}}"]).output).map(ContainerdImage.init)
    }

    public func action(_ action: String, container: String) async throws {
        _ = try await run([action, container])
    }

    public func remove(container: String) async throws {
        _ = try await run(["rm", "-f", container])
    }

    public func removeImage(_ reference: String) async throws {
        _ = try await run(["rmi", reference])
    }

    public func pull(_ reference: String) async throws -> String {
        try await run(["pull", reference], timeout: 900).output
    }

    public func logs(_ container: String, tail: Int = 500) async throws -> String {
        let result = try await RemoteExec.run(runtime.command, runtime.prefix + ["--namespace", namespace, "logs", "--tail", String(tail), container], on: runtime.host, sudo: runtime.sudo)
        return result.output + result.errorOutput
    }

    public func stats() async throws -> [JSONValue] {
        let output = try await run(["stats", "--no-stream", "--format", "{{json .}}"]).output
        return jsonLines(output)
    }

    public func imageHistory(_ reference: String) async throws -> String {
        try await run(["image", "history", reference]).output
    }

    public func tag(_ source: String, _ target: String) async throws {
        _ = try await run(["tag", source, target])
    }

    public func stream(_ arguments: [String]) -> AsyncThrowingStream<String, Error> {
        RemoteExec.stream(runtime.command, runtime.prefix + ["--namespace", namespace] + arguments, on: runtime.host, sudo: runtime.sudo)
    }

    public func runContainer(image: String, name: String, ports: [String], env: [String], command: [String]) -> AsyncThrowingStream<String, Error> {
        var arguments = ["run", "-d"]
        if !name.isEmpty { arguments += ["--name", name] }
        for port in ports where !port.isEmpty { arguments += ["-p", port] }
        for item in env where !item.isEmpty { arguments += ["-e", item] }
        return stream(arguments + [image] + command)
    }

    public func exec(_ container: String, command: String) -> AsyncThrowingStream<String, Error> {
        stream(["exec", container, "sh", "-c", command])
    }

    public func push(_ reference: String) -> AsyncThrowingStream<String, Error> {
        stream(["push", reference])
    }

    public func build(context: URL, tag: String) -> AsyncThrowingStream<String, Error> {
        stream(["build", "-t", tag, context.path])
    }

    public func prune() async throws -> String {
        try await run(["system", "prune", "-f"], timeout: 300).output
    }

    public func inspect(_ container: String) async throws -> String {
        try await run(["inspect", container]).output
    }
}
