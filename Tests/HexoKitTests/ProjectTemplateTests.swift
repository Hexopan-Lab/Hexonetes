import Foundation
import Testing
@testable import HexoKit

@Suite struct ProjectTemplateTests {
    @Test func jinjaSurvivesRendering() throws {
        let template = try #require(ProjectTemplateLibrary.ansible.first { $0.id == "ans-docker" })
        let site = try #require(template.render(["group": "web", "docker_user": "alice"])["site.yml"])
        #expect(site.contains("hosts: web"))
        #expect(site.contains("name: \"alice\""))
        #expect(site.contains("{{ ansible_distribution | lower }}"))
        #expect(!site.contains("[["))
    }

    @Test func conditionalBlocksInProjectTemplates() throws {
        let template = try #require(ProjectTemplateLibrary.ansible.first { $0.id == "ans-users" })
        #expect(template.render(["sudo": "true"])["site.yml"]?.contains("Passwordless sudo") == true)
        #expect(template.render(["sudo": "false"])["site.yml"]?.contains("Passwordless sudo") == false)
    }

    @Test(arguments: ProjectTemplateLibrary.ansible)
    func ansiblePlaybooksAreValidYAML(_ template: ProjectTemplate) throws {
        for (name, body) in template.render([:]) where name.hasSuffix(".yml") {
            let documents = try YAMLCoding.decodeAll(body)
            #expect(documents.first?.array.isEmpty == false, "\(template.id)/\(name)")
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_RENDER_DIR"] != nil))
    func renderAllToDisk() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HEXONETES_RENDER_DIR"]!)
        try? FileManager.default.removeItem(at: root)
        for template in ProjectTemplateLibrary.all {
            _ = try ProjectScaffolder.write(template.render([:]), to: root.appendingPathComponent(template.id))
        }
    }

    @Test func sshConfigImport() {
        let hosts = SSHConfigImporter.parse("""
        Host *
          ServerAliveInterval 30
        Host gpu-box gpu
          HostName 10.0.0.21
          User ubuntu
          Port 2222
          IdentityFile ~/.ssh/gpu
          ProxyJump bastion
        Match host foo
          User bar
        """)
        #expect(hosts.map(\.name) == ["gpu-box", "gpu"])
        #expect(hosts.first?.port == 2222)
        #expect(hosts.first?.user == "ubuntu")
        #expect(hosts.first?.jumpHost == "bastion")
    }

    @Test func vmProbeParsing() {
        let snapshot = SSHClient.parse("""
        HXN_OS=Ubuntu 24.04.1 LTS
        HXN_CPUS=4
        HXN_LOAD=0.50 0.40 0.30
        HXN_STATA=cpu  100 0 100 800 0 0 0 0 0 0
        HXN_STATB=cpu  150 0 150 900 0 0 0 0 0 0
        HXN_MEM_MemTotal:=8000000
        HXN_MEM_MemAvailable:=2000000
        HXN_DISK=100000000 25000000
        HXN_GPU=0, NVIDIA A100-SXM4-80GB, 87, 40000, 81920, 61
        HXN_PROC=123|python|250.0|12.5
        """)
        #expect(snapshot.cpus == 4)
        #expect(abs(snapshot.cpuPercent - 50) < 0.01)
        #expect(abs(snapshot.memoryFraction - 0.75) < 0.001)
        #expect(abs(snapshot.diskFraction - 0.25) < 0.001)
        #expect(snapshot.gpus.first?.utilization == 87)
        #expect(snapshot.processes.first?.command == "python")
    }

    @Test func inventoryRendering() {
        let inventory = VMInventory.render([
            SSHHost(name: "gpu 1", host: "10.0.0.21", port: 2222, user: "ubuntu", identityFile: "/k", jumpHost: "bastion", group: "gpu"),
            SSHHost(name: "web", host: "web", group: "web", usesSSHConfig: true),
        ])
        #expect(inventory.contains("[gpu]\ngpu-1 ansible_host=10.0.0.21 ansible_port=2222 ansible_user=ubuntu ansible_ssh_private_key_file=/k ansible_ssh_common_args='-J bastion'"))
        #expect(inventory.contains("[web]\nweb ansible_host=web"))
    }

    @Test func s3Signing() {
        #expect(S3Client.encode("a b/c~") == "a%20b%2Fc~")
        let sections = INIParser.parse("[default]\naws_access_key_id = AKIA\naws_secret_access_key=SECRET\n[profile dev]\nregion=eu-west-1")
        #expect(sections["default"]?["aws_access_key_id"] == "AKIA")
        #expect(sections["profile dev"]?["region"] == "eu-west-1")
    }
}

@Suite struct SecretStoreTests {
    @Test func roundTripsEncryptedSecrets() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hx-secrets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SecretStore(directory: directory)
        store.set("s3cr3t-token", for: "image-registry-a")
        store.set("other", for: "model-registry-b")
        #expect(store.get("image-registry-a") == "s3cr3t-token")
        store.set("rotated", for: "image-registry-a")
        #expect(store.get("image-registry-a") == "rotated")
        store.set(nil, for: "model-registry-b")
        #expect(store.get("model-registry-b") == nil)
        #expect(store.accounts() == ["image-registry-a"])
        let raw = try Data(contentsOf: directory.appendingPathComponent("hexonetes.db"))
        #expect(raw.range(of: Data("rotated".utf8)) == nil)
        let reopened = SecretStore(directory: directory)
        #expect(reopened.get("image-registry-a") == "rotated")
        let permissions = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("secret.key").path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }
}
