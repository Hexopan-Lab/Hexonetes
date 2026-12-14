import AppKit
import HexoKit
import SwiftUI

extension NSColor {
    /// A colour that resolves per appearance. All Hexonetes colours go through this so light and dark stay in step.
    static func hx(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: isDark ? darkAlpha : lightAlpha
            )
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(hex: value)
    }

    var hexString: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }
}

/// Fixed colours shared by SwiftUI and AppKit views.
enum Palette {
    static let canvasNS = NSColor.hx(light: 0xF5F5F7, dark: 0x151619)
    static let surfaceNS = NSColor.hx(light: 0xFFFFFF, dark: 0x1D1F23)
    static let raisedNS = NSColor.hx(light: 0xEEEEF1, dark: 0x282A30)
    static let sidebarNS = NSColor.hx(light: 0xEBEBEE, dark: 0x1A1B1F)
    static let strokeNS = NSColor.hx(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.09)
    static let codeNS = NSColor.hx(light: 0xFBFBFC, dark: 0x121316)

    static let okNS = NSColor.hx(light: 0x1F8A5B, dark: 0x3DD68C)
    static let warningNS = NSColor.hx(light: 0xB7791F, dark: 0xF5B83D)
    static let errorNS = NSColor.hx(light: 0xD13438, dark: 0xFF6B6B)
    static let infoNS = NSColor.hx(light: 0x0B6BCB, dark: 0x4DA3FF)

    static let chartNS: [NSColor] = [
        .hx(light: 0x0B6BCB, dark: 0x4DA3FF), .hx(light: 0x1F8A5B, dark: 0x3DD68C), .hx(light: 0xB7791F, dark: 0xF5B83D),
        .hx(light: 0x7C4DDB, dark: 0xB08CFF), .hx(light: 0xD13438, dark: 0xFF6B6B), .hx(light: 0x0E8F9E, dark: 0x3FD0E0),
        .hx(light: 0xC2478C, dark: 0xF07DB8), .hx(light: 0x6B7280, dark: 0x9AA4B2),
    ]

    static func ns(_ tone: StatusTone) -> NSColor {
        switch tone {
        case .ok: okNS
        case .warning: warningNS
        case .error: errorNS
        case .info: infoNS
        case .neutral: .secondaryLabelColor
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case blue, indigo, violet, pink, red, orange, green, teal, graphite

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .blue: .hx(light: 0x0B6BCB, dark: 0x4DA3FF)
        case .indigo: .hx(light: 0x4B50D6, dark: 0x8188FF)
        case .violet: .hx(light: 0x7C4DDB, dark: 0xB08CFF)
        case .pink: .hx(light: 0xC2478C, dark: 0xF07DB8)
        case .red: .hx(light: 0xD13438, dark: 0xFF6B6B)
        case .orange: .hx(light: 0xC4610F, dark: 0xFF9A4D)
        case .green: .hx(light: 0x1F8A5B, dark: 0x3DD68C)
        case .teal: .hx(light: 0x0E8F9E, dark: 0x3FD0E0)
        case .graphite: .hx(light: 0x5B6270, dark: 0xA3ABB8)
        }
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// The design tokens every view reads through `@Environment(\.theme)`.
struct Theme: Equatable {
    var accentChoice: AccentChoice = .blue

    var accentNS: NSColor { accentChoice.nsColor }
    var accent: Color { Color(nsColor: accentChoice.nsColor) }

    /// Window content background.
    let canvas = Color(nsColor: Palette.canvasNS)
    /// Cards, tables and panels.
    let surface = Color(nsColor: Palette.surfaceNS)
    /// Controls and hovered rows drawn on a surface.
    let raised = Color(nsColor: Palette.raisedNS)
    let sidebar = Color(nsColor: Palette.sidebarNS)
    /// Hairline borders and dividers.
    let stroke = Color(nsColor: Palette.strokeNS)
    let code = Color(nsColor: Palette.codeNS)

    let ok = Color(nsColor: Palette.okNS)
    let warning = Color(nsColor: Palette.warningNS)
    let error = Color(nsColor: Palette.errorNS)
    let info = Color(nsColor: Palette.infoNS)
    let chart: [Color] = Palette.chartNS.map { Color(nsColor: $0) }

    func color(for tone: StatusTone) -> Color {
        switch tone {
        case .ok: ok
        case .warning: warning
        case .error: error
        case .info: info
        case .neutral: .secondary
        }
    }

    func chartColor(_ index: Int) -> Color { chart[((index % chart.count) + chart.count) % chart.count] }

    static func == (lhs: Theme, rhs: Theme) -> Bool { lhs.accentChoice == rhs.accentChoice }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme()
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Spacing and radius scale. Use these instead of ad-hoc numbers.
enum Metrics {
    static let radius: CGFloat = 8
    static let radiusSmall: CGFloat = 5
    static let pagePadding: CGFloat = 16
    static let gap: CGFloat = 12
    static let headerHeight: CGFloat = 52
    static let rowHeight: CGFloat = 26
}

extension Font {
    static let hxTitle = Font.system(size: 15, weight: .semibold)
    static let hxSection = Font.system(size: 12, weight: .semibold)
    static let hxBody = Font.system(size: 12.5)
    static let hxCaption = Font.system(size: 11)
    static let hxMono = Font.system(size: 12, design: .monospaced)
    static let hxMonoSmall = Font.system(size: 11, design: .monospaced)
    static let hxMetric = Font.system(size: 22, weight: .semibold).monospacedDigit()
}

extension ResourceKind {
    var symbol: String {
        switch plural {
        case "pods": "cube"
        case "deployments": "square.stack.3d.up"
        case "statefulsets": "cylinder.split.1x2"
        case "daemonsets": "square.grid.3x3"
        case "replicasets", "replicationcontrollers": "square.on.square"
        case "jobs": "play.square"
        case "cronjobs": "clock.arrow.circlepath"
        case "services": "point.3.connected.trianglepath.dotted"
        case "ingresses", "ingressclasses": "arrow.triangle.branch"
        case "networkpolicies": "shield.lefthalf.filled"
        case "endpoints", "endpointslices": "dot.radiowaves.left.and.right"
        case "configmaps": "doc.text"
        case "secrets": "key"
        case "resourcequotas", "limitranges": "gauge.with.needle"
        case "horizontalpodautoscalers": "arrow.up.left.and.arrow.down.right"
        case "poddisruptionbudgets": "shield.checkered"
        case "priorityclasses": "flag"
        case "persistentvolumeclaims", "persistentvolumes": "externaldrive"
        case "storageclasses", "csidrivers": "internaldrive"
        case "serviceaccounts": "person.crop.circle"
        case "roles", "clusterroles": "person.badge.key"
        case "rolebindings", "clusterrolebindings": "link"
        case "nodes": "server.rack"
        case "namespaces": "square.dashed"
        case "events": "list.bullet.rectangle"
        case "customresourcedefinitions": "puzzlepiece.extension"
        default: "cube.transparent"
        }
    }

    var pluralTitle: String { kind.pluralized }
}

extension String {
    var pluralized: String {
        if hasSuffix("ss") || hasSuffix("x") || hasSuffix("ch") { return self + "es" }
        if hasSuffix("s") { return self }
        if hasSuffix("y"), let last = dropLast().last, !"aeiou".contains(last) { return dropLast() + "ies" }
        return self + "s"
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
