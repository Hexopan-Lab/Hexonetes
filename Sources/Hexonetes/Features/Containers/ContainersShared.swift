import AppKit
import HexoKit
import SwiftUI

// Shared building blocks for the Docker, Apple container and containerd pages.

enum CTSideTab: String, Hashable {
    case overview, logs, stats, inspect, exec

    static let items: [(CTSideTab, String)] = [(.overview, "Overview"), (.logs, "Logs"), (.stats, "Stats"), (.inspect, "Inspect"), (.exec, "Exec")]
}

enum CTDebug {
    /// Launch switches used only for offscreen screenshots of debug builds.
    static func value(_ key: String) -> String? {
        #if DEBUG
        return ProcessInfo.processInfo.environment[key]
        #else
        return nil
        #endif
    }
}

/// One number that changes whenever any input changes; handed to DataTable so it skips unrelated updates.
nonisolated func ctRevision(_ parts: AnyHashable...) -> Int {
    var hasher = Hasher()
    for part in parts { hasher.combine(part) }
    return hasher.finalize()
}

/// "1 image", "3 images".
nonisolated func ctCount(_ count: Int, _ noun: String) -> String {
    count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
}

nonisolated func ctList(_ text: String) -> [String] {
    text.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

nonisolated func ctWords(_ text: String) -> [String] {
    text.split(separator: " ").map(String.init)
}

struct CTConfirmation {
    let title: String
    var message = "This cannot be undone."
    var confirmTitle = "Remove"
    let action: () -> Void
}

extension View {
    func ctConfirm(_ item: Binding<CTConfirmation?>) -> some View {
        confirmationDialog(
            item.wrappedValue?.title ?? "",
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            presenting: item.wrappedValue
        ) { value in
            Button(value.confirmTitle, role: .destructive) { value.action() }
        } message: { value in
            Text(value.message)
        }
    }
}

/// The shared command console of a page, shown as a drawer under the content.
@Observable
final class CTConsole {
    @ObservationIgnored let runner = CommandRunner()
    var shown = false

    func run(_ title: String, notify: Bool = true, stream: AsyncThrowingStream<String, Error>, onFinish: (() -> Void)? = nil) {
        shown = true
        runner.run(title, notify: notify, stream: stream, onFinish: onFinish)
    }
}

struct CTConsoleDrawer: View {
    @Environment(\.theme) private var theme
    let console: CTConsole

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            ConsoleView(runner: console.runner, placeholder: "Pull, build, push and other long commands stream their output here.")
                .padding(8)
        }
        .frame(height: 230)
        .background(theme.canvas)
    }
}

struct CTConsoleButton: View {
    @Environment(\.theme) private var theme
    let console: CTConsole

    var body: some View {
        IconButton("terminal", help: console.shown ? "Hide console" : "Show console", tint: console.shown ? theme.accent : nil) {
            console.shown.toggle()
        }
    }
}

/// A DataTable that owns its sort order and sorts the rows itself.
///
/// DataTable's built-in sorting re-enters its own column setup when saved column settings are restored, which can
/// duplicate columns. Driving the sort from outside avoids that and keeps column widths and order persistent.
struct CTTable<Row: Identifiable>: View {
    let rows: [Row]
    let revision: Int
    let columns: [TableColumn<Row>]
    @Binding var selection: Set<Row.ID>
    var autosaveName: String?
    var onOpen: ((Row) -> Void)?
    var menu: (([Row]) -> [MenuEntry])?
    @ViewState private var sort: TableSort?

    init(
        rows: [Row],
        revision: Int,
        columns: [TableColumn<Row>],
        selection: Binding<Set<Row.ID>>,
        defaultSort: TableSort? = nil,
        autosaveName: String? = nil,
        onOpen: ((Row) -> Void)? = nil,
        menu: (([Row]) -> [MenuEntry])? = nil
    ) {
        self.rows = rows
        self.revision = revision
        self.columns = columns
        _selection = selection
        self.autosaveName = autosaveName
        self.onOpen = onOpen
        self.menu = menu
        _sort = ViewState(initialValue: defaultSort)
    }

    private var sorted: [Row] {
        guard let sort, let compare = columns.first(where: { $0.id == sort.column })?.compare else { return rows }
        return rows.sorted { sort.ascending ? compare($0, $1) : compare($1, $0) }
    }

    var body: some View {
        DataTable(
            rows: sorted,
            revision: ctRevision(revision, sort?.column ?? "", sort?.ascending ?? true),
            columns: columns,
            selection: $selection,
            sort: $sort,
            autosaveName: autosaveName,
            onOpen: onOpen,
            menu: menu
        )
    }
}

/// Filter field plus actions above a table.
struct CTTableBar<Leading: View, Trailing: View>: View {
    let prompt: String
    @Binding var filter: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    init(prompt: String, filter: Binding<String>, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.prompt = prompt
        _filter = filter
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(prompt: prompt, text: $filter, width: 220)
                leading
                Spacer(minLength: 8)
                trailing
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 38)
            Hairline()
        }
    }
}

struct CTBulkBar<Actions: View>: View {
    let count: Int
    let noun: String
    @ViewBuilder var actions: Actions

    init(count: Int, noun: String, @ViewBuilder actions: () -> Actions) {
        self.count = count
        self.noun = noun
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 10) {
                Text("\(count) \(noun) selected").font(.system(size: 12, weight: .medium))
                Spacer()
                actions
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 36)
        }
    }
}

/// Chooses this Mac or one of the workspace VMs.
struct CTHostPicker: View {
    @Environment(AppState.self) private var state
    @Binding var host: SSHHost?

    var body: some View {
        let hosts = state.workspace.snapshot.vms
        Picker("Host", selection: $host) {
            Text("This Mac").tag(SSHHost?.none)
            if !hosts.isEmpty { Divider() }
            ForEach(hosts) { item in
                Text("\(item.name) (SSH)").tag(SSHHost?.some(item))
            }
        }
        .labelsHidden()
        .frame(width: 130)
        .help(hosts.isEmpty ? "Add hosts under Virtual Machines to manage them over SSH" : "Run against this Mac or a workspace VM over SSH")
    }
}

struct CTSideHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    var status: (String, StatusTone)?
    let onClose: () -> Void
    @ViewBuilder var actions: Actions

    init(title: String, subtitle: String? = nil, status: (String, StatusTone)? = nil, onClose: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.onClose = onClose
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.hxSection).lineLimit(1).truncationMode(.middle)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.hxMonoSmall).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let status { StatusBadge(text: status.0, tone: status.1) }
            Spacer(minLength: 8)
            actions
            IconButton("xmark", help: "Close details", action: onClose)
        }
        .controlSize(.small)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 44)
    }
}

private final class CTLineBox {
    var lines: [String] = []
    var done = false
}

/// Follows a line stream into a LogView. Lines are batched, so a busy log publishes about five times a second.
struct CTLogPane: View {
    @Environment(\.theme) private var theme
    let id: String
    let stream: () async -> AsyncThrowingStream<String, Error>
    @ViewState private var buffer = LogBuffer(limit: 30_000)
    @ViewState private var version = 0
    @ViewState private var filter = ""
    @ViewState private var follow = true
    @ViewState private var wrap = true
    @ViewState private var live = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(prompt: "Filter lines", text: $filter, width: 170)
                Toggle("Follow", isOn: $follow).toggleStyle(.checkbox)
                Toggle("Wrap", isOn: $wrap).toggleStyle(.checkbox)
                Spacer(minLength: 4)
                if live { StatusBadge(text: "Streaming", tone: .ok) } else { StatusBadge(text: "Ended", tone: .neutral) }
                CopyButton(text: buffer.text, help: "Copy log")
                IconButton("trash", help: "Clear") {
                    buffer.clear()
                    version += 1
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .frame(height: 36)
            Hairline()
            LogView(buffer: buffer, version: version, filter: filter, follow: follow, wrap: wrap)
                .background(theme.code)
        }
        .task(id: id) {
            buffer.clear()
            version += 1
            live = true
            let box = CTLineBox()
            let source = await stream()
            let reader = Task {
                do {
                    for try await line in source { box.lines.append(line) }
                } catch {
                    if !Task.isCancelled { box.lines.append("✖ \(error.localizedDescription)") }
                }
                box.done = true
            }
            while !Task.isCancelled {
                if !box.lines.isEmpty {
                    buffer.append(box.lines)
                    box.lines.removeAll(keepingCapacity: true)
                    version += 1
                }
                if box.done { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            reader.cancel()
            live = false
        }
    }
}

/// Read-only text loaded once per item (inspect output).
struct CTInspectPane: View {
    let id: String
    var language: CodeLanguage = .yaml
    let load: () async throws -> String
    @ViewState private var text: String?
    @ViewState private var failure: String?

    var body: some View {
        Group {
            if let text {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("\(text.split(separator: "\n", omittingEmptySubsequences: false).count) lines").font(.hxCaption).foregroundStyle(.secondary)
                        Spacer()
                        CopyButton(text: text, help: "Copy all")
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    Hairline()
                    CodeEditor(text: .constant(text), editable: false, language: language)
                }
            } else if let failure {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not inspect", message: failure)
            } else {
                LoadingView(text: "Inspecting…")
            }
        }
        .task(id: id) {
            do {
                text = try await load()
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Runs one-off commands in a container and shows their output.
struct CTExecPane: View {
    let target: String
    let enabled: Bool
    var initial = "ps aux | head -20"
    let stream: (String) -> AsyncThrowingStream<String, Error>
    var onTerminal: (() -> Void)?
    @ViewState private var runner = CommandRunner()
    @ViewState private var command = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("Command", text: $command)
                    .textFieldStyle(.roundedBorder)
                    .font(.hxMono)
                    .onSubmit(run)
                Button("Run", action: run)
                    .buttonStyle(.borderedProminent)
                    .disabled(!enabled || runner.isRunning || command.trimmingCharacters(in: .whitespaces).isEmpty)
                if let onTerminal {
                    Button { onTerminal() } label: { Label("Shell", systemImage: "terminal") }
                        .disabled(!enabled)
                        .help("Open an interactive shell in Terminal")
                }
            }
            .controlSize(.small)
            if !enabled {
                InlineBanner(tone: .info, title: "\(target) is not running", message: "Start it to run commands inside.")
            }
            ConsoleView(runner: runner, placeholder: "The command runs with sh -c inside the container.")
        }
        .padding(10)
        .onAppear { if command.isEmpty { command = initial } }
    }

    private func run() {
        let text = command.trimmingCharacters(in: .whitespaces)
        guard enabled, !text.isEmpty, !runner.isRunning else { return }
        runner.run("exec \(target): \(text)", notify: false, stream: stream(text))
    }
}

struct CTMetricPanel: View {
    @Environment(\.theme) private var theme
    let title: String
    let value: String
    var detail: String?
    let values: [Double]
    var colorIndex = 0
    var fraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.hxCaption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Text(value).font(.hxMetric).lineLimit(1).minimumScaleFactor(0.6)
            Sparkline(values: values, color: theme.chartColor(colorIndex)).frame(height: 44)
            Meter(fraction: fraction ?? 0).opacity(fraction == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}

/// A bounded sample history for sparklines.
struct CTSeries {
    private(set) var values: [Double] = []
    var limit = 90

    mutating func push(_ value: Double) {
        values.append(value)
        if values.count > limit { values.removeFirst(values.count - limit) }
    }
}

// MARK: - Sheets

struct CTRunRequest: Identifiable {
    let id = UUID()
    let image: String
}

struct CTRunSpec {
    var image = ""
    var name = ""
    var ports: [String] = []
    var env: [String] = []
    var volumes: [String] = []
    var cpus = ""
    var memory = ""
    var command: [String] = []
    var gpus = false
    var rosetta = false
    var autoRemove = false
}

struct CTRunFeatures: OptionSet {
    let rawValue: Int
    static let gpus = CTRunFeatures(rawValue: 1)
    static let volumes = CTRunFeatures(rawValue: 2)
    static let resources = CTRunFeatures(rawValue: 4)
    static let rosetta = CTRunFeatures(rawValue: 8)
    static let autoRemove = CTRunFeatures(rawValue: 16)
}

struct CTRunSheet: View {
    @Environment(\.dismiss) private var dismiss
    let tool: String
    let features: CTRunFeatures
    let onRun: (CTRunSpec) -> Void
    @ViewState private var spec: CTRunSpec
    @ViewState private var ports = ""
    @ViewState private var env = ""
    @ViewState private var volumes = ""
    @ViewState private var command = ""

    init(tool: String, image: String, features: CTRunFeatures, onRun: @escaping (CTRunSpec) -> Void) {
        self.tool = tool
        self.features = features
        self.onRun = onRun
        _spec = ViewState(initialValue: CTRunSpec(image: image))
    }

    var body: some View {
        SheetScaffold("Run a container", subtitle: "Creates and starts a detached container with \(tool).", primaryTitle: "Run", primaryDisabled: spec.image.trimmingCharacters(in: .whitespaces).isEmpty, onPrimary: submit) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Image") {
                    TextField("nginx:alpine", text: $spec.image).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                FormField("Name", help: "Optional. A random name is used when empty.") {
                    TextField("my-container", text: $spec.name).textFieldStyle(.roundedBorder)
                }
                FormField("Ports", help: "host:container pairs, comma separated.") {
                    TextField("8080:80, 8443:443", text: $ports).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                FormField("Environment", help: "KEY=VALUE pairs, comma separated.") {
                    TextField("LOG_LEVEL=debug, MODE=dev", text: $env).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                if features.contains(.volumes) {
                    FormField("Volumes", help: "host:container paths, comma separated.") {
                        TextField("/Users/me/data:/data", text: $volumes).textFieldStyle(.roundedBorder).font(.hxMono)
                    }
                }
                if features.contains(.resources) {
                    HStack(spacing: 12) {
                        FormField("CPUs") { TextField("2", text: $spec.cpus).textFieldStyle(.roundedBorder) }
                        FormField("Memory") { TextField("2G", text: $spec.memory).textFieldStyle(.roundedBorder) }
                    }
                }
                FormField("Command", help: "Optional. Overrides the image command.") {
                    TextField("sleep infinity", text: $command).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                if features.contains(.gpus) {
                    Toggle("Request all GPUs (--gpus all)", isOn: $spec.gpus)
                }
                if features.contains(.rosetta) {
                    Toggle("Enable Rosetta for x86_64 binaries", isOn: $spec.rosetta)
                }
                if features.contains(.autoRemove) {
                    Toggle("Remove the container when it stops (--rm)", isOn: $spec.autoRemove)
                }
            }
            .padding(18)
        }
    }

    private func submit() {
        var result = spec
        result.image = spec.image.trimmingCharacters(in: .whitespaces)
        result.name = spec.name.trimmingCharacters(in: .whitespaces)
        result.ports = ctList(ports)
        result.env = ctList(env)
        result.volumes = ctList(volumes)
        result.command = ctWords(command)
        onRun(result)
        dismiss()
    }
}

struct CTPullSheet: View {
    @Environment(\.dismiss) private var dismiss
    let tool: String
    var example = "nginx:alpine"
    let onPull: (String) -> Void
    @ViewState private var reference = ""

    var body: some View {
        SheetScaffold("Pull an image", subtitle: "Downloads the image with \(tool). Progress streams to the console.", primaryTitle: "Pull", primaryDisabled: reference.trimmingCharacters(in: .whitespaces).isEmpty, width: 460, onPrimary: submit) {
            FormField("Image reference") {
                TextField(example, text: $reference).textFieldStyle(.roundedBorder).font(.hxMono).onSubmit(submit)
            }
            .padding(18)
        }
    }

    private func submit() {
        let text = reference.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        onPull(text)
        dismiss()
    }
}

struct CTBuildSpec {
    var folder: URL
    var tag: String
    var dockerfile: String
    var platform: String
    var noCache: Bool
}

struct CTBuildSheet: View {
    @Environment(\.dismiss) private var dismiss
    let tool: String
    /// Dockerfile path, platform and cache options are offered only where the engine supports them.
    var showsDockerfile = true
    var showsPlatform = true
    let onBuild: (CTBuildSpec) -> Void
    @ViewState private var folder: URL?
    @ViewState private var tag = ""
    @ViewState private var dockerfile = ""
    @ViewState private var platform = ""
    @ViewState private var noCache = false

    var body: some View {
        SheetScaffold("Build an image", subtitle: "Builds from a folder that contains a Dockerfile, using \(tool).", primaryTitle: "Build", primaryDisabled: folder == nil || tag.trimmingCharacters(in: .whitespaces).isEmpty, onPrimary: submit) {
            VStack(alignment: .leading, spacing: 12) {
                FormField("Build context") {
                    HStack(spacing: 8) {
                        Text(folder?.path ?? "No folder chosen")
                            .font(.hxMono)
                            .foregroundStyle(folder == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Choose…", action: choose)
                    }
                }
                FormField("Tag") {
                    TextField("my-app:dev", text: $tag).textFieldStyle(.roundedBorder).font(.hxMono)
                }
                if showsDockerfile {
                    FormField("Dockerfile", help: "Optional. Path to a Dockerfile outside the default location.") {
                        TextField("Dockerfile", text: $dockerfile).textFieldStyle(.roundedBorder).font(.hxMono)
                    }
                }
                if showsPlatform {
                    FormField("Platform", help: "Optional, for example linux/amd64.") {
                        TextField("linux/arm64", text: $platform).textFieldStyle(.roundedBorder).font(.hxMono)
                    }
                    Toggle("Build without cache", isOn: $noCache)
                }
            }
            .padding(18)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            if tag.isEmpty { tag = "\(url.lastPathComponent.lowercased().replacingOccurrences(of: " ", with: "-")):dev" }
        }
    }

    private func submit() {
        guard let folder else { return }
        onBuild(CTBuildSpec(folder: folder, tag: tag.trimmingCharacters(in: .whitespaces), dockerfile: dockerfile.trimmingCharacters(in: .whitespaces), platform: platform.trimmingCharacters(in: .whitespaces), noCache: noCache))
        dismiss()
    }
}

/// A detail pane for simple items: facts on top, raw data below.
struct CTRawPane: View {
    @Environment(\.theme) private var theme
    let title: String
    var subtitle: String?
    let pairs: [(String, String)]
    var labels: [String: String]?
    let raw: JSONValue
    let onClose: () -> Void
    @ViewState private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            CTSideHeader(title: title, subtitle: subtitle, onClose: onClose) { EmptyView() }
            TabBar(items: [(0, "Overview"), (1, "Inspect")], selection: $tab)
            Hairline()
            if tab == 0 {
                ScrollView {
                    VStack(spacing: Metrics.gap) {
                        Panel("Details") { KeyValueList(pairs: pairs) }
                        if let labels {
                            Panel("Labels") { LabelChips(labels: labels) }
                        }
                    }
                    .padding(Metrics.gap)
                }
            } else {
                CodeEditor(text: .constant(YAMLCoding.encode(raw)), editable: false)
            }
        }
        .background(theme.canvas)
    }
}
