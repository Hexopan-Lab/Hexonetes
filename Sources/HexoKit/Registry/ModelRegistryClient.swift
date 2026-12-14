import Foundation

public struct ModelEntry: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public var summary: String?
    public var updated: Date?
    public var tags: [String] = []
    public var latestVersion: String?
    public var stage: String?
    public var metrics: [(String, String)] = []

    public init(id: String, name: String, summary: String? = nil, updated: Date? = nil, tags: [String] = [], latestVersion: String? = nil, stage: String? = nil, metrics: [(String, String)] = []) {
        self.id = id
        self.name = name
        self.summary = summary
        self.updated = updated
        self.tags = tags
        self.latestVersion = latestVersion
        self.stage = stage
        self.metrics = metrics
    }

    public static func == (lhs: ModelEntry, rhs: ModelEntry) -> Bool { lhs.id == rhs.id && lhs.updated == rhs.updated }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct ModelVersionEntry: Sendable, Hashable, Identifiable {
    public var id: String { version }
    public let version: String
    public var stage: String?
    public var status: String?
    public var created: Date?
    public var source: String?
    public var runID: String?
    public var aliases: [String] = []
    public var details: [String] = []

    public init(version: String, stage: String? = nil, status: String? = nil, created: Date? = nil, source: String? = nil, runID: String? = nil, aliases: [String] = [], details: [String] = []) {
        self.version = version
        self.stage = stage
        self.status = status
        self.created = created
        self.source = source
        self.runID = runID
        self.aliases = aliases
        self.details = details
    }
}

public actor ModelRegistryClient {
    public let config: ModelRegistryConfig
    private let session: URLSession

    public init(config: ModelRegistryConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
    }

    private var base: String {
        let trimmed = config.url.trimmingCharacters(in: .whitespaces)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private func get(_ path: String, query: [URLQueryItem] = [], root: String? = nil) async throws -> JSONValue {
        guard var components = URLComponents(string: (root ?? base) + path) else { throw KubeError.invalidURL(path) }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw KubeError.invalidURL(path) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let secret = config.secret, !secret.isEmpty {
            if config.username.isEmpty {
                request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            } else {
                request.setValue("Basic \(Data("\(config.username):\(secret)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
            }
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw KubeError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = try? JSONValue.parse(data)
            let message = json?["message"]?.string ?? json?["error"]?.string ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw KubeError.http(status: status, reason: HTTPURLResponse.localizedString(forStatusCode: status), message: message)
        }
        return try JSONValue.parse(data)
    }

    public func models(search: String = "") async throws -> [ModelEntry] {
        switch config.kind {
        case .mlflow: try await mlflowModels(search)
        case .huggingFace: try await huggingFaceModels(search)
        case .kubeflow: try await kubeflowModels(search)
        case .s3: try await s3Models(search)
        }
    }

    public func versions(of model: ModelEntry) async throws -> [ModelVersionEntry] {
        switch config.kind {
        case .mlflow: try await mlflowVersions(model)
        case .huggingFace: try await huggingFaceRevisions(model)
        case .kubeflow: try await kubeflowVersions(model)
        case .s3: try await s3Versions(model)
        }
    }

    public func webURL(for model: ModelEntry) -> URL? {
        switch config.kind {
        case .mlflow: URL(string: "\(base)/#/models/\(model.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model.name)")
        case .huggingFace: URL(string: "\(base)/\(model.id)")
        case .kubeflow: nil
        case .s3: config.url.isEmpty ? URL(string: "https://s3.console.aws.amazon.com/s3/buckets/\(config.bucket)?prefix=\(model.id)") : nil
        }
    }

    private static func millis(_ value: JSONValue?) -> Date? {
        value?.double.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    private func mlflowModels(_ search: String) async throws -> [ModelEntry] {
        var query = [URLQueryItem(name: "max_results", value: "500")]
        if !search.isEmpty { query.append(URLQueryItem(name: "filter", value: "name LIKE '%\(search)%'")) }
        let json = try await get("/api/2.0/mlflow/registered-models/search", query: query)
        return (json["registered_models"]?.array ?? []).map { model in
            let latest = (model["latest_versions"]?.array ?? []).max { (Int($0["version"]?.string ?? "") ?? 0) < (Int($1["version"]?.string ?? "") ?? 0) }
            let aliases = (model["aliases"]?.array ?? []).compactMap { $0["alias"]?.string }
            let tags = (model["tags"]?.array ?? []).compactMap { tag in tag["key"]?.string.map { "\($0)=\(tag["value"]?.string ?? "")" } }
            return ModelEntry(
                id: model["name"]?.string ?? UUID().uuidString,
                name: model["name"]?.string ?? "",
                summary: model["description"]?.string,
                updated: Self.millis(model["last_updated_timestamp"]),
                tags: aliases.map { "@\($0)" } + tags,
                latestVersion: latest?["version"]?.string,
                stage: latest?["current_stage"]?.string
            )
        }
    }

    private func mlflowVersions(_ model: ModelEntry) async throws -> [ModelVersionEntry] {
        let json = try await get("/api/2.0/mlflow/model-versions/search", query: [
            URLQueryItem(name: "filter", value: "name='\(model.name)'"),
            URLQueryItem(name: "max_results", value: "200"),
        ])
        return (json["model_versions"]?.array ?? []).map { version in
            ModelVersionEntry(
                version: version["version"]?.string ?? "",
                stage: version["current_stage"]?.string,
                status: version["status"]?.string,
                created: Self.millis(version["creation_timestamp"]),
                source: version["source"]?.string,
                runID: version["run_id"]?.string,
                aliases: (version["aliases"]?.array ?? []).compactMap(\.string),
                details: (version["tags"]?.array ?? []).compactMap { tag in tag["key"]?.string.map { "\($0)=\(tag["value"]?.string ?? "")" } }
            )
        }
        .sorted { (Int($0.version) ?? 0) > (Int($1.version) ?? 0) }
    }

    private var huggingFaceRoot: String {
        base.contains("huggingface.co") ? "https://huggingface.co" : base
    }

    private func huggingFaceModels(_ search: String) async throws -> [ModelEntry] {
        var query = [URLQueryItem(name: "limit", value: "200"), URLQueryItem(name: "sort", value: "lastModified"), URLQueryItem(name: "direction", value: "-1")]
        if !config.owner.isEmpty { query.append(URLQueryItem(name: "author", value: config.owner)) }
        if !search.isEmpty { query.append(URLQueryItem(name: "search", value: search)) }
        let json = try await get("/api/models", query: query, root: huggingFaceRoot)
        return json.array.map { model in
            let id = model["id"]?.string ?? model["modelId"]?.string ?? ""
            var tags: [String] = []
            if let pipeline = model["pipeline_tag"]?.string { tags.append(pipeline) }
            if let library = model["library_name"]?.string { tags.append(library) }
            if model["private"]?.bool == true { tags.append("private") }
            if model["gated"]?.bool == true || model["gated"]?.string != nil { tags.append("gated") }
            return ModelEntry(
                id: id,
                name: id,
                summary: nil,
                updated: model["lastModified"]?.string.flatMap(KubeDate.parse),
                tags: tags,
                latestVersion: model["sha"]?.string.map { String($0.prefix(8)) },
                metrics: [("Downloads", model["downloads"]?.int.map(String.init) ?? "-"), ("Likes", model["likes"]?.int.map(String.init) ?? "-")]
            )
        }
    }

    private func huggingFaceRevisions(_ model: ModelEntry) async throws -> [ModelVersionEntry] {
        let detail = try await get("/api/models/\(model.id)", root: huggingFaceRoot)
        let files = (detail["siblings"]?.array ?? []).compactMap { $0["rfilename"]?.string }
        var versions = [ModelVersionEntry(
            version: detail["sha"]?.string.map { String($0.prefix(12)) } ?? "main",
            stage: "main",
            status: detail["disabled"]?.bool == true ? "disabled" : "available",
            created: detail["lastModified"]?.string.flatMap(KubeDate.parse),
            source: "hf://\(model.id)",
            details: files
        )]
        if let refs = try? await get("/api/models/\(model.id)/refs", root: huggingFaceRoot) {
            let branches = (refs["branches"]?.array ?? []) + (refs["tags"]?.array ?? [])
            versions += branches.compactMap { ref -> ModelVersionEntry? in
                guard let name = ref["name"]?.string, name != "main" else { return nil }
                return ModelVersionEntry(version: String(ref["targetCommit"]?.string?.prefix(12) ?? ""), stage: name, status: "ref", source: "hf://\(model.id)@\(name)")
            }
        }
        return versions
    }

    private var s3: S3Client {
        let credentials: S3Credentials? = {
            if !config.username.isEmpty, let secret = config.secret, !secret.isEmpty {
                return S3Credentials(accessKey: config.username, secretKey: secret)
            }
            return S3Credentials.fromAWSProfile()
        }()
        return S3Client(bucket: config.bucket, region: config.region.isEmpty ? (S3Credentials.regionFromAWSProfile() ?? "us-east-1") : config.region, endpoint: config.url, credentials: credentials)
    }

    private var s3Prefix: String {
        let trimmed = config.prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return trimmed.isEmpty ? "" : trimmed + "/"
    }

    static func modelFormat(_ keys: [String]) -> String? {
        let names = keys.map { ($0 as NSString).lastPathComponent.lowercased() }
        if names.contains("mlmodel") { return "mlflow" }
        if names.contains(where: { $0.hasSuffix(".gguf") }) { return "gguf" }
        if names.contains(where: { $0.hasSuffix(".safetensors") }) { return "safetensors" }
        if names.contains("saved_model.pb") { return "tensorflow" }
        if names.contains(where: { $0.hasSuffix(".onnx") }) { return "onnx" }
        if names.contains(where: { $0.hasSuffix(".pt") || $0.hasSuffix(".pth") || $0.hasSuffix(".bin") }) { return "pytorch" }
        if names.contains(where: { $0.hasSuffix(".joblib") || $0.hasSuffix(".pkl") }) { return "sklearn" }
        if names.contains("config.pbtxt") { return "triton" }
        return nil
    }

    private func s3Models(_ search: String) async throws -> [ModelEntry] {
        let listing = try await s3.list(prefix: s3Prefix)
        var entries = listing.prefixes.compactMap { prefix -> ModelEntry? in
            let name = String(prefix.dropFirst(s3Prefix.count).dropLast())
            guard search.isEmpty || name.localizedCaseInsensitiveContains(search) else { return nil }
            return ModelEntry(id: prefix, name: name, summary: "s3://\(config.bucket)/\(prefix)", tags: ["s3"])
        }
        let looseFiles = listing.objects.filter { !$0.key.hasSuffix("/") }
        if !looseFiles.isEmpty, search.isEmpty {
            entries.append(ModelEntry(
                id: s3Prefix,
                name: s3Prefix.isEmpty ? "(bucket root)" : String(s3Prefix.dropLast()),
                summary: "s3://\(config.bucket)/\(s3Prefix)",
                updated: looseFiles.compactMap(\.modified).max(),
                tags: [Self.modelFormat(looseFiles.map(\.key)) ?? "files"],
                metrics: [("Files", "\(looseFiles.count)"), ("Size", Quantity.formatBytes(looseFiles.reduce(0) { $0 + $1.size }))]
            ))
        }
        return entries
    }

    private func s3Versions(_ model: ModelEntry) async throws -> [ModelVersionEntry] {
        let listing = try await s3.list(prefix: model.id)
        var versions: [ModelVersionEntry] = []
        for prefix in listing.prefixes.prefix(50) {
            let files = (try? await s3.list(prefix: prefix, delimiter: nil, maxKeys: 1000).objects) ?? []
            versions.append(ModelVersionEntry(
                version: String(prefix.dropFirst(model.id.count).dropLast()),
                stage: Self.modelFormat(files.map(\.key)),
                status: "\(files.count) files · \(Quantity.formatBytes(files.reduce(0) { $0 + $1.size }))",
                created: files.compactMap(\.modified).max(),
                source: "s3://\(config.bucket)/\(prefix)",
                details: files.prefix(20).map { "\(($0.key as NSString).lastPathComponent) (\(Quantity.formatBytes($0.size)))" }
            ))
        }
        let direct = listing.objects.filter { !$0.key.hasSuffix("/") }
        if !direct.isEmpty {
            versions.insert(ModelVersionEntry(
                version: "latest",
                stage: Self.modelFormat(direct.map(\.key)),
                status: "\(direct.count) files · \(Quantity.formatBytes(direct.reduce(0) { $0 + $1.size }))",
                created: direct.compactMap(\.modified).max(),
                source: "s3://\(config.bucket)/\(model.id)",
                details: direct.prefix(30).map { "\(($0.key as NSString).lastPathComponent) (\(Quantity.formatBytes($0.size)))" }
            ), at: 0)
        }
        return versions.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }

    private var kubeflowPrefix: String { "/api/model_registry/v1alpha3" }

    private func kubeflowModels(_ search: String) async throws -> [ModelEntry] {
        let json = try await get("\(kubeflowPrefix)/registered_models", query: [URLQueryItem(name: "pageSize", value: "200")])
        return (json["items"]?.array ?? []).compactMap { model -> ModelEntry? in
            let name = model["name"]?.string ?? ""
            guard search.isEmpty || name.localizedCaseInsensitiveContains(search) else { return nil }
            let properties = (model["customProperties"]?.object ?? [:]).compactMap { key, value -> String? in
                let inner = value.object.first { $0.key != "metadataType" }?.value.string
                return inner.map { "\(key)=\($0)" }
            }
            return ModelEntry(
                id: model["id"]?.string ?? name,
                name: name,
                summary: model["description"]?.string,
                updated: Self.millis(model["lastUpdateTimeSinceEpoch"]),
                tags: properties,
                stage: model["state"]?.string
            )
        }
    }

    private func kubeflowVersions(_ model: ModelEntry) async throws -> [ModelVersionEntry] {
        let json = try await get("\(kubeflowPrefix)/registered_models/\(model.id)/versions", query: [URLQueryItem(name: "pageSize", value: "200")])
        var result: [ModelVersionEntry] = []
        for version in json["items"]?.array ?? [] {
            let id = version["id"]?.string ?? ""
            let artifacts = (try? await get("\(kubeflowPrefix)/model_versions/\(id)/artifacts"))?["items"]?.array ?? []
            let uri = artifacts.first?["uri"]?.string
            let format = artifacts.first.map { "\($0["modelFormatName"]?.string ?? "") \($0["modelFormatVersion"]?.string ?? "")".trimmingCharacters(in: .whitespaces) }
            result.append(ModelVersionEntry(
                version: version["name"]?.string ?? id,
                stage: version["state"]?.string,
                status: format,
                created: Self.millis(version["createTimeSinceEpoch"]),
                source: uri,
                details: [version["author"]?.string.map { "author=\($0)" }, version["description"]?.string].compactMap { $0 }
            ))
        }
        return result
    }
}
