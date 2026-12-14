import Foundation

/// A value computed off the main actor from a snapshot, at a bounded rate.
///
/// Call update whenever inputs change. Only the latest request runs; bursts collapse into one
/// computation per minInterval, so a busy cluster cannot make a page recompute faster than it can draw.
@Observable
final class Derived<Value: Sendable> {
    private(set) var value: Value
    /// Bumped whenever value is replaced.
    private(set) var revision = 0
    @ObservationIgnored private var pending: (@Sendable () -> Value)?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var lastFinished = Date.distantPast

    init(_ initial: Value) {
        value = initial
    }

    func update(minInterval: TimeInterval = 0.5, _ compute: @escaping @Sendable () -> Value) {
        pending = compute
        guard !running else { return }
        running = true
        Task { [weak self] in
            while let self, let work = self.pending {
                self.pending = nil
                let wait = minInterval - Date().timeIntervalSince(self.lastFinished)
                if wait > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    // Something newer may have arrived while waiting; prefer it.
                    if let newer = self.pending {
                        self.pending = nil
                        await self.run(newer)
                        continue
                    }
                }
                await self.run(work)
            }
            self?.running = false
        }
    }

    private func run(_ work: @escaping @Sendable () -> Value) async {
        let result = await Task.detached(priority: .userInitiated) { work() }.value
        value = result
        revision &+= 1
        lastFinished = Date()
    }
}
