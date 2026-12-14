import Foundation
import Testing
@testable import HexoKit

@Suite struct KubeConfigTests {
    let sample = """
    apiVersion: v1
    kind: Config
    current-context: kind-dev
    clusters:
    - name: kind-dev
      cluster:
        server: https://127.0.0.1:6443
        certificate-authority-data: Zm9v
    - name: prod
      cluster:
        server: https://prod.example.com
        insecure-skip-tls-verify: true
    users:
    - name: kind-dev
      user:
        token: abc
    - name: prod-admin
      user:
        exec:
          apiVersion: client.authentication.k8s.io/v1beta1
          command: aws
          args: ["eks", "get-token", "--cluster-name", "prod"]
    contexts:
    - name: kind-dev
      context:
        cluster: kind-dev
        user: kind-dev
        namespace: apps
    - name: prod
      context:
        cluster: prod
        user: prod-admin
    """

    @Test func parsesContextsClustersAndUsers() throws {
        let config = try KubeConfig.parse(yaml: sample)
        #expect(config.contexts.count == 2)
        #expect(config.currentContext == "kind-dev")
        #expect(config.cluster(named: "kind-dev")?.server == "https://127.0.0.1:6443")
        #expect(config.cluster(named: "prod")?.insecureSkipTLSVerify == true)
        #expect(config.user(named: "prod-admin")?.exec?.command == "aws")
        #expect(config.user(named: "prod-admin")?.exec?.args?.count == 4)
        #expect(config.context(named: "kind-dev")?.namespace == "apps")
    }

    @Test func roundTripsThroughYAML() throws {
        let config = try KubeConfig.parse(yaml: sample)
        let reparsed = try KubeConfig.parse(yaml: try config.yaml())
        #expect(reparsed == config)
    }

    @Test func extractsSingleContext() throws {
        let config = try KubeConfig.parse(yaml: sample)
        let extracted = try #require(config.extracting(context: "prod"))
        #expect(extracted.contexts.map(\.name) == ["prod"])
        #expect(extracted.clusters.map(\.name) == ["prod"])
        #expect(extracted.users.map(\.name) == ["prod-admin"])
    }

    @Test func removingContextDropsOrphans() throws {
        var config = try KubeConfig.parse(yaml: sample)
        config.removeContext("kind-dev")
        #expect(config.contexts.map(\.name) == ["prod"])
        #expect(config.clusters.map(\.name) == ["prod"])
        #expect(config.users.map(\.name) == ["prod-admin"])
        #expect(config.currentContext == "prod")
    }

    @Test func storeManagesSources() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hexo-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = KubeConfigStore(directory: directory)
        let initial = store.sources.count
        let source = try store.addYAML(sample, name: "sample")
        #expect(store.sources.count == initial + 1)
        let profiles = store.profiles().profiles.filter { $0.source.id == source.id }
        #expect(profiles.count == 2)
        #expect(profiles.first { $0.contextName == "kind-dev" }?.namespace == "apps")
        store.removeSource(source)
        #expect(store.sources.count == initial)
    }
}

@Suite struct YAMLTests {
    @Test func decodesMultipleDocuments() throws {
        let documents = try YAMLCoding.decodeAll("""
        apiVersion: v1
        kind: ConfigMap
        metadata:
          name: a
        ---
        apiVersion: v1
        kind: Service
        metadata:
          name: b
        spec:
          ports:
          - port: 80
        """)
        #expect(documents.count == 2)
        #expect(documents[1].path("spec", "ports")?[0]?["port"]?.int == 80)
    }

    @Test func encodesWithKubernetesKeyOrderAndQuoting() throws {
        let value: JSONValue = [
            "status": ["phase": "Running"],
            "spec": ["enabled": "true", "replicas": 3],
            "metadata": ["namespace": "default", "name": "web"],
            "kind": "Deployment",
            "apiVersion": "apps/v1",
        ]
        let yaml = YAMLCoding.encode(value)
        let lines = yaml.split(separator: "\n").map(String.init)
        #expect(lines.first == "apiVersion: apps/v1")
        #expect(lines[1] == "kind: Deployment")
        #expect(lines.firstIndex(of: "  name: web")! < lines.firstIndex(of: "  namespace: default")!)
        #expect(yaml.contains("enabled: 'true'") || yaml.contains("enabled: \"true\""))
        let decoded = try YAMLCoding.decode(yaml)
        #expect(decoded == value)
    }
}

@Suite struct EncodingTests {
    @Test func encoderDoesNotEscapeSlashes() throws {
        let data = try JSONCoding.encoder.encode(JSONValue.object(["app.kubernetes.io/name": "a/b"]))
        #expect(!String(decoding: data, as: UTF8.self).contains("\\/"))
    }
}

@Suite struct QuantityTests {
    @Test(arguments: [
        ("250m", 0.25), ("1", 1.0), ("1500000n", 0.0015), ("2", 2.0),
    ])
    func parsesCPU(_ text: String, _ expected: Double) {
        #expect(abs((Quantity.parse(text) ?? -1) - expected) < 1e-9)
    }

    @Test func parsesMemory() {
        #expect(Quantity.parse("128Mi") == 134_217_728)
        #expect(Quantity.parse("1Gi") == 1_073_741_824)
        #expect(Quantity.parse("1G") == 1_000_000_000)
        #expect(Quantity.parse("512Ki") == 524_288)
    }

    @Test func formats() {
        #expect(Quantity.formatCores(0.25) == "250m")
        #expect(Quantity.formatBytes(134_217_728) == "128Mi")
    }
}

@Suite struct TemplateTests {
    @Test func rendersPlaceholdersAndConditionals() {
        let body = """
        name: {{name}}
        image: {{image:nginx}}
        {{#if gpu}}
        gpu: 1
        {{/if}}
        {{#if !gpu}}
        cpu-only: true
        {{/if}}
        """
        let withGPU = TemplateEngine.render(body, values: ["name": "x", "gpu": "true"])
        #expect(withGPU.contains("name: x"))
        #expect(withGPU.contains("image: nginx"))
        #expect(withGPU.contains("gpu: 1"))
        #expect(!withGPU.contains("cpu-only"))
        let withoutGPU = TemplateEngine.render(body, values: ["name": "x", "gpu": "false"])
        #expect(!withoutGPU.contains("gpu: 1"))
        #expect(withoutGPU.contains("cpu-only: true"))
    }

    @Test func detectsParameters() {
        let parameters = TemplateEngine.detectParameters(in: "a: {{name:web}}\nb: {{port}}\n{{#if tls}}x{{/if}}")
        #expect(parameters.map(\.key) == ["name", "port", "tls"])
        #expect(parameters[0].defaultValue == "web")
        #expect(parameters[2].kind == .bool)
    }

    @Test(arguments: TemplateLibrary.builtIn)
    func builtInTemplatesRenderToValidYAML(_ template: KubeTemplate) throws {
        let documents = try YAMLCoding.decodeAll(template.render([:]))
        #expect(!documents.isEmpty, "\(template.id) rendered no documents")
        for document in documents {
            let object = KubeObject(document)
            #expect(!object.apiVersion.isEmpty, "\(template.id) missing apiVersion")
            #expect(!object.kind.isEmpty, "\(template.id) missing kind")
            #expect(!object.name.isEmpty, "\(template.id) missing name")
        }
    }

    @Test func builtInIDsAreUnique() {
        let ids = TemplateLibrary.builtIn.map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

@Suite struct ModelTests {
    @Test func podStatusReflectsCrashLoop() throws {
        let pod = KubeObject(try YAMLCoding.decode("""
        apiVersion: v1
        kind: Pod
        metadata: {name: p, namespace: default}
        spec:
          containers: [{name: app, image: x}]
        status:
          phase: Running
          containerStatuses:
          - name: app
            ready: false
            restartCount: 7
            state:
              waiting: {reason: CrashLoopBackOff}
        """))
        let info = PodInfo(pod)
        #expect(info.displayStatus == "CrashLoopBackOff")
        #expect(info.tone == .error)
        #expect(info.restarts == 7)
        #expect(info.ready == "0/1")
    }

    @Test func resourcePaths() {
        #expect(ResourceKind.pod.collectionPath(namespace: "ns") == "/api/v1/namespaces/ns/pods")
        #expect(ResourceKind.node.collectionPath(namespace: "ignored") == "/api/v1/nodes")
        #expect(ResourceKind.deployment.objectPath(name: "web", namespace: "prod") == "/apis/apps/v1/namespaces/prod/deployments/web")
        #expect(ResourceKind.deployment.collectionPath(namespace: nil) == "/apis/apps/v1/deployments")
    }

    @Test func listItemsInheritKind() throws {
        let list = KubeList(try YAMLCoding.decode("""
        apiVersion: v1
        kind: PodList
        metadata: {resourceVersion: "42"}
        items:
        - metadata: {name: a}
        """))
        #expect(list.items.first?.kind == "Pod")
        #expect(list.items.first?.apiVersion == "v1")
        #expect(list.resourceVersion == "42")
    }

    @Test func chunkDecoding() {
        var decoder = ChunkDecoder()
        let first = decoder.feed(Data("5\r\nhel".utf8))
        let second = decoder.feed(Data("lo\r\n6\r\n world\r\n0\r\n\r\n".utf8))
        #expect(String(decoding: first + second, as: UTF8.self) == "hello world")
    }

    @Test func dockerDemux() {
        var demuxer = DockerStreamDemuxer(tty: false)
        var frame = Data([1, 0, 0, 0, 0, 0, 0, 6])
        frame.append(Data("hello\n".utf8))
        let output = demuxer.feed(frame.prefix(10)) + demuxer.feed(frame.dropFirst(10))
        #expect(String(decoding: output, as: UTF8.self) == "hello\n")
    }

    @Test func pemParsing() throws {
        let pem = "-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\nREVG\n-----END CERTIFICATE-----"
        let blocks = PEM.blocks(Data(pem.utf8), label: "CERTIFICATE")
        #expect(blocks.map { String(decoding: $0, as: UTF8.self) } == ["ABC", "DEF"])
    }
}
