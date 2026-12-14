import HexoKit
import SwiftUI

/// Runs the cluster doctor off the main actor, at most once every few seconds while data changes.
@Observable
private final class InsightsModel {
    static let kinds: [ResourceKind] = [
        .pod, .node, .deployment, .statefulSet, .daemonSet, .service, .persistentVolumeClaim, .horizontalPodAutoscaler, .podDisruptionBudget, .ingress,
    ]
    static let minimumGap: TimeInterval = 4

    let session: ClusterSession
    let feeds: [ResourceFeed]
    var search = "" { didSet { if search != oldValue { applyFilter() } } }
    var severity: InsightSeverity? { didSet { if severity != oldValue { applyFilter() } } }
    private(set) var report = InsightReport()
    private(set) var rows: [InsightFinding] = []
    private(set) var revision = 0
    private(set) var hasRun = false
    private(set) var lastRun: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var dirty = false

    init(session: ClusterSession) {
        self.session = session
        feeds = Self.kinds.map { session.clusterFeed($0) }
    }

    var versions: [Int] { feeds.map(\.version) }

    func setNeedsRun(immediately: Bool = false) {
        if task != nil {
            dirty = true
            return
        }
        // A report with skipped checks is still filling in, so follow up sooner.
        let gap = report.skipped.isEmpty ? Self.minimumGap : 1
        let wait = immediately ? 0 : max(0, gap - Date().timeIntervalSince(lastRun ?? .distantPast))
        task = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, let self else { return }
            await self.run()
            guard !Task.isCancelled else { return }
            self.task = nil
            if self.dirty {
                self.dirty = false
                self.setNeedsRun()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        dirty = false
    }

    private func run() async {
        // Pods and nodes carry most checks; wait for both so the first report is not half empty.
        guard feeds[0].isLoaded, feeds[1].isLoaded else { return }
        var input = InsightInput()
        for feed in feeds where feed.isLoaded {
            input.loaded.insert(feed.kind.plural)
            let items = Array(feed.snapshot.values)
            switch feed.kind.plural {
            case "pods": input.pods = items
            case "nodes": input.nodes = items
            case "deployments": input.deployments = items
            case "statefulsets": input.statefulSets = items
            case "daemonsets": input.daemonSets = items
            case "services": input.services = items
            case "persistentvolumeclaims": input.claims = items
            case "horizontalpodautoscalers": input.autoscalers = items
            case "poddisruptionbudgets": input.budgets = items
            case "ingresses": input.ingresses = items
            default: break
            }
        }
        let snapshot = input
        let result = await Task.detached(priority: .utility) { InsightEngine.analyze(snapshot) }.value
        guard !Task.isCancelled else { return }
        report = result
        hasRun = true
        lastRun = Date()
        applyFilter()
    }

    func applyFilter() {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        let scope = session.namespace
        let severity = severity
        if needle.isEmpty, scope == nil, severity == nil {
            rows = report.findings
        } else {
            rows = report.findings.filter { finding in
                if let severity, finding.severity != severity { return false }
                if let scope, let namespace = finding.namespace, namespace != scope { return false }
                if needle.isEmpty { return true }
                return finding.objectName.lowercased().contains(needle)
                    || finding.check.title.lowercased().contains(needle)
                    || finding.detail.lowercased().contains(needle)
                    || finding.objectKind.lowercased().contains(needle)
                    || (finding.namespace?.lowercased().contains(needle) ?? false)
            }
        }
        revision &+= 1
    }
}

struct InsightsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let session: ClusterSession
    @ViewState private var model: InsightsModel
    @ViewState private var selection: Set<String> = []
    @AppStorage("insights.paneWidth") private var paneWidth = 400.0

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init(session: ClusterSession) {
        self.session = session
        _model = ViewState(initialValue: InsightsModel(session: session))
    }

    private var selected: InsightFinding? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return model.rows.first { $0.id == id }
    }

    var body: some View {
        @Bindable var model = model
        let report = model.report
        let selected = selected
        Page("Insights", subtitle: subtitle(report), symbol: "stethoscope") {
            Picker("Severity", selection: $model.severity) {
                Text("All severities").tag(InsightSeverity?.none)
                Divider()
                ForEach(InsightSeverity.allCases, id: \.self) { severity in
                    Text(severity.title).tag(InsightSeverity?.some(severity))
                }
            }
            .labelsHidden()
            .frame(width: 130)
            SearchField(prompt: "Filter findings", text: $model.search, width: 190)
            IconButton("arrow.clockwise", help: "Run the checks again now") { model.setNeedsRun(immediately: true) }
        } content: {
            if !model.hasRun {
                if case .failed(let message) = model.feeds[0].phase {
                    EmptyState(symbol: "exclamationmark.triangle", title: "Could not list pods", message: message) {
                        Button("Retry") { model.feeds[0].refresh() }
                    }
                } else {
                    LoadingView(text: "Running checks…")
                }
            } else {
                VStack(spacing: 0) {
                    tiles(report)
                        .padding(Metrics.pagePadding)
                    Hairline()
                    ResizableSplit(sideWidth: $paneWidth, showSide: selected != nil, minSide: 320) {
                        table(report)
                            .background(theme.surface)
                    } side: {
                        if let selected {
                            InsightDetailPane(finding: selected, session: session)
                                .id(selected.id)
                        }
                    }
                }
            }
        }
        .keepsLive(model.feeds)
        .onAppear { model.setNeedsRun(immediately: true) }
        .onDisappear { model.stop() }
        .onChange(of: model.versions) { model.setNeedsRun() }
        .onChange(of: session.namespace) { model.applyFilter() }
        #if DEBUG
        .onChange(of: model.revision) {
            // Snapshot runs can open the side pane: HEXONETES_SNAPSHOT_SELECT=<object name substring>.
            guard selection.isEmpty, let match = ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_SELECT"] else { return }
            if let row = model.rows.first(where: { $0.objectName.contains(match) || $0.check.title.contains(match) }) { selection = [row.id] }
        }
        #endif
    }

    private func subtitle(_ report: InsightReport) -> String {
        guard model.hasRun else { return "Cluster doctor · \(session.profile.displayName)" }
        let scope = session.namespace.map { "namespace \($0) and cluster-wide objects" } ?? "all namespaces"
        let time = model.lastRun.map { " · checked \(Self.clock.string(from: $0))" } ?? ""
        return "\(report.checksRun) checks over \(report.objects) objects · \(scope)\(time)"
    }

    private func tiles(_ report: InsightReport) -> some View {
        let failed = report.checksRun - report.checksPassed
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Metrics.gap)], spacing: Metrics.gap) {
            StatTile(title: "Critical", value: "\(report.critical)", detail: report.critical == 0 ? "Nothing is down" : "Fix these first", symbol: "xmark.octagon", tone: report.critical == 0 ? .ok : .error)
            StatTile(title: "Warnings", value: "\(report.warning)", detail: report.warning == 0 ? "No risks found" : "Likely to cause trouble", symbol: "exclamationmark.triangle", tone: report.warning == 0 ? .ok : .warning)
            StatTile(title: "Info", value: "\(report.info)", detail: "Hardening and hygiene", symbol: "info.circle", tone: report.info == 0 ? .ok : .info)
            StatTile(title: "Checks passed", value: "\(report.checksPassed)/\(report.checksRun)", detail: failed == 0 ? "Every check is clean" : "\(failed) with findings\(report.skipped.isEmpty ? "" : " · \(report.skipped.count) skipped")", symbol: "checkmark.seal", tone: failed == 0 ? .ok : .neutral)
                .help(report.skipped.isEmpty ? "Every check ran" : "Skipped until their data loads: \(report.skipped.joined(separator: ", "))")
            StatTile(title: "Health score", value: "\(Self.score(report))", detail: "100 minus weighted findings", symbol: "heart.text.square", tone: Self.score(report) >= 80 ? .ok : (Self.score(report) >= 50 ? .warning : .error))
        }
    }

    /// A rough single number: critical findings weigh most, and each severity is capped so one noisy check cannot zero the score.
    private static func score(_ report: InsightReport) -> Int {
        let penalty = min(50, report.critical * 5) + min(30, report.warning) + min(10, report.info / 10)
        return max(0, 100 - penalty)
    }

    @ViewBuilder
    private func table(_ report: InsightReport) -> some View {
        if report.findings.isEmpty {
            EmptyState(symbol: "checkmark.seal", title: "No findings", message: "All \(report.checksRun) checks passed. The checks run again as the cluster changes.")
        } else if model.rows.isEmpty {
            EmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No matches", message: "No finding matches the current filter\(session.namespace.map { " in namespace \($0)" } ?? "").") {
                Button("Clear Filter") {
                    model.search = ""
                    model.severity = nil
                }
            }
        } else {
            DataTable(
                rows: model.rows,
                revision: model.revision,
                columns: columns,
                selection: $selection,
                autosaveName: "insights",
                allowsMultipleSelection: true,
                onOpen: { reveal($0) },
                menu: { targets in menu(targets) }
            )
        }
    }

    private var columns: [TableColumn<InsightFinding>] {
        [
            TableColumn("Severity", width: 96, compare: { $0.severity.rawValue < $1.severity.rawValue }) { .status($0.severity.title, $0.severity.tone) },
            .text("Check", width: 220) { $0.check.title },
            TableColumn("Object", width: 250, minWidth: 100, compare: { $0.objectName.localizedStandardCompare($1.objectName) == .orderedAscending }) { .symbol($0.kind.symbol, $0.objectName, nil) },
            .text("Kind", width: 110, secondary: true) { $0.objectKind },
            .text("Namespace", width: 120, secondary: true) { $0.namespace ?? "-" },
            .text("Detail", width: 520) { $0.detail },
        ]
    }

    private func reveal(_ finding: InsightFinding) {
        ObsNavigation.reveal(finding.kind, objectID: finding.objectID, namespace: finding.namespace, session: session, state: state)
    }

    private func menu(_ targets: [InsightFinding]) -> [MenuEntry] {
        guard let finding = targets.first else { return [] }
        if targets.count > 1 {
            return [.item("Copy \(targets.count) Findings", symbol: "doc.on.doc") {
                state.copy(targets.map { "\($0.severity.title)\t\($0.check.title)\t\($0.objectKind)/\($0.objectName)\t\($0.namespace ?? "")\t\($0.detail)" }.joined(separator: "\n"))
            }]
        }
        return [
            .item("Show in \(finding.kind.pluralTitle)", symbol: finding.kind.symbol) { reveal(finding) },
            .item("Only “\(finding.check.title)”", symbol: "line.3.horizontal.decrease") { model.search = finding.check.title },
            .divider,
            .item("Copy Object Name", symbol: "doc.on.doc") { state.copy(finding.objectName) },
            .item("Copy Finding") { state.copy("\(finding.check.title): \(finding.objectKind)/\(finding.objectName)\(finding.namespace.map { " in \($0)" } ?? "")\n\(finding.detail)") },
        ]
    }
}

/// Explains one finding: what was seen, why it matters and how to fix it.
private struct InsightDetailPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    let finding: InsightFinding
    let session: ClusterSession

    private var command: String? {
        guard let template = finding.check.command else { return nil }
        var text = template
            .replacingOccurrences(of: "{name}", with: finding.objectName)
            .replacingOccurrences(of: "{kind}", with: finding.objectKind.lowercased())
        if let namespace = finding.namespace, !namespace.isEmpty {
            text = text.replacingOccurrences(of: "{ns}", with: namespace)
        } else {
            text = text.replacingOccurrences(of: "-n {ns} ", with: "")
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    StatusBadge(text: finding.severity.title, tone: finding.severity.tone)
                    Text(finding.check.title).font(.hxTitle).fixedSize(horizontal: false, vertical: true)
                }
                KeyValueList(pairs: [
                    ("Object", "\(finding.objectKind)/\(finding.objectName)"),
                    ("Namespace", finding.namespace ?? "cluster-scoped"),
                    ("Found", finding.detail),
                ])
                section("Why it matters", finding.check.why)
                section("How to fix it", finding.check.fix)
                if let command {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("Start here")
                        HStack(alignment: .top, spacing: 6) {
                            Text(command)
                                .font(.hxMonoSmall)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            CopyButton(text: command, help: "Copy command")
                        }
                        .card(padding: 10)
                    }
                }
                HStack(spacing: 8) {
                    Button("Show in \(finding.kind.pluralTitle)") {
                        ObsNavigation.reveal(finding.kind, objectID: finding.objectID, namespace: finding.namespace, session: session, state: state)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Copy Finding") {
                        state.copy("\(finding.check.title): \(finding.objectKind)/\(finding.objectName)\(finding.namespace.map { " in \($0)" } ?? "")\n\(finding.detail)")
                    }
                }
                .controlSize(.small)
            }
            .padding(Metrics.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.canvas)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)
            Text(text).font(.hxBody).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
