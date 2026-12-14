import Foundation
import Testing
@testable import HexoKit

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_NETWORK_TESTS"] == "1"))
struct RegistryIntegrationTests {
    @Test func dockerHubPublicNamespace() async throws {
        let client = ImageRegistryClient(config: ImageRegistryConfig(name: "hub", kind: .dockerHub, url: ImageRegistryKind.dockerHub.defaultURL, namespace: "library"))
        let repositories = try await client.repositories()
        #expect(repositories.contains { $0.name == "library/nginx" })
        let tags = try await client.tags(for: "library/alpine")
        #expect(!tags.isEmpty)
        let detail = try await client.describe(repository: "library/alpine", tag: "latest")
        #expect(detail.digest?.hasPrefix("sha256:") == true)
        #expect(detail.platforms.contains { $0.hasPrefix("linux/arm64") })
    }

    @Test func ghcrAnonymousTokenFlow() async throws {
        let client = ImageRegistryClient(config: ImageRegistryConfig(name: "ghcr", kind: .ghcr, url: "https://ghcr.io", repositories: ["homebrew/core/wget"]))
        let tags = try await client.tags(for: "homebrew/core/wget")
        #expect(!tags.isEmpty)
    }

    @Test func quayCatalogFallback() async throws {
        let client = ImageRegistryClient(config: ImageRegistryConfig(name: "quay", kind: .quay, url: "https://quay.io", repositories: ["prometheus/node-exporter"]))
        let repositories = try await client.repositories()
        #expect(repositories.contains { $0.name == "prometheus/node-exporter" })
        let tags = try await client.tags(for: "prometheus/node-exporter")
        #expect(tags.contains { $0.name == "latest" })
    }

    @Test func huggingFaceAuthorModels() async throws {
        let client = ModelRegistryClient(config: ModelRegistryConfig(name: "hf", kind: .huggingFace, url: "https://huggingface.co", owner: "Qwen"))
        let models: [ModelEntry]
        do {
            models = try await client.models()
        } catch let error as KubeError where (error.statusCode ?? 0) >= 500 {
            return
        }
        #expect(models.contains { $0.id.hasPrefix("Qwen/") })
        let versions = try await client.versions(of: try #require(models.first))
        #expect(!versions.isEmpty)
    }

    @Test func parsesBearerChallenge() {
        let parsed = ImageRegistryClient.parseChallenge(#"Bearer realm="https://ghcr.io/token",service="ghcr.io",scope="repository:a/b:pull""#)
        #expect(parsed["realm"] == "https://ghcr.io/token")
        #expect(parsed["service"] == "ghcr.io")
        #expect(parsed["scope"] == "repository:a/b:pull")
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_S3_ENDPOINT"] != nil))
struct S3IntegrationTests {
    @Test func listsModelsAndVersionsWithSigV4() async throws {
        let config = ModelRegistryConfig(name: "s3", kind: .s3, url: ProcessInfo.processInfo.environment["HEXONETES_S3_ENDPOINT"]!, username: "hexonetes", bucket: "models", region: "us-east-1", prefix: "registry/")
        config.storeSecret("hexonetes-secret")
        defer { config.storeSecret(nil) }
        let client = ModelRegistryClient(config: config)
        let models = try await client.models()
        #expect(Set(models.map(\.name)) == ["churn", "llama-ft"])
        let llama = try #require(models.first { $0.name == "llama-ft" })
        let versions = try await client.versions(of: llama)
        #expect(Set(versions.map(\.version)) == ["v1", "v2"])
        #expect(versions.first { $0.version == "v1" }?.stage == "safetensors")
        #expect(versions.first { $0.version == "v1" }?.source == "s3://models/registry/llama-ft/v1/")
        let churn = try #require(models.first { $0.name == "churn" })
        #expect(try await client.versions(of: churn).first?.stage == "mlflow")
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["HEXONETES_PRIVATE_REGISTRY"] != nil))
struct PrivateRegistryTests {
    @Test func browsesSelfHostedRegistryOverHTTP() async throws {
        let client = ImageRegistryClient(config: ImageRegistryConfig(name: "lab", kind: .privateRegistry, url: ProcessInfo.processInfo.environment["HEXONETES_PRIVATE_REGISTRY"]!))
        #expect(try await client.repositories().map(\.name) == ["team/tools"])
        #expect(Set(try await client.tags(for: "team/tools").map(\.name)) == ["1.0", "latest"])
        let detail = try await client.describe(repository: "team/tools", tag: "1.0")
        #expect(detail.digest?.hasPrefix("sha256:") == true)
        #expect((detail.size ?? 0) > 1_000_000)
    }
}
