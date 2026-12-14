import Foundation

public struct DockerEndpoint: Sendable, Hashable, Identifiable, Codable {
    public var id: String { path }
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }

    public static var candidates: [DockerEndpoint] {
        let home = NSHomeDirectory()
        return [
            DockerEndpoint(name: "Docker Desktop", path: "\(home)/.docker/run/docker.sock"),
            DockerEndpoint(name: "OrbStack", path: "\(home)/.orbstack/run/docker.sock"),
            DockerEndpoint(name: "Colima", path: "\(home)/.colima/default/docker.sock"),
            DockerEndpoint(name: "Rancher Desktop", path: "\(home)/.rd/docker.sock"),
            DockerEndpoint(name: "Lima", path: "\(home)/.lima/docker/sock/docker.sock"),
            DockerEndpoint(name: "Podman", path: "\(home)/.local/share/containers/podman/machine/podman.sock"),
            DockerEndpoint(name: "System", path: "/var/run/docker.sock"),
        ]
    }

    public static var available: [DockerEndpoint] {
        var seen = Set<String>()
        return candidates.filter { endpoint in
            let resolved = (endpoint.path as NSString).resolvingSymlinksInPath
            return UnixHTTPClient.isSocket(endpoint.path) && seen.insert(resolved).inserted
        }
    }
}

public struct DockerContainer: Sendable, Identifiable, Hashable {
    public let raw: JSONValue

    public var id: String { raw["Id"]?.string ?? "" }
    public var shortID: String { String(id.prefix(12)) }
    public var name: String { (raw["Names"]?.array.first?.string ?? shortID).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    public var image: String { raw["Image"]?.string ?? "" }
    public var state: String { raw["State"]?.string ?? "" }
    public var status: String { raw["Status"]?.string ?? "" }
    public var command: String { raw["Command"]?.string ?? "" }
    public var created: Date { Date(timeIntervalSince1970: raw["Created"]?.double ?? 0) }
    public var labels: [String: String] { raw["Labels"]?.object.compactMapValues(\.string) ?? [:] }
    public var composeProject: String? { labels["com.docker.compose.project"] }
    public var isRunning: Bool { state == "running" }
    public var isPaused: Bool { state == "paused" }
    public var ports: String {
        (raw["Ports"]?.array ?? []).compactMap { port -> String? in
            guard let privatePort = port["PrivatePort"]?.int else { return nil }
            let type = port["Type"]?.string ?? "tcp"
            if let publicPort = port["PublicPort"]?.int {
                return "\(port["IP"]?.string ?? "0.0.0.0"):\(publicPort)→\(privatePort)/\(type)"
            }
            return "\(privatePort)/\(type)"
        }.uniqued().joined(separator: ", ")
    }
    public var tone: StatusTone {
        switch state {
        case "running": .ok
        case "paused", "restarting": .warning
        case "exited": status.contains("(0)") ? .neutral : .error
        case "dead": .error
        default: .neutral
        }
    }
}

public struct DockerImage: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { raw["Id"]?.string ?? "" }
    public var shortID: String { String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12)) }
    public var tags: [String] { (raw["RepoTags"]?.array ?? []).compactMap(\.string).filter { $0 != "<none>:<none>" } }
    public var displayName: String { tags.first ?? "<none>" }
    public var size: Double { raw["Size"]?.double ?? 0 }
    public var created: Date { Date(timeIntervalSince1970: raw["Created"]?.double ?? 0) }
    public var containers: Int { raw["Containers"]?.int ?? -1 }
}

public struct DockerVolume: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { name }
    public var name: String { raw["Name"]?.string ?? "" }
    public var driver: String { raw["Driver"]?.string ?? "" }
    public var mountpoint: String { raw["Mountpoint"]?.string ?? "" }
    public var created: String { raw["CreatedAt"]?.string ?? "" }
}

public struct DockerNetwork: Sendable, Identifiable, Hashable {
    public let raw: JSONValue
    public var id: String { raw["Id"]?.string ?? "" }
    public var name: String { raw["Name"]?.string ?? "" }
    public var driver: String { raw["Driver"]?.string ?? "" }
    public var scope: String { raw["Scope"]?.string ?? "" }
    public var subnet: String { raw.path("IPAM", "Config")?[0]?["Subnet"]?.string ?? "-" }
}

public struct DockerStats: Sendable {
    public let cpuPercent: Double
    public let memoryUsage: Double
    public let memoryLimit: Double
    public let networkRx: Double
    public let networkTx: Double

    init(_ json: JSONValue) {
        let cpuDelta = (json.path("cpu_stats", "cpu_usage", "total_usage")?.double ?? 0) - (json.path("precpu_stats", "cpu_usage", "total_usage")?.double ?? 0)
        let systemDelta = (json.path("cpu_stats", "system_cpu_usage")?.double ?? 0) - (json.path("precpu_stats", "system_cpu_usage")?.double ?? 0)
        let cpus = json.path("cpu_stats", "online_cpus")?.double ?? Double(json.path("cpu_stats", "cpu_usage", "percpu_usage")?.array.count ?? 1)
        cpuPercent = systemDelta > 0 && cpuDelta > 0 ? (cpuDelta / systemDelta) * cpus * 100 : 0
        let cache = json.path("memory_stats", "stats", "inactive_file")?.double ?? json.path("memory_stats", "stats", "cache")?.double ?? 0
        memoryUsage = max(0, (json.path("memory_stats", "usage")?.double ?? 0) - cache)
        memoryLimit = json.path("memory_stats", "limit")?.double ?? 0
        let networks = json["networks"]?.object ?? [:]
        networkRx = networks.values.reduce(0) { $0 + ($1["rx_bytes"]?.double ?? 0) }
        networkTx = networks.values.reduce(0) { $0 + ($1["tx_bytes"]?.double ?? 0) }
    }
}

public struct DockerLayer: Sendable, Identifiable, Hashable {
    public let id: String
    public let createdBy: String
    public let size: Double
    public let created: Date
    public let comment: String
}

public struct DockerComposeProject: Sendable, Identifiable, Hashable {
    public var id: String { name }
    public let name: String
    public let workingDirectory: String?
    public let configFiles: String?
    public let containers: [DockerContainer]

    public var running: Int { containers.filter(\.isRunning).count }
}

public struct DockerRunRequest: Sendable {
    public var image: String
    public var name: String
    public var ports: [(host: String, container: String)]
    public var env: [String]
    public var command: [String]
    public var gpus: Bool
    public var autoRemove: Bool

    public init(image: String, name: String = "", ports: [(host: String, container: String)] = [], env: [String] = [], command: [String] = [], gpus: Bool = false, autoRemove: Bool = false) {
        self.image = image
        self.name = name
        self.ports = ports
        self.env = env
        self.command = command
        self.gpus = gpus
        self.autoRemove = autoRemove
    }
}

public final class DockerClient: Sendable {
    public let endpoint: DockerEndpoint
    private let http: UnixHTTPClient

    public init(endpoint: DockerEndpoint) {
        self.endpoint = endpoint
        http = UnixHTTPClient(socketPath: endpoint.path)
    }

    private func call(_ method: String, _ path: String, body: JSONValue? = nil, timeout: TimeInterval = 30) async throws -> JSONValue {
        let payload = try body.map { try JSONCoding.encoder.encode($0) }
        let response = try await http.request(method: method, path: "/v1.43\(path)", body: payload, timeout: timeout)
        guard (200..<300).contains(response.status) else {
            let message = (try? JSONValue.parse(response.body))?["message"]?.string ?? String(decoding: response.body, as: UTF8.self)
            throw KubeError.http(status: response.status, reason: "Docker", message: message)
        }
        if response.body.isEmpty { return .null }
        return (try? JSONValue.parse(response.body)) ?? .string(String(decoding: response.body, as: UTF8.self))
    }

    public func ping() async -> Bool {
        (try? await http.request(method: "GET", path: "/_ping", timeout: 3).status) == 200
    }

    public func info() async throws -> JSONValue { try await call("GET", "/info") }
    public func version() async throws -> JSONValue { try await call("GET", "/version") }

    public func containers(all: Bool = true) async throws -> [DockerContainer] {
        try await call("GET", "/containers/json?all=\(all ? 1 : 0)").array.map(DockerContainer.init)
    }

    public func inspect(container id: String) async throws -> JSONValue { try await call("GET", "/containers/\(id)/json") }

    public func containerAction(_ id: String, action: String) async throws {
        _ = try await call("POST", "/containers/\(id)/\(action)", timeout: 60)
    }

    public func removeContainer(_ id: String, force: Bool = true) async throws {
        _ = try await call("DELETE", "/containers/\(id)?force=\(force ? 1 : 0)&v=1")
    }

    public func stats(_ id: String) async throws -> DockerStats {
        DockerStats(try await call("GET", "/containers/\(id)/stats?stream=false&one-shot=false", timeout: 15))
    }

    public func images() async throws -> [DockerImage] {
        try await call("GET", "/images/json").array.map(DockerImage.init).sorted { $0.created > $1.created }
    }

    public func removeImage(_ id: String, force: Bool = false) async throws {
        _ = try await call("DELETE", "/images/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)?force=\(force ? 1 : 0)")
    }

    /// Percent-encodes one query value, including the characters that would end it.
    static func queryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public func pull(_ reference: String) -> AsyncThrowingStream<String, Error> {
        // The tag is what follows the last colon, unless that colon belongs to a registry port
        // ("localhost:5000/app"). A digest reference carries no tag.
        let image: String
        let tag: String
        if reference.contains("@") {
            image = reference
            tag = ""
        } else if let colon = reference.lastIndex(of: ":"), !reference[colon...].contains("/") {
            image = String(reference[..<colon])
            tag = String(reference[reference.index(after: colon)...])
        } else {
            image = reference
            tag = "latest"
        }
        var path = "/v1.43/images/create?fromImage=\(Self.queryValue(image))"
        if !tag.isEmpty { path += "&tag=\(Self.queryValue(tag))" }
        return messages(http.stream(path: path, method: "POST")) { json in
            let status = json["status"]?.string ?? json["error"]?.string ?? ""
            let progress = json["progress"]?.string ?? ""
            let id = json["id"]?.string.map { "\($0): " } ?? ""
            return "\(id)\(status) \(progress)".trimmingCharacters(in: .whitespaces)
        }
    }

    public func volumes() async throws -> [DockerVolume] {
        (try await call("GET", "/volumes"))["Volumes"]?.array.map(DockerVolume.init) ?? []
    }

    public func removeVolume(_ name: String) async throws {
        _ = try await call("DELETE", "/volumes/\(name)")
    }

    public func networks() async throws -> [DockerNetwork] {
        try await call("GET", "/networks").array.map(DockerNetwork.init)
    }

    public func removeNetwork(_ id: String) async throws {
        _ = try await call("DELETE", "/networks/\(id)")
    }

    public func prune(_ target: String) async throws -> JSONValue {
        try await call("POST", "/\(target)/prune", timeout: 300)
    }

    public func diskUsage() async throws -> JSONValue {
        try await call("GET", "/system/df", timeout: 60)
    }

    public func run(_ request: DockerRunRequest) async throws -> String {
        var exposed: [String: JSONValue] = [:]
        var bindings: [String: JSONValue] = [:]
        for port in request.ports where !port.container.isEmpty {
            let key = port.container.contains("/") ? port.container : "\(port.container)/tcp"
            exposed[key] = .object([:])
            bindings[key] = [["HostPort": .string(port.host)]]
        }
        var hostConfig: JSONValue = ["PortBindings": .object(bindings), "AutoRemove": .bool(request.autoRemove)]
        if request.gpus {
            hostConfig = hostConfig.setting(["DeviceRequests"], to: [["Driver": "", "Count": -1, "Capabilities": [["gpu"]]]])
        }
        var body: JSONValue = [
            "Image": .string(request.image),
            "Env": .array(request.env.map(JSONValue.string)),
            "ExposedPorts": .object(exposed),
            "HostConfig": hostConfig,
        ]
        if !request.command.isEmpty { body = body.setting(["Cmd"], to: .array(request.command.map(JSONValue.string))) }
        let nameQuery = request.name.isEmpty ? "" : "?name=\(Self.queryValue(request.name))"
        let created = try await call("POST", "/containers/create\(nameQuery)", body: body)
        guard let id = created["Id"]?.string else { throw KubeError.decoding("missing container id") }
        try await containerAction(id, action: "start")
        return id
    }

    public func imageHistory(_ id: String) async throws -> [DockerLayer] {
        try await call("GET", "/images/\(id)/history").array.map { item in
            DockerLayer(
                id: item["Id"]?.string ?? UUID().uuidString,
                createdBy: (item["CreatedBy"]?.string ?? "").replacingOccurrences(of: "/bin/sh -c #(nop) ", with: "").trimmingCharacters(in: .whitespaces),
                size: item["Size"]?.double ?? 0,
                created: Date(timeIntervalSince1970: item["Created"]?.double ?? 0),
                comment: item["Comment"]?.string ?? ""
            )
        }
    }

    public func inspectImage(_ id: String) async throws -> JSONValue {
        try await call("GET", "/images/\(id)/json")
    }

    public func tag(_ id: String, repository: String, tag: String) async throws {
        _ = try await call("POST", "/images/\(id)/tag?repo=\(Self.queryValue(repository))&tag=\(Self.queryValue(tag))")
    }

    public func composeProjects() async throws -> [DockerComposeProject] {
        let all = try await containers()
        return Dictionary(grouping: all.filter { $0.composeProject != nil }) { $0.composeProject! }
            .map { name, containers in
                DockerComposeProject(
                    name: name,
                    workingDirectory: containers.first?.labels["com.docker.compose.project.working_dir"],
                    configFiles: containers.first?.labels["com.docker.compose.project.config_files"],
                    containers: containers.sorted { $0.name < $1.name }
                )
            }
            .sorted { $0.name < $1.name }
    }

    private var cliEnvironment: [String: String] { ["DOCKER_HOST": "unix://\(endpoint.path)"] }

    public func cli(_ arguments: [String], directory: URL? = nil) -> AsyncThrowingStream<String, Error> {
        Shell.stream("docker", arguments, directory: directory, extraEnv: cliEnvironment)
    }

    public func compose(_ project: DockerComposeProject, _ arguments: [String]) -> AsyncThrowingStream<String, Error> {
        var base = ["compose", "-p", project.name]
        if let files = project.configFiles {
            for file in files.split(separator: ",") { base += ["-f", String(file)] }
        }
        return cli(base + arguments, directory: project.workingDirectory.map { URL(fileURLWithPath: $0) })
    }

    public func build(context: URL, tag: String, dockerfile: String?, platform: String?, noCache: Bool) -> AsyncThrowingStream<String, Error> {
        var arguments = ["build", "--progress=plain", "-t", tag]
        if let dockerfile, !dockerfile.isEmpty { arguments += ["-f", dockerfile] }
        if let platform, !platform.isEmpty { arguments += ["--platform", platform] }
        if noCache { arguments.append("--no-cache") }
        return cli(arguments + [context.path])
    }

    public func push(_ reference: String) -> AsyncThrowingStream<String, Error> {
        cli(["push", reference])
    }

    public func exec(_ container: String, command: String) -> AsyncThrowingStream<String, Error> {
        cli(["exec", container, "sh", "-c", command])
    }

    public func login(server: String, username: String, password: String) async throws -> String {
        let result = try await Shell.run("docker", ["login", server, "-u", username, "--password-stdin"], input: Data(password.utf8), extraEnv: cliEnvironment)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }

    public func allStats() async throws -> [(DockerContainer, DockerStats)] {
        let running = try await containers(all: false)
        return try await withThrowingTaskGroup(of: (DockerContainer, DockerStats)?.self) { group in
            for container in running {
                group.addTask { (try? await self.stats(container.id)).map { (container, $0) } }
            }
            var results: [(DockerContainer, DockerStats)] = []
            for try await item in group {
                if let item { results.append(item) }
            }
            return results.sorted { $0.1.cpuPercent > $1.1.cpuPercent }
        }
    }

    public func logs(_ id: String, tty: Bool, follow: Bool = true, tail: Int = 500, timestamps: Bool = false) -> AsyncThrowingStream<String, Error> {
        let path = "/v1.43/containers/\(id)/logs?stdout=1&stderr=1&tail=\(tail)&follow=\(follow ? 1 : 0)&timestamps=\(timestamps ? 1 : 0)"
        let source = http.stream(path: path)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var demuxer = DockerStreamDemuxer(tty: tty)
                let lines = LineBuffer()
                do {
                    for try await chunk in source {
                        for line in lines.append(demuxer.feed(chunk)) { continuation.yield(line) }
                    }
                    if let rest = lines.flush() { continuation.yield(rest) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func events() -> AsyncThrowingStream<String, Error> {
        messages(http.stream(path: "/v1.43/events")) { json in
            "\(json["Type"]?.string ?? "") \(json["Action"]?.string ?? "") \(json.path("Actor", "Attributes", "name")?.string ?? "")"
        }
    }

    private func messages(_ source: AsyncThrowingStream<Data, Error>, format: @escaping @Sendable (JSONValue) -> String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let lines = LineBuffer()
                do {
                    for try await chunk in source {
                        for line in lines.append(chunk) {
                            guard let json = try? JSONValue.parse(Data(line.utf8)) else { continue }
                            if let error = json["error"]?.string { throw KubeError.tool(error) }
                            continuation.yield(format(json))
                        }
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

struct DockerStreamDemuxer {
    let tty: Bool
    private var buffer = Data()

    init(tty: Bool) {
        self.tty = tty
    }

    mutating func feed(_ data: Data) -> Data {
        if tty { return data }
        buffer.append(data)
        var output = Data()
        while buffer.count >= 8 {
            let bytes = [UInt8](buffer.prefix(8))
            guard bytes[0] <= 2, bytes[1] == 0, bytes[2] == 0, bytes[3] == 0 else {
                output.append(buffer)
                buffer.removeAll()
                break
            }
            let size = Int(bytes[4]) << 24 | Int(bytes[5]) << 16 | Int(bytes[6]) << 8 | Int(bytes[7])
            guard buffer.count >= 8 + size else { break }
            output.append(buffer.subdata(in: buffer.startIndex + 8..<buffer.startIndex + 8 + size))
            buffer.removeFirst(8 + size)
        }
        return output
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
