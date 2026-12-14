import AppKit
import HexoKit
import SwiftUI

enum CodeLanguage {
    case yaml, plain
}

/// A monospaced editor with YAML-style highlighting. Highlighting is debounced so typing never waits on it.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true
    var language: CodeLanguage = .yaml
    var fontSize: CGFloat = 12
    @Environment(\.theme) private var theme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let textView = scrollView.documentView as! NSTextView
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.backgroundColor = Palette.codeNS
        textView.insertionPointColor = theme.accentNS
        textView.string = text
        textView.isEditable = editable
        context.coordinator.highlight(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: NSViewRepresentableContext<Self>) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let accentChanged = context.coordinator.parent.theme != theme
        context.coordinator.parent = self
        textView.isEditable = editable
        if textView.string != text {
            let cursor = textView.selectedRange().location
            textView.string = text
            context.coordinator.highlight(textView)
            textView.setSelectedRange(NSRange(location: min(cursor, (text as NSString).length), length: 0))
        } else if accentChanged {
            textView.insertionPointColor = theme.accentNS
            context.coordinator.highlight(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        private var pending: DispatchWorkItem?
        private let keyPattern = try! NSRegularExpression(pattern: #"^(\s*-?\s*)([A-Za-z0-9_.\-/"']+)(:)(?=\s|$)"#, options: [.anchorsMatchLines])
        private let commentPattern = try! NSRegularExpression(pattern: #"(^|\s)#.*$"#, options: [.anchorsMatchLines])
        private let stringPattern = try! NSRegularExpression(pattern: #"("[^"\n]*"|'[^'\n]*')"#)
        private let numberPattern = try! NSRegularExpression(pattern: #"(?<=:\s)(-?\d+(\.\d+)?|true|false|null)\s*$"#, options: [.anchorsMatchLines])
        private let placeholderPattern = try! NSRegularExpression(pattern: #"\{\{[^}]+\}\}"#)
        private let separatorPattern = try! NSRegularExpression(pattern: #"^---\s*$"#, options: [.anchorsMatchLines])

        init(_ parent: CodeEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                MainActor.assumeIsolated {
                    if let self, let textView { self.highlight(textView) }
                }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertTab(_:)) {
                textView.insertText("  ", replacementRange: textView.selectedRange())
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                let text = textView.string as NSString
                let lineRange = text.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
                let line = text.substring(with: lineRange)
                var indent = String(line.prefix { $0 == " " })
                if line.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(":") { indent += "  " }
                textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
                return true
            }
            return false
        }

        func highlight(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let text = storage.string
            let full = NSRange(location: 0, length: (text as NSString).length)
            let font = NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: full)
            if parent.language == .yaml, full.length < 300_000 {
                for match in keyPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: parent.theme.accentNS, range: match.range(at: 2))
                }
                for match in stringPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: Palette.okNS, range: match.range)
                }
                for match in numberPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: Palette.warningNS, range: match.range(at: 1))
                }
                for match in placeholderPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: Palette.chartNS[3], range: match.range)
                }
                for match in separatorPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: match.range)
                }
                for match in commentPattern.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range)
                }
            }
            storage.endEditing()
        }
    }
}

struct LogLine {
    /// Where the line came from (a pod or container). Shown as a coloured prefix.
    var source: String?
    var sourceIndex = 0
    var text: String
}

/// A bounded line store for streaming output. Views observe a separate version counter, not this object.
final class LogBuffer {
    private(set) var lines: [LogLine] = []
    /// Lines discarded from the front since the last clear.
    private(set) var dropped = 0
    /// Changes whenever the buffer is cleared.
    private(set) var generation = 0
    let limit: Int

    init(limit: Int = 50_000) {
        self.limit = limit
    }

    var text: String { lines.map { ($0.source.map { "[\($0)] " } ?? "") + $0.text }.joined(separator: "\n") }

    func append(_ texts: [String]) {
        append(lines: texts.map { LogLine(text: $0) })
    }

    func append(lines newLines: [LogLine]) {
        lines.append(contentsOf: newLines)
        if lines.count > limit {
            let excess = lines.count - limit
            lines.removeFirst(excess)
            dropped += excess
        }
    }

    func clear() {
        lines.removeAll()
        dropped = 0
        generation += 1
    }
}

/// Read-only streaming text. Appends only what is new, so following a busy log stays cheap.
struct LogView: NSViewRepresentable {
    let buffer: LogBuffer
    /// Bump this whenever the buffer changes.
    let version: Int
    var filter = ""
    var follow = true
    var wrap = true

    private static let maxRendered = 20_000
    private static let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = Self.font
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.backgroundColor = Palette.codeNS
        textView.layoutManager?.allowsNonContiguousLayout = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: NSViewRepresentableContext<Self>) {
        guard let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage else { return }
        let state = context.coordinator
        if state.wrap != wrap || !state.configured {
            configureWrapping(textView, scrollView: scrollView)
            state.wrap = wrap
            state.configured = true
        }
        let total = buffer.dropped + buffer.lines.count
        let needsRebuild = state.generation != buffer.generation || state.filter != filter || state.renderedEnd > total || buffer.dropped - state.renderedStart > 5_000
        if needsRebuild {
            let source = buffer.lines.suffix(Self.maxRendered)
            state.renderedStart = total - source.count
            storage.setAttributedString(attributed(source))
            state.renderedEnd = total
            state.generation = buffer.generation
            state.filter = filter
        } else if total > state.renderedEnd {
            let offset = max(0, state.renderedEnd - buffer.dropped)
            storage.append(attributed(buffer.lines[offset...]))
            state.renderedEnd = total
        } else {
            return
        }
        if follow { textView.scrollToEndOfDocument(nil) }
    }

    private func configureWrapping(_ textView: NSTextView, scrollView: NSScrollView) {
        if wrap {
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: .greatestFiniteMagnitude)
            scrollView.hasHorizontalScroller = false
        } else {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            scrollView.hasHorizontalScroller = true
        }
    }

    private func attributed(_ lines: ArraySlice<LogLine>) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let needle = filter.lowercased()
        for line in lines {
            let clean = ANSI.strip(line.text)
            let lower = clean.lowercased()
            if !needle.isEmpty, !lower.contains(needle), !(line.source?.lowercased().contains(needle) ?? false) { continue }
            let color: NSColor
            if lower.contains("error") || lower.contains("fatal") || lower.contains("panic") || lower.contains("exception") || lower.hasPrefix("✖") {
                color = Palette.errorNS
            } else if lower.contains("warn") {
                color = Palette.warningNS
            } else if lower.contains("debug") || lower.contains("trace") {
                color = .secondaryLabelColor
            } else {
                color = .labelColor
            }
            if let source = line.source {
                result.append(NSAttributedString(string: source + " ", attributes: [.font: Self.font, .foregroundColor: Palette.chartNS[line.sourceIndex % Palette.chartNS.count]]))
            }
            result.append(NSAttributedString(string: clean + "\n", attributes: [.font: Self.font, .foregroundColor: color]))
        }
        return result
    }

    final class Coordinator {
        var renderedStart = 0
        var renderedEnd = 0
        var generation = -1
        var filter = ""
        var wrap = true
        var configured = false
    }
}

enum ANSI {
    private static let pattern = try! NSRegularExpression(pattern: #"\u{1B}(?:\[[0-?]*[ -/]*[@-~]|\][^\u{07}]*\u{07}|[()][0-9A-B]|[=>])"#)

    static func strip(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        return pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }
}

/// Runs one streaming command at a time and keeps its output for a ConsoleView.
@Observable
final class CommandRunner {
    enum Status: Equatable {
        case idle, running, succeeded, failed(String), cancelled
    }

    @ObservationIgnored let buffer = LogBuffer(limit: 100_000)
    private(set) var version = 0
    private(set) var status: Status = .idle
    private(set) var title = ""
    private(set) var startedAt: Date?
    private(set) var finishedAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Identifies the current run, so a superseded one cannot write into its successor.
    @ObservationIgnored private var generation = 0

    var isRunning: Bool { status == .running }

    func run(_ title: String, notify: Bool = true, stream: AsyncThrowingStream<String, Error>, onFinish: (() -> Void)? = nil) {
        task?.cancel()
        generation += 1
        let token = generation
        self.title = title
        buffer.clear()
        buffer.append(["$ \(title)", ""])
        version += 1
        status = .running
        let started = Date()
        startedAt = started
        finishedAt = nil
        task = Task {
            var pending: [String] = []
            var lastFlush = Date()
            var outcome: Status
            do {
                for try await line in stream {
                    guard token == generation else { return }
                    pending.append(line)
                    if pending.count > 400 || Date().timeIntervalSince(lastFlush) > 0.15 {
                        buffer.append(pending)
                        pending.removeAll(keepingCapacity: true)
                        version += 1
                        lastFlush = Date()
                    }
                }
                guard token == generation else { return }
                buffer.append(pending)
                outcome = Task.isCancelled ? .cancelled : .succeeded
            } catch {
                guard token == generation else { return }
                buffer.append(pending + ["", "✖ \(error.localizedDescription)"])
                outcome = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
            }
            if status == .cancelled { outcome = .cancelled }
            let finished = Date()
            status = outcome
            finishedAt = finished
            version += 1
            if notify, outcome != .cancelled {
                NotificationManager.shared.post(
                    title: outcome == .succeeded ? "✓ \(title)" : "✖ \(title)",
                    body: outcome == .succeeded ? "Finished in \(KubeDate.duration(finished.timeIntervalSince(started)))" : "Failed. Open Hexonetes for the full log.",
                    category: .operation
                )
            }
            onFinish?()
        }
    }

    func cancel() {
        task?.cancel()
        status = .cancelled
    }

    func clear() {
        buffer.clear()
        version += 1
        status = .idle
        title = ""
    }
}

/// Output of a CommandRunner with status, filter, stop, copy and clear.
struct ConsoleView: View {
    @Environment(\.theme) private var theme
    let runner: CommandRunner
    var placeholder = "Output appears here when you run a command."
    @ViewState private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                statusBadge
                Text(runner.title.isEmpty ? "Console" : runner.title)
                    .font(.hxMonoSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                SearchField(prompt: "Filter", text: $filter, width: 150)
                if runner.isRunning {
                    Button("Stop", role: .destructive) { runner.cancel() }.controlSize(.small)
                }
                CopyButton(text: runner.buffer.text, help: "Copy output")
                IconButton("trash", help: "Clear") { runner.clear() }.disabled(runner.isRunning)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            Hairline()
            if runner.status == .idle, runner.buffer.lines.isEmpty {
                Text(placeholder)
                    .font(.hxCaption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.code)
            } else {
                LogView(buffer: runner.buffer, version: runner.version, filter: filter, follow: true, wrap: true)
                    .background(theme.code)
            }
        }
        .card(padding: 0)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch runner.status {
        case .idle: StatusBadge(text: "Idle", tone: .neutral)
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Running").font(.system(size: 11.5, weight: .medium))
            }
        case .succeeded: StatusBadge(text: "Succeeded", tone: .ok)
        case .failed: StatusBadge(text: "Failed", tone: .error)
        case .cancelled: StatusBadge(text: "Cancelled", tone: .warning)
        }
    }
}
