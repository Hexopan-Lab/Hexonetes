import AppKit
import HexoKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var state: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["HEXONETES_SNAPSHOT_DIR"] != nil {
            NSApp.setActivationPolicy(.accessory)
            return
        }
        NSApp.setActivationPolicy(.regular)
        AppIconManager.shared.applyAtLaunch()
        NotificationManager.shared.setup()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let state else { return nil }
        let menu = NSMenu()
        for profile in state.profiles.prefix(12) {
            let item = NSMenuItem(title: profile.displayName, action: #selector(selectCluster(_:)), keyEquivalent: "")
            item.representedObject = profile.id
            item.target = self
            item.state = profile.id == state.selectedProfileID ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func selectCluster(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        state?.select(profileID: id)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
enum HexonetesMain {
    static func main() {
        // The same binary doubles as the SSH_ASKPASS helper for password-based VM logins.
        if let account = ProcessInfo.processInfo.environment["HEXONETES_ASKPASS_ACCOUNT"] {
            print(SecretStore.shared.get(account) ?? "")
            exit(0)
        }
        SSHClient.askpassExecutable = Bundle.main.executablePath
        HexonetesApp.main()
    }
}

struct HexonetesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ViewState private var state = AppState()

    var body: some Scene {
        Window("Hexonetes", id: "main") {
            RootView()
                .environment(state)
                .environment(\.theme, state.theme)
                .tint(state.theme.accent)
                .preferredColorScheme(state.appearance.scheme)
                .frame(minWidth: 1000, minHeight: 620)
                .onAppear {
                    delegate.state = state
                    #if DEBUG
                    SnapshotDriver.runIfRequested(state: state)
                    #endif
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            SidebarCommands()
            CommandGroup(after: .newItem) {
                Button("Create Resource from YAML…") { state.showCreateResource = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(state.session?.state.isConnected != true)
            }
            CommandGroup(after: .sidebar) {
                Button(state.sidebarVisible ? "Hide Navigation" : "Show Navigation") { state.sidebarVisible.toggle() }
                    .keyboardShortcut("\\", modifiers: .command)
            }
            CommandMenu("Go") {
                Button("Quick Open…") { state.showCommandPalette = true }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button("Back") { state.back() }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!state.canGoBack)
                Button("Forward") { state.forward() }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!state.canGoForward)
                Divider()
                Button("Clusters") { state.navigation = .clusters }.keyboardShortcut("0", modifiers: .command)
                Button("Overview") { state.navigation = .overview }.keyboardShortcut("1", modifiers: .command)
                Button("Pods") { state.navigation = .resource(.pod) }.keyboardShortcut("2", modifiers: .command)
                Button("Deployments") { state.navigation = .resource(.deployment) }.keyboardShortcut("3", modifiers: .command)
                Button("Services") { state.navigation = .resource(.service) }.keyboardShortcut("4", modifiers: .command)
                Button("Nodes") { state.navigation = .resource(.node) }.keyboardShortcut("5", modifiers: .command)
                Button("Monitoring") { state.navigation = .monitoring }.keyboardShortcut("6", modifiers: .command)
                Button("Insights") { state.navigation = .insights }.keyboardShortcut("7", modifiers: .command)
                Button("Docker") { state.navigation = .docker }.keyboardShortcut("8", modifiers: .command)
                Button("Templates") { state.navigation = .templates }.keyboardShortcut("9", modifiers: .command)
            }
            CommandMenu("Cluster") {
                Button("Reconnect") {
                    if let session = state.session { Task { await session.reconnect() } }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(state.session == nil)
                Divider()
                ForEach(state.profiles.prefix(20)) { profile in
                    Button(profile.displayName) { state.select(profileID: profile.id) }
                }
            }
        }

        Settings {
            SettingsView()
                .environment(state)
                .environment(\.theme, state.theme)
                .tint(state.theme.accent)
                .preferredColorScheme(state.appearance.scheme)
        }

        MenuBarExtra {
            MenuBarView()
                .environment(state)
                .environment(\.theme, state.theme)
                .tint(state.theme.accent)
        } label: {
            Image(systemName: "hexagon")
        }
        .menuBarExtraStyle(.window)
    }
}
