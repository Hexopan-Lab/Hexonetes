import Foundation
import Testing
@testable import HexoKit

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_VM_KEY"] != nil), .serialized)
struct VMIntegrationTests {
    static var host: SSHHost {
        SSHHost(name: "test-vm", host: "127.0.0.1", port: 2222, user: "root", identityFile: ProcessInfo.processInfo.environment["HEXONETES_VM_KEY"]!, group: "lab")
    }

    @Test func sshSnapshot() async throws {
        let client = SSHClient(host: Self.host)
        #expect(try await client.test().contains("Linux"))
        let snapshot = try await client.snapshot()
        print("VM", snapshot.os, snapshot.cpus, "cpus", Int(snapshot.cpuPercent), "% cpu", Quantity.formatBytes(snapshot.memoryUsed), "/", Quantity.formatBytes(snapshot.memoryTotal), "disk", Quantity.formatBytes(snapshot.diskUsed))
        #expect(snapshot.os.contains("Ubuntu"))
        #expect(snapshot.cpus > 0)
        #expect(snapshot.memoryTotal > 0)
        #expect(snapshot.diskTotal > 0)
        #expect(!snapshot.processes.isEmpty)
    }

    @Test func ansiblePlaybookAgainstVM() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hx-ansible-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let template = try #require(ProjectTemplateLibrary.ansible.first { $0.id == "ans-users" })
        let inventoryLine = VMInventory.render([Self.host]).split(separator: "\n").last.map(String.init) ?? ""
        _ = try ProjectScaffolder.write(template.render(["group": "lab", "hosts": inventoryLine, "username": "deploy", "public_key": "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEb2r0fake hexonetes@test"]), to: directory)
        let client = AnsibleClient(project: AnsibleProject(name: "t", path: directory.path, inventory: "inventory.ini"))
        var lines: [String] = []
        for try await line in client.runPlaybook("site.yml", options: AnsibleRunOptions()) { lines.append(line) }
        let recap = lines.drop { !$0.contains("PLAY RECAP") }.joined(separator: "\n")
        print(recap)
        #expect(recap.contains("failed=0"))
        #expect(recap.contains("unreachable=0"))
        let check = try await SSHClient(host: Self.host).run("id deploy && cat /etc/sudoers.d/deploy")
        #expect(check.output.contains("uid="))
        #expect(check.output.contains("NOPASSWD"))
    }

    @Test func extendedProbe() async throws {
        let snapshot = try await SSHClient(host: Self.host).snapshot()
        #expect(!snapshot.filesystems.isEmpty)
        #expect(snapshot.networkRx > 0)
        #expect((snapshot.processCount ?? 0) > 0)
        #expect(!snapshot.memoryProcesses.isEmpty)
        #expect(snapshot.containers != nil)
        #expect(snapshot.dockerContainers.contains { $0.name == "hx-vm" })
    }

    @Test func remoteDockerThroughSocketTunnel() async throws {
        let tunnel = SSHSocketTunnel(host: Self.host, remoteSocket: "/var/run/docker.sock")
        try await tunnel.start()
        defer { tunnel.stop() }
        let client = DockerClient(endpoint: DockerEndpoint(name: "remote", path: tunnel.localSocket))
        #expect(await client.ping())
        #expect(try await client.containers().contains { $0.name == "hx-vm" })
    }

    @Test func remoteExecQuotesArguments() async throws {
        let result = try await RemoteExec.run("docker", ["ps", "--format", "{{json .Names}}"], on: Self.host)
        #expect(result.succeeded)
        #expect(result.output.contains("\"hx-vm\""))
        let (command, arguments, _) = RemoteExec.command("nerdctl", ["--namespace", "k8s.io", "ps", "--format", "{{json .}}"], on: Self.host, sudo: true)
        #expect(command == "ssh")
        #expect(arguments.last?.hasSuffix("sudo -n nerdctl --namespace k8s.io ps --format '{{json .}}'") == true)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_PF_CONTEXT"] != nil))
struct PortForwardIntegrationTests {
    @Test func forwardsServiceToLocalhost() async throws {
        let context = ProcessInfo.processInfo.environment["HEXONETES_PF_CONTEXT"]!
        let source = KubeConfigSource(name: "test", path: "~/.kube/config", managed: false)
        let config = try KubeConfig.parse(yaml: String(contentsOf: source.url, encoding: .utf8))
        let named = try #require(config.contexts.first { $0.name == context })
        let profile = ClusterProfile(source: source, contextName: context, context: named.context, cluster: config.cluster(named: named.context.cluster), user: config.user(named: named.context.user), preferences: ClusterPreferences())
        let forward = PortForward(profileName: "test", namespace: "kube-system", target: "service/kube-dns", localPort: 18053, remotePort: 53)
        try forward.start(cli: KubeCLI(profile: profile)) { _ in }
        defer { forward.stop() }
        var listening = false
        for _ in 0..<40 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(UInt16(18053).bigEndian)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let connected = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            close(fd)
            if connected { listening = true; break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        #expect(listening)
        #expect(forward.isRunning)
        print(forward.output.joined(separator: " | "))
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_PW_ASKPASS"] != nil), .serialized)
struct PasswordVMTests {
    static let host = SSHHost(name: "pw-vm", host: "127.0.0.1", port: 2223, user: "demo", group: "lab", authMethod: .password)

    init() {
        SSHClient.askpassExecutable = ProcessInfo.processInfo.environment["HEXONETES_PW_ASKPASS"]
        Self.host.storePassword("hexo-pass-123")
    }

    @Test func passwordLoginAndProbe() async throws {
        let client = SSHClient(host: Self.host)
        #expect(!client.arguments().contains("BatchMode=yes"))
        #expect(try await client.test().contains("demo"))
        let snapshot = try await client.snapshot()
        #expect(snapshot.os.contains("Ubuntu"))
        #expect(snapshot.memoryTotal > 0)
    }

    @Test func wrongPasswordFailsCleanly() async throws {
        Self.host.storePassword("wrong")
        defer { Self.host.storePassword("hexo-pass-123") }
        await #expect(throws: (any Error).self) { _ = try await SSHClient(host: Self.host).test() }
    }

    @Test func installKeyThenUseKeyAuth() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hx-key-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let keyPath = directory.appendingPathComponent("id_ed25519").path
        _ = try await Shell.run("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", keyPath])
        let publicKey = try String(contentsOfFile: keyPath + ".pub", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try await SSHClient(host: Self.host).installPublicKey(publicKey)
        try await SSHClient(host: Self.host).installPublicKey(publicKey)
        var keyed = Self.host
        keyed.authMethod = .key
        keyed.identityFile = keyPath
        #expect(try await SSHClient(host: keyed).test().contains("demo"))
        let count = try await SSHClient(host: keyed).run("grep -c . ~/.ssh/authorized_keys")
        #expect(count.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }
}
