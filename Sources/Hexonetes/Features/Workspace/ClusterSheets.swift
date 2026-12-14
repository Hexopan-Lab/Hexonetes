import AppKit
import HexoKit
import SwiftUI

struct PasteKubeconfigSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    var onAdded: () -> Void = {}
    @ViewState private var name = "Pasted kubeconfig"
    @ViewState private var yaml = ""
    @ViewState private var error: String?

    var body: some View {
        SheetScaffold("Paste kubeconfig", subtitle: "Stored as a managed copy inside the Hexonetes data folder, readable only by you.", primaryTitle: "Add", primaryDisabled: yaml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.isEmpty, width: 720, height: 580, onPrimary: add) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 8) {
                    FormField("Name") {
                        TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    }
                    Button("Paste from Clipboard") { yaml = NSPasteboard.general.string(forType: .string) ?? yaml }
                }
                CodeEditor(text: $yaml)
                    .card(padding: 0)
                if let error {
                    InlineBanner(tone: .error, title: "Could not add this kubeconfig", message: error)
                }
            }
            .padding(16)
        }
    }

    private func add() {
        do {
            try state.configStore.addYAML(yaml, name: name)
            state.reloadProfiles()
            onAdded()
            state.show("Added \(name)")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ManualClusterSheet: View {
    fileprivate enum AuthMode: String, CaseIterable, Identifiable {
        case token = "Bearer token"
        case tokenFile = "Token file"
        case certificate = "Client certificate"
        case exec = "Exec plugin"
        case basic = "Username and password"
        case anonymous = "None"
        var id: String { rawValue }
    }

    fileprivate enum ExecPreset: String, CaseIterable, Identifiable {
        case eks = "AWS EKS"
        case gke = "Google GKE"
        case aks = "Azure AKS"
        case oidc = "OIDC (kubelogin)"
        var id: String { rawValue }

        var command: String {
            switch self {
            case .eks: "aws"
            case .gke: "gke-gcloud-auth-plugin"
            case .aks: "kubelogin"
            case .oidc: "kubectl"
            }
        }

        var arguments: String {
            switch self {
            case .eks: "eks get-token --cluster-name my-cluster --output json"
            case .gke: ""
            case .aks: "get-token --login azurecli --server-id 6dae42f8-4368-4678-94ff-3960e28e3630"
            case .oidc: "oidc-login get-token --oidc-issuer-url=https://issuer.example.com --oidc-client-id=kubernetes"
            }
        }
    }

    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    var onAdded: () -> Void = {}
    @ViewState private var name = "my-cluster"
    @ViewState private var server = "https://"
    @ViewState private var namespace = "default"
    @ViewState private var insecure = false
    @ViewState private var caData = ""
    @ViewState private var tlsServerName = ""
    @ViewState private var proxyURL = ""
    @ViewState private var authMode = AuthMode.token
    @ViewState private var token = ""
    @ViewState private var tokenFile = ""
    @ViewState private var certPEM = ""
    @ViewState private var keyPEM = ""
    @ViewState private var execCommand = "aws"
    @ViewState private var execArgs = "eks get-token --cluster-name my-cluster --output json"
    @ViewState private var execEnv = ""
    @ViewState private var username = ""
    @ViewState private var password = ""
    @ViewState private var impersonate = ""
    @ViewState private var error: String?

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (server.hasPrefix("https://") || server.hasPrefix("http://")) && server.count > 8
    }

    var body: some View {
        SheetScaffold("Add cluster", subtitle: "Creates a one-context kubeconfig stored inside the Hexonetes data folder.", primaryTitle: "Add Cluster", primaryDisabled: !valid, width: 600, height: 640, onPrimary: add) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    Panel("Endpoint", symbol: "network") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 10) {
                                FormField("Context name") {
                                    TextField("my-cluster", text: $name).textFieldStyle(.roundedBorder)
                                }
                                FormField("Default namespace") {
                                    TextField("default", text: $namespace).textFieldStyle(.roundedBorder)
                                }
                            }
                            FormField("API server URL") {
                                TextField("https://10.0.0.1:6443", text: $server).textFieldStyle(.roundedBorder).font(.hxMono)
                            }
                            Toggle("Skip TLS verification (insecure)", isOn: $insecure).font(.hxBody)
                            if !insecure {
                                FormField("Certificate authority", help: "PEM or base64. Leave empty to use the system trust store.") {
                                    pemEditor($caData)
                                }
                            }
                            HStack(alignment: .top, spacing: 10) {
                                FormField("TLS server name (optional)") {
                                    TextField("", text: $tlsServerName).textFieldStyle(.roundedBorder)
                                }
                                FormField("Proxy URL (optional)") {
                                    TextField("", text: $proxyURL).textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                    }
                    Panel("Authentication", symbol: "key") {
                        VStack(alignment: .leading, spacing: 10) {
                            FormField("Method") {
                                Picker("", selection: $authMode) {
                                    ForEach(AuthMode.allCases) { Text($0.rawValue).tag($0) }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                            switch authMode {
                            case .token:
                                FormField("Token") {
                                    SecureField("eyJhbGciOi…", text: $token).textFieldStyle(.roundedBorder)
                                }
                            case .tokenFile:
                                FormField("Token file path", help: "Read on every request, so rotated tokens keep working.") {
                                    TextField("/var/run/secrets/token", text: $tokenFile).textFieldStyle(.roundedBorder).font(.hxMono)
                                }
                            case .certificate:
                                FormField("Client certificate (PEM or base64)") { pemEditor($certPEM) }
                                FormField("Client key (PEM or base64)") { pemEditor($keyPEM) }
                            case .exec:
                                HStack(spacing: 6) {
                                    Text("Preset").font(.hxCaption).foregroundStyle(.secondary)
                                    ForEach(ExecPreset.allCases) { preset in
                                        Button(preset.rawValue) {
                                            execCommand = preset.command
                                            execArgs = preset.arguments
                                        }
                                        .controlSize(.small)
                                    }
                                }
                                FormField("Command", help: Shell.which(execCommand) == nil && !execCommand.isEmpty ? "\(execCommand) was not found on your PATH." : nil) {
                                    TextField("aws", text: $execCommand).textFieldStyle(.roundedBorder).font(.hxMono)
                                }
                                FormField("Arguments") {
                                    TextField("", text: $execArgs).textFieldStyle(.roundedBorder).font(.hxMono)
                                }
                                FormField("Environment (optional)", help: "Space-separated NAME=value pairs, e.g. AWS_PROFILE=prod.") {
                                    TextField("", text: $execEnv).textFieldStyle(.roundedBorder).font(.hxMono)
                                }
                            case .basic:
                                HStack(alignment: .top, spacing: 10) {
                                    FormField("Username") {
                                        TextField("", text: $username).textFieldStyle(.roundedBorder)
                                    }
                                    FormField("Password") {
                                        SecureField("", text: $password).textFieldStyle(.roundedBorder)
                                    }
                                }
                            case .anonymous:
                                Text("Requests are sent without credentials.").font(.hxCaption).foregroundStyle(.secondary)
                            }
                            FormField("Impersonate user (optional)") {
                                TextField("", text: $impersonate).textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                    if let error {
                        InlineBanner(tone: .error, title: "Could not add the cluster", message: error)
                    }
                }
                .padding(16)
            }
        }
    }

    private func pemEditor(_ text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(.hxMonoSmall)
            .scrollContentBackground(.hidden)
            .frame(height: 64)
            .card(padding: 4)
    }

    private func base64(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("-----BEGIN") { return Data(trimmed.utf8).base64EncodedString() }
        return trimmed.replacingOccurrences(of: "\n", with: "")
    }

    private func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func add() {
        let contextName = name.trimmingCharacters(in: .whitespaces)
        var config = KubeConfig()
        var cluster = Cluster(server: server.trimmingCharacters(in: .whitespaces), certificateAuthorityData: insecure ? nil : base64(caData), insecureSkipTLSVerify: insecure ? true : nil)
        cluster.tlsServerName = nonEmpty(tlsServerName)
        cluster.proxyURL = nonEmpty(proxyURL)
        config.clusters = [NamedCluster(name: contextName, cluster: cluster)]
        var user = AuthInfo()
        switch authMode {
        case .token:
            user.token = nonEmpty(token)
        case .tokenFile:
            user.tokenFile = nonEmpty(tokenFile).map { ($0 as NSString).expandingTildeInPath }
        case .certificate:
            user.clientCertificateData = base64(certPEM)
            user.clientKeyData = base64(keyPEM)
        case .exec:
            let env = execEnv.split(separator: " ").compactMap { pair -> ExecConfig.ExecEnvVar? in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return parts.count == 2 ? ExecConfig.ExecEnvVar(name: parts[0], value: parts[1]) : nil
            }
            user.exec = ExecConfig(apiVersion: "client.authentication.k8s.io/v1beta1", command: execCommand.trimmingCharacters(in: .whitespaces), args: execArgs.split(separator: " ").map(String.init), env: env.isEmpty ? nil : env, interactiveMode: "Never", provideClusterInfo: false)
        case .basic:
            user.username = username
            user.password = password
        case .anonymous:
            break
        }
        user.impersonate = nonEmpty(impersonate)
        config.users = [NamedUser(name: "\(contextName)-user", user: user)]
        config.contexts = [NamedContext(name: contextName, context: Context(cluster: contextName, user: "\(contextName)-user", namespace: nonEmpty(namespace)))]
        config.currentContext = contextName
        do {
            try state.configStore.addYAML(try config.yaml(), name: contextName)
            state.reloadProfiles()
            onAdded()
            state.show("Added \(contextName)")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct KubeconfigSourceSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let source: KubeConfigSource
    @ViewState private var text = ""
    @ViewState private var original = ""
    @ViewState private var loaded = false
    @ViewState private var error: String?

    var body: some View {
        SheetScaffold(source.name, subtitle: source.path + (source.managed ? "" : "  ·  a backup is written next to the file on save"), primaryTitle: "Save", primaryDisabled: !loaded || text == original, width: 820, height: 640, onPrimary: save) {
            VStack(spacing: 0) {
                if let error {
                    InlineBanner(tone: .error, title: "Not saved", message: error).padding(10)
                }
                CodeEditor(text: $text)
            }
        }
        .onAppear {
            guard !loaded else { return }
            do {
                text = try String(contentsOf: source.url, encoding: .utf8)
                original = text
                loaded = true
            } catch {
                self.error = "Could not read the file: \(error.localizedDescription)"
            }
        }
    }

    private func save() {
        do {
            _ = try KubeConfig.parse(yaml: text)
            if !source.managed {
                let backup = source.url.appendingPathExtension("hexonetes-backup")
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.copyItem(at: source.url, to: backup)
            }
            try text.write(to: source.url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.url.path)
            state.reloadProfiles()
            state.show("Saved \(source.name)")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct RenameSourceSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let source: KubeConfigSource
    var onRenamed: () -> Void = {}
    @ViewState private var name = ""

    var body: some View {
        SheetScaffold("Rename kubeconfig file", subtitle: "Only the label in Hexonetes changes. The file on disk keeps its name.", primaryTitle: "Rename", primaryDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty || name == source.name, width: 420) {
            state.configStore.renameSource(source, to: name.trimmingCharacters(in: .whitespaces))
            state.reloadProfiles()
            onRenamed()
            dismiss()
        } content: {
            FormField("Name") {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            }
            .padding(16)
        }
        .onAppear { name = source.name }
    }
}
