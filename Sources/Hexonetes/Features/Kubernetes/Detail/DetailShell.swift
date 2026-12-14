import AppKit
import HexoKit
import SwiftUI

/// One exec session into a container, with its output kept in a bounded buffer.
@Observable
final class DetailShellModel {
    enum Phase: Equatable {
        case idle, connecting, connected
        case closed(String)
        case failed(String)
    }

    @ObservationIgnored let buffer = LogBuffer(limit: 10_000)
    private(set) var version = 0
    private(set) var phase: Phase = .idle
    private(set) var target = ""
    @ObservationIgnored private var exec: ExecSession?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var bumpScheduled = false

    var isConnected: Bool { phase == .connected }

    func connect(client: KubeClient, pod: String, namespace: String, container: String, shell: String) {
        close()
        let token = attempt
        buffer.clear()
        version &+= 1
        target = container.isEmpty ? pod : "\(pod)/\(container)"
        phase = .connecting
        task = Task { [weak self] in
            do {
                let session = try await ExecSession.open(client: client, pod: pod, namespace: namespace, container: container.isEmpty ? nil : container, command: [shell], tty: true)
                guard let self, self.attempt == token else {
                    session.close()
                    return
                }
                self.exec = session
                session.resize(columns: 160, rows: 48)
                await self.read(session, token: token)
            } catch {
                guard let self, self.attempt == token else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
        // The exec API gives no handshake callback, so a silent socket is treated as a failure instead of spinning forever.
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled, self.attempt == token, self.phase == .connecting else { return }
            self.close()
            self.phase = .failed("The API server did not answer the exec request within 10 seconds.")
        }
    }

    private func read(_ session: ExecSession, token: Int) async {
        var partial = ""
        var sawOutput = false
        for await output in session.output {
            guard attempt == token else { return }
            switch output {
            case .stdout(let text), .stderr(let text):
                sawOutput = true
                if phase == .connecting { phase = .connected }
                partial += text
                var lines = partial.components(separatedBy: "\n")
                partial = lines.removeLast()
                if !partial.isEmpty, !partial.hasSuffix("\r") {
                    lines.append(partial)
                    partial = ""
                }
                let cleaned = lines.map(Self.clean)
                if !cleaned.isEmpty { buffer.append(cleaned) }
            case .status(let message):
                if !sawOutput, phase == .connecting {
                    let reason = message.hasPrefix("Connection closed: ") ? String(message.dropFirst("Connection closed: ".count)) : message
                    phase = .failed(reason)
                } else {
                    buffer.append(["[\(message)]"])
                }
            case .closed:
                if case .failed = phase {} else { phase = .closed("The session ended.") }
                exec = nil
            }
            scheduleBump()
        }
        guard attempt == token else { return }
        if phase == .connected || phase == .connecting { phase = .closed("The session ended.") }
        exec = nil
    }

    /// Applies carriage returns the way a terminal would, keeping what ends up visible on the line.
    private static func clean(_ line: String) -> String {
        var text = Substring(line)
        while text.hasSuffix("\r") { text = text.dropLast() }
        if let index = text.lastIndex(of: "\r") { text = text[text.index(after: index)...] }
        return String(text).replacingOccurrences(of: "\u{07}", with: "")
    }

    private func scheduleBump() {
        guard !bumpScheduled else { return }
        bumpScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let self else { return }
            self.bumpScheduled = false
            self.version &+= 1
        }
    }

    func send(_ text: String) {
        exec?.send(text)
    }

    /// Ends the session quietly. Used when reconnecting and when the view goes away.
    func close() {
        attempt += 1
        watchdog?.cancel()
        watchdog = nil
        exec?.close()
        exec = nil
        task?.cancel()
        task = nil
    }

    func disconnect() {
        let wasOpen = phase == .connected || phase == .connecting
        close()
        if wasOpen { phase = .closed("Disconnected.") }
    }
}

/// A line-based shell over the Kubernetes exec WebSocket, with a hand-off to Terminal for full-screen tools.
struct DetailShellTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let pod: KubeObject
    @ViewState private var model = DetailShellModel()
    @ViewState private var container = ""
    @ViewState private var shell = "sh"
    @ViewState private var input = ""
    @ViewState private var history: [String] = []
    @ViewState private var historyIndex = 0
    @FocusState private var inputFocused: Bool

    private var containers: [String] {
        let info = PodInfo(pod)
        return info.containers + info.ephemeralContainers
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Hairline()
            content
        }
        .onAppear {
            if container.isEmpty { container = containers.first ?? "" }
            #if DEBUG
            // Snapshot runs cannot click Connect, so they open the session to capture the result.
            if ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_DIR"] != nil, model.phase == .idle { connect() }
            #endif
        }
        .onDisappear { model.close() }
        .onChange(of: model.phase) {
            if model.phase == .connected { inputFocused = true }
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(containers, id: \.self) { name in
                    Toggle(name, isOn: Binding(get: { container == name }, set: { if $0 { container = name } }))
                }
            } label: {
                Label(container.isEmpty ? "Container" : container, systemImage: "shippingbox").lineLimit(1).truncationMode(.middle).frame(maxWidth: 130)
            }
            .fixedSize()
            .help("Container")
            Menu {
                ForEach(["sh", "bash", "ash", "zsh"], id: \.self) { name in
                    Toggle(name, isOn: Binding(get: { shell == name }, set: { if $0 { shell = name } }))
                }
            } label: {
                Label(shell, systemImage: "terminal").lineLimit(1)
            }
            .fixedSize()
            .help("Shell to start")
            Spacer(minLength: 4)
            statusBadge
            switch model.phase {
            case .connected, .connecting:
                Button("Disconnect") { model.disconnect() }
            case .idle, .closed, .failed:
                Button(model.phase == .idle ? "Connect" : "Reconnect") { connect() }
                    .buttonStyle(.borderedProminent)
            }
            IconButton("macwindow.badge.plus", help: "Open in Terminal") { openInTerminal() }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch model.phase {
        case .idle: EmptyView()
        case .connecting: ProgressView().controlSize(.mini)
        case .connected: StatusBadge(text: "Connected", tone: .ok)
        case .closed: StatusBadge(text: "Closed", tone: .neutral)
        case .failed: StatusBadge(text: "Failed", tone: .error)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyState(symbol: "terminal", title: "Shell into \(container.isEmpty ? pod.name : container)", message: "Starts \(shell) in the container over the Kubernetes exec API. Use Terminal for full-screen tools such as vim or top.") {
                Button("Connect") { connect() }.buttonStyle(.borderedProminent)
                Button("Open in Terminal") { openInTerminal() }
            }
        case .connecting:
            LoadingView(text: "Connecting to \(model.target)…")
        case .failed(let message):
            EmptyState(symbol: "exclamationmark.triangle", title: "Could not open a shell", message: "\(message)\n\nCheck that the container is running, that it ships \(shell), and that your account may create pods/exec. Opening it in Terminal uses kubectl instead.") {
                Button("Retry") { connect() }.buttonStyle(.borderedProminent)
                Button("Open in Terminal") { openInTerminal() }
            }
        case .connected, .closed:
            if case .closed(let reason) = model.phase {
                InlineBanner(tone: .info, title: reason, message: "The output below is kept until you reconnect.") {
                    Button("Reconnect") { connect() }.controlSize(.small)
                }
                .padding(8)
                Hairline()
            }
            LogView(buffer: model.buffer, version: model.version, follow: true, wrap: true)
                .background(theme.code)
            Hairline()
            inputRow
        }
    }

    private var inputRow: some View {
        HStack(spacing: 6) {
            Text("$").font(.hxMono).foregroundStyle(theme.accent)
            TextField(model.isConnected ? "Type a command and press Return" : "Reconnect to run commands", text: $input)
                .textFieldStyle(.plain)
                .font(.hxMono)
                .focused($inputFocused)
                .disabled(!model.isConnected)
                .onSubmit(send)
                .onKeyPress(.upArrow) {
                    guard !history.isEmpty else { return .ignored }
                    historyIndex = max(0, historyIndex - 1)
                    input = history[historyIndex]
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !history.isEmpty else { return .ignored }
                    historyIndex = min(history.count, historyIndex + 1)
                    input = historyIndex < history.count ? history[historyIndex] : ""
                    return .handled
                }
            Button("Tab") {
                model.send(input + "\t")
                input = ""
            }
            .help("Send what you typed followed by Tab, for completion")
            Button("Ctrl-C") { model.send("\u{03}") }.help("Interrupt")
            Button("Ctrl-D") { model.send("\u{04}") }.help("End of input")
        }
        .controlSize(.small)
        .disabled(!model.isConnected)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(theme.surface)
    }

    private func connect() {
        model.connect(client: session.client, pod: pod.name, namespace: pod.namespace ?? "default", container: container, shell: shell)
    }

    private func send() {
        guard model.isConnected else { return }
        model.send(input + "\n")
        if !input.isEmpty {
            history.append(input)
            if history.count > 200 { history.removeFirst(history.count - 200) }
        }
        historyIndex = history.count
        input = ""
    }

    private func openInTerminal() {
        var arguments = ["exec", "-it", "-n", pod.namespace ?? "default", pod.name]
        if !container.isEmpty { arguments += ["-c", container] }
        arguments += ["--", "sh", "-c", "command -v \(shell) >/dev/null && exec \(shell) || exec sh"]
        state.openInTerminal(session.cli.terminalCommand(arguments))
    }
}
