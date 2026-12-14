import Foundation

public struct TerraformResource: Sendable, Hashable, Identifiable {
    public var id: String { address }
    public let address: String
    public let type: String
    public let name: String
    public let provider: String
    public let mode: String
}

public struct TerraformOutput: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let value: String
    public let sensitive: Bool
}

public struct TerraformClient: Sendable {
    public let project: TerraformProject

    public init(project: TerraformProject) {
        self.project = project
    }

    public static var availableBinaries: [String] {
        ["terraform", "tofu"].filter { Shell.which($0) != nil }
    }

    public var isInstalled: Bool { Shell.which(project.binary) != nil }

    private let env = ["TF_IN_AUTOMATION": "1", "TF_INPUT": "0", "NO_COLOR": "1"]

    public func stream(_ arguments: [String]) -> AsyncThrowingStream<String, Error> {
        Shell.stream(project.binary, arguments, directory: project.url, extraEnv: env)
    }

    public func command(_ action: String, varFile: String?, extra: [String] = []) -> [String] {
        var arguments = [action, "-no-color"]
        switch action {
        case "init": arguments += ["-input=false"]
        case "plan": arguments += ["-input=false", "-out=hexonetes.tfplan"]
        case "apply": arguments += ["-input=false", "-auto-approve"]
        case "destroy": arguments += ["-input=false", "-auto-approve"]
        default: break
        }
        if let varFile, ["plan", "destroy", "apply"].contains(action), !extra.contains("hexonetes.tfplan") {
            arguments += ["-var-file=\(varFile)"]
        }
        return arguments + extra
    }

    public var hasSavedPlan: Bool {
        FileManager.default.fileExists(atPath: project.url.appendingPathComponent("hexonetes.tfplan").path)
    }

    public func varFiles() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: project.url.path)) ?? []
        return items.filter { $0.hasSuffix(".tfvars") || $0.hasSuffix(".tfvars.json") }.sorted()
    }

    public func sourceFiles() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: project.url.path)) ?? []
        return items.filter { $0.hasSuffix(".tf") || $0.hasSuffix(".tf.json") }.sorted()
    }

    public func workspaces() async throws -> (current: String, all: [String]) {
        let result = try await Shell.run(project.binary, ["workspace", "list"], extraEnv: env, directory: project.url)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        var current = "default"
        let names = result.output.split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("*") {
                current = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                return current
            }
            return trimmed
        }
        return (current, names)
    }

    public func selectWorkspace(_ name: String, create: Bool) async throws {
        let result = try await Shell.run(project.binary, ["workspace", create ? "new" : "select", name], extraEnv: env, directory: project.url)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
    }

    public func resources() async throws -> [TerraformResource] {
        let result = try await Shell.run(project.binary, ["show", "-json"], extraEnv: env, directory: project.url, timeout: 180)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        guard !result.stdout.isEmpty, let json = try? JSONValue.parse(result.stdout) else { return [] }
        var collected: [TerraformResource] = []
        func walk(_ module: JSONValue?) {
            guard let module else { return }
            for resource in module["resources"]?.array ?? [] {
                collected.append(TerraformResource(
                    address: resource["address"]?.string ?? "",
                    type: resource["type"]?.string ?? "",
                    name: resource["name"]?.string ?? "",
                    provider: (resource["provider_name"]?.string ?? "").components(separatedBy: "/").last ?? "",
                    mode: resource["mode"]?.string ?? "managed"
                ))
            }
            for child in module["child_modules"]?.array ?? [] { walk(child) }
        }
        walk(json.path("values", "root_module"))
        return collected.sorted { $0.address < $1.address }
    }

    public func outputs() async throws -> [TerraformOutput] {
        let result = try await Shell.run(project.binary, ["output", "-json"], extraEnv: env, directory: project.url)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        guard let json = try? JSONValue.parse(result.stdout) else { return [] }
        return json.object.map { name, value in
            let sensitive = value["sensitive"]?.bool ?? false
            let rendered: String
            if sensitive {
                rendered = "••••••"
            } else if let text = value["value"]?.string {
                rendered = text
            } else {
                rendered = (try? String(decoding: JSONCoding.prettyEncoder.encode(value["value"] ?? .null), as: UTF8.self)) ?? ""
            }
            return TerraformOutput(name: name, value: rendered, sensitive: sensitive)
        }
        .sorted { $0.name < $1.name }
    }
}

public struct AnsibleHost: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let groups: [String]
    public let variables: [String: String]
}

public struct AnsibleInventory: Sendable {
    public let groups: [String: [String]]
    public let hosts: [AnsibleHost]
}

public struct AnsiblePlaybook: Sendable, Hashable, Identifiable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let plays: [String]
    public let hosts: [String]
}

public struct AnsibleRunOptions: Sendable {
    public var check = false
    public var diff = false
    public var limit = ""
    public var tags = ""
    public var extraVars = ""
    public var verbosity = 0
    public var become = false

    public init() {}
}

public struct AnsibleClient: Sendable {
    public let project: AnsibleProject

    public init(project: AnsibleProject) {
        self.project = project
    }

    public static var isInstalled: Bool { Shell.which("ansible-playbook") != nil }

    private let env = ["ANSIBLE_NOCOLOR": "1", "ANSIBLE_FORCE_COLOR": "0", "ANSIBLE_HOST_KEY_CHECKING": "False", "ANSIBLE_STDOUT_CALLBACK": "default", "PYTHONUNBUFFERED": "1"]

    public func playbooks() -> [AnsiblePlaybook] {
        let root = project.url
        var candidates: [URL] = []
        for directory in [root, root.appendingPathComponent("playbooks")] {
            let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            candidates += items.filter { ["yml", "yaml"].contains($0.pathExtension) }
        }
        return candidates.compactMap { url -> AnsiblePlaybook? in
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let documents = try? YAMLCoding.decodeAll(text),
                  let plays = documents.first?.array, !plays.isEmpty,
                  plays.contains(where: { $0["hosts"] != nil || $0["import_playbook"] != nil }) else { return nil }
            let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
            return AnsiblePlaybook(
                path: relative,
                name: url.deletingPathExtension().lastPathComponent,
                plays: plays.compactMap { $0["name"]?.string ?? $0["import_playbook"]?.string.map { "import \($0)" } },
                hosts: plays.compactMap { $0["hosts"]?.string }
            )
        }
        .sorted { $0.path < $1.path }
    }

    public func inventory() async throws -> AnsibleInventory {
        let result = try await Shell.run("ansible-inventory", ["-i", project.inventory, "--list"], extraEnv: env, directory: project.url, timeout: 120)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        let json = try JSONValue.parse(result.stdout)
        let hostvars = json.path("_meta", "hostvars")?.object ?? [:]
        var groups: [String: [String]] = [:]
        func collect(_ group: String) -> [String] {
            let node = json[group]
            var hosts = (node?["hosts"]?.array ?? []).compactMap(\.string)
            for child in (node?["children"]?.array ?? []).compactMap(\.string) {
                hosts += collect(child)
            }
            return hosts
        }
        for key in json.object.keys where key != "_meta" {
            groups[key] = Array(Set(collect(key))).sorted()
        }
        var membership: [String: [String]] = [:]
        for (group, hosts) in groups where group != "all" {
            for host in hosts { membership[host, default: []].append(group) }
        }
        let allHosts = Set(groups.values.flatMap { $0 }).union(hostvars.keys)
        let hosts = allHosts.sorted().map { name in
            AnsibleHost(
                name: name,
                groups: (membership[name] ?? []).sorted(),
                variables: (hostvars[name]?.object ?? [:]).mapValues { $0.string ?? "…" }
            )
        }
        return AnsibleInventory(groups: groups, hosts: hosts)
    }

    public func runPlaybook(_ playbook: String, options: AnsibleRunOptions) -> AsyncThrowingStream<String, Error> {
        var arguments = ["-i", project.inventory, playbook]
        if options.check { arguments.append("--check") }
        if options.diff { arguments.append("--diff") }
        if options.become { arguments.append("--become") }
        if !options.limit.isEmpty { arguments += ["--limit", options.limit] }
        if !options.tags.isEmpty { arguments += ["--tags", options.tags] }
        if !options.extraVars.isEmpty { arguments += ["-e", options.extraVars] }
        if options.verbosity > 0 { arguments.append("-" + String(repeating: "v", count: min(options.verbosity, 4))) }
        return Shell.stream("ansible-playbook", arguments, directory: project.url, extraEnv: env)
    }

    public func adHoc(pattern: String, module: String, arguments moduleArgs: String) -> AsyncThrowingStream<String, Error> {
        var arguments = [pattern, "-i", project.inventory, "-m", module]
        if !moduleArgs.isEmpty { arguments += ["-a", moduleArgs] }
        return Shell.stream("ansible", arguments, directory: project.url, extraEnv: env)
    }

    public func syntaxCheck(_ playbook: String) -> AsyncThrowingStream<String, Error> {
        Shell.stream("ansible-playbook", ["-i", project.inventory, playbook, "--syntax-check"], directory: project.url, extraEnv: env)
    }
}

public struct HelmRepository: Codable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let url: String
}

public struct HelmChart: Sendable, Hashable, Identifiable {
    public var id: String { "\(name)@\(version)" }
    public let name: String
    public let version: String
    public let appVersion: String
    public let description: String
    public let repositoryURL: String?
}

public enum HelmRepoClient {
    public static func repositories() async throws -> [HelmRepository] {
        let result = try await Shell.run("helm", ["repo", "list", "-o", "json"])
        if !result.succeeded {
            if result.errorOutput.contains("no repositories") { return [] }
            throw KubeError.tool(result.errorOutput)
        }
        return (try? JSONDecoder().decode([HelmRepository].self, from: result.stdout)) ?? []
    }

    public static func add(name: String, url: String, username: String?, password: String?) async throws {
        var arguments = ["repo", "add", name, url, "--force-update"]
        if let username, !username.isEmpty { arguments += ["--username", username] }
        var input: Data?
        if let password, !password.isEmpty {
            arguments.append("--password-stdin")
            input = Data(password.utf8)
        }
        let result = try await Shell.run("helm", arguments, input: input, timeout: 120)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
    }

    public static func remove(_ name: String) async throws {
        let result = try await Shell.run("helm", ["repo", "remove", name])
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
    }

    public static func update() async throws -> String {
        let result = try await Shell.run("helm", ["repo", "update"], timeout: 300)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }

    public static func searchRepos(_ keyword: String) async throws -> [HelmChart] {
        let result = try await Shell.run("helm", ["search", "repo", keyword, "-o", "json"], timeout: 120)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        let json = (try? JSONValue.parse(result.stdout)) ?? .array([])
        return json.array.map { item in
            HelmChart(name: item["name"]?.string ?? "", version: item["version"]?.string ?? "", appVersion: item["app_version"]?.string ?? "", description: item["description"]?.string ?? "", repositoryURL: nil)
        }
    }

    public static func searchHub(_ keyword: String) async throws -> [HelmChart] {
        let result = try await Shell.run("helm", ["search", "hub", keyword, "-o", "json", "--max-col-width", "0"], timeout: 120)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        let json = (try? JSONValue.parse(result.stdout)) ?? .array([])
        return json.array.prefix(100).map { item in
            let url = item["url"]?.string ?? ""
            return HelmChart(
                name: url.components(separatedBy: "/packages/helm/").last ?? url,
                version: item["version"]?.string ?? "",
                appVersion: item["app_version"]?.string ?? "",
                description: item["description"]?.string ?? "",
                repositoryURL: item.path("repository", "url")?.string
            )
        }
    }

    public static func versions(chart: String, repo: String?) async throws -> [String] {
        if let repo, !repo.isEmpty {
            let index = try await Shell.run("curl", ["-fsSL", repo.hasSuffix("/") ? "\(repo)index.yaml" : "\(repo)/index.yaml"], timeout: 60)
            guard index.succeeded, let json = try? YAMLCoding.decode(index.output) else { return [] }
            return (json.path("entries", chart)?.array ?? []).compactMap { $0["version"]?.string }
        }
        let result = try await Shell.run("helm", ["search", "repo", chart, "--versions", "-o", "json"], timeout: 60)
        guard result.succeeded else { return [] }
        let json = (try? JSONValue.parse(result.stdout)) ?? .array([])
        return json.array.filter { $0["name"]?.string == chart }.compactMap { $0["version"]?.string }
    }

    public static func show(_ what: String, chart: String, version: String?, repo: String? = nil) async throws -> String {
        var arguments = ["show", what, chart]
        if let repo, !repo.isEmpty, !chart.hasPrefix("oci://") { arguments += ["--repo", repo] }
        if let version, !version.isEmpty { arguments += ["--version", version] }
        let result = try await Shell.run("helm", arguments, timeout: 120)
        guard result.succeeded else { throw KubeError.tool(result.errorOutput) }
        return result.output
    }
}
