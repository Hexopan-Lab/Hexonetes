import Charts
import HexoKit
import SwiftUI

private enum MonMetric: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case memory = "Memory"

    var id: String { rawValue }

    func used(_ sample: MetricsSampler.Sample) -> Double { self == .cpu ? sample.cpuUsed : sample.memoryUsed }
    func capacity(_ sample: MetricsSampler.Sample) -> Double { self == .cpu ? sample.cpuCapacity : sample.memoryCapacity }
    func format(_ value: Double) -> String { self == .cpu ? Quantity.formatCores(value) : Quantity.formatBytes(value) }
}

private nonisolated struct MonNamespaceRow: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let cpu: Double
    let memory: Double
    let pods: Int
}

private nonisolated struct MonDerived: Sendable {
    var byCPU: [ObsPodUsage] = []
    var byMemory: [ObsPodUsage] = []
    var namespaces: [MonNamespaceRow] = []
    var maxCPU = 0.0
    var maxMemory = 0.0
    var podCount = 0
    var matching = 0

    static func build(_ rows: [ObsPodUsage], filter: String) -> MonDerived {
        var derived = MonDerived()
        derived.podCount = rows.count
        var perNamespace: [String: (cpu: Double, memory: Double, pods: Int)] = [:]
        for row in rows {
            var entry = perNamespace[row.namespace] ?? (0, 0, 0)
            entry.cpu += row.cpu
            entry.memory += row.memory
            entry.pods += 1
            perNamespace[row.namespace] = entry
        }
        derived.namespaces = perNamespace.map { MonNamespaceRow(name: $0.key, cpu: $0.value.cpu, memory: $0.value.memory, pods: $0.value.pods) }
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = needle.isEmpty ? rows : rows.filter { $0.name.lowercased().contains(needle) || $0.namespace.lowercased().contains(needle) }
        derived.matching = visible.count
        derived.byCPU = Array(visible.sorted { $0.cpu > $1.cpu }.prefix(100))
        derived.byMemory = Array(visible.sorted { $0.memory > $1.memory }.prefix(100))
        derived.maxCPU = derived.byCPU.first?.cpu ?? 0
        derived.maxMemory = derived.byMemory.first?.memory ?? 0
        return derived
    }
}

/// Ranks pod usage off the main actor once per sample.
@Observable
private final class MonitoringModel {
    let session: ClusterSession
    var filter = ""
    private(set) var derived = MonDerived()
    private(set) var revision = 0
    @ObservationIgnored private var generation = 0

    init(session: ClusterSession) {
        self.session = session
    }

    func recompute() {
        generation += 1
        let token = generation
        let rows = session.metrics.topPods.map { ObsPodUsage(namespace: $0.namespace, name: $0.name, cpu: $0.cpu, memory: $0.memory) }
        let needle = filter
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = MonDerived.build(rows, filter: needle)
            await MainActor.run {
                guard let self, self.generation == token else { return }
                self.derived = result
                self.revision &+= 1
            }
        }
    }
}

struct MonitoringView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var model: MonitoringModel
    @ViewState private var namespaceMetric = MonMetric.cpu
    @ViewState private var cpuSelection: Set<String> = []
    @ViewState private var memorySelection: Set<String> = []
    @ViewState private var nodeSelection: Set<String> = []
    @ViewState private var confirmInstall = false
    @ViewState private var installing = false
    @ViewState private var insecureKubelet = true
    @ViewState private var installLog: [ManifestApplier.Outcome] = []

    init(session: ClusterSession) {
        self.session = session
        _model = ViewState(initialValue: MonitoringModel(session: session))
    }

    private var metrics: MetricsSampler { session.metrics }

    var body: some View {
        @Bindable var model = model
        Page("Monitoring", subtitle: subtitle, symbol: "waveform.path.ecg") {
            availabilityBadge
            SearchField(prompt: "Filter pods", text: $model.filter, width: 170)
            Picker("Sampling interval", selection: intervalBinding) {
                ForEach(intervalChoices, id: \.self) { seconds in
                    Text("Every \(Int(seconds)) s").tag(seconds)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .help("How often usage is sampled from metrics-server")
            IconButton("arrow.clockwise", help: "Sample now") {
                Task { await metrics.sample() }
            }
        } content: {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    if metrics.available == false {
                        missingBanner
                    }
                    tiles
                    if metrics.available != false {
                        HStack(alignment: .top, spacing: Metrics.gap) {
                            usageChart(.cpu, color: theme.chartColor(0))
                            usageChart(.memory, color: theme.chartColor(3))
                        }
                    }
                    HStack(alignment: .top, spacing: Metrics.gap) {
                        podsChart
                        if metrics.available != false { namespacePanel }
                    }
                    if metrics.available != false {
                        HStack(alignment: .top, spacing: Metrics.gap) {
                            topPods(.cpu)
                            topPods(.memory)
                        }
                    }
                    nodesPanel
                }
                .padding(Metrics.pagePadding)
            }
        }
        .keepsLive(session.clusterFeed(.node), session.clusterFeed(.pod))
        .onAppear { model.recompute() }
        .onChange(of: metrics.samples.last?.id) { model.recompute() }
        .onChange(of: model.filter) { model.recompute() }
        .confirmationDialog("Install metrics-server on \(session.profile.displayName)?", isPresented: $confirmInstall) {
            Button("Install") { installMetricsServer() }
        } message: {
            Text("This downloads the latest upstream components.yaml and applies it to the kube-system namespace\(insecureKubelet ? ", with --kubelet-insecure-tls" : ""). Metrics appear about a minute later.")
        }
    }

    private var subtitle: String {
        let count = metrics.samples.count
        return "Sampling every \(Int(metrics.interval)) s · \(count) sample\(count == 1 ? "" : "s") · \(session.profile.displayName)"
    }

    private var intervalChoices: [Double] {
        var choices: [Double] = [5, 10, 15, 30, 60, 120]
        if !choices.contains(metrics.interval) {
            choices.append(metrics.interval)
            choices.sort()
        }
        return choices
    }

    private var intervalBinding: Binding<Double> {
        Binding(get: { session.metrics.interval }, set: { value in
            session.metrics.interval = value
            UserDefaults.standard.set(value, forKey: "metricsInterval")
        })
    }

    @ViewBuilder
    private var availabilityBadge: some View {
        switch metrics.available {
        case .some(true): StatusBadge(text: "metrics-server", tone: .ok).help("Usage comes from the metrics.k8s.io API")
        case .some(false): StatusBadge(text: "No metrics", tone: .warning).help(metrics.lastError ?? "metrics-server is not reachable")
        case .none: ProgressView().controlSize(.small)
        }
    }

    // MARK: metrics-server

    private var missingBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            InlineBanner(
                tone: .warning,
                title: "metrics-server is not installed or not reachable",
                message: "CPU and memory usage come from the metrics.k8s.io API. Install the upstream metrics-server to enable the charts below. On kind, minikube, k3d and Docker Desktop keep the kubelet TLS option on.\(metrics.lastError.map { "\n" + $0 } ?? "")"
            ) {
                VStack(alignment: .trailing, spacing: 6) {
                    Button(installing ? "Installing…" : "Install metrics-server…") { confirmInstall = true }
                        .disabled(installing)
                    Toggle("Add --kubelet-insecure-tls", isOn: $insecureKubelet)
                        .toggleStyle(.checkbox)
                        .font(.hxCaption)
                }
                .controlSize(.small)
            }
            if !installLog.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(installLog) { outcome in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            StatusDot(tone: outcome.succeeded ? .ok : .error)
                            Text(outcome.message).font(.hxMonoSmall).textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 10)
            }
        }
    }

    private func installMetricsServer() {
        installing = true
        installLog = []
        let insecure = insecureKubelet
        let session = session
        Task {
            defer { installing = false }
            do {
                let url = URL(string: "https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml")!
                let (data, _) = try await URLSession.shared.data(from: url)
                var documents = try YAMLCoding.decodeAll(String(decoding: data, as: UTF8.self))
                if insecure {
                    documents = documents.map { document in
                        guard document["kind"]?.string == "Deployment" else { return document }
                        var containers = document.path("spec", "template", "spec", "containers")?.array ?? []
                        guard !containers.isEmpty else { return document }
                        var args = containers[0]["args"]?.array ?? []
                        args.append("--kubelet-insecure-tls")
                        containers[0] = containers[0].setting(["args"], to: .array(args))
                        return document.setting(["spec", "template", "spec", "containers"], to: .array(containers))
                    }
                }
                installLog = await ManifestApplier.apply(YAMLCoding.encodeAll(documents), session: session, dryRun: false)
                if installLog.allSatisfy(\.succeeded) {
                    state.show("metrics-server applied. Metrics appear within about a minute.")
                } else {
                    state.show("Some metrics-server objects could not be applied.", tone: .error)
                }
            } catch {
                installLog.append(ManifestApplier.Outcome(message: error.localizedDescription, succeeded: false))
            }
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        let sample = metrics.samples.last
        let history = metrics.samples.suffix(60)
        let nodes = metrics.nodes
        let ready = nodes.filter(\.ready).count
        let gpus = nodes.reduce(0) { $0 + $1.gpus }
        let hasUsage = metrics.available == true
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Metrics.gap)], spacing: Metrics.gap) {
            if let sample, hasUsage, sample.cpuCapacity > 0 {
                StatTile(title: "CPU used", value: Quantity.formatCores(sample.cpuUsed), detail: "\(ObsFormat.percent(sample.cpuUsed / sample.cpuCapacity)) of \(Quantity.formatCores(sample.cpuCapacity)) cores", symbol: "cpu", fraction: sample.cpuUsed / sample.cpuCapacity, trend: history.map(\.cpuUsed))
                StatTile(title: "Memory used", value: Quantity.formatBytes(sample.memoryUsed), detail: "\(ObsFormat.percent(ObsFormat.fraction(sample.memoryUsed, of: sample.memoryCapacity))) of \(Quantity.formatBytes(sample.memoryCapacity))", symbol: "memorychip", fraction: ObsFormat.fraction(sample.memoryUsed, of: sample.memoryCapacity), trend: history.map(\.memoryUsed))
            } else {
                StatTile(title: "CPU used", value: "-", detail: hasUsage || metrics.available == nil ? "Waiting for the first sample" : "metrics-server not found", symbol: "cpu")
                StatTile(title: "Memory used", value: "-", detail: hasUsage || metrics.available == nil ? "Waiting for the first sample" : "metrics-server not found", symbol: "memorychip")
            }
            StatTile(title: "Running pods", value: sample.map { "\($0.podCount)" } ?? "-", detail: hasUsage ? "\(model.derived.podCount) reporting usage" : "from the pod list", symbol: "cube", trend: history.map { Double($0.podCount) })
            StatTile(title: "Nodes", value: nodes.isEmpty ? "-" : "\(ready)/\(nodes.count)", detail: nodes.isEmpty ? "Waiting for the first sample" : (ready == nodes.count ? "All ready" : "\(nodes.count - ready) not ready"), symbol: "server.rack", tone: nodes.isEmpty ? .neutral : (ready == nodes.count ? .ok : .error))
            StatTile(title: "GPUs", value: "\(gpus)", detail: gpus == 0 ? "No GPU nodes" : "allocatable on \(nodes.filter { $0.gpus > 0 }.count) nodes", symbol: "bolt.horizontal")
        }
    }

    // MARK: Charts

    private func usageChart(_ metric: MonMetric, color: Color) -> some View {
        let samples = metrics.samples
        return Panel("\(metric.rawValue) usage vs allocatable", symbol: metric == .cpu ? "cpu" : "memorychip") {
            if let last = samples.last {
                Text("\(metric.format(metric.used(last))) of \(metric.format(metric.capacity(last)))").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary)
            }
            ObsLegend(items: [("Used", color), ("Allocatable", .secondary)])
        } content: {
            if samples.isEmpty {
                chartPlaceholder
            } else {
                Chart {
                    ForEach(samples) { sample in
                        AreaMark(x: .value("Time", sample.date), y: .value("Used", metric.used(sample)))
                            .foregroundStyle(color.opacity(0.14))
                        LineMark(x: .value("Time", sample.date), y: .value("Used", metric.used(sample)), series: .value("Series", "Used"))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                        LineMark(x: .value("Time", sample.date), y: .value("Used", metric.capacity(sample)), series: .value("Series", "Allocatable"))
                            .foregroundStyle(Color.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    if samples.count == 1, let only = samples.first {
                        PointMark(x: .value("Time", only.date), y: .value("Used", metric.used(only)))
                            .foregroundStyle(color)
                            .symbolSize(30)
                    }
                }
                .chartLegend(.hidden)
                .chartXAxis { timeAxis }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(theme.stroke)
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(metric.format(number)).font(.system(size: 10).monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 170)
            }
        }
    }

    private var podsChart: some View {
        let samples = metrics.samples
        let color = theme.chartColor(1)
        return Panel("Running pods", symbol: "cube") {
            if let last = samples.last {
                Text(verbatim: "\(last.podCount) now").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } content: {
            if samples.isEmpty {
                chartPlaceholder
            } else {
                let low = Double(samples.map(\.podCount).min() ?? 0)
                let high = Double(samples.map(\.podCount).max() ?? 1)
                let pad = max(2, (high - low) * 0.25)
                Chart {
                    ForEach(samples) { sample in
                        LineMark(x: .value("Time", sample.date), y: .value("Pods", sample.podCount))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.stepEnd)
                    }
                    if samples.count == 1, let only = samples.first {
                        PointMark(x: .value("Time", only.date), y: .value("Pods", only.podCount))
                            .foregroundStyle(color)
                            .symbolSize(30)
                    }
                }
                .chartLegend(.hidden)
                .chartYScale(domain: max(0, low - pad)...(high + pad))
                .chartXAxis { timeAxis }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(theme.stroke)
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(verbatim: "\(Int(number))").font(.system(size: 10).monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 170)
            }
        }
    }

    private var timeAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 5)) { _ in
            AxisGridLine().foregroundStyle(theme.stroke)
            AxisValueLabel(format: .dateTime.hour().minute().second())
                .font(.system(size: 10).monospacedDigit())
        }
    }

    private var chartPlaceholder: some View {
        Text(metrics.available == nil ? "Waiting for the first sample…" : "No samples yet.")
            .font(.hxBody)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 170)
    }

    // MARK: Namespaces

    private var namespacePanel: some View {
        let metric = namespaceMetric
        let rows = model.derived.namespaces
            .sorted { metric == .cpu ? $0.cpu > $1.cpu : $0.memory > $1.memory }
            .prefix(7)
        let most = max(rows.first.map { metric == .cpu ? $0.cpu : $0.memory } ?? 0, 0.000_001)
        return Panel("Usage by namespace", symbol: "square.dashed", padding: 0) {
            Picker("Metric", selection: $namespaceMetric) {
                ForEach(MonMetric.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 130)
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(rows)) { row in
                    let value = metric == .cpu ? row.cpu : row.memory
                    Button {
                        session.namespace = row.name
                        state.navigation = .resource(.pod)
                    } label: {
                        HStack(spacing: 10) {
                            Text(row.name).font(.hxBody).lineLimit(1).truncationMode(.middle).frame(width: 130, alignment: .leading)
                            Meter(fraction: value / most, height: 5, color: theme.chartColor(metric == .cpu ? 0 : 3))
                            Text(metric.format(value)).font(.hxCaption.monospacedDigit()).frame(width: 52, alignment: .trailing)
                            Text("\(row.pods) pods").font(.hxCaption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 27)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show pods in \(row.name)")
                }
                if rows.isEmpty {
                    Text("No pod metrics yet.").font(.hxBody).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 170)
                }
            }
            .padding(.vertical, 4)
            .frame(minHeight: 198, alignment: .top)
        }
    }

    // MARK: Top pods

    private func topPods(_ metric: MonMetric) -> some View {
        let rows = metric == .cpu ? model.derived.byCPU : model.derived.byMemory
        let matching = model.derived.matching
        return Panel(metric == .cpu ? "Top pods by CPU" : "Top pods by memory", symbol: "list.number", padding: 0) {
            if matching > rows.count {
                Tag("top \(rows.count) of \(matching)")
            } else if !rows.isEmpty {
                Tag("\(rows.count)")
            }
        } content: {
            if rows.isEmpty {
                Text(model.filter.isEmpty ? "No pod metrics yet." : "No pods match “\(model.filter)”.")
                    .font(.hxBody)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 286)
            } else {
                DataTable(
                    rows: rows,
                    revision: model.revision,
                    columns: podColumns(metric),
                    selection: metric == .cpu ? $cpuSelection : $memorySelection,
                    autosaveName: "monitoring.top.\(metric.rawValue)",
                    allowsMultipleSelection: false,
                    onOpen: { row in ObsNavigation.revealPod(namespace: row.namespace, name: row.name, session: session, state: state) },
                    menu: { targets in podMenu(targets) }
                )
                .frame(height: 286)
            }
        }
    }

    private func podColumns(_ metric: MonMetric) -> [TableColumn<ObsPodUsage>] {
        // Bars are relative to the busiest pod, capped below the warning threshold so they do not read as alarms.
        let maxCPU = max(model.derived.maxCPU, 0.000_001)
        let maxMemory = max(model.derived.maxMemory, 1)
        let cpu = TableColumn<ObsPodUsage>("CPU", width: metric == .cpu ? 140 : 62, compare: { $0.cpu < $1.cpu }) { row in
            metric == .cpu ? .meter(row.cpu / maxCPU * 0.74, Quantity.formatCores(row.cpu)) : .number(Quantity.formatCores(row.cpu))
        }
        let memory = TableColumn<ObsPodUsage>("Memory", width: metric == .memory ? 140 : 62, compare: { $0.memory < $1.memory }) { row in
            metric == .memory ? .meter(row.memory / maxMemory * 0.74, Quantity.formatBytes(row.memory)) : .number(Quantity.formatBytes(row.memory))
        }
        let name = TableColumn<ObsPodUsage>.text("Pod", width: 196) { $0.name }
        let namespace = TableColumn<ObsPodUsage>.text("Namespace", width: 96, secondary: true) { $0.namespace }
        return metric == .cpu ? [name, namespace, cpu, memory] : [name, namespace, memory, cpu]
    }

    private func podMenu(_ targets: [ObsPodUsage]) -> [MenuEntry] {
        guard let row = targets.first else { return [] }
        return [
            .item("Show in Pods", symbol: "cube") { ObsNavigation.revealPod(namespace: row.namespace, name: row.name, session: session, state: state) },
            .item("Show Namespace", symbol: "square.dashed") {
                session.namespace = row.namespace
                state.navigation = .resource(.pod)
            },
            .divider,
            .item("Copy Name", symbol: "doc.on.doc") { state.copy(row.name) },
        ]
    }

    // MARK: Nodes

    private var nodesPanel: some View {
        let nodes = metrics.nodes
        let hasUsage = metrics.available == true
        var columns: [TableColumn<MetricsSampler.NodeUsage>] = [
            TableColumn("Node", width: 220, compare: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { .status($0.name, $0.ready ? .ok : .error) },
            .text("State", width: 90, secondary: true) { $0.ready ? "Ready" : "NotReady" },
        ]
        if hasUsage {
            columns += [
                TableColumn("CPU", width: 170, compare: { ObsFormat.fraction($0.cpu, of: $0.cpuCapacity) < ObsFormat.fraction($1.cpu, of: $1.cpuCapacity) }) { .meter(ObsFormat.fraction($0.cpu, of: $0.cpuCapacity), ObsFormat.percent(ObsFormat.fraction($0.cpu, of: $0.cpuCapacity))) },
                TableColumn("CPU used", width: 110, compare: { $0.cpu < $1.cpu }) { .number("\(Quantity.formatCores($0.cpu)) / \(Quantity.formatCores($0.cpuCapacity))") },
                TableColumn("Memory", width: 170, compare: { ObsFormat.fraction($0.memory, of: $0.memoryCapacity) < ObsFormat.fraction($1.memory, of: $1.memoryCapacity) }) { .meter(ObsFormat.fraction($0.memory, of: $0.memoryCapacity), ObsFormat.percent(ObsFormat.fraction($0.memory, of: $0.memoryCapacity))) },
                TableColumn("Memory used", width: 130, compare: { $0.memory < $1.memory }) { .number("\(Quantity.formatBytes($0.memory)) / \(Quantity.formatBytes($0.memoryCapacity))") },
            ]
        } else {
            columns += [
                .number("CPU allocatable", width: 120, format: { Quantity.formatCores($0) }) { $0.cpuCapacity },
                .number("Memory allocatable", width: 140, format: { Quantity.formatBytes($0) }) { $0.memoryCapacity },
            ]
        }
        columns.append(TableColumn("GPUs", width: 70, compare: { $0.gpus < $1.gpus }) { $0.gpus > 0 ? .number("\($0.gpus)") : .secondary("-") })
        return Panel("Nodes", symbol: "server.rack", padding: 0) {
            Button("Capacity") { state.navigation = .capacity }.buttonStyle(.link).font(.hxCaption)
        } content: {
            if nodes.isEmpty {
                Text("Waiting for the first sample…").font(.hxBody).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 90)
            } else {
                DataTable(
                    rows: nodes,
                    columns: columns,
                    selection: $nodeSelection,
                    autosaveName: hasUsage ? "monitoring.nodes" : "monitoring.nodes.bare",
                    allowsMultipleSelection: false,
                    onOpen: { node in ObsNavigation.revealNode(name: node.name, session: session, state: state) },
                    menu: { targets in
                        guard let node = targets.first else { return [] }
                        return [
                            .item("Show in Nodes", symbol: "server.rack") { ObsNavigation.revealNode(name: node.name, session: session, state: state) },
                            .item("Copy Name", symbol: "doc.on.doc") { state.copy(node.name) },
                        ]
                    }
                )
                .frame(height: CGFloat(min(nodes.count, 12)) * Metrics.rowHeight + 36)
            }
        }
    }
}
