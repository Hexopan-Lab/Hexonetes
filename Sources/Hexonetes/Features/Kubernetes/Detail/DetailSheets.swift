import AppKit
import HexoKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scale

struct ScaleSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @ViewState private var replicas = 1
    @ViewState private var loaded = false

    init(session: ClusterSession, kind: ResourceKind, object: KubeObject) {
        self.session = session
        self.kind = kind
        self.object = object
    }

    var body: some View {
        let current = WorkloadInfo(object).desired
        SheetScaffold("Scale \(object.name)", subtitle: "\(object.kind) in \(object.namespace ?? "default"). Currently \(current) replica\(current == 1 ? "" : "s").", primaryTitle: "Scale", primaryDisabled: replicas == current, width: 400, onPrimary: scale) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Replicas") {
                    HStack(spacing: 8) {
                        TextField("", value: $replicas, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        Stepper("Replicas", value: $replicas, in: 0...1000).labelsHidden()
                        Spacer()
                    }
                }
                HStack(spacing: 6) {
                    ForEach([0, 1, 2, 3, 5, 10], id: \.self) { value in
                        Button("\(value)") { replicas = value }
                    }
                }
                .controlSize(.small)
                if replicas == 0, current > 0 {
                    InlineBanner(tone: .warning, title: "Scaling to zero stops every pod", message: "The \(object.kind.lowercased()) stays, but nothing serves traffic until you scale it up again.")
                }
            }
            .padding(18)
        }
        .onAppear {
            if !loaded {
                replicas = current
                loaded = true
            }
        }
        .onChange(of: replicas) { replicas = min(1000, max(0, replicas)) }
    }

    private func scale() {
        let target = replicas
        let client = session.client
        let kind = kind
        let name = object.name
        let namespace = object.namespace
        state.perform("Scaled \(name) to \(target)") {
            try await client.scale(kind, name: name, namespace: namespace, replicas: target)
        }
        dismiss()
    }
}

// MARK: - Port forward

private enum DetailPortProbe {
    /// True when nothing is bound to the port on 127.0.0.1.
    static func isFree(_ port: Int) -> Bool {
        guard (1...65_535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func ports(of object: KubeObject) -> [(Int, String)] {
        if object.kind == "Service" {
            return (object.spec["ports"]?.array ?? []).compactMap { port in port["port"]?.int.map { ($0, port["name"]?.string ?? "") } }
        }
        let containers = object.spec["containers"]?.array ?? object.spec.path("template", "spec", "containers")?.array ?? []
        return containers.flatMap { container in
            (container["ports"]?.array ?? []).compactMap { port in port["containerPort"]?.int.map { ($0, port["name"]?.string ?? container["name"]?.string ?? "") } }
        }
    }
}

struct PortForwardSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let object: KubeObject
    var onDone: (() -> Void)?
    @ViewState private var remotePort = 80
    @ViewState private var localPort = 8080
    @ViewState private var openBrowser = false
    @ViewState private var localFree = true

    init(object: KubeObject, onDone: (() -> Void)? = nil) {
        self.object = object
        self.onDone = onDone
    }

    var body: some View {
        let ports = DetailPortProbe.ports(of: object)
        let kubectl = KubeCLI.kubectlAvailable
        SheetScaffold(
            "Port forward",
            subtitle: "\(object.kind.lowercased())/\(object.name) in \(object.namespace ?? "default")",
            primaryTitle: "Start Forwarding",
            primaryDisabled: !localFree || remotePort <= 0 || remotePort > 65_535 || !kubectl,
            width: 480,
            onPrimary: start
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if !kubectl {
                    ToolMissingBanner(tool: "kubectl", install: "brew install kubectl")
                }
                if !ports.isEmpty {
                    FormField("Exposed ports") {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(ports.enumerated()), id: \.offset) { _, port in
                                if remotePort == port.0 {
                                    Button(Self.title(port)) { choose(port.0) }.buttonStyle(.borderedProminent)
                                } else {
                                    Button(Self.title(port)) { choose(port.0) }
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    FormField("Local port") {
                        TextField("8080", value: $localPort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                    }
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 22)
                    FormField(object.kind == "Service" ? "Service port" : "Container port") {
                        TextField("80", value: $remotePort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                    }
                }
                StatusBadge(text: localFree ? "localhost:\(String(localPort)) is free" : "localhost:\(String(localPort)) is in use. Pick another local port.", tone: localFree ? .ok : .warning)
                Toggle("Open http://localhost:\(String(localPort)) in the browser", isOn: $openBrowser)
                    .toggleStyle(.checkbox)
                Text("Runs kubectl port-forward bound to 127.0.0.1. Running forwards are listed under Port Forwards.")
                    .font(.hxCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
        .onAppear {
            if let first = ports.first?.0 { choose(first) } else { localFree = DetailPortProbe.isFree(localPort) }
        }
        .onChange(of: localPort) { localFree = DetailPortProbe.isFree(localPort) }
    }

    private static func title(_ port: (Int, String)) -> String {
        port.1.isEmpty ? String(port.0) : "\(String(port.0)) · \(port.1)"
    }

    private func choose(_ port: Int) {
        remotePort = port
        var candidate = port < 1024 ? port + 8000 : port
        while !DetailPortProbe.isFree(candidate), candidate < 65_000 { candidate += 1 }
        localPort = candidate
        localFree = DetailPortProbe.isFree(candidate)
    }

    private func start() {
        let local = localPort
        state.startPortForward(namespace: object.namespace ?? "default", target: "\(object.kind.lowercased())/\(object.name)", localPort: local, remotePort: remotePort)
        if openBrowser, let url = URL(string: "http://localhost:\(local)") {
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                NSWorkspace.shared.open(url)
            }
        }
        onDone?()
        dismiss()
    }
}

// MARK: - Drain

struct DrainSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let node: KubeObject
    @ViewState private var ignoreDaemonSets = true
    @ViewState private var deleteEmptyDir = true
    @ViewState private var buffer = LogBuffer(limit: 5_000)
    @ViewState private var version = 0
    @ViewState private var running = false
    @ViewState private var outcome: Outcome?

    private enum Outcome: Equatable {
        case done
        case failed(String)
    }

    init(session: ClusterSession, node: KubeObject) {
        self.session = session
        self.node = node
    }

    var body: some View {
        SheetScaffold(
            "Drain \(node.name)",
            subtitle: "Cordons the node, then evicts its pods while honouring PodDisruptionBudgets.",
            primaryTitle: outcome == .done ? nil : "Drain",
            destructive: true,
            busy: running,
            width: 540,
            onPrimary: drain
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Skip pods managed by a DaemonSet", isOn: $ignoreDaemonSets)
                Toggle("Evict pods that use emptyDir volumes (their data is lost)", isOn: $deleteEmptyDir)
                switch outcome {
                case .done:
                    InlineBanner(tone: .ok, title: "Drain complete", message: "The node stays cordoned. Uncordon it when it is ready for pods again.")
                case .failed(let message):
                    InlineBanner(tone: .error, title: "Drain stopped", message: message)
                case nil:
                    EmptyView()
                }
                Group {
                    if buffer.lines.isEmpty, version >= 0 {
                        Text("Progress appears here once the drain starts.")
                            .font(.hxCaption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        LogView(buffer: buffer, version: version, follow: true, wrap: true)
                    }
                }
                .frame(height: 190)
                .background(theme.code)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            }
            .toggleStyle(.checkbox)
            .disabled(running)
            .padding(18)
        }
        .interactiveDismissDisabled(running)
        // Closing the sheet stops the drain; it must not keep evicting pods with nothing on screen.
        .onDisappear { drainTask?.cancel() }
    }

    @ViewState private var drainTask: Task<Void, Never>?

    private func drain() {
        running = true
        outcome = nil
        buffer.clear()
        version &+= 1
        let ignore = ignoreDaemonSets
        let emptyDir = deleteEmptyDir
        let client = session.client
        let name = node.name
        let cluster = session.profile.displayName
        let sink = DetailLogSink()
        drainTask = Task {
            // Progress arrives off the main actor; publish it a few times per second.
            let pump = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    flush(sink)
                }
            }
            do {
                try await client.drain(name, ignoreDaemonSets: ignore, deleteEmptyDir: emptyDir) { line in
                    sink.add(DetailLogEntry(text: line))
                }
                outcome = .done
                NotificationManager.shared.post(title: "Drained \(name)", body: "Cluster: \(cluster)", category: .operation)
                state.show("Drained \(name)")
            } catch {
                let message = Task.isCancelled ? "Stopped. The node stays cordoned." : error.localizedDescription
                outcome = .failed(message)
                sink.add(DetailLogEntry(text: "✖ \(message)"))
            }
            pump.cancel()
            flush(sink)
            running = false
        }
    }

    private func flush(_ sink: DetailLogSink) {
        let lines = sink.drain().map(\.text)
        guard !lines.isEmpty else { return }
        buffer.append(lines)
        version &+= 1
    }
}

// MARK: - Apply YAML

/// Apply multi-document YAML with server-side apply, with a dry run and a result per document.
struct CreateResourceView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let initialYAML: String
    @ViewState private var text = ""
    @ViewState private var results: [ManifestApplier.Outcome] = []
    @ViewState private var lastRunWasDry = false
    @ViewState private var busy = false
    @ViewState private var importing = false
    @ViewState private var loaded = false

    init(initialYAML: String) {
        self.initialYAML = initialYAML
    }

    var body: some View {
        let session = state.session
        SheetScaffold(
            "Apply YAML",
            subtitle: session.map { "Server-side apply to \($0.profile.displayName). Objects without a namespace go to \($0.namespace ?? $0.profile.namespace)." } ?? "Select a cluster first.",
            primaryTitle: "Apply",
            primaryDisabled: session == nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            busy: busy,
            width: 820,
            height: 640,
            onPrimary: { run(dryRun: false) }
        ) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button("Open File…") { importing = true }
                    Button("Paste") { text = NSPasteboard.general.string(forType: .string) ?? text }
                    Text("Separate documents with ---").font(.hxCaption).foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                    Button("Dry Run") { run(dryRun: true) }
                        .disabled(busy || session == nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Validate every document on the server without saving")
                }
                .controlSize(.small)
                .padding(.horizontal, 14)
                .frame(height: 38)
                Hairline()
                CodeEditor(text: $text).background(theme.code)
                if !results.isEmpty {
                    Hairline()
                    resultList
                }
            }
        }
        .onAppear {
            if !loaded {
                text = initialYAML
                loaded = true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.yaml, .json, .text, .item]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let loaded = try? String(contentsOf: url, encoding: .utf8) {
                    text = loaded
                    results = []
                } else {
                    state.show("Could not read \(url.lastPathComponent) as text.", tone: .error)
                }
            }
        }
    }

    private var resultList: some View {
        let failures = results.filter { !$0.succeeded }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SectionLabel(lastRunWasDry ? "Dry run" : "Applied")
                StatusBadge(text: failures == 0 ? "\(results.count) passed" : "\(failures) of \(results.count) failed", tone: failures == 0 ? .ok : .error)
                Spacer()
                IconButton("xmark", help: "Hide results") { results = [] }
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(results) { result in
                        HStack(alignment: .top, spacing: 7) {
                            StatusDot(tone: result.succeeded ? .ok : .error).padding(.top, 4)
                            Text(result.message).font(.hxBody).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .frame(maxHeight: 130)
        }
        .background(theme.surface)
    }

    private func run(dryRun: Bool) {
        guard let session = state.session else { return }
        busy = true
        results = []
        let yaml = text
        Task {
            defer { busy = false }
            let outcome = await ManifestApplier.apply(yaml, session: session, dryRun: dryRun)
            results = outcome
            lastRunWasDry = dryRun
            let failures = outcome.filter { !$0.succeeded }.count
            if !dryRun, failures == 0, !outcome.isEmpty {
                let summary = "Applied \(outcome.count) resource\(outcome.count == 1 ? "" : "s")"
                NotificationManager.shared.post(title: summary, body: "Cluster: \(session.profile.displayName)", category: .operation)
                state.show(summary)
            }
        }
    }
}
