import AppKit
import HexoKit
import SwiftUI

/// Well-known services worth one click when forwarding from a server.
private let vmForwardPresets: [(name: String, port: Int)] = [
    ("HTTP", 80), ("HTTPS", 443), ("Dev server", 8080), ("Jupyter", 8888), ("TensorBoard", 6006), ("MLflow", 5000),
    ("Grafana", 3000), ("Prometheus", 9090), ("Ray dashboard", 8265), ("PostgreSQL", 5432), ("MySQL", 3306), ("Redis", 6379),
    ("MongoDB", 27017), ("MinIO console", 9001), ("Kubernetes API", 6443),
]

/// The Forwards tab of a VM: SSH local port forwards to that host.
struct VMForwardsTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let host: SSHHost
    let onNew: () -> Void

    private var forwards: [SSHPortForward] {
        state.vmForwards.filter { $0.host.id == host.id }
    }

    var body: some View {
        let _ = state.vmForwardsRevision
        if forwards.isEmpty {
            EmptyState(symbol: "arrow.left.arrow.right", title: "No port forwards to \(host.name)", message: "Reach a service on this host, or on anything it can reach, from localhost on your Mac. It is an SSH tunnel (ssh -L) that uses the same login as the rest of this page and runs until you stop it or quit the app.") {
                Button("New Port Forward…", action: onNew).buttonStyle(.borderedProminent)
            }
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(forwards) { forward in
                        VMForwardRow(forward: forward)
                    }
                    HStack {
                        Text("Forwards listen on 127.0.0.1 only and stop when you quit Hexonetes.")
                            .font(.hxCaption).foregroundStyle(.secondary)
                        Spacer()
                        Button("New Port Forward…", action: onNew).controlSize(.small)
                    }
                    .padding(.top, 4)
                }
                .padding(Metrics.pagePadding)
            }
        }
    }
}

private struct VMForwardRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let forward: SSHPortForward

    var body: some View {
        let running = forward.isRunning
        let lastLine = forward.output.last
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                StatusDot(tone: running ? .ok : .error)
                Text(forward.localAddress).font(.hxMono)
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Text(forward.destination).font(.hxMono).lineLimit(1).truncationMode(.middle)
                Tag(running ? "Running" : "Stopped", color: running ? theme.ok : theme.error)
                Spacer(minLength: 8)
                Text("since " + forward.started.formatted(date: .omitted, time: .shortened))
                    .font(.hxCaption).foregroundStyle(.secondary)
                Button("Open") { if let url = forward.url { NSWorkspace.shared.open(url) } }
                    .disabled(!running)
                    .help("Open http://\(forward.localAddress) in the browser")
                IconButton("doc.on.doc", help: "Copy localhost address") { state.copy(forward.localAddress, message: "Copied \(forward.localAddress)") }
                IconButton("terminal", help: "Copy the equivalent ssh command") { state.copy(forward.command, message: "Copied ssh command") }
                if running {
                    IconButton("stop.circle", help: "Stop this forward", tint: theme.error) { state.stopVMForward(forward) }
                } else {
                    IconButton("xmark.circle", help: "Remove from the list") { state.stopVMForward(forward) }
                }
            }
            .controlSize(.small)
            if !running, let lastLine {
                Text(lastLine).font(.hxMonoSmall).foregroundStyle(theme.error).lineLimit(3).textSelection(.enabled)
            }
        }
        .card(padding: 10)
    }
}

/// Pick the remote end and a local port, then start an SSH tunnel.
struct NewVMForwardSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let host: SSHHost

    @ViewState private var remoteHost = "localhost"
    @ViewState private var remotePort = 8080
    @ViewState private var localPort = 8080
    @ViewState private var localFree = true
    @ViewState private var openBrowser = true

    private var valid: Bool {
        (1...65_535).contains(remotePort) && (1...65_535).contains(localPort) && localFree && !remoteHost.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        SheetScaffold("Port forward to \(host.name)", subtitle: "Tunnels a port on your Mac to a service on \(host.display) over SSH.", primaryTitle: "Start", primaryDisabled: !valid, width: 520, onPrimary: start) {
            VStack(alignment: .leading, spacing: 14) {
                FormField("Common services") {
                    FlowLayout(spacing: 6) {
                        ForEach(vmForwardPresets, id: \.port) { preset in
                            Button("\(preset.name) \(preset.port)") { choose(preset.port) }
                                .controlSize(.small)
                        }
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    FormField("Destination host", help: "As seen from \(host.name). Use localhost for a service on the VM itself, or the address of a machine only the VM can reach.") {
                        TextField("localhost", text: $remoteHost).textFieldStyle(.roundedBorder)
                    }
                    FormField("Destination port") {
                        TextField("8080", value: $remotePort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 100)
                    }
                    .frame(width: 110)
                    FormField("Local port") {
                        TextField("8080", value: $localPort, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 100)
                    }
                    .frame(width: 100)
                }
                HStack(spacing: 14) {
                    StatusBadge(text: localFree ? "localhost:\(String(localPort)) is free" : "localhost:\(String(localPort)) is in use, pick another local port", tone: localFree ? .ok : .warning)
                    Spacer(minLength: 0)
                    Toggle("Open in the browser", isOn: $openBrowser).font(.hxBody)
                }
            }
            .padding(18)
        }
        .onAppear { choose(remotePort) }
        .onChange(of: localPort) { localFree = SSHPortForward.isLocalPortFree(localPort) }
    }

    private func choose(_ port: Int) {
        remotePort = port
        localPort = SSHPortForward.suggestLocalPort(for: port)
        localFree = SSHPortForward.isLocalPortFree(localPort)
    }

    private func start() {
        let target = remoteHost.trimmingCharacters(in: .whitespaces)
        if state.startVMForward(host: host, localPort: localPort, remoteHost: target, remotePort: remotePort, openBrowser: openBrowser) {
            dismiss()
        } else {
            localFree = SSHPortForward.isLocalPortFree(localPort)
        }
    }
}
