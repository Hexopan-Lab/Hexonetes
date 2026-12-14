import Foundation

public enum SSHAuthMethod: String, Codable, Sendable, CaseIterable, Identifiable {
    case password, key, sshConfig

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .password: "Password"
        case .key: "SSH Key"
        case .sshConfig: "~/.ssh/config"
        }
    }
}

public struct SSHHost: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var user: String
    public var identityFile: String
    public var jumpHost: String
    public var group: String
    public var tags: [String]
    public var usesSSHConfig: Bool
    public var authMethod: SSHAuthMethod

    public init(id: UUID = UUID(), name: String, host: String, port: Int = 22, user: String = "", identityFile: String = "", jumpHost: String = "", group: String = "servers", tags: [String] = [], usesSSHConfig: Bool = false, authMethod: SSHAuthMethod? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.user = user
        self.identityFile = identityFile
        self.jumpHost = jumpHost
        self.group = group
        self.tags = tags
        self.usesSSHConfig = usesSSHConfig
        self.authMethod = authMethod ?? (usesSSHConfig ? .sshConfig : .key)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 22
        user = try container.decodeIfPresent(String.self, forKey: .user) ?? ""
        identityFile = try container.decodeIfPresent(String.self, forKey: .identityFile) ?? ""
        jumpHost = try container.decodeIfPresent(String.self, forKey: .jumpHost) ?? ""
        group = try container.decodeIfPresent(String.self, forKey: .group) ?? "servers"
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        usesSSHConfig = try container.decodeIfPresent(Bool.self, forKey: .usesSSHConfig) ?? false
        authMethod = try container.decodeIfPresent(SSHAuthMethod.self, forKey: .authMethod) ?? (usesSSHConfig ? .sshConfig : .key)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, host, port, user, identityFile, jumpHost, group, tags, usesSSHConfig, authMethod
    }

    public var secretAccount: String { "vm-\(id.uuidString)" }
    public var password: String? { SecretStore.shared.get(secretAccount) }
    public func storePassword(_ value: String?) { SecretStore.shared.set(value, for: secretAccount) }

    public var destination: String { user.isEmpty || usesSSHConfig ? host : "\(user)@\(host)" }
    public var display: String { usesSSHConfig ? "ssh config: \(host)" : "\(destination):\(port)" }
    public var inventoryName: String { name.replacingOccurrences(of: " ", with: "-") }
}

public enum SSHConfigImporter {
    public static func importHosts(from path: String = "~/.ssh/config") -> [SSHHost] {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    public static func parse(_ text: String) -> [SSHHost] {
        var hosts: [SSHHost] = []
        var aliases: [String] = []
        var options: [String: String] = [:]
        func flush() {
            for alias in aliases where !alias.contains("*") && !alias.contains("?") && !alias.hasPrefix("!") {
                hosts.append(SSHHost(
                    name: alias,
                    host: alias,
                    port: Int(options["port"] ?? "") ?? 22,
                    user: options["user"] ?? "",
                    identityFile: options["identityfile"] ?? "",
                    jumpHost: options["proxyjump"] ?? "",
                    group: "ssh-config",
                    tags: options["hostname"].map { [$0] } ?? [],
                    usesSSHConfig: true
                ))
            }
            aliases = []
            options = [:]
        }
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t=\"")) }
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            if key == "host" {
                flush()
                aliases = parts[1].split(separator: " ").map(String.init)
            } else if key == "match" {
                flush()
            } else if !aliases.isEmpty, options[key] == nil {
                options[key] = parts[1]
            }
        }
        flush()
        return hosts
    }
}

public struct VMSnapshot: Sendable {
    public var date = Date()
    public var os = ""
    public var kernel = ""
    public var arch = ""
    public var cpus = 0
    public var cpuPercent: Double = 0
    public var load: [Double] = []
    public var uptime: TimeInterval = 0
    public var memoryTotal: Double = 0
    public var memoryAvailable: Double = 0
    public var swapTotal: Double = 0
    public var swapFree: Double = 0
    public var diskTotal: Double = 0
    public var diskUsed: Double = 0
    public var gpus: [VMGPU] = []
    public var containers: Int?
    public var processes: [VMProcess] = []
    public var memoryProcesses: [VMProcess] = []
    public var services: Int?
    public var memoryCached: Double = 0
    public var filesystems: [VMFilesystem] = []
    public var networkRx: Double = 0
    public var networkTx: Double = 0
    public var processCount: Int?
    public var failedUnits: Int?
    public var users: Int?
    public var dockerContainers: [VMContainer] = []

    public var swapUsed: Double { max(0, swapTotal - swapFree) }
    public var swapFraction: Double { swapTotal > 0 ? swapUsed / swapTotal : 0 }

    public var memoryUsed: Double { max(0, memoryTotal - memoryAvailable) }
    public var memoryFraction: Double { memoryTotal > 0 ? memoryUsed / memoryTotal : 0 }
    public var diskFraction: Double { diskTotal > 0 ? diskUsed / diskTotal : 0 }
}

public struct VMGPU: Sendable, Hashable, Identifiable {
    public var id: String { "\(index)-\(name)" }
    public let index: Int
    public let name: String
    public let utilization: Double
    public let memoryUsed: Double
    public let memoryTotal: Double
    public let temperature: Double?
}

public struct VMFilesystem: Sendable, Hashable, Identifiable {
    public var id: String { mount }
    public let device: String
    public let mount: String
    public let total: Double
    public let used: Double
    public var fraction: Double { total > 0 ? used / total : 0 }

    public init(device: String, mount: String, total: Double, used: Double) {
        self.device = device
        self.mount = mount
        self.total = total
        self.used = used
    }
}

public struct VMContainer: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let status: String
    public let image: String
}

public struct VMProcess: Sendable, Hashable, Identifiable {
    public var id: String { pid }
    public let pid: String
    public let command: String
    public let cpu: Double
    public let memory: Double
}

public struct SSHClient: Sendable {
    public let host: SSHHost

    public init(host: SSHHost) {
        self.host = host
    }

    public static var isInstalled: Bool { Shell.which("ssh") != nil }

    nonisolated(unsafe) public static var askpassExecutable: String?

    public var usesPassword: Bool { host.authMethod == .password && !host.usesSSHConfig }

    public var environment: [String: String] {
        guard usesPassword, let askpass = Self.askpassExecutable else { return [:] }
        var environment = ["SSH_ASKPASS": askpass, "SSH_ASKPASS_REQUIRE": "force", "HEXONETES_ASKPASS_ACCOUNT": host.secretAccount, "DISPLAY": ":0"]
        if let dataDirectory = ProcessInfo.processInfo.environment["HEXONETES_DATA_DIR"] {
            environment["HEXONETES_DATA_DIR"] = dataDirectory
        }
        return environment
    }

    public func arguments(batch: Bool = true) -> [String] {
        var arguments = ["-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new", "-o", "ServerAliveInterval=15"]
        if usesPassword {
            arguments += ["-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "PubkeyAuthentication=no", "-o", "NumberOfPasswordPrompts=1"]
        } else if batch {
            arguments += ["-o", "BatchMode=yes"]
        }
        if !host.usesSSHConfig {
            if host.port != 22 { arguments += ["-p", String(host.port)] }
            if !host.identityFile.isEmpty { arguments += ["-i", (host.identityFile as NSString).expandingTildeInPath] }
            if !host.jumpHost.isEmpty { arguments += ["-J", host.jumpHost] }
        }
        return arguments + [host.destination]
    }

    public var terminalCommand: String {
        let prefix = environment.sorted { $0.key < $1.key }.map { "\($0.key)=\(KubeCLI.shellQuote($0.value))" }
        return (prefix + (["ssh"] + arguments(batch: false)).map(KubeCLI.shellQuote)).joined(separator: " ")
    }

    public func run(_ command: String, timeout: TimeInterval = 30) async throws -> ShellResult {
        try await Shell.run("ssh", arguments() + [command], extraEnv: environment, timeout: timeout)
    }

    public func stream(_ command: String) -> AsyncThrowingStream<String, Error> {
        Shell.stream("ssh", arguments() + [command], extraEnv: environment)
    }

    public static func localPublicKey(generateIfMissing: Bool) async throws -> (privateKey: String, publicKey: String) {
        let ssh = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh")
        for name in ["id_ed25519", "id_ecdsa", "id_rsa"] {
            let privatePath = (ssh as NSString).appendingPathComponent(name)
            if let publicKey = try? String(contentsOfFile: privatePath + ".pub", encoding: .utf8), FileManager.default.fileExists(atPath: privatePath) {
                return (privatePath, publicKey.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        guard generateIfMissing else { throw KubeError.tool("No SSH key found in ~/.ssh") }
        try FileManager.default.createDirectory(atPath: ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let privatePath = (ssh as NSString).appendingPathComponent("id_ed25519")
        let result = try await Shell.run("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "\(NSUserName())@hexonetes", "-f", privatePath])
        guard result.succeeded else { throw KubeError.tool("ssh-keygen failed: \(result.errorOutput)") }
        return (privatePath, try String(contentsOfFile: privatePath + ".pub", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func installPublicKey(_ publicKey: String) async throws {
        let quoted = KubeCLI.shellQuote(publicKey)
        let script = "umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && (grep -qxF \(quoted) ~/.ssh/authorized_keys || echo \(quoted) >> ~/.ssh/authorized_keys) && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys"
        let result = try await run(script, timeout: 30)
        guard result.succeeded else {
            throw KubeError.tool(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ssh exited with \(result.status)" : result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    public func test() async throws -> String {
        let result = try await run("uname -sr && whoami", timeout: 15)
        guard result.succeeded else {
            throw KubeError.tool(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ssh exited with \(result.status)" : result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let probe = #"""
    . /etc/os-release 2>/dev/null; echo "HXN_OS=${PRETTY_NAME:-$(uname -s)}"
    echo "HXN_KERNEL=$(uname -r)"
    echo "HXN_ARCH=$(uname -m)"
    echo "HXN_CPUS=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)"
    echo "HXN_LOAD=$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
    echo "HXN_UPTIME=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
    echo "HXN_STATA=$(head -1 /proc/stat 2>/dev/null)"
    sleep 1
    echo "HXN_STATB=$(head -1 /proc/stat 2>/dev/null)"
    grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree|Cached|Buffers):' /proc/meminfo 2>/dev/null | awk '{print "HXN_MEM_" $1 "=" $2}'
    df -P -k / 2>/dev/null | tail -1 | awk '{print "HXN_DISK=" $2 " " $3}'
    df -P -k -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null | tail -n +2 | awk '{print "HXN_FS=" $1 "|" $6 "|" $2 "|" $3}'
    awk 'NR>2 && $1 !~ /^lo:/ {gsub(":", " "); rx += $2; tx += $10} END {print "HXN_NET=" rx " " tx}' /proc/net/dev 2>/dev/null
    echo "HXN_PROCS=$(ps -e --no-headers 2>/dev/null | wc -l)"
    echo "HXN_USERS=$(who 2>/dev/null | wc -l)"
    command -v systemctl >/dev/null 2>&1 && echo "HXN_FAILED=$(systemctl --failed --no-legend 2>/dev/null | wc -l)"
    command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>/dev/null | sed 's/^/HXN_GPU=/'
    if command -v docker >/dev/null 2>&1; then
      echo "HXN_CONTAINERS=$(docker ps -q 2>/dev/null | wc -l)"
      docker ps --format '{{.Names}}|{{.Status}}|{{.Image}}' 2>/dev/null | head -20 | sed 's/^/HXN_DOCKER=/'
    fi
    ps -eo pid,comm,%cpu,%mem --sort=-%cpu 2>/dev/null | sed -n '2,9p' | awk '{print "HXN_PROC=" $1 "|" $2 "|" $3 "|" $4}'
    ps -eo pid,comm,%cpu,%mem --sort=-%mem 2>/dev/null | sed -n '2,9p' | awk '{print "HXN_PMEM=" $1 "|" $2 "|" $3 "|" $4}'
    """#

    public func snapshot() async throws -> VMSnapshot {
        let result = try await run(Self.probe, timeout: 25)
        guard result.succeeded || result.output.contains("HXN_OS=") else {
            throw KubeError.tool(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ssh exited with \(result.status)" : result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Self.parse(result.output)
    }

    public static func parse(_ output: String) -> VMSnapshot {
        var snapshot = VMSnapshot()
        var statA: [Double] = []
        var statB: [Double] = []
        for line in output.split(separator: "\n") {
            guard line.hasPrefix("HXN_"), let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[line.index(line.startIndex, offsetBy: 4)..<equals])
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "OS": snapshot.os = value
            case "KERNEL": snapshot.kernel = value
            case "ARCH": snapshot.arch = value
            case "CPUS": snapshot.cpus = Int(value) ?? 0
            case "LOAD": snapshot.load = value.split(separator: " ").compactMap { Double($0) }
            case "UPTIME": snapshot.uptime = Double(value) ?? 0
            case "STATA": statA = value.split(separator: " ").dropFirst().compactMap { Double($0) }
            case "STATB": statB = value.split(separator: " ").dropFirst().compactMap { Double($0) }
            case "MEM_MemTotal:": snapshot.memoryTotal = (Double(value) ?? 0) * 1024
            case "MEM_MemAvailable:": snapshot.memoryAvailable = (Double(value) ?? 0) * 1024
            case "MEM_SwapTotal:": snapshot.swapTotal = (Double(value) ?? 0) * 1024
            case "MEM_SwapFree:": snapshot.swapFree = (Double(value) ?? 0) * 1024
            case "DISK":
                let parts = value.split(separator: " ").compactMap { Double($0) }
                if parts.count == 2 {
                    snapshot.diskTotal = parts[0] * 1024
                    snapshot.diskUsed = parts[1] * 1024
                }
            case "GPU":
                let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count >= 5 {
                    snapshot.gpus.append(VMGPU(
                        index: Int(parts[0]) ?? snapshot.gpus.count,
                        name: parts[1],
                        utilization: Double(parts[2]) ?? 0,
                        memoryUsed: (Double(parts[3]) ?? 0) * 1_048_576,
                        memoryTotal: (Double(parts[4]) ?? 0) * 1_048_576,
                        temperature: parts.count > 5 ? Double(parts[5]) : nil
                    ))
                }
            case "CONTAINERS": snapshot.containers = Int(value)
            case "PROC", "PMEM":
                let parts = value.split(separator: "|").map(String.init)
                if parts.count == 4 {
                    let process = VMProcess(pid: parts[0], command: parts[1], cpu: Double(parts[2]) ?? 0, memory: Double(parts[3]) ?? 0)
                    if key == "PROC" { snapshot.processes.append(process) } else { snapshot.memoryProcesses.append(process) }
                }
            case "MEM_Cached:": snapshot.memoryCached += (Double(value) ?? 0) * 1024
            case "MEM_Buffers:": snapshot.memoryCached += (Double(value) ?? 0) * 1024
            case "FS":
                let parts = value.split(separator: "|").map(String.init)
                if parts.count == 4, let total = Double(parts[2]), total > 0 {
                    snapshot.filesystems.append(VMFilesystem(device: parts[0], mount: parts[1], total: total * 1024, used: (Double(parts[3]) ?? 0) * 1024))
                }
            case "NET":
                let parts = value.split(separator: " ").compactMap { Double($0) }
                if parts.count == 2 {
                    snapshot.networkRx = parts[0]
                    snapshot.networkTx = parts[1]
                }
            case "PROCS": snapshot.processCount = Int(value)
            case "USERS": snapshot.users = Int(value)
            case "FAILED": snapshot.failedUnits = Int(value)
            case "DOCKER":
                let parts = value.split(separator: "|", maxSplits: 2).map(String.init)
                if parts.count == 3 {
                    snapshot.dockerContainers.append(VMContainer(name: parts[0], status: parts[1], image: parts[2]))
                }
            default: break
            }
        }
        if statA.count >= 4, statB.count == statA.count {
            let idleA = statA[3] + (statA.count > 4 ? statA[4] : 0)
            let idleB = statB[3] + (statB.count > 4 ? statB[4] : 0)
            let total = statB.reduce(0, +) - statA.reduce(0, +)
            snapshot.cpuPercent = total > 0 ? max(0, min(100, (1 - (idleB - idleA) / total) * 100)) : 0
        }
        return snapshot
    }
}

public enum VMInventory {
    public static var url: URL { KubeConfigStore.defaultDirectory.appendingPathComponent("vm-inventory.ini") }

    public static func render(_ hosts: [SSHHost]) -> String {
        let grouped = Dictionary(grouping: hosts) { $0.group.isEmpty ? "ungrouped" : $0.group.replacingOccurrences(of: " ", with: "_") }
        return grouped.keys.sorted().map { group in
            "[\(group)]\n" + grouped[group]!.map(line).joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    static func line(_ host: SSHHost) -> String {
        var parts = [host.inventoryName]
        if host.usesSSHConfig {
            parts.append("ansible_host=\(host.host)")
        } else {
            parts.append("ansible_host=\(host.host)")
            if host.port != 22 { parts.append("ansible_port=\(host.port)") }
            if !host.user.isEmpty { parts.append("ansible_user=\(host.user)") }
            if !host.identityFile.isEmpty { parts.append("ansible_ssh_private_key_file=\((host.identityFile as NSString).expandingTildeInPath)") }
            if !host.jumpHost.isEmpty { parts.append("ansible_ssh_common_args='-J \(host.jumpHost)'") }
        }
        return parts.joined(separator: " ")
    }

    @discardableResult
    public static func write(_ hosts: [SSHHost]) throws -> URL {
        try render(hosts).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

public enum RemoteExec {
    static let remotePath = "export PATH=\"$PATH:/usr/local/bin:/opt/homebrew/bin:/usr/sbin:/sbin:$HOME/.local/bin\"; "

    public static func command(_ executable: String, _ arguments: [String], on host: SSHHost?, sudo: Bool = false) -> (String, [String], [String: String]) {
        guard let host else { return (executable, arguments, [:]) }
        let client = SSHClient(host: host)
        let remote = ([executable] + arguments).map(KubeCLI.shellQuote).joined(separator: " ")
        return ("ssh", client.arguments() + [remotePath + (sudo ? "sudo -n env \"PATH=$PATH\" " : "") + remote], client.environment)
    }

    public static func run(_ executable: String, _ arguments: [String], on host: SSHHost?, sudo: Bool = false, timeout: TimeInterval = 60) async throws -> ShellResult {
        let (command, args, environment) = command(executable, arguments, on: host, sudo: sudo)
        return try await Shell.run(command, args, extraEnv: environment, timeout: timeout)
    }

    public static func stream(_ executable: String, _ arguments: [String], on host: SSHHost?, sudo: Bool = false) -> AsyncThrowingStream<String, Error> {
        let (command, args, environment) = command(executable, arguments, on: host, sudo: sudo)
        return Shell.stream(command, args, extraEnv: environment)
    }
}

public final class SSHSocketTunnel: @unchecked Sendable {
    public let host: SSHHost
    public let remoteSocket: String
    public let localSocket: String
    private var process: Process?
    private let lock = NSLock()

    public init(host: SSHHost, remoteSocket: String) {
        self.host = host
        self.remoteSocket = remoteSocket
        localSocket = "/tmp/hxn-\(UUID().uuidString.prefix(8).lowercased()).sock"
    }

    public var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }

    public func start(timeout: TimeInterval = 15) async throws {
        guard let ssh = Shell.which("ssh") else { throw KubeError.tool("ssh not found") }
        try? FileManager.default.removeItem(atPath: localSocket)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ssh)
        let client = SSHClient(host: host)
        var arguments = client.arguments()
        let destination = arguments.removeLast()
        process.arguments = arguments + ["-nNT", "-o", "ExitOnForwardFailure=yes", "-o", "StreamLocalBindUnlink=yes", "-L", "\(localSocket):\(remoteSocket)", destination]
        process.environment = Shell.environment.merging(client.environment) { $1 }
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        lock.withLock { self.process = process }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if UnixHTTPClient.isSocket(localSocket) { return }
            if !process.isRunning {
                let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                throw KubeError.tool("SSH tunnel to \(host.name) failed: \(message.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        stop()
        throw KubeError.tool("SSH tunnel to \(host.name) timed out")
    }

    public func stop() {
        lock.withLock {
            process?.terminate()
            process = nil
        }
        try? FileManager.default.removeItem(atPath: localSocket)
    }

    deinit {
        process?.terminate()
        try? FileManager.default.removeItem(atPath: localSocket)
    }
}

/// Forwards a local TCP port to a host and port reachable from an SSH host (ssh -L).
public final class SSHPortForward: @unchecked Sendable, Identifiable {
    public let id = UUID()
    public let host: SSHHost
    public let localPort: Int
    public let remoteHost: String
    public let remotePort: Int
    public let started = Date()
    private var process: Process?
    private let lock = NSLock()
    private var log: [String] = []

    public init(host: SSHHost, localPort: Int, remoteHost: String = "localhost", remotePort: Int) {
        self.host = host
        self.localPort = localPort
        self.remoteHost = remoteHost.isEmpty ? "localhost" : remoteHost
        self.remotePort = remotePort
    }

    public var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }
    public var output: [String] { lock.withLock { log } }
    public var localAddress: String { "localhost:\(localPort)" }
    public var destination: String { "\(remoteHost):\(remotePort)" }
    public var url: URL? { URL(string: "http://localhost:\(localPort)") }

    /// The equivalent command, for copying into a terminal.
    public var command: String {
        var arguments = SSHClient(host: host).arguments(batch: false)
        let target = arguments.removeLast()
        return (["ssh"] + arguments + ["-N", "-L", "127.0.0.1:\(localPort):\(remoteHost):\(remotePort)", target]).map(KubeCLI.shellQuote).joined(separator: " ")
    }

    public func start(onExit: @escaping @Sendable (Int32) -> Void) throws {
        guard let ssh = Shell.which("ssh") else { throw KubeError.tool("ssh not found") }
        guard Self.isLocalPortFree(localPort) else { throw KubeError.tool("localhost:\(localPort) is already in use") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ssh)
        let client = SSHClient(host: host)
        var arguments = client.arguments()
        let target = arguments.removeLast()
        process.arguments = arguments + [
            "-nNT", "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=3",
            "-L", "127.0.0.1:\(localPort):\(remoteHost):\(remotePort)", target,
        ]
        process.environment = Shell.environment.merging(client.environment) { $1 }
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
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

    deinit {
        process?.terminate()
    }

    public static func isLocalPortFree(_ port: Int) -> Bool {
        guard (1...65_535).contains(port) else { return false }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    /// A free local port at or above the remote one (privileged ports move up by 8000).
    public static func suggestLocalPort(for port: Int) -> Int {
        var candidate = port < 1024 ? port + 8000 : port
        while !isLocalPortFree(candidate), candidate < 65_000 { candidate += 1 }
        return candidate
    }
}
