#if DEBUG
import AppKit
import HexoKit
import SwiftUI

/// Renders pages to PNG files for visual checks.
///
///     HEXONETES_SNAPSHOT_DIR=/tmp/shots [HEXONETES_SNAPSHOT_ONLY=overview,pods] [HEXONETES_SNAPSHOT_APPEARANCE=dark,light]
///     [HEXONETES_SNAPSHOT_SELECT=1] [HEXONETES_SNAPSHOT_TAB=yaml] [HEXONETES_SNAPSHOT_NAMESPACE=default] [HEXONETES_SNAPSHOT_WAIT=3] .build/debug/Hexonetes
enum SnapshotDriver {
    private static var started = false

    static func runIfRequested(state: AppState) {
        let environment = ProcessInfo.processInfo.environment
        guard !started, let directory = environment["HEXONETES_SNAPSHOT_DIR"] else { return }
        started = true
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let all: [(String, NavigationItem)] = [
            ("clusters", .clusters), ("overview", .overview), ("monitoring", .monitoring), ("capacity", .capacity), ("insights", .insights),
            ("alerts", .alerts), ("pods", .resource(.pod)), ("deployments", .resource(.deployment)), ("nodes", .resource(.node)),
            ("services", .resource(.service)), ("events", .resource(.event)), ("configmaps", .resource(.configMap)), ("secrets", .resource(.secret)),
            ("helm", .helm), ("forwards", .portForwards), ("templates", .templates), ("activity", .activity), ("vms", .virtualMachines),
            ("docker", .docker), ("apple", .appleContainers), ("containerd", .containerd), ("charts", .helmCharts), ("terraform", .terraform),
            ("ansible", .ansible), ("images", .imageRegistries), ("models", .modelRegistries),
        ]
        let only = environment["HEXONETES_SNAPSHOT_ONLY"]?.split(separator: ",").map(String.init)
        let screens = only.map { names in names.compactMap { name in all.first { $0.0 == name } } } ?? all
        let appearances = environment["HEXONETES_SNAPSHOT_APPEARANCE"]?.split(separator: ",").compactMap { AppearanceChoice(rawValue: String($0)) } ?? [.dark]
        let wait = UInt64((Double(environment["HEXONETES_SNAPSHOT_WAIT"] ?? "") ?? 2.5) * 1_000_000_000)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            for window in NSApp.windows where window.frame.width >= 900 {
                window.setFrame(NSRect(x: -20_000, y: -20_000, width: 1440, height: 900), display: true)
            }
            if state.selectedProfileID == nil, let profile = state.profiles.first {
                state.select(profileID: profile.id)
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let namespace = environment["HEXONETES_SNAPSHOT_NAMESPACE"] {
                state.session?.namespace = namespace == "*" ? nil : namespace
            }
            for appearance in appearances {
                state.appearance = appearance
                for (name, item) in screens {
                    state.navigation = item
                    try? await Task.sleep(nanoseconds: wait)
                    if environment["HEXONETES_SNAPSHOT_SELECT"] != nil, case .resource(let kind) = item, let session = state.session {
                        let match = environment["HEXONETES_SNAPSHOT_SELECT"] ?? ""
                        let objects = session.feed(kind).snapshot.values.sorted { $0.name < $1.name }
                        if let object = objects.first(where: { $0.name.contains(match) }) ?? objects.first {
                            state.reveal(kind: kind, objectID: object.id, tab: environment["HEXONETES_SNAPSHOT_TAB"])
                            try? await Task.sleep(nanoseconds: wait)
                        }
                    }
                    capture(output.appendingPathComponent("\(appearance.rawValue)-\(name).png"))
                }
            }
            if environment["HEXONETES_SNAPSHOT_PALETTE"] != nil {
                state.showCommandPalette = true
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                capture(output.appendingPathComponent("palette.png"))
                state.showCommandPalette = false
            }
            if environment["HEXONETES_SNAPSHOT_SETTINGS"] != nil {
                let settings = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 760, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
                settings.contentView = NSHostingView(rootView: SettingsView()
                    .environment(state)
                    .environment(\.theme, state.theme)
                    .tint(state.theme.accent)
                    .preferredColorScheme(state.appearance.scheme))
                settings.orderFront(nil)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                capture(window: settings, to: output.appendingPathComponent("settings.png"))
            }
            NSApp.terminate(nil)
        }
    }

    static func capture(_ url: URL) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else {
            print("SNAPSHOT no main window:", NSApp.windows.map { "\($0.className) \($0.frame) visible=\($0.isVisible)" })
            return
        }
        capture(window: window, to: url)
    }

    static func capture(window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("SNAPSHOT wrote \(url.lastPathComponent)")
    }
}
#endif
