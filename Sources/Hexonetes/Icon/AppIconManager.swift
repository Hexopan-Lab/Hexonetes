import AppKit
import HexoArt

@Observable
final class AppIconManager {
    static let shared = AppIconManager()
    private static let defaultsKey = "selectedIconStyle"

    private(set) var current: IconStyle
    @ObservationIgnored private var cache: [String: NSImage] = [:]

    private init() {
        current = UserDefaults.standard.string(forKey: Self.defaultsKey).flatMap(IconStyle.init(rawValue:)) ?? .graphite
    }

    func image(for style: IconStyle, size: Int = 512) -> NSImage {
        let key = "\(style.rawValue)@\(size)"
        if let cached = cache[key] { return cached }
        guard let cgImage = IconArtwork.cgImage(style, size: size) else { return NSImage() }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
        cache[key] = image
        return image
    }

    var isRunningFromBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func applyAtLaunch() {
        NSApp.applicationIconImage = image(for: current)
        if isRunningFromBundle, !bundleIconMatches(current) {
            persistToBundle(current)
        }
    }

    func select(_ style: IconStyle, announce: Bool = true) {
        let changed = style != current
        current = style
        UserDefaults.standard.set(style.rawValue, forKey: Self.defaultsKey)
        NSApp.applicationIconImage = image(for: style)
        NSApp.dockTile.display()
        if isRunningFromBundle {
            persistToBundle(style)
        }
        if changed, announce {
            NotificationManager.shared.post(
                title: "App icon changed",
                body: "Hexonetes now uses the \(style.displayName) icon in the Dock, Finder and notifications.",
                category: .appearance
            )
        }
    }

    func iconFileURL(for style: IconStyle) -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hexonetes-icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(style.rawValue)-\(UUID().uuidString.prefix(8)).png")
        guard let data = IconArtwork.pngData(style, size: 256) else { return nil }
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func persistToBundle(_ style: IconStyle) {
        let bundlePath = Bundle.main.bundlePath
        let icon: NSImage? = style == Self.bundledStyle ? nil : image(for: style, size: 1024)
        let applied = NSWorkspace.shared.setIcon(icon, forFile: bundlePath, options: [])
        if applied {
            UserDefaults.standard.set(style.rawValue, forKey: "bundleIconStyle")
            touch(bundlePath)
        }
    }

    private static var bundledStyle: IconStyle {
        (Bundle.main.object(forInfoDictionaryKey: "HXDefaultIconStyle") as? String).flatMap(IconStyle.init(rawValue:)) ?? .graphite
    }

    private func bundleIconMatches(_ style: IconStyle) -> Bool {
        let persisted = UserDefaults.standard.string(forKey: "bundleIconStyle").flatMap(IconStyle.init(rawValue:)) ?? Self.bundledStyle
        return persisted == style
    }

    private func touch(_ path: String) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        NSWorkspace.shared.noteFileSystemChanged(path)
    }

    var isInDock: Bool {
        guard let apps = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] else { return false }
        let bundleURL = Bundle.main.bundleURL.absoluteString
        return apps.contains { entry in
            let data = entry["tile-data"] as? [String: Any]
            let file = data?["file-data"] as? [String: Any]
            return (file?["_CFURLString"] as? String) == bundleURL
        }
    }

    func keepInDock() throws {
        guard isRunningFromBundle else {
            throw NSError(domain: "Hexonetes", code: 1, userInfo: [NSLocalizedDescriptionKey: "Run Hexonetes from its .app bundle (e.g. /Applications/Hexonetes.app) to pin it to the Dock."])
        }
        guard !isInDock else { return }
        let entry = """
        <dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>\(Bundle.main.bundleURL.absoluteString)</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>
        """
        let write = Process()
        write.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        write.arguments = ["write", "com.apple.dock", "persistent-apps", "-array-add", entry]
        try write.run()
        write.waitUntilExit()
        guard write.terminationStatus == 0 else {
            throw NSError(domain: "Hexonetes", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not update Dock preferences."])
        }
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        restart.arguments = ["Dock"]
        try restart.run()
    }
}
