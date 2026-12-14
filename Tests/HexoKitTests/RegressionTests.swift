import Foundation
import Testing
@testable import HexoKit

@Suite struct RegressionTests {
    private func user(_ body: String) throws -> AuthInfo? {
        try KubeConfig.parse(yaml: """
        apiVersion: v1
        kind: Config
        clusters:
        - name: c
          cluster: {server: "https://example.com"}
        users:
        - name: u
          user:
        \(body)
        contexts:
        - name: x
          context: {cluster: c, user: u}
        """).user(named: "u")
    }

    @Test func impersonationUsesTheKubeconfigKey() throws {
        #expect(try user("    token: abc\n    as: readonly")?.impersonate == "readonly")
        // Written by earlier builds.
        #expect(try user("    token: abc\n    impersonate: legacy")?.impersonate == "legacy")
        var info = AuthInfo(token: "abc")
        info.impersonate = "viewer"
        let encoded = String(decoding: try JSONEncoder().encode(info), as: UTF8.self)
        #expect(encoded.contains("\"as\":\"viewer\""))
    }

    @Test func hugeAndNonFiniteNumbersDoNotTrap() {
        #expect(JSONValue.number(1e30).int == nil)
        #expect(JSONValue.number(.infinity).int == nil)
        #expect(JSONValue.number(.nan).int == nil)
        #expect(JSONValue.number(9_223_372_036_854_775_808).string != nil)
        #expect(JSONValue.number(42).int == 42)
        #expect(JSONValue.number(42).string == "42")
    }

    @Test func runningNativeSidecarIsNotInitialising() throws {
        let pod = KubeObject(try YAMLCoding.decode("""
        apiVersion: v1
        kind: Pod
        metadata: {name: p, namespace: default}
        spec:
          initContainers: [{name: proxy, image: x, restartPolicy: Always}]
          containers: [{name: app, image: x}]
        status:
          phase: Running
          initContainerStatuses:
          - name: proxy
            started: true
            ready: true
            state:
              running: {startedAt: "2026-01-01T00:00:00Z"}
          containerStatuses:
          - name: app
            ready: true
            restartCount: 0
            state:
              running: {startedAt: "2026-01-01T00:00:00Z"}
        """))
        #expect(PodInfo(pod).displayStatus == "Running")
    }

    @Test func duplicateTemplateParametersKeepTheFirst() {
        #expect(Dictionary([("a", "1"), ("a", "2")], uniquingKeysWith: { first, _ in first }) == ["a": "1"])
        #expect(DockerClient.queryValue("a b&c#d") == "a%20b%26c%23d")
    }

    @Test func streamKeepsTheLastLines() async throws {
        for _ in 0..<20 {
            var lines: [String] = []
            for try await line in Shell.stream("/bin/sh", ["-c", "echo first; echo last"]) { lines.append(line) }
            #expect(lines == ["first", "last"])
        }
    }

    @Test func timeoutIsNamed() async throws {
        let result = try await Shell.run("/bin/sleep", ["5"], timeout: 0.3)
        #expect(!result.succeeded)
        #expect(result.errorOutput.contains("timed out"))
    }
}
