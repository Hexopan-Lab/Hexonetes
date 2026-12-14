import Foundation

public enum ImageRegistryKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case dockerHub, privateRegistry, oci, ghcr, harbor, ecr, gar, quay

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dockerHub: "Docker Hub"
        case .privateRegistry: "Private / self-hosted registry"
        case .oci: "OCI / Distribution (registry:2, Zot, GitLab…)"
        case .ghcr: "GitHub Container Registry"
        case .harbor: "Harbor"
        case .ecr: "Amazon ECR"
        case .gar: "Google Artifact Registry / GCR"
        case .quay: "Quay.io"
        }
    }
    public var symbol: String {
        switch self {
        case .dockerHub: "shippingbox.fill"
        case .ghcr: "chevron.left.forwardslash.chevron.right"
        case .harbor: "ferry"
        case .ecr: "cloud"
        case .gar: "cloud.fill"
        case .quay: "q.circle"
        case .oci: "square.stack.3d.down.right"
        case .privateRegistry: "lock.square.stack"
        }
    }
    public var defaultURL: String {
        switch self {
        case .dockerHub: "https://registry-1.docker.io"
        case .ghcr: "https://ghcr.io"
        case .quay: "https://quay.io"
        case .ecr: "https://<account>.dkr.ecr.<region>.amazonaws.com"
        case .gar: "https://<region>-docker.pkg.dev"
        case .harbor: "https://harbor.example.com"
        case .oci: "https://registry.example.com"
        case .privateRegistry: "http://localhost:5000"
        }
    }
}

public enum ModelRegistryKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case mlflow, huggingFace, kubeflow, s3

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mlflow: "MLflow Model Registry"
        case .huggingFace: "Hugging Face Hub"
        case .kubeflow: "Kubeflow Model Registry"
        case .s3: "S3 bucket (AWS, MinIO, R2…)"
        }
    }
    public var symbol: String {
        switch self {
        case .mlflow: "chart.line.uptrend.xyaxis"
        case .huggingFace: "face.smiling"
        case .kubeflow: "brain"
        case .s3: "archivebox"
        }
    }
    public var defaultURL: String {
        switch self {
        case .mlflow: "http://localhost:5000"
        case .huggingFace: "https://huggingface.co"
        case .kubeflow: "http://localhost:8080"
        case .s3: ""
        }
    }
}

public struct ImageRegistryConfig: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: ImageRegistryKind
    public var url: String
    public var username: String
    public var namespace: String
    public var repositories: [String]
    public var insecure: Bool

    public init(id: UUID = UUID(), name: String, kind: ImageRegistryKind, url: String, username: String = "", namespace: String = "", repositories: [String] = [], insecure: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.url = url
        self.username = username
        self.namespace = namespace
        self.repositories = repositories
        self.insecure = insecure
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(ImageRegistryKind.self, forKey: .kind)
        url = try container.decode(String.self, forKey: .url)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        namespace = try container.decodeIfPresent(String.self, forKey: .namespace) ?? ""
        repositories = try container.decodeIfPresent([String].self, forKey: .repositories) ?? []
        insecure = try container.decodeIfPresent(Bool.self, forKey: .insecure) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, url, username, namespace, repositories, insecure
    }

    public var secret: String? { SecretStore.shared.get("image-registry-\(id.uuidString)") }
    public func storeSecret(_ value: String?) { SecretStore.shared.set(value, for: "image-registry-\(id.uuidString)") }
    public var host: String { URL(string: url)?.host ?? url }
}

public struct ModelRegistryConfig: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: ModelRegistryKind
    public var url: String
    public var username: String
    public var owner: String
    public var bucket: String
    public var region: String
    public var prefix: String

    public init(id: UUID = UUID(), name: String, kind: ModelRegistryKind, url: String, username: String = "", owner: String = "", bucket: String = "", region: String = "", prefix: String = "") {
        self.id = id
        self.name = name
        self.kind = kind
        self.url = url
        self.username = username
        self.owner = owner
        self.bucket = bucket
        self.region = region
        self.prefix = prefix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(ModelRegistryKind.self, forKey: .kind)
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        owner = try container.decodeIfPresent(String.self, forKey: .owner) ?? ""
        bucket = try container.decodeIfPresent(String.self, forKey: .bucket) ?? ""
        region = try container.decodeIfPresent(String.self, forKey: .region) ?? ""
        prefix = try container.decodeIfPresent(String.self, forKey: .prefix) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, url, username, owner, bucket, region, prefix
    }

    public var secret: String? { SecretStore.shared.get("model-registry-\(id.uuidString)") }
    public func storeSecret(_ value: String?) { SecretStore.shared.set(value, for: "model-registry-\(id.uuidString)") }
}

public struct TerraformProject: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String
    public var binary: String

    public init(id: UUID = UUID(), name: String, path: String, binary: String = "terraform") {
        self.id = id
        self.name = name
        self.path = path
        self.binary = binary
    }

    public var url: URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true) }
}

public struct AnsibleProject: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String
    public var inventory: String

    public init(id: UUID = UUID(), name: String, path: String, inventory: String) {
        self.id = id
        self.name = name
        self.path = path
        self.inventory = inventory
    }

    public var url: URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true) }
}

public struct WorkspaceData: Codable, Sendable {
    public var imageRegistries: [ImageRegistryConfig] = []
    public var modelRegistries: [ModelRegistryConfig] = []
    public var terraformProjects: [TerraformProject] = []
    public var ansibleProjects: [AnsibleProject] = []
    public var vms: [SSHHost] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imageRegistries = try container.decodeIfPresent([ImageRegistryConfig].self, forKey: .imageRegistries) ?? []
        modelRegistries = try container.decodeIfPresent([ModelRegistryConfig].self, forKey: .modelRegistries) ?? []
        terraformProjects = try container.decodeIfPresent([TerraformProject].self, forKey: .terraformProjects) ?? []
        ansibleProjects = try container.decodeIfPresent([AnsibleProject].self, forKey: .ansibleProjects) ?? []
        vms = try container.decodeIfPresent([SSHHost].self, forKey: .vms) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case imageRegistries, modelRegistries, terraformProjects, ansibleProjects, vms
    }
}

public final class WorkspaceStore: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var data: WorkspaceData

    public init(directory: URL = KubeConfigStore.defaultDirectory) {
        url = directory.appendingPathComponent("workspace.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let raw = try? Data(contentsOf: url) else {
            data = WorkspaceData()
            return
        }
        do {
            data = try JSONCoding.decoder.decode(WorkspaceData.self, from: raw)
        } catch {
            // Starting empty would overwrite the file on the next change; keep what was there.
            NSLog("Hexonetes: workspace.json is unreadable, keeping a copy: \(error)")
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            data = WorkspaceData()
        }
    }

    public var snapshot: WorkspaceData { lock.withLock { data } }

    public func update(_ change: (inout WorkspaceData) -> Void) {
        // Written under the lock so that two updates cannot land on disk out of order.
        lock.withLock {
            change(&data)
            do {
                try JSONCoding.prettyEncoder.encode(data).write(to: url, options: .atomic)
            } catch {
                NSLog("Hexonetes: failed to persist workspace: \(error)")
            }
        }
    }
}
