import Foundation
import HexoKit
import Observation

/// Polls one VM over SSH while connected. Each poll publishes a single frame, so views update once per sample.
@Observable
final class VMMonitor {
    enum Status: Equatable {
        case disconnected, connecting, connected, failed(String)
    }

    struct Point: Identifiable {
        let date: Date
        let cpu: Double
        let memory: Double
        let load: Double
        let rxRate: Double
        let txRate: Double

        var id: Date { date }
    }

    /// Everything one poll produces. Replaced as a whole.
    struct Frame {
        var snapshot: VMSnapshot?
        var history: [Point] = []
        var connectedAt: Date?
        /// Counts successful polls. Tables use it to skip reloads between samples.
        var revision = 0
    }

    static let historyLimit = 240

    let host: SSHHost
    /// Changes only when the connection state changes, so lists can watch it without redrawing every poll.
    private(set) var status: Status = .disconnected
    private(set) var frame = Frame()
    @ObservationIgnored let interval: TimeInterval = 5
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var polling = false

    init(host: SSHHost) {
        self.host = host
    }

    var isConnected: Bool { status == .connected }
    var isActive: Bool { status != .disconnected }
    var snapshot: VMSnapshot? { frame.snapshot }
    var history: [Point] { frame.history }
    var connectedAt: Date? { frame.connectedAt }

    var tone: StatusTone {
        switch status {
        case .connected: .ok
        case .connecting: .warning
        case .failed: .error
        case .disconnected: .neutral
        }
    }

    var statusText: String {
        switch status {
        case .connected: "Live"
        case .connecting: "Connecting"
        case .failed: "Unreachable"
        case .disconnected: "Disconnected"
        }
    }

    func connect() {
        guard task == nil else { return }
        generation += 1
        let generation = generation
        let delay = UInt64(interval * 1_000_000_000)
        status = .connecting
        frame = Frame()
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll(generation: generation)
                try? await Task.sleep(nanoseconds: delay)
            }
        }
    }

    func disconnect() {
        task?.cancel()
        task = nil
        generation += 1
        polling = false
        if status != .disconnected { status = .disconnected }
        frame.connectedAt = nil
    }

    /// Samples now instead of waiting for the next tick.
    func refresh() {
        guard task != nil else { return }
        let generation = generation
        Task { await poll(generation: generation) }
    }

    private func poll(generation: Int) async {
        guard !polling else { return }
        polling = true
        let client = SSHClient(host: host)
        let outcome: VMSnapshot?
        var failure = ""
        do {
            // The SSH round trip and parsing run off the main actor.
            outcome = try await client.snapshot()
        } catch {
            outcome = nil
            failure = error.localizedDescription
        }
        guard generation == self.generation, task != nil else { return }
        polling = false
        if let next = outcome {
            var updated = frame
            var rxRate = 0.0
            var txRate = 0.0
            if let previous = updated.snapshot {
                let elapsed = max(0.5, next.date.timeIntervalSince(previous.date))
                rxRate = max(0, (next.networkRx - previous.networkRx) / elapsed)
                txRate = max(0, (next.networkTx - previous.networkTx) / elapsed)
            }
            updated.snapshot = next
            if status != .connected { updated.connectedAt = Date() }
            updated.history.append(Point(date: next.date, cpu: next.cpuPercent, memory: next.memoryFraction * 100, load: next.load.first ?? 0, rxRate: rxRate, txRate: txRate))
            if updated.history.count > Self.historyLimit { updated.history.removeFirst(updated.history.count - Self.historyLimit) }
            updated.revision += 1
            // One batched publish per poll.
            frame = updated
            if status != .connected { status = .connected }
        } else {
            let next = Status.failed(failure)
            if status != next { status = next }
        }
    }
}

#if DEBUG
extension VMMonitor {
    /// A monitor filled with synthetic samples, for visual checks without touching a real host.
    static func demo(host: SSHHost, seed: Double = 0) -> VMMonitor {
        let monitor = VMMonitor(host: host)
        let output = """
        HXN_OS=Ubuntu 24.04.1 LTS
        HXN_KERNEL=6.8.0-49-generic
        HXN_ARCH=x86_64
        HXN_CPUS=16
        HXN_LOAD=\(1.42 + seed) 1.10 0.87
        HXN_UPTIME=1893044
        HXN_STATA=cpu 100 0 100 800 0 0 0
        HXN_STATB=cpu \(140 + Int(seed * 40)) 0 130 \(1530 - Int(seed * 40)) 0 0 0
        HXN_MEM_MemTotal:=65842340
        HXN_MEM_MemAvailable:=\(41230112 - Int(seed * 9_000_000))
        HXN_MEM_SwapTotal:=8388604
        HXN_MEM_SwapFree:=7340032
        HXN_MEM_Cached:=12040112
        HXN_MEM_Buffers:=804112
        HXN_DISK=479151816 \(201144120 + Int(seed * 90_000_000))
        HXN_FS=/dev/nvme0n1p2|/|479151816|201144120
        HXN_FS=/dev/nvme0n1p1|/boot/efi|1098632|6220
        HXN_FS=/dev/sda1|/data|1921724608|1633465916
        HXN_FS=/dev/sdb1|/var/lib/docker|960302096|412200112
        HXN_NET=8812345678 4412345678
        HXN_PROCS=412
        HXN_USERS=2
        HXN_FAILED=\(seed > 0 ? 0 : 1)
        HXN_GPU=0, NVIDIA RTX A6000, 87, 39120, 49140, 71
        HXN_GPU=1, NVIDIA RTX A6000, 12, 2110, 49140, 44
        HXN_CONTAINERS=4
        HXN_DOCKER=triton|Up 3 days|nvcr.io/nvidia/tritonserver:24.08-py3
        HXN_DOCKER=prometheus|Up 3 weeks|prom/prometheus:v2.54.1
        HXN_DOCKER=node-exporter|Up 3 weeks|prom/node-exporter:v1.8.2
        HXN_DOCKER=minio|Restarting (1) 4 seconds ago|minio/minio:RELEASE.2024-09-13
        HXN_PROC=2211|python3|312.0|18.4
        HXN_PROC=1840|tritonserver|96.1|9.2
        HXN_PROC=911|dockerd|6.3|0.6
        HXN_PROC=1202|prometheus|3.1|1.9
        HXN_PROC=4410|node_exporter|1.2|0.1
        HXN_PROC=1|systemd|0.3|0.0
        HXN_PROC=780|containerd|0.2|0.3
        HXN_PROC=655|sshd|0.1|0.0
        HXN_PMEM=2211|python3|312.0|18.4
        HXN_PMEM=1840|tritonserver|96.1|9.2
        HXN_PMEM=1202|prometheus|3.1|1.9
        HXN_PMEM=1330|minio|0.0|1.2
        HXN_PMEM=911|dockerd|6.3|0.6
        HXN_PMEM=780|containerd|0.2|0.3
        HXN_PMEM=4410|node_exporter|1.2|0.1
        HXN_PMEM=1|systemd|0.3|0.0
        """
        let snapshot = SSHClient.parse(output)
        var frame = Frame()
        frame.snapshot = snapshot
        let now = Date()
        frame.history = (0..<80).map { index in
            let phase = Double(index) / 6 + seed * 3
            return Point(
                date: now.addingTimeInterval(Double(index - 79) * 5),
                cpu: 38 + 22 * sin(phase) + 9 * sin(phase * 2.7),
                memory: snapshot.memoryFraction * 100 + 3 * sin(phase / 2),
                load: 1.4 + 0.6 * sin(phase / 1.5),
                rxRate: 2_400_000 + 1_800_000 * sin(phase / 2) + 400_000 * cos(phase * 3),
                txRate: 900_000 + 500_000 * cos(phase / 1.7)
            )
        }
        frame.connectedAt = now.addingTimeInterval(-400)
        frame.revision = 1
        monitor.frame = frame
        monitor.status = .connected
        return monitor
    }
}
#endif
