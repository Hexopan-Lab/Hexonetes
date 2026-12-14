import AppKit
import HexoKit
import SwiftUI

struct HelmInstallRequest: Identifiable {
    let id = UUID()
    var chart = ""
    var repo = ""
    var version = ""
    var release = ""
    var namespace: String?
    var values = ""
    /// True when the sheet upgrades an existing release instead of installing a new one.
    var isUpgrade = false
    /// Shown above the form, for example when the chart reference had to be guessed.
    var note: String?
}

struct HelmPreset: Identifiable {
    var id: String { title }
    let title: String
    let chart: String
    let repo: String
    let namespace: String
    let values: String

    static let all: [HelmPreset] = [
        HelmPreset(title: "ingress-nginx", chart: "ingress-nginx", repo: "https://kubernetes.github.io/ingress-nginx", namespace: "ingress-nginx", values: "controller:\n  replicaCount: 1\n  service:\n    type: LoadBalancer\n"),
        HelmPreset(title: "cert-manager", chart: "cert-manager", repo: "https://charts.jetstack.io", namespace: "cert-manager", values: "crds:\n  enabled: true\n"),
        HelmPreset(title: "metrics-server", chart: "metrics-server", repo: "https://kubernetes-sigs.github.io/metrics-server/", namespace: "kube-system", values: "args:\n  - --kubelet-insecure-tls\n"),
        HelmPreset(title: "kube-prometheus-stack", chart: "kube-prometheus-stack", repo: "https://prometheus-community.github.io/helm-charts", namespace: "monitoring", values: "grafana:\n  adminPassword: change-me\nprometheus:\n  prometheusSpec:\n    retention: 7d\n"),
        HelmPreset(title: "Argo CD", chart: "argo-cd", repo: "https://argoproj.github.io/argo-helm", namespace: "argocd", values: "configs:\n  params:\n    server.insecure: true\n"),
        HelmPreset(title: "KEDA", chart: "keda", repo: "https://kedacore.github.io/charts", namespace: "keda", values: "{}\n"),
        HelmPreset(title: "External Secrets", chart: "external-secrets", repo: "https://charts.external-secrets.io", namespace: "external-secrets", values: "installCRDs: true\n"),
        HelmPreset(title: "NVIDIA GPU Operator", chart: "gpu-operator", repo: "https://helm.ngc.nvidia.com/nvidia", namespace: "gpu-operator", values: "driver:\n  enabled: true\ntoolkit:\n  enabled: true\n"),
        HelmPreset(title: "KubeRay Operator", chart: "kuberay-operator", repo: "https://ray-project.github.io/kuberay-helm/", namespace: "ray-system", values: "{}\n"),
        HelmPreset(title: "SeaweedFS (S3)", chart: "seaweedfs", repo: "https://seaweedfs.github.io/seaweedfs/helm", namespace: "seaweedfs", values: "s3:\n  enabled: true\n  enableAuth: false\nmaster:\n  replicas: 1\nvolume:\n  replicas: 1\nfiler:\n  replicas: 1\n"),
        HelmPreset(title: "MLflow", chart: "mlflow", repo: "https://community-charts.github.io/helm-charts", namespace: "mlflow", values: "{}\n"),
        HelmPreset(title: "JupyterHub", chart: "jupyterhub", repo: "https://hub.jupyter.org/helm-chart/", namespace: "jupyterhub", values: "proxy:\n  service:\n    type: ClusterIP\n"),
    ]
}

/// Install or upgrade a chart with helm upgrade --install: pick the cluster, edit values, dry run, then run for real.
struct HelmInstallSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let request: HelmInstallRequest
    /// Called after a real (not dry) run succeeds.
    var onInstalled: () -> Void = {}
    @ViewState private var profileID: String?
    @ViewState private var release: String
    @ViewState private var chart: String
    @ViewState private var repo: String
    @ViewState private var version: String
    @ViewState private var namespace: String
    @ViewState private var values: String
    @ViewState private var namespaces: [String] = []
    @ViewState private var versions: [String] = []
    @ViewState private var createNamespace = true
    @ViewState private var wait = false
    @ViewState private var runner = CommandRunner()
    @ViewState private var loadingDefaults = false
    @ViewState private var confirmingRun = false

    init(request: HelmInstallRequest, onInstalled: @escaping () -> Void = {}) {
        self.request = request
        self.onInstalled = onInstalled
        _release = ViewState(initialValue: request.release.isEmpty ? String(request.chart.split(separator: "/").last ?? "") : request.release)
        _chart = ViewState(initialValue: request.chart)
        _repo = ViewState(initialValue: request.repo)
        _version = ViewState(initialValue: request.version)
        _namespace = ViewState(initialValue: request.namespace ?? "default")
        _values = ViewState(initialValue: request.values)
    }

    private var profile: ClusterProfile? { state.profiles.first { $0.id == profileID } }

    private var ready: Bool {
        profile != nil && !release.isEmpty && !chart.isEmpty && !namespace.isEmpty && !runner.isRunning && KubeCLI.helmAvailable
    }

    var body: some View {
        SheetScaffold(
            request.isUpgrade ? "Upgrade \(request.release)" : "Install Helm chart",
            subtitle: "Runs helm upgrade --install. Do a dry run first to validate the release against the cluster.",
            primaryTitle: request.isUpgrade ? "Upgrade…" : "Install…",
            primaryDisabled: !ready,
            busy: runner.isRunning,
            width: 960,
            height: 720,
            onPrimary: { confirmingRun = true }
        ) {
            VStack(spacing: 0) {
                if !KubeCLI.helmAvailable {
                    ToolMissingBanner(tool: "Helm", install: "brew install helm").padding(12)
                    Hairline()
                } else if let note = request.note {
                    InlineBanner(tone: .info, title: "Check the chart reference", message: note).padding(12)
                    Hairline()
                }
                HStack(spacing: 0) {
                    ScrollView {
                        form.padding(14)
                    }
                    .frame(width: 310)
                    Hairline(vertical: true)
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            SectionLabel("values.yaml")
                            Spacer()
                            if loadingDefaults { ProgressView().controlSize(.small) }
                            Button("Load Chart Defaults") { loadDefaults() }
                                .disabled(chart.isEmpty || loadingDefaults || !KubeCLI.helmAvailable)
                                .help("Replaces the editor with the chart's default values")
                            Button("Dry Run") { run(dryRun: true) }
                                .disabled(!ready)
                                .help("Renders and validates on the server without changing anything")
                        }
                        .controlSize(.small)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        Hairline()
                        CodeEditor(text: $values)
                        Hairline()
                        ConsoleView(runner: runner, placeholder: "Output of the dry run and the install appears here.")
                            .frame(height: 200)
                            .padding(12)
                    }
                }
            }
        }
        .onAppear {
            if profileID == nil { profileID = state.selectedProfileID ?? state.profiles.first?.id }
            if request.namespace == nil, let current = state.session?.namespace { namespace = current }
            if !chart.isEmpty, values.isEmpty, !request.isUpgrade { loadDefaults() }
            loadVersions()
        }
        .onChange(of: profileID) { loadNamespaces() }
        .confirmationDialog(
            "\(request.isUpgrade ? "Upgrade" : "Install") \(release) in \(namespace)?",
            isPresented: $confirmingRun
        ) {
            Button(request.isUpgrade ? "Upgrade" : "Install") { run(dryRun: false) }
        } message: {
            Text("Runs helm upgrade --install on \(profile?.displayName ?? "the cluster"). An existing release with this name is upgraded in place.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 11) {
            if !request.isUpgrade {
                FormField("Preset") {
                    Picker("", selection: Binding<String?>(get: { nil }, set: { id in
                        if let preset = HelmPreset.all.first(where: { $0.id == id }) { apply(preset) }
                    })) {
                        Text("Choose a common chart").tag(String?.none)
                        ForEach(HelmPreset.all) { Text($0.title).tag(String?.some($0.id)) }
                    }
                    .labelsHidden()
                }
            }
            FormField("Cluster") {
                Picker("", selection: $profileID) {
                    Text("Choose a cluster").tag(String?.none)
                    ForEach(state.profiles) { Text($0.displayName).tag(String?.some($0.id)) }
                }
                .labelsHidden()
            }
            FormField("Namespace") {
                HStack(spacing: 6) {
                    TextField("default", text: $namespace).textFieldStyle(.roundedBorder).disabled(request.isUpgrade)
                    Menu {
                        ForEach(namespaces, id: \.self) { item in
                            Button(item) { namespace = item }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(namespaces.isEmpty || request.isUpgrade)
                    .help("Namespaces in the cluster")
                }
            }
            FormField("Release name") {
                TextField("my-release", text: $release).textFieldStyle(.roundedBorder).disabled(request.isUpgrade)
            }
            FormField("Chart", help: "repo/chart, a chart name with a repository URL, or oci://…") {
                TextField("bitnami/nginx", text: $chart).textFieldStyle(.roundedBorder).onSubmit { loadVersions() }
            }
            FormField("Repository URL") {
                TextField("Optional", text: $repo).textFieldStyle(.roundedBorder).onSubmit { loadVersions() }
            }
            FormField("Version") {
                HStack(spacing: 6) {
                    TextField("Latest", text: $version).textFieldStyle(.roundedBorder)
                    Menu {
                        ForEach(versions.prefix(40), id: \.self) { item in
                            Button(item) { version = item }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(versions.isEmpty)
                    .help(versions.isEmpty ? "No published versions found yet" : "Published versions")
                }
            }
            Toggle("Create the namespace if missing", isOn: $createNamespace)
            Toggle("Wait until resources are ready", isOn: $wait)
            if profile == nil {
                Text("Pick a cluster to install into.").font(.hxCaption).foregroundStyle(.secondary)
            }
        }
        .font(.hxBody)
    }

    private func apply(_ preset: HelmPreset) {
        chart = preset.chart
        repo = preset.repo
        namespace = preset.namespace
        release = preset.chart
        version = ""
        values = preset.values
        loadVersions()
    }

    private func loadNamespaces() {
        guard let profile else {
            namespaces = []
            return
        }
        if let session = state.sessions[profile.id], session.state.isConnected, !session.namespaces.isEmpty {
            namespaces = session.namespaces
            return
        }
        Task { namespaces = (try? await KubeCLI(profile: profile).helmNamespaces()) ?? [] }
    }

    private func loadVersions() {
        guard KubeCLI.helmAvailable, !chart.isEmpty, !chart.hasPrefix("oci://") else { return }
        let chartName = repo.isEmpty ? chart : String(chart.split(separator: "/").last ?? "")
        let repoURL = repo
        Task { versions = (try? await HelmRepoClient.versions(chart: chartName, repo: repoURL.isEmpty ? nil : repoURL)) ?? [] }
    }

    private func loadDefaults() {
        guard KubeCLI.helmAvailable else { return }
        loadingDefaults = true
        let chartName = chart
        let repoURL = repo
        let chosenVersion = version
        Task {
            do {
                values = try await HelmRepoClient.show("values", chart: chartName, version: chosenVersion, repo: repoURL)
            } catch {
                state.show("Could not load default values: \(error.localizedDescription)", tone: .error)
            }
            loadingDefaults = false
        }
    }

    private func run(dryRun: Bool) {
        guard let profile else { return }
        let cli = KubeCLI(profile: profile)
        let valuesURL: URL? = {
            let trimmed = values.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "{}" else { return nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("hexonetes-values-\(UUID().uuidString).yaml")
            try? values.write(to: url, atomically: true, encoding: .utf8)
            return url
        }()
        let arguments = cli.helmInstallArguments(release: release, chart: chart, namespace: namespace, valuesFile: valuesURL, repo: repo, version: version, dryRun: dryRun, wait: wait, createNamespace: createNamespace)
        let display = (["helm"] + arguments.dropFirst(4)).joined(separator: " ")
        let releaseName = release
        let target = namespace
        let upgrading = request.isUpgrade
        runner.run(dryRun ? "Dry run: \(display)" : display, notify: !dryRun, stream: Shell.stream("helm", arguments)) {
            if let valuesURL { try? FileManager.default.removeItem(at: valuesURL) }
            if !dryRun, runner.status == .succeeded {
                state.show(upgrading ? "Upgraded \(releaseName) in \(target)" : "Installed \(releaseName) into \(target)")
                onInstalled()
            }
            if dryRun, runner.buffer.lines.contains(where: { $0.text.contains("ensure CRDs are installed first") }) {
                state.show("This chart ships its own CRDs, so a dry run cannot validate its custom resources. A real install works.", tone: .warning)
            }
        }
    }
}
