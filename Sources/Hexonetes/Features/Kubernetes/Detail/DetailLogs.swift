import AppKit
import HexoKit
import SwiftUI
import UniformTypeIdentifiers

/// One pod whose logs are streamed.
nonisolated struct DetailLogTarget: Sendable, Equatable, Identifiable {
    var id: String { name }
    let name: String
    let namespace: String
    /// Whether the pod has started, so asking for its logs can succeed.
    let started: Bool
}

nonisolated struct DetailLogOptions: Sendable, Equatable {
    var container: String?
    var follow = true
    /// 0 means everything the kubelet still has.
    var tail = 500
    var timestamps = false
    var previous = false
}

nonisolated struct DetailLogEntry: Sendable {
    var stamp = ""
    var source: String?
    var sourceIndex = 0
    var text: String
}

/// Collects lines from stream tasks running off the main actor. The model drains it a few times per second.
nonisolated final class DetailLogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [DetailLogEntry] = []

    func add(_ entry: DetailLogEntry) {
        lock.withLock { entries.append(entry) }
    }

    func drain() -> [DetailLogEntry] {
        lock.withLock {
            let result = entries
            entries.removeAll(keepingCapacity: true)
            return result
        }
    }
}

/// Streams logs for one pod, or for many pods merged into one buffer with a coloured source per pod.
@Observable
final class DetailLogModel {
    @ObservationIgnored let buffer = LogBuffer()
    private(set) var version = 0
    /// Streams that are currently open.
    private(set) var streams = 0
    private(set) var loading = false
    private(set) var error: String?

    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var sink = DetailLogSink()
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var client: KubeClient?
    @ObservationIgnored private var options = DetailLogOptions()
    @ObservationIgnored private var merged = false
    @ObservationIgnored private var following = false
    @ObservationIgnored private var known: [String: Int] = [:]
    @ObservationIgnored private var labelPrefix = ""

    var isStreaming: Bool { streams > 0 }
    var podCount: Int { known.count }

    /// Starts over. With merged true every line carries its pod as the source.
    func start(client: KubeClient, targets: [DetailLogTarget], options: DetailLogOptions, merged: Bool, labelPrefix: String = "") {
        stop()
        buffer.clear()
        version &+= 1
        error = nil
        self.client = client
        self.options = options
        self.merged = merged
        self.labelPrefix = labelPrefix
        sink = DetailLogSink()
        known = [:]
        guard !targets.isEmpty else { return }
        for target in targets { known[target.name] = known.count }
        if merged {
            startMerged(targets)
        } else {
            let stream = client.logs(pod: targets[0].name, namespace: targets[0].namespace, options: LogOptions(
                container: options.container, follow: options.follow && !options.previous, tailLines: options.tail == 0 ? nil : options.tail,
                timestamps: options.timestamps, previous: options.previous
            ))
            launch(stream, source: nil, index: 0, stamped: false, after: nil)
        }
    }

    /// Adds streams for pods that appeared since start, so a rollout shows its new pods without clearing the log.
    func add(_ targets: [DetailLogTarget]) {
        guard merged, following else { return }
        for target in targets where target.started && known[target.name] == nil {
            known[target.name] = known.count
            follow(target, after: nil, tail: 200)
        }
    }

    func stop() {
        run += 1
        for task in tasks { task.cancel() }
        tasks = []
        ticker?.cancel()
        ticker = nil
        streams = 0
        loading = false
        following = false
    }

    func clear() {
        buffer.clear()
        version &+= 1
    }

    // MARK: Streams

    private func label(_ name: String) -> String {
        !labelPrefix.isEmpty && name.hasPrefix(labelPrefix) && name.count > labelPrefix.count ? String(name.dropFirst(labelPrefix.count)) : name
    }

    private func startMerged(_ targets: [DetailLogTarget]) {
        guard let client else { return }
        loading = true
        let token = run
        let options = options
        let labels = Dictionary(uniqueKeysWithValues: targets.map { ($0.name, (label($0.name), known[$0.name] ?? 0)) })
        tasks.append(Task { [weak self] in
            let snapshot = await DetailLogModel.snapshot(client: client, targets: targets, options: options, labels: labels)
            guard let self, self.run == token, !Task.isCancelled else { return }
            self.buffer.append(lines: snapshot.entries.map { LogLine(source: $0.source, sourceIndex: $0.sourceIndex, text: $0.text) })
            self.version &+= 1
            self.loading = false
            if let first = snapshot.errors.first {
                self.error = snapshot.errors.count == targets.count ? first : "\(snapshot.errors.count) of \(targets.count) pods returned no logs. \(first)"
            }
            guard options.follow, !options.previous else { return }
            self.following = true
            for target in targets where snapshot.failed.contains(target.name) == false {
                self.follow(target, after: snapshot.last[target.name], tail: 0)
            }
        })
    }

    private func follow(_ target: DetailLogTarget, after: String?, tail: Int) {
        guard let client else { return }
        var query = [URLQueryItem(name: "follow", value: "true"), URLQueryItem(name: "timestamps", value: "true")]
        if let after {
            query.append(URLQueryItem(name: "sinceTime", value: after))
        } else {
            query.append(URLQueryItem(name: "tailLines", value: String(tail)))
        }
        if let container = options.container { query.append(URLQueryItem(name: "container", value: container)) }
        let stream = client.lineStream(path: ResourceKind.pod.objectPath(name: target.name, namespace: target.namespace) + "/log", query: query, accept: "*/*")
        launch(stream, source: label(target.name), index: known[target.name] ?? 0, stamped: true, after: after)
    }

    private func launch(_ stream: AsyncThrowingStream<String, Error>, source: String?, index: Int, stamped: Bool, after: String?) {
        streams += 1
        ensureTicker()
        let sink = sink
        let token = run
        let showStamps = options.timestamps
        tasks.append(Task.detached { [weak self] in
            var failure: String?
            do {
                for try await line in stream {
                    if let entry = DetailLogModel.entry(line, source: source, index: index, stamped: stamped, showStamps: showStamps, after: after) {
                        sink.add(entry)
                    }
                }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
            await self?.finished(token, source: source, index: index, failure: failure)
        })
    }

    private func finished(_ token: Int, source: String?, index: Int, failure: String?) {
        guard token == run else { return }
        streams = max(0, streams - 1)
        if let failure {
            if merged {
                sink.add(DetailLogEntry(source: source, sourceIndex: index, text: "✖ stream ended: \(failure)"))
            } else {
                error = failure
            }
        }
        drain()
        if streams == 0, !loading {
            ticker?.cancel()
            ticker = nil
        }
    }

    private func ensureTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !Task.isCancelled else { return }
                self.drain()
            }
        }
    }

    private func drain() {
        let entries = sink.drain()
        guard !entries.isEmpty else { return }
        buffer.append(lines: entries.map { LogLine(source: $0.source, sourceIndex: $0.sourceIndex, text: $0.text) })
        version &+= 1
    }

    // MARK: Off-main helpers

    nonisolated struct Snapshot: Sendable {
        var entries: [DetailLogEntry] = []
        /// The newest timestamp seen per pod; follow streams resume after it.
        var last: [String: String] = [:]
        var errors: [String] = []
        var failed: Set<String> = []
    }

    nonisolated private struct Fetched: Sendable {
        let pod: String
        var entries: [DetailLogEntry] = []
        var error: String?
    }

    /// Splits "timestamp text" and drops lines at or before a resume point.
    nonisolated static func entry(_ line: String, source: String?, index: Int, stamped: Bool, showStamps: Bool, after: String?) -> DetailLogEntry? {
        guard stamped else { return DetailLogEntry(source: source, sourceIndex: index, text: line) }
        guard let space = line.firstIndex(of: " ") else {
            return line.isEmpty ? nil : DetailLogEntry(source: source, sourceIndex: index, text: line)
        }
        let stamp = String(line[..<space])
        if let after, stamp <= after { return nil }
        return DetailLogEntry(stamp: stamp, source: source, sourceIndex: index, text: showStamps ? line : String(line[line.index(after: space)...]))
    }

    /// Fetches the tail of every pod a few at a time and merges the lines in time order.
    nonisolated static func snapshot(client: KubeClient, targets: [DetailLogTarget], options: DetailLogOptions, labels: [String: (String, Int)]) async -> Snapshot {
        var result = Snapshot()
        let tail = options.tail == 0 ? 5_000 : options.tail
        await withTaskGroup(of: Fetched.self) { group in
            var waiting = targets[...]
            func fetch(_ target: DetailLogTarget) -> @Sendable () async -> Fetched {
                let label = labels[target.name] ?? (target.name, 0)
                return {
                    var fetched = Fetched(pod: target.name)
                    var query = [URLQueryItem(name: "timestamps", value: "true"), URLQueryItem(name: "tailLines", value: String(tail))]
                    if let container = options.container { query.append(URLQueryItem(name: "container", value: container)) }
                    if options.previous { query.append(URLQueryItem(name: "previous", value: "true")) }
                    do {
                        let data = try await client.raw(path: ResourceKind.pod.objectPath(name: target.name, namespace: target.namespace) + "/log", query: query, accept: "*/*")
                        for line in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
                            if let parsed = DetailLogModel.entry(String(line), source: label.0, index: label.1, stamped: true, showStamps: options.timestamps, after: nil) {
                                fetched.entries.append(parsed)
                            }
                        }
                    } catch {
                        fetched.error = "\(target.name): \(error.localizedDescription)"
                    }
                    return fetched
                }
            }
            for _ in 0..<min(6, waiting.count) {
                if let target = waiting.popFirst() { group.addTask(operation: fetch(target)) }
            }
            while let fetched = await group.next() {
                if let error = fetched.error {
                    result.errors.append(error)
                    result.failed.insert(fetched.pod)
                }
                if let last = fetched.entries.last(where: { !$0.stamp.isEmpty }) { result.last[fetched.pod] = last.stamp }
                result.entries += fetched.entries
                if let target = waiting.popFirst() { group.addTask(operation: fetch(target)) }
            }
        }
        // Timestamps from the kubelet are fixed-width RFC 3339, so comparing the strings orders them in time.
        let ordered = result.entries.enumerated().sorted { ($0.element.stamp, $0.offset) < ($1.element.stamp, $1.offset) }
        result.entries = ordered.map(\.element)
        return result
    }
}

/// Logs for a pod, or for every pod of a workload merged into one stream.
struct DetailLogsTab: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    let kind: ResourceKind
    let object: KubeObject
    @ViewState private var model = DetailLogModel()
    @ViewState private var pods = DetailDerived<[DetailLogTarget]>([])
    @ViewState private var container = ""
    @ViewState private var follow = true
    @ViewState private var timestamps = false
    @ViewState private var previous = false
    @ViewState private var wrap = true
    @ViewState private var tail = 500
    @ViewState private var filter = ""
    @ViewState private var chosenPods: Set<String> = []
    @ViewState private var started = false
    @ViewState private var lastStart: StartKey?

    private struct StartKey: Equatable {
        let options: DetailLogOptions
        let pods: [String]
    }

    /// Streaming more pods than this at once is rarely readable and costs a connection each.
    private static let maxPods = 30

    private var merged: Bool { kind != .pod }

    private var containers: [String] {
        if merged {
            let template = object.spec.path("template", "spec")
            return ((template?["initContainers"]?.array ?? []) + (template?["containers"]?.array ?? [])).compactMap { $0["name"]?.string }
        }
        return PodInfo(object).allContainers
    }

    private var defaultContainer: String {
        if merged { return (object.spec.path("template", "spec", "containers")?.array ?? []).first?["name"]?.string ?? "" }
        return PodInfo(object).containers.first ?? containers.first ?? ""
    }

    /// The pods to stream right now.
    private var targets: [DetailLogTarget] {
        if !merged {
            return [DetailLogTarget(name: object.name, namespace: object.namespace ?? "default", started: true)]
        }
        let candidates = pods.value.filter { $0.started && (chosenPods.isEmpty || chosenPods.contains($0.name)) }
        return Array(candidates.prefix(Self.maxPods))
    }

    private var options: DetailLogOptions {
        DetailLogOptions(container: container.isEmpty ? nil : container, follow: follow, tail: tail, timestamps: timestamps, previous: previous)
    }

    var body: some View {
        let podFeed = session.feed(.pod)
        VStack(spacing: 0) {
            controls
            Hairline()
            if let error = model.error {
                InlineBanner(tone: model.buffer.lines.isEmpty ? .error : .warning, title: model.buffer.lines.isEmpty ? "Could not read logs" : "Some logs are missing", message: error) {
                    Button("Retry") { restart(force: true) }.controlSize(.small)
                }
                .padding(8)
                Hairline()
            }
            logArea
        }
        .keepsLive(merged ? [podFeed] : [])
        .onAppear {
            if container.isEmpty { container = defaultContainer }
            if merged {
                refreshPods(podFeed)
            } else if !started {
                started = true
                restart()
            }
        }
        .onDisappear {
            model.stop()
            started = false
            lastStart = nil
        }
        .onChange(of: merged ? podFeed.version : 0) { if merged { refreshPods(podFeed) } }
        .onChange(of: pods.value) { podsChanged() }
        .onChange(of: pods.ready) { podsChanged() }
        .onChange(of: container) { if started { restart() } }
        .onChange(of: timestamps) { restart() }
        .onChange(of: previous) { restart() }
        .onChange(of: tail) { restart() }
        .onChange(of: chosenPods) { restart() }
        .onChange(of: follow) { if follow, !model.isStreaming, !model.loading { restart(force: true) } }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if merged { podMenu }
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
                    ForEach([100, 500, 2000, 10000, 0], id: \.self) { value in
                        Toggle(value == 0 ? "All lines" : "Last \(value) lines", isOn: Binding(get: { tail == value }, set: { if $0 { tail = value } }))
                    }
                } label: {
                    Text(tail == 0 ? "All lines" : "Last \(tail >= 1000 ? "\(tail / 1000)k" : "\(tail)")").lineLimit(1)
                }
                .fixedSize()
                .help(merged ? "Lines to load per pod" : "Lines to load")
                Spacer(minLength: 4)
                IconButton("arrow.clockwise", help: "Reconnect") { restart(force: true) }
                Menu {
                    Toggle("Timestamps", isOn: $timestamps)
                    Toggle("Previous container", isOn: $previous)
                    Toggle("Wrap lines", isOn: $wrap)
                    Divider()
                    Button("Copy All") { state.copy(model.buffer.text, message: "Copied \(model.buffer.lines.count) lines") }
                    Button("Save to File…") { save() }
                    Button("Clear") { model.clear() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Options, copy and save")
            }
            HStack(spacing: 8) {
                SearchField(prompt: "Filter lines", text: $filter, symbol: "line.3.horizontal.decrease", width: nil)
                Toggle("Follow", isOn: $follow)
                    .toggleStyle(.checkbox)
                    .help("Keep streaming and stay at the newest line")
                statusText
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var podMenu: some View {
        let all = pods.value
        let shown = targets.count
        return Menu {
            Toggle("All pods (\(all.count))", isOn: Binding(get: { chosenPods.isEmpty }, set: { if $0 { chosenPods = [] } }))
            Divider()
            ForEach(all.prefix(60)) { pod in
                Toggle(pod.started ? pod.name : "\(pod.name) (not started)", isOn: Binding(
                    get: { chosenPods.contains(pod.name) },
                    set: { on in
                        if on { chosenPods.insert(pod.name) } else { chosenPods.remove(pod.name) }
                    }
                ))
                .disabled(!pod.started)
            }
            if all.count > 60 {
                Divider()
                Text("\(all.count - 60) more pods. Open one from the Related tab to read its logs.")
            }
        } label: {
            Label(chosenPods.isEmpty ? (all.count > shown ? "\(shown) of \(all.count) pods" : "All pods (\(all.count))") : "\(chosenPods.count) pod\(chosenPods.count == 1 ? "" : "s")", systemImage: "cube").lineLimit(1)
        }
        .fixedSize()
        .help(all.count > Self.maxPods && chosenPods.isEmpty ? "Streaming the first \(Self.maxPods) pods by name. Pick pods to narrow it down." : "Pods to stream")
    }

    @ViewBuilder
    private var statusText: some View {
        let _ = model.version
        let count = model.buffer.lines.count + model.buffer.dropped
        HStack(spacing: 6) {
            if model.loading {
                ProgressView().controlSize(.mini)
            } else if model.isStreaming {
                StatusBadge(text: merged ? "Live · \(model.streams)" : "Live", tone: .ok)
                    .help(merged ? "\(model.streams) pod streams open" : "Streaming")
            }
            Text("\(count) line\(count == 1 ? "" : "s")").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var logArea: some View {
        let _ = model.version
        if merged, !pods.ready {
            LoadingView(text: "Finding pods…").background(theme.code)
        } else if merged, pods.value.isEmpty {
            EmptyState(symbol: "cube.transparent", title: "No pods", message: "No pods match the selector of this \(object.kind.lowercased()), so there are no logs to show.")
        } else if merged, targets.isEmpty {
            EmptyState(symbol: "hourglass", title: "Pods have not started", message: "Logs appear once a container is running.")
        } else if model.buffer.lines.isEmpty, model.loading {
            LoadingView(text: merged ? "Loading logs from \(targets.count) pod\(targets.count == 1 ? "" : "s")…" : "Loading logs…").background(theme.code)
        } else {
            LogView(buffer: model.buffer, version: model.version, filter: filter, follow: follow, wrap: wrap)
                .background(theme.code)
        }
    }

    // MARK: Actions

    private func refreshPods(_ feed: ResourceFeed) {
        guard feed.isLoaded else { return }
        let snapshot = feed.snapshot
        let workload = object
        pods.update {
            DetailSelectors.pods(of: workload, in: snapshot)
                .map { pod in
                    DetailLogTarget(name: pod.name, namespace: pod.namespace ?? "default", started: (pod.status["phase"]?.string ?? "Pending") != "Pending")
                }
                .sorted { $0.name < $1.name }
        }
    }

    private func podsChanged() {
        guard merged, pods.ready else { return }
        if !started {
            started = true
            restart()
        } else if !model.isStreaming, !model.loading, model.podCount == 0, !targets.isEmpty {
            // Nothing had started when the tab opened, so the first start was a no-op.
            restart(force: true)
        } else if chosenPods.isEmpty, model.podCount < Self.maxPods {
            model.add(Array(targets.prefix(Self.maxPods)))
        }
    }

    /// Starts the streams again. Without force, a start that would repeat the one in flight is skipped.
    private func restart(force: Bool = false) {
        guard started else { return }
        let targets = targets
        let key = StartKey(options: options, pods: merged && chosenPods.isEmpty ? [] : targets.map(\.name))
        if !force, key == lastStart { return }
        lastStart = key
        model.start(client: session.client, targets: targets, options: options, merged: merged, labelPrefix: object.name + "-")
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(object.name)\(container.isEmpty ? "" : "-\(container)").log"
        panel.allowedContentTypes = [.log, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.buffer.text.write(to: url, atomically: true, encoding: .utf8)
            state.show("Saved \(url.lastPathComponent)")
        } catch {
            state.show("Could not save the log: \(error.localizedDescription)", tone: .error)
        }
    }
}
