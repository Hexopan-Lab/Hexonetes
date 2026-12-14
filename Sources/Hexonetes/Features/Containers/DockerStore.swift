import Foundation
import HexoKit
import SwiftUI

struct DKDiskRow: Identifiable {
    /// The prune target of the Docker API.
    let id: String
    let title: String
    let count: Int
    let size: Double
    let reclaimable: Double
}

struct DKDiskUsage {
    let rows: [DKDiskRow]

    var total: Double { rows.reduce(0) { $0 + $1.size } }
    var reclaimable: Double { rows.reduce(0) { $0 + $1.reclaimable } }

    init(_ json: JSONValue) {
        let images = json["Images"]?.array ?? []
        let imageTotal = json["LayersSize"]?.double ?? images.reduce(0) { $0 + ($1["Size"]?.double ?? 0) }
        let imageFree = images.filter { ($0["Containers"]?.int ?? 0) <= 0 }.reduce(0.0) { sum, image in
            sum + max(0, (image["Size"]?.double ?? 0) - max(0, image["SharedSize"]?.double ?? 0))
        }
        let containers = json["Containers"]?.array ?? []
        let containerTotal = containers.reduce(0.0) { $0 + ($1["SizeRw"]?.double ?? 0) }
        let containerFree = containers.filter { $0["State"]?.string != "running" }.reduce(0.0) { $0 + ($1["SizeRw"]?.double ?? 0) }
        let volumes = json["Volumes"]?.array ?? []
        let volumeTotal = volumes.reduce(0.0) { $0 + max(0, $1.path("UsageData", "Size")?.double ?? 0) }
        let volumeFree = volumes.filter { ($0.path("UsageData", "RefCount")?.int ?? 0) <= 0 }.reduce(0.0) { $0 + max(0, $1.path("UsageData", "Size")?.double ?? 0) }
        let cache = json["BuildCache"]?.array ?? []
        let cacheTotal = cache.filter { $0["Shared"]?.bool != true }.reduce(0.0) { $0 + ($1["Size"]?.double ?? 0) }
        let cacheFree = cache.filter { $0["InUse"]?.bool != true && $0["Shared"]?.bool != true }.reduce(0.0) { $0 + ($1["Size"]?.double ?? 0) }
        rows = [
            DKDiskRow(id: "images", title: "Images", count: images.count, size: imageTotal, reclaimable: min(imageTotal, imageFree)),
            DKDiskRow(id: "containers", title: "Containers", count: containers.count, size: containerTotal, reclaimable: containerFree),
            DKDiskRow(id: "volumes", title: "Volumes", count: volumes.count, size: volumeTotal, reclaimable: volumeFree),
            DKDiskRow(id: "build", title: "Build cache", count: cache.count, size: cacheTotal, reclaimable: cacheFree),
        ]
    }
}

/// Connection and data for one Docker engine. Lists refresh when the engine reports a change, at most every two seconds.
@Observable
final class DKStore {
    enum Phase: Equatable {
        case idle, connecting(String), connected, failed(String)
    }

    private(set) var endpoints: [DockerEndpoint] = []
    private(set) var endpoint: DockerEndpoint?
    private(set) var client: DockerClient?
    private(set) var phase: Phase = .idle
    private(set) var versionText = ""
    private(set) var info: JSONValue = .null
    private(set) var containers: [DockerContainer] = []
    private(set) var images: [DockerImage] = []
    private(set) var volumes: [DockerVolume] = []
    private(set) var networks: [DockerNetwork] = []
    private(set) var projects: [DockerComposeProject] = []
    /// Bumped whenever any list changes.
    private(set) var revision = 0
    private(set) var stats: [String: DockerStats] = [:]
    private(set) var statsRevision = 0
    private(set) var disk: DKDiskUsage?
    private(set) var diskLoading = false
    private(set) var remoteHost: SSHHost?
    var remoteSocket = "/var/run/docker.sock"

    @ObservationIgnored private var tunnel: SSHSocketTunnel?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var containersDirty = false
    @ObservationIgnored private var everythingDirty = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var projectsStale = false

    var isConnected: Bool { phase == .connected }
    var runningCount: Int { containers.reduce(0) { $0 + ($1.isRunning ? 1 : 0) } }

    func start() async {
        guard !started else { return }
        started = true
        endpoints = DockerEndpoint.available
        let stored = UserDefaults.standard.string(forKey: "dockerEndpoint")
        await connect(endpoints.first { $0.path == stored } ?? endpoints.first)
    }

    func shutdown() {
        stopLoops()
        generation += 1
        tunnel?.stop()
        tunnel = nil
        started = false
    }

    func rescan() async {
        endpoints = DockerEndpoint.available
        if remoteHost == nil, !isConnected { await connect(endpoints.first) }
    }

    func connectCustom(path: String) async {
        let resolved = (path.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard !resolved.isEmpty else { return }
        let custom = DockerEndpoint(name: "Custom", path: resolved)
        if !endpoints.contains(custom) { endpoints.append(custom) }
        await connect(custom)
    }

    func connectRemote(_ host: SSHHost?) async {
        stopLoops()
        tunnel?.stop()
        tunnel = nil
        remoteHost = host
        guard let host else {
            endpoints = DockerEndpoint.available
            await connect(endpoints.first)
            return
        }
        generation += 1
        let token = generation
        clearData()
        client = nil
        endpoint = nil
        phase = .connecting("\(host.name) over SSH")
        let next = SSHSocketTunnel(host: host, remoteSocket: remoteSocket)
        do {
            try await next.start()
            guard token == generation else {
                next.stop()
                return
            }
            tunnel = next
            await connect(DockerEndpoint(name: "\(host.name) (SSH)", path: next.localSocket), remember: false)
        } catch {
            guard token == generation else { return }
            phase = .failed("\(error.localizedDescription)\nCheck that Docker runs on \(host.name), that your SSH user can read \(remoteSocket) (docker group or root), and that sshd allows stream-local forwarding.")
        }
    }

    func connect(_ endpoint: DockerEndpoint?, remember: Bool = true) async {
        stopLoops()
        generation += 1
        let token = generation
        self.endpoint = endpoint
        client = nil
        clearData()
        guard let endpoint else {
            phase = .idle
            return
        }
        if remember { UserDefaults.standard.set(endpoint.path, forKey: "dockerEndpoint") }
        phase = .connecting(endpoint.name)
        let client = DockerClient(endpoint: endpoint)
        let reachable = await client.ping()
        guard token == generation else { return }
        guard reachable else {
            phase = .failed("Cannot reach the Docker daemon at \(endpoint.path). Check that \(endpoint.name) is running, then retry.")
            return
        }
        self.client = client
        async let versionCall = try? client.version()
        async let infoCall = try? client.info()
        let versionInfo = await versionCall
        let engineInfo = await infoCall
        guard token == generation else { return }
        if let versionInfo {
            versionText = "\(versionInfo["Version"]?.string ?? "") · API \(versionInfo["ApiVersion"]?.string ?? "") · \(versionInfo["Os"]?.string ?? "")/\(versionInfo["Arch"]?.string ?? "")"
        }
        info = engineInfo ?? .null
        await refresh()
        guard token == generation else { return }
        phase = .connected
        startLoops(client: client, endpointName: endpoint.name)
        Task { await loadDiskUsage() }
    }

    private func clearData() {
        containers = []
        images = []
        volumes = []
        networks = []
        projects = []
        stats = [:]
        disk = nil
        info = .null
        versionText = ""
        revision &+= 1
        statsRevision &+= 1
    }

    private func stopLoops() {
        refreshTask?.cancel()
        eventsTask?.cancel()
        refreshTask = nil
        eventsTask = nil
    }

    private func startLoops(client: DockerClient, endpointName: String) {
        refreshTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled else { return }
                tick += 1
                if self.everythingDirty {
                    self.everythingDirty = false
                    self.containersDirty = false
                    await self.refresh()
                } else if self.containersDirty || tick % 8 == 0 {
                    self.containersDirty = false
                    await self.refreshContainers()
                }
            }
        }
        eventsTask = Task { [weak self] in
            do {
                for try await line in client.events() {
                    guard let self else { return }
                    let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                    guard parts.count >= 2 else { continue }
                    let action = parts[1]
                    if action.hasPrefix("exec_") || action == "top" { continue }
                    if parts[0] == "container" {
                        self.containersDirty = true
                        if action == "die" || action == "oom" {
                            NotificationManager.shared.post(title: "Docker: \(line)", body: endpointName, category: .container)
                        }
                    } else {
                        self.everythingDirty = true
                    }
                }
            } catch {}
        }
    }

    func refresh() async {
        guard let client else { return }
        async let containerCall = try? client.containers()
        async let imageCall = try? client.images()
        async let volumeCall = try? client.volumes()
        async let networkCall = try? client.networks()
        let nextContainers = await containerCall
        let nextImages = await imageCall
        let nextVolumes = (await volumeCall).map { $0.sorted { $0.name < $1.name } }
        let nextNetworks = (await networkCall).map { $0.sorted { $0.name < $1.name } }
        guard client === self.client else { return }
        var changed = false
        if let nextContainers, nextContainers != containers {
            setContainers(nextContainers)
            changed = true
        }
        if let nextImages, nextImages != images {
            images = nextImages
            changed = true
        }
        if let nextVolumes, nextVolumes != volumes {
            volumes = nextVolumes
            changed = true
        }
        if let nextNetworks, nextNetworks != networks {
            networks = nextNetworks
            changed = true
        }
        if changed { revision &+= 1 }
        await refreshProjects(client)
    }

    func refreshContainers() async {
        guard let client, let list = try? await client.containers() else { return }
        guard client === self.client, list != containers else { return }
        setContainers(list)
        revision &+= 1
        await refreshProjects(client)
    }

    private func setContainers(_ list: [DockerContainer]) {
        containers = list
        projectsStale = true
    }

    /// Compose projects are grouped by the engine client, so they are fetched again only after the container list changed.
    private func refreshProjects(_ client: DockerClient) async {
        guard projectsStale else { return }
        projectsStale = false
        guard let next = try? await client.composeProjects(), client === self.client else { return }
        if next != projects {
            projects = next
            revision &+= 1
        }
    }

    /// One stats sample for every running container. Callers pace this; it is never run from the store itself.
    func sampleStats() async {
        guard let client, let list = try? await client.allStats() else { return }
        guard client === self.client else { return }
        stats = Dictionary(list.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first })
        statsRevision &+= 1
    }

    func loadDiskUsage() async {
        guard let client, !diskLoading else { return }
        diskLoading = true
        let json = try? await client.diskUsage()
        diskLoading = false
        guard client === self.client, let json else { return }
        disk = DKDiskUsage(json)
    }
}

/// What the Docker page is showing, so sections can send the user to each other.
@Observable
final class DKNavigation {
    enum Tab: String, Hashable {
        case containers, compose, images, volumes, networks, system
    }

    var tab: Tab = .containers
    var containerSelection: Set<String> = []
    var containerTab: CTSideTab = .overview

    func open(_ container: DockerContainer, _ tab: CTSideTab) {
        containerSelection = [container.id]
        containerTab = tab
        self.tab = .containers
    }
}

enum DKText {
    static func done(_ verb: String) -> String {
        switch verb {
        case "start": "Started"
        case "stop": "Stopped"
        case "restart": "Restarted"
        case "pause": "Paused"
        case "unpause": "Resumed"
        case "kill": "Killed"
        default: verb.capitalized
        }
    }

    static func percent(_ value: Double) -> String { String(format: "%.1f%%", value) }

    static func rate(_ bytesPerSecond: Double) -> String { "\(Quantity.formatBytes(max(0, bytesPerSecond)))/s" }
}
