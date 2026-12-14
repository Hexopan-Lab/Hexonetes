import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct IconPalette: Sendable {
    public let background: [UInt32]
    public let accent: UInt32
    public let secondary: UInt32
}

public enum IconStyle: String, CaseIterable, Identifiable, Sendable, Codable {
    case graphite, saturn, prism, lighthouse, compass, anchor, rocket, chip, summit, infinity
    case shield, cloud, gears, key, radar, plane, sprout, diamond, galaxy, pulse
    case database, globe, flame, hourglass, puzzle, ship, crescent, target, bridge, tesseract

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .graphite: "Graphite Nut"
        case .saturn: "Saturn"
        case .prism: "Prism"
        case .lighthouse: "Lighthouse"
        case .compass: "Compass"
        case .anchor: "Harbor"
        case .rocket: "Launchpad"
        case .chip: "Silicon"
        case .summit: "Summit"
        case .infinity: "Pipeline"
        case .shield: "Fortress"
        case .cloud: "Stratus"
        case .gears: "Foundry"
        case .key: "Vault"
        case .radar: "Radar"
        case .plane: "Paper Plane"
        case .sprout: "Sprout"
        case .diamond: "Diamond"
        case .galaxy: "Galaxy"
        case .pulse: "Pulse"
        case .database: "Datastore"
        case .globe: "Globe"
        case .flame: "Ember"
        case .hourglass: "Hourglass"
        case .puzzle: "Puzzle"
        case .ship: "Cargo"
        case .crescent: "Nightfall"
        case .target: "Bullseye"
        case .bridge: "Bridge"
        case .tesseract: "Tesseract"
        }
    }

    public var subtitle: String {
        switch self {
        case .graphite: "Machined metal, the classic"
        case .saturn: "Ringed planet for big platforms"
        case .prism: "Light split into services"
        case .lighthouse: "Guiding your fleet"
        case .compass: "Navigate every cluster"
        case .anchor: "Steady deployments"
        case .rocket: "Ship to production"
        case .chip: "Built for Apple silicon"
        case .summit: "Reach peak performance"
        case .infinity: "Continuous delivery"
        case .shield: "Security first"
        case .cloud: "Cloud-native at heart"
        case .gears: "Automation engine"
        case .key: "Secrets, safely kept"
        case .radar: "Always watching"
        case .plane: "Lightweight and fast"
        case .sprout: "Grow with your workloads"
        case .diamond: "Crystal-clear ops"
        case .galaxy: "Infinite scale"
        case .pulse: "Live monitoring"
        case .database: "Stateful done right"
        case .globe: "Multi-region reach"
        case .flame: "Hot paths, cool heads"
        case .hourglass: "Every CronJob on time"
        case .puzzle: "Pieces that fit"
        case .ship: "Containers at sea"
        case .crescent: "Calm night shifts"
        case .target: "Precise rollouts"
        case .bridge: "Connecting everything"
        case .tesseract: "Higher dimensions"
        }
    }

    public var isLight: Bool {
        switch self {
        case .compass, .summit, .cloud, .plane, .sprout, .database, .hourglass, .puzzle, .target, .bridge: true
        default: false
        }
    }

    public var palette: IconPalette {
        switch self {
        case .graphite: IconPalette(background: [0x4A505A, 0x15171B], accent: 0x4DA3FF, secondary: 0x9AA4B2)
        case .saturn: IconPalette(background: [0x3B1E6E, 0x1B1446], accent: 0xFFB86B, secondary: 0x9D7BFF)
        case .prism: IconPalette(background: [0x232845, 0x0E0F1A], accent: 0x6EE7F9, secondary: 0xF472B6)
        case .lighthouse: IconPalette(background: [0x13315C, 0x0B2545], accent: 0xFFD166, secondary: 0xEF476F)
        case .compass: IconPalette(background: [0xF4EFE6, 0xE2D5BC], accent: 0xB5452F, secondary: 0x2F4858)
        case .anchor: IconPalette(background: [0x0A3D62, 0x082032], accent: 0x38ADA9, secondary: 0xF8C291)
        case .rocket: IconPalette(background: [0x3A0CA3, 0x1A1033], accent: 0xFF4D6D, secondary: 0xF9C80E)
        case .chip: IconPalette(background: [0x0D1F1A, 0x04100C], accent: 0x2EE59D, secondary: 0x00B4D8)
        case .summit: IconPalette(background: [0xE0F2FE, 0xBAE6FD], accent: 0x0EA5E9, secondary: 0xF97316)
        case .infinity: IconPalette(background: [0x302B63, 0x0F0C29], accent: 0x00F5D4, secondary: 0xF15BB5)
        case .shield: IconPalette(background: [0x0B3D2E, 0x052E16], accent: 0x22C55E, secondary: 0xA3E635)
        case .cloud: IconPalette(background: [0xEEF2FF, 0xC7D2FE], accent: 0x6366F1, secondary: 0x0EA5E9)
        case .gears: IconPalette(background: [0x2B2118, 0x120D09], accent: 0xF59E0B, secondary: 0xD97706)
        case .key: IconPalette(background: [0x1F1D2B, 0x0F0E17], accent: 0xE2B714, secondary: 0xA78BFA)
        case .radar: IconPalette(background: [0x021B12, 0x00110A], accent: 0x4ADE80, secondary: 0x22D3EE)
        case .plane: IconPalette(background: [0xFDF2F8, 0xFBCFE8], accent: 0xDB2777, secondary: 0x7C3AED)
        case .sprout: IconPalette(background: [0xF0FDF4, 0xBBF7D0], accent: 0x16A34A, secondary: 0x65A30D)
        case .diamond: IconPalette(background: [0x1C2A5C, 0x0B1026], accent: 0x7DD3FC, secondary: 0xC4B5FD)
        case .galaxy: IconPalette(background: [0x2A0845, 0x090014], accent: 0xE879F9, secondary: 0x60A5FA)
        case .pulse: IconPalette(background: [0x3D0A13, 0x1A0006], accent: 0xFF3B5C, secondary: 0xFF9F1C)
        case .database: IconPalette(background: [0xE6FFFB, 0xB2F5EA], accent: 0x0D9488, secondary: 0x2563EB)
        case .globe: IconPalette(background: [0x003366, 0x001F3F], accent: 0x39CCCC, secondary: 0x7FDBFF)
        case .flame: IconPalette(background: [0x3D1300, 0x1C0A00], accent: 0xFF6B00, secondary: 0xFFC300)
        case .hourglass: IconPalette(background: [0xFFF8E7, 0xF5DEB3], accent: 0xC2410C, secondary: 0x92400E)
        case .puzzle: IconPalette(background: [0xF5F3FF, 0xDDD6FE], accent: 0x7C3AED, secondary: 0xEC4899)
        case .ship: IconPalette(background: [0x0E3B5C, 0x06223A], accent: 0xF97316, secondary: 0x22D3EE)
        case .crescent: IconPalette(background: [0x1E1B4B, 0x0B0B1F], accent: 0xFDE68A, secondary: 0x818CF8)
        case .target: IconPalette(background: [0xFFF1F2, 0xFECDD3], accent: 0xE11D48, secondary: 0x0F172A)
        case .bridge: IconPalette(background: [0xFFE4C4, 0xFCA5A5], accent: 0xB91C1C, secondary: 0x1E3A8A)
        case .tesseract: IconPalette(background: [0x111827, 0x000000], accent: 0xA3E635, secondary: 0x22D3EE)
        }
    }
}

public enum IconArtwork {
    public static let canvas: CGFloat = 1024
    static let center = CGPoint(x: 512, y: 512)

    public static func cgImage(_ style: IconStyle, size: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
        draw(style, in: context)
        return context.makeImage()
    }

    public static func pngData(_ style: IconStyle, size: Int) -> Data? {
        guard let image = cgImage(style, size: size) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    public static func draw(_ style: IconStyle, in context: CGContext) {
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

        context.saveGState()
        shadow(context, offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(gray: 0, alpha: 0.38))
        context.addPath(shape)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(shape)
        context.clip()
        linearGradient(context, colors: style.palette.background.map { hex($0) }, from: CGPoint(x: body.minX, y: body.maxY), to: CGPoint(x: body.maxX, y: body.minY))
        context.saveGState()
        motif(style, context, style.palette)
        context.restoreGState()
        linearGradient(context, colors: [CGColor(gray: 1, alpha: 0.18), CGColor(gray: 1, alpha: 0)], from: CGPoint(x: 512, y: body.maxY), to: CGPoint(x: 512, y: 560))
        context.restoreGState()

        context.saveGState()
        context.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
        context.setLineWidth(3)
        context.strokePath()
        context.restoreGState()
    }

    static func motif(_ style: IconStyle, _ c: CGContext, _ p: IconPalette) {
        switch style {
        case .graphite: graphite(c)
        case .saturn: saturn(c, p)
        case .prism: prism(c, p)
        case .lighthouse: lighthouse(c, p)
        case .compass: compass(c, p)
        case .anchor: anchor(c, p)
        case .rocket: rocket(c, p)
        case .chip: chip(c, p)
        case .summit: summit(c, p)
        case .infinity: infinity(c, p)
        case .shield: shield(c, p)
        case .cloud: cloud(c, p)
        case .gears: gears(c, p)
        case .key: key(c, p)
        case .radar: radar(c, p)
        case .plane: plane(c, p)
        case .sprout: sprout(c, p)
        case .diamond: diamond(c, p)
        case .galaxy: galaxy(c, p)
        case .pulse: pulse(c, p)
        case .database: database(c, p)
        case .globe: globe(c, p)
        case .flame: flame(c, p)
        case .hourglass: hourglass(c, p)
        case .puzzle: puzzle(c, p)
        case .ship: ship(c, p)
        case .crescent: crescent(c, p)
        case .target: target(c, p)
        case .bridge: bridge(c, p)
        case .tesseract: tesseract(c, p)
        }
    }

    static func graphite(_ context: CGContext) {
        context.saveGState()
        shadow(context, offset: CGSize(width: 0, height: -16), blur: 30, color: CGColor(gray: 0, alpha: 0.55))
        context.addPath(hexagon(center: center, radius: 310, rotation: 0))
        context.clip()
        linearGradient(context, colors: [hex(0xE9ECF1), hex(0x8B929D), hex(0x5D636D)], from: CGPoint(x: 280, y: 800), to: CGPoint(x: 760, y: 220))
        context.restoreGState()
        stroke(context, hexagon(center: center, radius: 268, rotation: 0), CGColor(gray: 1, alpha: 0.35), width: 6)
        context.saveGState()
        context.addPath(circle(center, 150))
        context.clip()
        radialGradient(context, colors: [hex(0x0B0C0F), hex(0x2B2F36)], center: CGPoint(x: 512, y: 470), radius: 180)
        context.restoreGState()
        stroke(context, circle(center, 150), hex(0x4DA3FF), width: 16)
        for index in 0..<6 {
            fill(context, circle(polar(center, 210, CGFloat(index) * .pi / 3 + .pi / 6), 14), CGColor(gray: 0.15, alpha: 0.6))
        }
    }

    static func saturn(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 420, hex(p.secondary, alpha: 0.35))
        dots(c, [(240, 760, 5), (790, 280, 4), (290, 290, 3), (830, 590, 3), (390, 850, 3), (660, 180, 4), (200, 520, 3)], CGColor(gray: 1, alpha: 0.75))
        saturnRing(c, p, front: false)
        let planet = circle(center, 165)
        layer(c, offset: -14, blur: 30, color: CGColor(gray: 0, alpha: 0.45)) {
            paint(c, planet, [tint(p.accent, 0.45), hex(p.accent), mix(p.accent, p.secondary, 0.55)], from: pt(400, 660), to: pt(620, 360))
        }
        c.saveGState()
        c.addPath(planet)
        c.clip()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: -0.38)
        for (y, h) in [(-95, 28), (-35, 42), (38, 18), (92, 30)] as [(CGFloat, CGFloat)] {
            fill(c, CGPath(rect: CGRect(x: -200, y: y, width: 400, height: h), transform: nil), shade(p.accent, 0.25, alpha: 0.22))
        }
        c.rotate(by: 0.38)
        radialGradient(c, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.4)], center: pt(-80, 90), radius: 280)
        c.restoreGState()
        saturnRing(c, p, front: true)
        layer(c, offset: -6, blur: 14, color: CGColor(gray: 0, alpha: 0.4)) {
            paint(c, circle(pt(752, 742), 44), [hex(0xFFFFFF), tint(p.secondary, 0.35)], from: pt(720, 780), to: pt(780, 700))
        }
    }

    static func saturnRing(_ c: CGContext, _ p: IconPalette, front: Bool) {
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: -0.38)
        if front { c.clip(to: CGRect(x: -600, y: -600, width: 1200, height: 600)) }
        paint(c, outline(ellipse(.zero, 330, 88), 36), [tint(p.secondary, 0.55), hex(p.secondary), tint(p.accent, 0.25)], from: pt(-330, 0), to: pt(330, 0))
        stroke(c, ellipse(.zero, 282, 68), tint(p.secondary, 0.35, alpha: 0.75), width: 9)
        c.restoreGState()
    }

    static func prism(_ c: CGContext, _ p: IconPalette) {
        c.translateBy(x: -10, y: -72)
        let apex = pt(430, 730)
        let left = pt(262, 392)
        let right = pt(598, 392)
        let back = [apex, right].map { pt($0.x + 150, $0.y + 62) }
        let exit = pt(648, 520)
        let landing = polar(exit, 290, -0.66)
        glow(c, pt(520, 540), 400, hex(p.accent, alpha: 0.14))
        floorGlow(c, pt(560, 410), 380, hex(p.accent, alpha: 0.16))
        floorGlow(c, pt(520, 410), 250, CGColor(gray: 0, alpha: 0.5))
        floorGlow(c, landing, 120, hex(p.secondary, alpha: 0.55))
        layer(c, offset: 0, blur: 22, color: hex(p.secondary, alpha: 0.7)) {
            for (index, color) in [0xF472B6, 0xFB923C, 0xFDE047, 0x86EFAC, 0x6EE7F9, 0x818CF8].enumerated() {
                let start = -0.45 - CGFloat(index) * 0.07
                paint(c, polygon([exit, polar(exit, 290, start), polar(exit, 290, start - 0.07)]), [hex(UInt32(color)), hex(UInt32(color), alpha: 0.5)], from: exit, to: landing)
            }
        }
        layer(c, offset: 0, blur: 30, color: CGColor(gray: 1, alpha: 0.6)) {
            paint(c, polygon([pt(182, 844), pt(118, 796), pt(335, 553), pt(357, 569)]), [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.85)], from: pt(150, 820), to: pt(346, 561))
        }
        let front = polygon([apex, left, right])
        layer(c, offset: -16, blur: 34, color: CGColor(gray: 0, alpha: 0.55)) {
            paint(c, polygon([apex, right, back[1], back[0]]), [mix(p.accent, 0x232845, 0.25), mix(p.secondary, 0x232845, 0.55)], from: back[0], to: right)
            paint(c, front, [tint(p.accent, 0.6), mix(p.accent, p.secondary, 0.45), shade(p.secondary, 0.4)], from: pt(330, 700), to: pt(560, 380))
        }
        c.saveGState()
        c.addPath(front)
        c.clip()
        fill(c, polygon([pt(318, 380), pt(392, 380), pt(470, 760), pt(420, 760)]), CGColor(gray: 1, alpha: 0.22))
        c.restoreGState()
        stroke(c, front, CGColor(gray: 1, alpha: 0.7), width: 6)
        line(c, apex, back[0], CGColor(gray: 1, alpha: 0.65), width: 5)
        line(c, back[0], back[1], CGColor(gray: 1, alpha: 0.3), width: 4)
        line(c, right, back[1], CGColor(gray: 1, alpha: 0.35), width: 4)
        glow(c, exit, 44, CGColor(gray: 1, alpha: 0.55))
        glow(c, pt(346, 561), 60, CGColor(gray: 1, alpha: 0.6))
    }

    static func floorGlow(_ c: CGContext, _ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: 1, y: 0.2)
        glow(c, .zero, radius, color)
        c.restoreGState()
    }

    static func lighthouse(_ c: CGContext, _ p: IconPalette) {
        dots(c, [(220, 840, 4), (330, 790, 3), (760, 850, 4), (850, 760, 3), (180, 700, 3), (640, 880, 3)], CGColor(gray: 1, alpha: 0.7))
        let lamp = pt(512, 628)
        for side in [-1, 1] as [CGFloat] {
            paint(c, polygon([pt(512, 646), pt(512 + side * 470, 790), pt(512 + side * 470, 520), pt(512, 610)]), [hex(p.accent, alpha: 0.85), hex(p.accent, alpha: 0)], from: lamp, to: pt(512 + side * 440, 650))
        }
        glow(c, lamp, 190, hex(p.accent, alpha: 0.6))
        fill(c, wave(baseline: 270, amplitude: 14, length: 170, phase: 0.4), hex(0x1D4E89, alpha: 0.75))
        layer(c, offset: -10, blur: 24, color: CGColor(gray: 0, alpha: 0.45)) {
            fill(c, ellipse(pt(512, 262), 180, 40), hex(0x0A1A30))
            let tower = polygon([pt(420, 262), pt(604, 262), pt(574, 570), pt(450, 570)])
            c.saveGState()
            c.addPath(tower)
            c.clip()
            for index in 0..<4 {
                fill(c, CGPath(rect: CGRect(x: 400, y: 262 + CGFloat(index) * 77, width: 224, height: 77), transform: nil), index.isMultiple(of: 2) ? hex(p.secondary) : hex(0xFAF6EE))
            }
            linearGradient(c, colors: [CGColor(gray: 1, alpha: 0.2), CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.35)], from: pt(420, 0), to: pt(604, 0))
            c.restoreGState()
            fill(c, rounded(CGRect(x: 424, y: 562, width: 176, height: 26), 8), hex(0x1B2A41))
            paint(c, CGPath(rect: CGRect(x: 462, y: 588, width: 100, height: 78), transform: nil), [hex(0xFFF8DC), hex(p.accent)])
            line(c, pt(496, 588), pt(496, 666), hex(0x1B2A41, alpha: 0.6), width: 6, cap: .butt)
            line(c, pt(528, 588), pt(528, 666), hex(0x1B2A41, alpha: 0.6), width: 6, cap: .butt)
            fill(c, rounded(CGRect(x: 446, y: 662, width: 132, height: 14), 6), hex(0x1B2A41))
            let dome = CGMutablePath()
            dome.addArc(center: pt(512, 674), radius: 60, startAngle: 0, endAngle: .pi, clockwise: false)
            dome.closeSubpath()
            paint(c, dome, [tint(p.secondary, 0.25), shade(p.secondary, 0.2)], from: pt(470, 734), to: pt(560, 674))
            fill(c, circle(pt(512, 742), 12), hex(p.secondary))
            fill(c, rounded(CGRect(x: 496, y: 262, width: 32, height: 54), 14), hex(0x1B2A41))
        }
        fill(c, wave(baseline: 232, amplitude: 12, length: 140, phase: 2.1), hex(0x0E2C55))
        fill(c, wave(baseline: 190, amplitude: 10, length: 120, phase: 0.9), hex(0x081C38))
    }

    static func compass(_ c: CGContext, _ p: IconPalette) {
        let navy = p.secondary
        glow(c, center, 380, CGColor(gray: 1, alpha: 0.55))
        for quarter in 0..<4 {
            let angle = CGFloat(quarter) * .pi / 2
            stroke(c, arc(center, 236, start: angle + 0.3, end: angle + .pi / 2 - 0.3), hex(navy, alpha: 0.4), width: 8)
            fill(c, circle(polar(center, 236, angle + .pi / 4), 11), hex(navy, alpha: 0.55))
        }
        layer(c, offset: -12, blur: 24, color: hex(navy, alpha: 0.4)) {
            for index in 0..<8 {
                roseArm(c, .pi / 8 + CGFloat(index) * .pi / 4, reach: 160, width: 18, tones: (tint(navy, 0.6), tint(navy, 0.45)))
            }
            for index in [1, 3, 5, 7] {
                roseArm(c, .pi / 2 + CGFloat(index) * .pi / 4, reach: 205, width: 48, tones: (tint(navy, 0.45), tint(navy, 0.2)))
            }
            for index in [0, 2, 4, 6] {
                roseArm(c, .pi / 2 + CGFloat(index) * .pi / 4, reach: 314, width: 64, tones: index == 0 ? (tint(p.accent, 0.12), shade(p.accent, 0.25)) : (tint(navy, 0.12), shade(navy, 0.35)))
            }
        }
        fill(c, polygon([pt(512, 872), pt(488, 838), pt(536, 838)]), hex(p.accent))
        fill(c, circle(center, 36), hex(0xF8F3EA))
        stroke(c, circle(center, 36), hex(navy), width: 9)
        fill(c, circle(center, 13), hex(p.accent))
    }

    static func roseArm(_ c: CGContext, _ angle: CGFloat, reach: CGFloat, width: CGFloat, tones: (CGColor, CGColor)) {
        fill(c, polygon([center, polar(center, reach, angle), polar(center, width, angle + .pi / 4)]), tones.0)
        fill(c, polygon([center, polar(center, reach, angle), polar(center, width, angle - .pi / 4)]), tones.1)
    }

    static func anchor(_ c: CGContext, _ p: IconPalette) {
        glow(c, pt(512, 520), 400, hex(p.accent, alpha: 0.22))
        let arms = CGMutablePath()
        arms.addArc(center: pt(512, 478), radius: 215, startAngle: .pi * 1.13, endAngle: .pi * 1.87, clockwise: false)
        let flukes = [CGFloat.pi * 1.13, .pi * 1.87].map { angle -> CGPath in
            let end = polar(pt(512, 478), 215, angle)
            let direction = angle < .pi * 1.5 ? angle - .pi / 2 : angle + .pi / 2
            return polygon([polar(end, 92, direction), polar(polar(end, 54, angle + .pi), 14, direction + .pi), polar(polar(end, 54, angle), 14, direction + .pi)])
        }
        let shape = [
            outline(arms, 52),
            rounded(CGRect(x: 486, y: 275, width: 52, height: 420), 26),
            polygon([pt(468, 290), pt(556, 290), pt(512, 226)]),
            outline(circle(pt(512, 738), 48), 32),
        ].reduce(flukes[0].union(flukes[1])) { $0.union($1) }
        let stock = rounded(CGRect(x: 372, y: 604, width: 280, height: 50), 25)
        layer(c, offset: -14, blur: 28, color: CGColor(gray: 0, alpha: 0.5)) {
            paint(c, shape, [hex(0xF2FFFE), tint(p.accent, 0.35), hex(p.accent)], from: pt(380, 780), to: pt(660, 240))
            paint(c, stock, [tint(p.secondary, 0.35), hex(p.secondary), shade(p.secondary, 0.2)])
        }
        stroke(c, rounded(CGRect(x: 386, y: 640, width: 252, height: 4), 2), CGColor(gray: 1, alpha: 0.5), width: 3)
        fill(c, wave(baseline: 175, amplitude: 12, length: 130, phase: 0.2), hex(p.accent, alpha: 0.28))
        fill(c, wave(baseline: 145, amplitude: 10, length: 110, phase: 1.8), hex(p.accent, alpha: 0.35))
    }

    static func rocket(_ c: CGContext, _ p: IconPalette) {
        sparkles(c, [(250, 740, 34), (780, 300, 26), (300, 300, 18), (720, 800, 20), (850, 560, 14)], hex(0xFFFFFF, alpha: 0.9))
        dots(c, [(200, 560, 4), (420, 830, 3), (620, 220, 4), (860, 760, 3)], CGColor(gray: 1, alpha: 0.6))
        c.translateBy(x: 494, y: 476)
        c.rotate(by: -.pi / 4)
        let body = CGMutablePath()
        body.move(to: pt(0, 270))
        body.addCurve(to: pt(96, 30), control1: pt(70, 220), control2: pt(100, 120))
        body.addLine(to: pt(80, -140))
        body.addLine(to: pt(-80, -140))
        body.addLine(to: pt(-96, 30))
        body.addCurve(to: pt(0, 270), control1: pt(-100, 120), control2: pt(-70, 220))
        body.closeSubpath()
        let flame = CGMutablePath()
        flame.move(to: pt(-58, -165))
        flame.addCurve(to: pt(0, -370), control1: pt(-62, -250), control2: pt(-20, -310))
        flame.addCurve(to: pt(58, -165), control1: pt(20, -310), control2: pt(62, -250))
        flame.closeSubpath()
        layer(c, offset: 0, blur: 50, color: hex(p.accent, alpha: 0.9)) {
            paint(c, flame, [hex(p.secondary), hex(p.accent)], from: pt(0, -170), to: pt(0, -360))
        }
        paint(c, flame.copy(using: [CGAffineTransform(a: 0.55, b: 0, c: 0, d: 0.6, tx: 0, ty: -66)])!, [hex(0xFFFFFF), hex(p.secondary)], from: pt(0, -170), to: pt(0, -290))
        layer(c, offset: -14, blur: 28, color: CGColor(gray: 0, alpha: 0.5)) {
            for side in [-1, 1] as [CGFloat] {
                paint(c, polygon([pt(side * 82, -40), pt(side * 168, -150), pt(side * 160, -200), pt(side * 80, -140)]), [tint(p.accent, 0.1), shade(p.accent, 0.3)])
            }
            fill(c, polygon([pt(-64, -140), pt(64, -140), pt(50, -178), pt(-50, -178)]), hex(0x3B3F55))
            paint(c, body, [hex(0xD5DAEA), hex(0xFFFFFF), hex(0xC2C8DD)], from: pt(-96, 0), to: pt(96, 0))
            c.saveGState()
            c.addPath(body)
            c.clip()
            paint(c, CGPath(rect: CGRect(x: -120, y: 168, width: 240, height: 120), transform: nil), [tint(p.accent, 0.15), shade(p.accent, 0.2)], from: pt(-96, 0), to: pt(96, 0))
            fill(c, CGPath(rect: CGRect(x: -120, y: -140, width: 240, height: 40), transform: nil), shade(p.accent, 0.1))
            c.restoreGState()
            paint(c, rounded(CGRect(x: -14, y: -210, width: 28, height: 110), 14), [tint(p.accent, 0.1), shade(p.accent, 0.3)])
        }
        fill(c, circle(pt(0, 50), 56), hex(0x2A2D45))
        paint(c, circle(pt(0, 50), 42), [hex(0x7DD3FC), hex(0x3A0CA3)], from: pt(-30, 90), to: pt(30, 10))
        stroke(c, arc(pt(0, 50), 28, start: 1.9, end: 2.9), CGColor(gray: 1, alpha: 0.8), width: 9)
    }

    static func chip(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 380, hex(p.accent, alpha: 0.16))
        let pins = (0..<5).flatMap { index -> [CGRect] in
            let offset = 388 + CGFloat(index) * 62
            return [CGRect(x: offset, y: 262, width: 32, height: 80), CGRect(x: offset, y: 682, width: 32, height: 80), CGRect(x: 262, y: offset, width: 80, height: 32), CGRect(x: 682, y: offset, width: 80, height: 32)]
        }
        layer(c, offset: 0, blur: 22, color: hex(p.accent, alpha: 0.5)) {
            for pin in pins { paint(c, rounded(pin, 12), [tint(p.accent, 0.45), hex(p.accent), shade(p.accent, 0.25)], from: pt(pin.minX, pin.maxY), to: pt(pin.maxX, pin.minY)) }
        }
        let body = rounded(CGRect(x: 322, y: 322, width: 380, height: 380), 54)
        layer(c, offset: -14, blur: 30, color: CGColor(gray: 0, alpha: 0.6)) {
            paint(c, body, [hex(0x214A3E), hex(0x10271F), hex(0x08150F)], from: pt(322, 702), to: pt(702, 322))
        }
        stroke(c, rounded(CGRect(x: 334, y: 334, width: 356, height: 356), 44), hex(p.accent, alpha: 0.55), width: 5)
        for index in 0..<5 {
            let offset = 404 + CGFloat(index) * 62
            for (from, to) in [(pt(offset, 340), pt(offset, 390)), (pt(offset, 684), pt(offset, 634)), (pt(340, offset), pt(390, offset)), (pt(684, offset), pt(634, offset))] {
                line(c, from, to, hex(p.accent, alpha: 0.4), width: 5)
                fill(c, circle(to, 7), hex(p.accent, alpha: 0.7))
            }
        }
        let core = rounded(CGRect(x: 420, y: 420, width: 184, height: 184), 34)
        layer(c, offset: 0, blur: 50, color: hex(p.accent, alpha: 0.95)) {
            paint(c, core, [tint(p.accent, 0.4), hex(p.accent), hex(p.secondary)], from: pt(420, 604), to: pt(604, 420))
        }
        stroke(c, rounded(CGRect(x: 432, y: 432, width: 160, height: 160), 26), CGColor(gray: 1, alpha: 0.45), width: 4)
        paint(c, rounded(CGRect(x: 432, y: 520, width: 160, height: 72), 26), [CGColor(gray: 1, alpha: 0.35), CGColor(gray: 1, alpha: 0)])
        fill(c, circle(pt(366, 658), 10), hex(p.accent))
    }

    static func summit(_ c: CGContext, _ p: IconPalette) {
        glow(c, pt(655, 640), 260, hex(p.secondary, alpha: 0.35))
        layer(c, offset: 0, blur: 30, color: hex(p.secondary, alpha: 0.6)) {
            paint(c, circle(pt(655, 640), 100), [hex(0xFDBA74), hex(p.secondary)])
        }
        fill(c, polygon([pt(80, 380), pt(220, 530), pt(320, 455), pt(450, 590), pt(560, 470), pt(700, 580), pt(944, 360), pt(944, 80), pt(80, 80)]), mix(p.accent, 0xFFFFFF, 0.55))
        let main = polygon([pt(80, 290), pt(300, 500), pt(372, 448), pt(512, 730), pt(640, 520), pt(706, 568), pt(944, 320), pt(944, 80), pt(80, 80)])
        layer(c, offset: -10, blur: 26, color: hex(0x0C4A6E, alpha: 0.35)) {
            paint(c, main, [hex(p.accent), shade(p.accent, 0.35), hex(0x0C3E5E)], from: pt(300, 700), to: pt(700, 200))
        }
        fill(c, polygon([pt(512, 730), pt(640, 520), pt(706, 568), pt(944, 320), pt(944, 80), pt(560, 80), pt(530, 420)]), hex(0x082F49, alpha: 0.3))
        paint(c, polygon([pt(512, 730), pt(458, 622), pt(484, 640), pt(512, 606), pt(542, 642), pt(566, 620)]), [hex(0xFFFFFF), hex(0xE0F2FE)])
        paint(c, polygon([pt(300, 500), pt(268, 470), pt(286, 474), pt(302, 458), pt(318, 474), pt(336, 474)]), [hex(0xFFFFFF), hex(0xE0F2FE)])
        fill(c, wave(baseline: 230, amplitude: 22, length: 260, phase: 1.2), hex(0x0C4A6E))
    }

    static func infinity(_ c: CGContext, _ p: IconPalette) {
        let loop = lemniscate(range: 0...(2 * .pi), size: 255)
        let colors = [tint(p.accent, 0.2), hex(p.accent), mix(p.accent, p.secondary, 0.5), hex(p.secondary), tint(p.secondary, 0.2)]
        layer(c, offset: 0, blur: 60, color: hex(p.secondary, alpha: 0.55)) {
            ribbon(c, outline(loop, 92), colors)
        }
        c.saveGState()
        c.addPath(outline(loop, 92))
        c.clip()
        glow(c, center, 150, CGColor(gray: 0, alpha: 0.55))
        c.restoreGState()
        ribbon(c, lemniscate(range: (.pi / 2 - 0.8)...(.pi / 2 + 0.8), size: 255).copy(strokingWithWidth: 92, lineCap: .butt, lineJoin: .round, miterLimit: 10), colors)
    }

    static func ribbon(_ c: CGContext, _ path: CGPath, _ colors: [CGColor]) {
        paint(c, path, colors, from: pt(240, 600), to: pt(784, 420))
        paint(c, path, [CGColor(gray: 1, alpha: 0.4), CGColor(gray: 1, alpha: 0), CGColor(gray: 0, alpha: 0.18)], from: pt(512, 640), to: pt(512, 380))
    }

    static func lemniscate(range: ClosedRange<CGFloat>, size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for step in 0...120 {
            let t = range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(step) / 120
            let denominator = 1 + sin(t) * sin(t)
            let point = pt(512 + size * 1.08 * cos(t) / denominator, 512 + size * 1.25 * sin(t) * cos(t) / denominator)
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }

    static func shield(_ c: CGContext, _ p: IconPalette) {
        glow(c, pt(512, 520), 400, hex(p.accent, alpha: 0.2))
        let shape = shieldPath(scale: 1)
        layer(c, offset: -14, blur: 30, color: CGColor(gray: 0, alpha: 0.5)) {
            paint(c, shape, [tint(p.secondary, 0.2), hex(p.accent), shade(p.accent, 0.4)])
        }
        c.saveGState()
        c.addPath(shape)
        c.clip()
        fill(c, CGPath(rect: CGRect(x: 512, y: 0, width: 400, height: 1024), transform: nil), CGColor(gray: 0, alpha: 0.16))
        c.restoreGState()
        stroke(c, shieldPath(scale: 0.86), CGColor(gray: 1, alpha: 0.3), width: 7)
        let check = CGMutablePath()
        check.addLines(between: [pt(418, 505), pt(490, 432), pt(618, 590)])
        layer(c, offset: -8, blur: 16, color: hex(0x052E16, alpha: 0.6)) {
            stroke(c, check, hex(0xFFFFFF), width: 58)
        }
    }

    static func shieldPath(scale: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: pt(512, 772))
        path.addCurve(to: pt(738, 688), control1: pt(590, 720), control2: pt(670, 690))
        path.addCurve(to: pt(512, 232), control1: pt(738, 440), control2: pt(660, 300))
        path.addCurve(to: pt(286, 688), control1: pt(364, 300), control2: pt(286, 440))
        path.addCurve(to: pt(512, 772), control1: pt(354, 690), control2: pt(434, 720))
        path.closeSubpath()
        return path.copy(using: [CGAffineTransform(translationX: 512, y: 500).scaledBy(x: scale, y: scale).translatedBy(x: -512, y: -500)])!
    }

    static func cloud(_ c: CGContext, _ p: IconPalette) {
        layer(c, offset: -10, blur: 22, color: hex(p.accent, alpha: 0.35)) {
            for index in 0..<3 {
                let slab = CGRect(x: 312, y: 222 + CGFloat(index) * 88, width: 400, height: 74)
                paint(c, rounded(slab, 22), [hex(0xFFFFFF), hex(0xDCE2FF)])
                for bar in 0..<3 {
                    fill(c, rounded(CGRect(x: 346 + CGFloat(bar) * 30, y: slab.midY - 17, width: 13, height: 34), 6.5), hex(p.accent, alpha: 0.75))
                }
                fill(c, rounded(CGRect(x: 494, y: slab.midY - 5, width: 120, height: 10), 5), hex(p.accent, alpha: 0.25))
                layer(c, offset: 0, blur: 12, color: hex(p.secondary)) {
                    fill(c, circle(pt(660, slab.midY), 12), hex(p.secondary))
                }
            }
        }
        let puff = [circle(pt(408, 572), 100), circle(pt(530, 636), 136), circle(pt(662, 566), 96), rounded(CGRect(x: 302, y: 466, width: 458, height: 112), 56)].reduce(CGMutablePath() as CGPath) { $0.union($1) }
        layer(c, offset: -14, blur: 30, color: hex(p.accent, alpha: 0.5)) {
            paint(c, puff, [tint(p.secondary, 0.25), hex(p.secondary), hex(p.accent)], from: pt(360, 760), to: pt(700, 460))
        }
        c.saveGState()
        c.addPath(puff)
        c.clip()
        glow(c, pt(480, 690), 170, CGColor(gray: 1, alpha: 0.45))
        c.restoreGState()
    }

    static func gears(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 400, hex(p.accent, alpha: 0.18))
        let big = pt(446, 578)
        let small = polar(big, 294, -0.7)
        let bigGear = (0..<6).map { circle(polar(big, 108, CGFloat($0) * .pi / 3 + 0.25), 28) }.reduce(gear(big, teeth: 12, radius: 172, depth: 40, rotation: -0.7).subtracting(circle(big, 54))) { $0.subtracting($1) }
        let smallGear = gear(small, teeth: 8, radius: 114, depth: 40, rotation: .pi - 0.7 + .pi / 8).subtracting(circle(small, 40))
        layer(c, offset: -14, blur: 28, color: CGColor(gray: 0, alpha: 0.55)) {
            paint(c, smallGear, [tint(p.secondary, 0.25), hex(p.secondary), shade(p.secondary, 0.45)], from: pt(small.x - 120, small.y + 120), to: pt(small.x + 120, small.y - 120))
            paint(c, bigGear, [tint(p.accent, 0.45), hex(p.accent), shade(p.accent, 0.35)], from: pt(big.x - 180, big.y + 180), to: pt(big.x + 180, big.y - 180))
        }
        stroke(c, circle(big, 150), CGColor(gray: 1, alpha: 0.18), width: 4)
        stroke(c, circle(big, 54), shade(p.accent, 0.5), width: 8)
        stroke(c, circle(small, 74), CGColor(gray: 1, alpha: 0.18), width: 4)
        stroke(c, circle(small, 40), shade(p.secondary, 0.5), width: 8)
    }

    static func gear(_ center: CGPoint, teeth: Int, radius: CGFloat, depth: CGFloat, rotation: CGFloat) -> CGPath {
        let step = 2 * .pi / CGFloat(teeth)
        let path = CGMutablePath()
        for index in 0..<teeth {
            let base = rotation + CGFloat(index) * step
            let points = [polar(center, radius - depth / 2, base - step * 0.27), polar(center, radius + depth / 2, base - step * 0.14), polar(center, radius + depth / 2, base + step * 0.14), polar(center, radius - depth / 2, base + step * 0.27)]
            index == 0 ? path.move(to: points[0]) : path.addLine(to: points[0])
            points.dropFirst().forEach { path.addLine(to: $0) }
        }
        path.closeSubpath()
        return path
    }

    static func key(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 400, hex(p.secondary, alpha: 0.2))
        c.translateBy(x: 528, y: 524)
        c.rotate(by: .pi / 4)
        let bow = pt(-196, 0)
        let shape = (0..<4).map { circle(polar(bow, 84, CGFloat($0) * .pi / 2 + .pi / 4), 62) }.reduce(circle(bow, 104)) { $0.union($1) }
            .union(rounded(CGRect(x: -110, y: -31, width: 420, height: 62), 24))
            .union(rounded(CGRect(x: -78, y: -48, width: 34, height: 96), 12))
            .union(rounded(CGRect(x: -26, y: -42, width: 26, height: 84), 10))
            .union(polygon([pt(196, -24), pt(310, -24), pt(310, -158), pt(274, -158), pt(274, -114), pt(240, -114), pt(240, -148), pt(196, -148)]))
            .subtracting(circle(bow, 52))
        layer(c, offset: -14, blur: 28, color: CGColor(gray: 0, alpha: 0.6)) {
            paint(c, shape, [hex(0xFFF6C2), hex(p.accent), shade(p.accent, 0.35)], from: pt(0, 120), to: pt(0, -120))
        }
        stroke(c, circle(bow, 52), shade(p.accent, 0.45), width: 9)
        layer(c, offset: 0, blur: 26, color: hex(p.secondary, alpha: 0.9)) {
            paint(c, polygon((0..<4).map { polar(bow, 40, CGFloat($0) * .pi / 2 + .pi / 4) }), [tint(p.secondary, 0.5), hex(p.secondary), shade(p.secondary, 0.3)], from: pt(-226, 30), to: pt(-166, -30))
        }
        line(c, pt(-70, 12), pt(290, 12), CGColor(gray: 1, alpha: 0.4), width: 7)
    }

    static func radar(_ c: CGContext, _ p: IconPalette) {
        let scope = circle(center, 290)
        layer(c, offset: -14, blur: 30, color: CGColor(gray: 0, alpha: 0.6)) {
            paintRadial(c, scope, [hex(0x0B4A2C), hex(0x032113)], center: center, radius: 290)
        }
        c.saveGState()
        c.addPath(scope)
        c.clip()
        for ring in [96, 192] as [CGFloat] { stroke(c, circle(center, ring), hex(p.accent, alpha: 0.28), width: 4) }
        line(c, pt(222, 512), pt(802, 512), hex(p.accent, alpha: 0.22), width: 3)
        line(c, pt(512, 222), pt(512, 802), hex(p.accent, alpha: 0.22), width: 3)
        let lead: CGFloat = 0.8
        for slice in 1...60 {
            fill(c, wedge(center, 300, start: lead - CGFloat(slice) * 0.024, end: lead), hex(p.accent, alpha: 0.024))
        }
        layer(c, offset: 0, blur: 18, color: hex(p.accent)) {
            line(c, center, polar(center, 290, lead), tint(p.accent, 0.4), width: 8)
        }
        c.restoreGState()
        layer(c, offset: 0, blur: 22, color: hex(p.secondary)) {
            fill(c, circle(pt(600, 640), 22), tint(p.secondary, 0.4))
            fill(c, circle(pt(392, 612), 16), tint(p.accent, 0.3))
            fill(c, circle(pt(650, 372), 14), tint(p.secondary, 0.2))
        }
        stroke(c, scope, hex(p.accent, alpha: 0.9), width: 14)
        stroke(c, circle(center, 306), hex(p.accent, alpha: 0.25), width: 6)
        fill(c, circle(center, 14), tint(p.accent, 0.5))
    }

    static func plane(_ c: CGContext, _ p: IconPalette) {
        let trail = CGMutablePath()
        trail.move(to: pt(170, 250))
        trail.addCurve(to: pt(440, 400), control1: pt(270, 220), control2: pt(330, 400))
        c.saveGState()
        c.setLineDash(phase: 0, lengths: [30, 26])
        stroke(c, trail, hex(p.secondary, alpha: 0.75), width: 14)
        c.restoreGState()
        let nose = pt(800, 700)
        let wing = pt(240, 560)
        let fold = pt(468, 440)
        let tail = pt(574, 264)
        layer(c, offset: -16, blur: 30, color: hex(p.accent, alpha: 0.45)) {
            paint(c, polygon([nose, fold, tail]), [hex(p.accent), shade(p.accent, 0.25)], from: nose, to: tail)
            paint(c, polygon([fold, pt(470, 312), tail]), [shade(p.accent, 0.35), shade(p.accent, 0.55)], from: fold, to: tail)
            paint(c, polygon([nose, wing, fold]), [hex(0xFFFFFF), tint(p.accent, 0.75)], from: wing, to: nose)
        }
        line(c, fold, nose, tint(p.accent, 0.5, alpha: 0.9), width: 4)
    }

    static func sprout(_ c: CGContext, _ p: IconPalette) {
        let stem = CGMutablePath()
        stem.move(to: pt(512, 300))
        stem.addCurve(to: pt(512, 548), control1: pt(492, 400), control2: pt(534, 470))
        let soil = CGMutablePath()
        soil.move(to: pt(230, 230))
        soil.addCurve(to: pt(794, 230), control1: pt(330, 360), control2: pt(694, 360))
        soil.closeSubpath()
        layer(c, offset: -12, blur: 26, color: hex(0x14532D, alpha: 0.35)) {
            stroke(c, stem, shade(p.accent, 0.15), width: 30)
            leaf(c, base: pt(504, 520), tip: pt(276, 640), width: 92, colors: [tint(p.secondary, 0.35), hex(p.secondary), shade(p.secondary, 0.2)])
            leaf(c, base: pt(518, 540), tip: pt(760, 720), width: 112, colors: [tint(p.accent, 0.35), hex(p.accent), shade(p.accent, 0.25)])
            paint(c, soil, [hex(0x8B5A2B), hex(0x5C3A1A)])
        }
        dots(c, [(420, 280, 9), (600, 290, 7), (520, 262, 6), (680, 255, 5), (350, 252, 5)], hex(0xB07A45))
    }

    static func leaf(_ c: CGContext, base: CGPoint, tip: CGPoint, width: CGFloat, colors: [CGColor]) {
        let angle = atan2(tip.y - base.y, tip.x - base.x)
        let middle = pt((base.x + tip.x) / 2, (base.y + tip.y) / 2)
        let shape = CGMutablePath()
        shape.move(to: base)
        shape.addQuadCurve(to: tip, control: polar(middle, width, angle + .pi / 2))
        shape.addQuadCurve(to: base, control: polar(middle, width, angle - .pi / 2))
        paint(c, shape, colors, from: polar(middle, width / 2, angle + .pi / 2), to: polar(middle, width / 2, angle - .pi / 2))
        let rib = CGMutablePath()
        rib.move(to: base)
        rib.addQuadCurve(to: pt(base.x + (tip.x - base.x) * 0.85, base.y + (tip.y - base.y) * 0.85), control: polar(middle, width * 0.12, angle + .pi / 2))
        stroke(c, rib, CGColor(gray: 1, alpha: 0.45), width: 8)
    }

    static func diamond(_ c: CGContext, _ p: IconPalette) {
        glow(c, pt(512, 520), 400, hex(p.accent, alpha: 0.25))
        let girdle = (0...4).map { pt(262 + CGFloat($0) * 125, 580) }
        let table = [pt(392, 690), pt(632, 690)]
        let culet = pt(512, 236)
        let facets: [([CGPoint], CGColor)] = [
            ([girdle[0], table[0], girdle[1]], tint(p.accent, 0.35)),
            ([table[0], girdle[2], girdle[1]], hex(p.secondary)),
            ([table[0], table[1], girdle[2]], tint(p.accent, 0.7)),
            ([table[1], girdle[3], girdle[2]], hex(p.accent)),
            ([table[1], girdle[4], girdle[3]], shade(p.secondary, 0.15)),
            ([girdle[0], girdle[1], culet], mix(p.accent, p.secondary, 0.5)),
            ([girdle[1], girdle[2], culet], tint(p.accent, 0.45)),
            ([girdle[2], girdle[3], culet], shade(p.accent, 0.2)),
            ([girdle[3], girdle[4], culet], shade(p.secondary, 0.35)),
        ]
        layer(c, offset: -14, blur: 34, color: hex(0x000000, alpha: 0.5)) {
            for (points, color) in facets { fill(c, polygon(points), color) }
        }
        for (points, _) in facets {
            paint(c, polygon(points), [CGColor(gray: 1, alpha: 0.3), CGColor(gray: 1, alpha: 0)], from: points[0], to: points[2])
            stroke(c, polygon(points), CGColor(gray: 1, alpha: 0.55), width: 3)
        }
        sparkles(c, [(716, 740, 44), (318, 712, 24)], hex(0xFFFFFF))
    }

    static func galaxy(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 400, hex(p.secondary, alpha: 0.25))
        for index in 0..<70 {
            dots(c, [(120 + noise(index) * 784, 120 + noise(index + 500) * 784, 1.5 + noise(index + 900) * 3)], CGColor(gray: 1, alpha: 0.3 + noise(index + 300) * 0.5))
        }
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: 0.5)
        c.scaleBy(x: 1, y: 0.68)
        c.setBlendMode(.plusLighter)
        for arm in 0..<2 {
            for step in 0..<240 {
                let t = CGFloat(step) / 239
                let spread = (noise(step + arm * 300) - 0.5) * 60 * t
                fill(c, circle(polar(.zero, 30 + t * 330 + spread, CGFloat(arm) * .pi + t * 4.4), 46 * (1 - t) + 9), mix(p.accent, p.secondary, t, alpha: 0.22 * (1 - t) + 0.08))
            }
            for step in 0..<70 {
                let t = noise(step + arm * 700)
                fill(c, circle(polar(.zero, 40 + t * 340 + (noise(step + 50) - 0.5) * 90 * t, CGFloat(arm) * .pi + t * 4.4), 2 + noise(step + 80) * 4), CGColor(gray: 1, alpha: 0.7))
            }
        }
        glow(c, .zero, 360, hex(p.accent, alpha: 0.3))
        glow(c, .zero, 220, tint(p.accent, 0.5, alpha: 0.95))
        c.restoreGState()
        glow(c, center, 90, CGColor(gray: 1, alpha: 1))
    }

    static func pulse(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 380, hex(p.accent, alpha: 0.28))
        let ring = outline(circle(center, 250), 34).subtracting(CGPath(rect: CGRect(x: 0, y: 480, width: 1024, height: 64), transform: nil))
        layer(c, offset: 0, blur: 30, color: hex(p.accent, alpha: 0.7)) {
            paint(c, ring, [hex(p.secondary), hex(p.accent), shade(p.accent, 0.25)], from: pt(300, 760), to: pt(720, 260))
        }
        let trace = CGMutablePath()
        trace.addLines(between: [pt(150, 512), pt(360, 512), pt(392, 552), pt(424, 512), pt(452, 512), pt(474, 476), pt(518, 740), pt(566, 300), pt(600, 512), pt(640, 512), pt(676, 568), pt(714, 512), pt(874, 512)])
        layer(c, offset: 0, blur: 36, color: hex(p.accent)) {
            stroke(c, trace, hex(0xFFFFFF), width: 32)
        }
        stroke(c, trace, tint(p.accent, 0.75), width: 10)
    }

    static func database(_ c: CGContext, _ p: IconPalette) {
        for index in 0..<3 {
            let bottom = 300 + CGFloat(index) * 128
            let side = CGPath(rect: CGRect(x: 297, y: bottom, width: 430, height: 98), transform: nil).union(ellipse(pt(512, bottom), 215, 64))
            let top = ellipse(pt(512, bottom + 98), 215, 64)
            layer(c, offset: -12, blur: 24, color: hex(0x134E4A, alpha: 0.35)) {
                paint(c, side, [shade(p.accent, 0.3), hex(p.accent), tint(p.accent, 0.25), shade(p.accent, 0.35)], from: pt(297, 0), to: pt(727, 0))
                paint(c, top, index == 2 ? [tint(p.secondary, 0.35), hex(p.secondary)] : [tint(p.accent, 0.6), tint(p.accent, 0.35)], from: pt(380, bottom + 160), to: pt(640, bottom + 40))
            }
            stroke(c, top, CGColor(gray: 1, alpha: 0.5), width: 4)
            fill(c, circle(pt(660, bottom + 26), 12), tint(p.secondary, 0.4))
            fill(c, rounded(CGRect(x: 360, y: bottom + 20, width: 90, height: 12), 6), CGColor(gray: 1, alpha: 0.35))
        }
    }

    static func globe(_ c: CGContext, _ p: IconPalette) {
        let sphere = circle(center, 240)
        let orbit = ellipse(.zero, 345, 80)
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: 0.95)
        stroke(c, orbit, hex(p.secondary, alpha: 0.35), width: 6)
        c.restoreGState()
        glow(c, center, 360, hex(p.accent, alpha: 0.25))
        layer(c, offset: -14, blur: 30, color: CGColor(gray: 0, alpha: 0.55)) {
            paintRadial(c, sphere, [tint(p.secondary, 0.4), hex(p.accent), shade(p.accent, 0.4), shade(p.accent, 0.7)], center: pt(430, 600), radius: 380)
        }
        c.saveGState()
        c.addPath(sphere)
        c.clip()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: -0.3)
        for index in 1..<3 {
            let radius = 240 * sin(CGFloat(index) * .pi / 6)
            stroke(c, ellipse(.zero, radius, 240), CGColor(gray: 1, alpha: 0.5), width: 7)
        }
        line(c, pt(0, -260), pt(0, 260), CGColor(gray: 1, alpha: 0.5), width: 7)
        for latitude in [-60, -30, 0, 30, 60] as [CGFloat] {
            let radius = 240 * cos(latitude * .pi / 180)
            stroke(c, ellipse(pt(0, 240 * sin(latitude * .pi / 180)), radius, radius * 0.16), CGColor(gray: 1, alpha: 0.5), width: 7)
        }
        c.restoreGState()
        stroke(c, sphere, tint(p.secondary, 0.4, alpha: 0.8), width: 6)
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: 0.95)
        c.clip(to: CGRect(x: -600, y: -600, width: 1200, height: 600))
        layer(c, offset: 0, blur: 16, color: hex(p.secondary)) {
            stroke(c, orbit, tint(p.secondary, 0.4), width: 8)
        }
        c.restoreGState()
        layer(c, offset: 0, blur: 24, color: hex(p.secondary)) {
            c.saveGState()
            c.translateBy(x: 512, y: 512)
            c.rotate(by: 0.95)
            fill(c, circle(pt(345 * cos(-2.2), 80 * sin(-2.2)), 26), hex(0xFFFFFF))
            c.restoreGState()
        }
    }

    static func flame(_ c: CGContext, _ p: IconPalette) {
        glow(c, pt(512, 430), 400, hex(p.accent, alpha: 0.35))
        dots(c, [(330, 700, 9), (700, 760, 7), (380, 820, 5), (660, 640, 6)], tint(p.secondary, 0.2, alpha: 0.85))
        layer(c, offset: 0, blur: 60, color: hex(p.accent, alpha: 0.9)) {
            paint(c, flamePath(base: pt(512, 236), width: 380, height: 560), [hex(0xFF8A1F), hex(p.accent), hex(0xD7261E)])
        }
        paint(c, flamePath(base: pt(512, 250), width: 270, height: 390), [hex(p.secondary), hex(0xFF9500)])
        paint(c, flamePath(base: pt(512, 262), width: 150, height: 220), [hex(0xFFFBEA), hex(0xFFE066)])
    }

    static func flamePath(base: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
        let w = width / 2
        let path = CGMutablePath()
        path.move(to: pt(base.x + w * 0.12, base.y + height))
        path.addCurve(to: pt(base.x + w, base.y + height * 0.32), control1: pt(base.x + w * 0.35, base.y + height * 0.72), control2: pt(base.x + w, base.y + height * 0.6))
        path.addCurve(to: base, control1: pt(base.x + w, base.y + height * 0.1), control2: pt(base.x + w * 0.55, base.y))
        path.addCurve(to: pt(base.x - w, base.y + height * 0.32), control1: pt(base.x - w * 0.55, base.y), control2: pt(base.x - w, base.y + height * 0.1))
        path.addCurve(to: pt(base.x - w * 0.55, base.y + height * 0.62), control1: pt(base.x - w, base.y + height * 0.45), control2: pt(base.x - w * 0.85, base.y + height * 0.55))
        path.addCurve(to: pt(base.x + w * 0.12, base.y + height), control1: pt(base.x - w * 0.5, base.y + height * 0.8), control2: pt(base.x - w * 0.2, base.y + height * 0.85))
        path.closeSubpath()
        return path
    }

    static func hourglass(_ c: CGContext, _ p: IconPalette) {
        let glass = CGMutablePath()
        glass.move(to: pt(392, 702))
        glass.addCurve(to: pt(500, 512), control1: pt(392, 592), control2: pt(500, 578))
        glass.addCurve(to: pt(392, 322), control1: pt(500, 446), control2: pt(392, 432))
        glass.addLine(to: pt(632, 322))
        glass.addCurve(to: pt(524, 512), control1: pt(632, 432), control2: pt(524, 446))
        glass.addCurve(to: pt(632, 702), control1: pt(524, 578), control2: pt(632, 592))
        glass.closeSubpath()
        layer(c, offset: -14, blur: 28, color: hex(p.secondary, alpha: 0.35)) {
            fill(c, glass, CGColor(gray: 1, alpha: 0.6))
            c.saveGState()
            c.addPath(glass)
            c.clip()
            let mound = CGMutablePath()
            mound.move(to: pt(380, 322))
            mound.addLine(to: pt(380, 350))
            mound.addCurve(to: pt(644, 350), control1: pt(450, 360), control2: pt(500, 440))
            mound.addLine(to: pt(644, 322))
            mound.closeSubpath()
            paint(c, CGPath(rect: CGRect(x: 380, y: 512, width: 264, height: 104), transform: nil).union(mound), [tint(p.accent, 0.3), hex(p.accent), shade(p.accent, 0.2)])
            line(c, pt(512, 516), pt(512, 380), hex(p.accent), width: 8, cap: .butt)
            c.restoreGState()
            stroke(c, glass, hex(p.secondary, alpha: 0.45), width: 6)
            line(c, pt(420, 670), pt(436, 600), CGColor(gray: 1, alpha: 0.85), width: 10)
            for x in [356, 646] as [CGFloat] {
                paint(c, rounded(CGRect(x: x, y: 300, width: 22, height: 424), 11), [tint(p.secondary, 0.25), shade(p.secondary, 0.3)], from: pt(x, 0), to: pt(x + 22, 0))
            }
            for y in [264, 704] as [CGFloat] {
                paint(c, rounded(CGRect(x: 318, y: y, width: 388, height: 56), 22), [tint(p.secondary, 0.3), hex(p.secondary), shade(p.secondary, 0.3)])
            }
        }
    }

    static func puzzle(_ c: CGContext, _ p: IconPalette) {
        c.translateBy(x: 488, y: 488)
        c.rotate(by: -0.1)
        let shape = rounded(CGRect(x: -175, y: -175, width: 350, height: 350), 34)
            .union(circle(pt(0, 214), 60)).union(circle(pt(214, 0), 60))
            .subtracting(circle(pt(-136, 0), 60)).subtracting(circle(pt(0, -136), 60))
        layer(c, offset: -16, blur: 30, color: hex(p.accent, alpha: 0.5)) {
            fill(c, shape.copy(using: [CGAffineTransform(translationX: 6, y: -22)])!, mix(p.accent, 0x3B0764, 0.55))
            paint(c, shape, [tint(p.accent, 0.15), hex(p.accent), hex(p.secondary)], from: pt(-175, 280), to: pt(280, -175))
        }
        c.saveGState()
        c.addPath(shape)
        c.clip()
        stroke(c, shape, CGColor(gray: 1, alpha: 0.35), width: 16)
        paint(c, CGPath(rect: CGRect(x: -300, y: 0, width: 600, height: 300), transform: nil), [CGColor(gray: 1, alpha: 0.25), CGColor(gray: 1, alpha: 0)])
        c.restoreGState()
    }

    static func ship(_ c: CGContext, _ p: IconPalette) {
        fill(c, wave(baseline: 372, amplitude: 14, length: 150, phase: 0.5), hex(p.secondary, alpha: 0.18))
        c.saveGState()
        c.translateBy(x: 512, y: 490)
        c.scaleBy(x: 0.9, y: 0.9)
        c.translateBy(x: -521, y: -437)
        let hull = CGMutablePath()
        hull.move(to: pt(196, 392))
        hull.addLine(to: pt(250, 262))
        hull.addLine(to: pt(740, 262))
        hull.addQuadCurve(to: pt(852, 420), control: pt(820, 290))
        hull.addLine(to: pt(196, 392))
        hull.closeSubpath()
        let palette: [UInt32] = [p.accent, p.secondary, 0xF1F5F9, 0xFACC15, 0xEF4444, 0x22C55E]
        layer(c, offset: -12, blur: 24, color: CGColor(gray: 0, alpha: 0.5)) {
            for (row, columns) in [(0, 5), (1, 4)] {
                for column in 0..<columns {
                    let box = CGRect(x: 262 + CGFloat(row) * 54 + CGFloat(column) * 108, y: 398 + CGFloat(row) * 78, width: 100, height: 72)
                    let color = palette[(column * 2 + row * 3) % palette.count]
                    paint(c, rounded(box, 6), [tint(color, 0.15), shade(color, 0.15)])
                    for rib in 1..<6 { line(c, pt(box.minX + CGFloat(rib) * 16.6, box.minY + 8), pt(box.minX + CGFloat(rib) * 16.6, box.maxY - 8), CGColor(gray: 0, alpha: 0.16), width: 4, cap: .butt) }
                }
            }
            paint(c, rounded(CGRect(x: 200, y: 386, width: 52, height: 220), 8), [hex(0xFFFFFF), hex(0xCBD5E1)])
            fill(c, rounded(CGRect(x: 190, y: 590, width: 72, height: 22), 6), hex(0xE2E8F0))
            fill(c, rounded(CGRect(x: 208, y: 548, width: 36, height: 18), 4), hex(0x0F2740))
            paint(c, hull, [hex(0x1F3B5C), hex(0x0B1F35)])
            c.saveGState()
            c.addPath(hull)
            c.clip()
            fill(c, CGPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 304), transform: nil), hex(p.accent))
            fill(c, CGPath(rect: CGRect(x: 0, y: 376, width: 1024, height: 60), transform: nil), CGColor(gray: 1, alpha: 0.85))
            c.restoreGState()
        }
        c.restoreGState()
        fill(c, wave(baseline: 334, amplitude: 14, length: 130, phase: 2.2), hex(p.secondary, alpha: 0.5))
        fill(c, wave(baseline: 290, amplitude: 12, length: 110, phase: 0.8), hex(0x0A3A5E))
    }

    static func crescent(_ c: CGContext, _ p: IconPalette) {
        dots(c, [(230, 800, 4), (300, 250, 3), (820, 250, 4), (850, 820, 3), (190, 520, 3)], CGColor(gray: 1, alpha: 0.6))
        let moon = circle(pt(474, 500), 260).subtracting(circle(pt(598, 600), 220))
        layer(c, offset: 0, blur: 70, color: hex(p.accent, alpha: 0.55)) {
            paint(c, moon, [hex(0xFFFBEB), hex(p.accent), hex(0xE0A93B)], from: pt(300, 700), to: pt(600, 260))
        }
        c.saveGState()
        c.addPath(moon)
        c.clip()
        for (x, y, r) in [(330, 560, 34), (400, 370, 24), (290, 430, 16), (500, 290, 18)] as [(CGFloat, CGFloat, CGFloat)] {
            fill(c, circle(pt(x, y), r), hex(0xB7791F, alpha: 0.2))
        }
        c.restoreGState()
        sparkles(c, [(672, 560, 52), (770, 720, 30), (760, 430, 22)], hex(0xFFFFFF))
        layer(c, offset: 0, blur: 16, color: hex(p.secondary)) {
            sparkles(c, [(620, 760, 22), (838, 560, 18)], tint(p.secondary, 0.3))
        }
    }

    static func target(_ c: CGContext, _ p: IconPalette) {
        let face = pt(492, 492)
        layer(c, offset: -14, blur: 30, color: hex(p.accent, alpha: 0.4)) {
            fill(c, circle(face, 292), hex(p.accent))
        }
        for (index, radius) in ([292, 234, 176, 118, 60] as [CGFloat]).enumerated() {
            paint(c, circle(face, radius), index.isMultiple(of: 2) ? [tint(p.accent, 0.12), shade(p.accent, 0.15)] : [hex(0xFFFFFF), hex(0xF1E4E7)], from: pt(face.x - radius, face.y + radius), to: pt(face.x + radius, face.y - radius))
        }
        fill(c, ellipse(pt(face.x + 6, face.y - 6), 22, 22), CGColor(gray: 0, alpha: 0.35))
        c.translateBy(x: face.x, y: face.y)
        c.rotate(by: .pi / 4)
        layer(c, offset: -10, blur: 16, color: CGColor(gray: 0, alpha: 0.35)) {
            line(c, pt(0, 0), pt(360, 0), hex(p.secondary), width: 20, cap: .butt)
            for side in [-1, 1] as [CGFloat] {
                paint(c, polygon([pt(250, side * 8), pt(300, side * 64), pt(370, side * 64), pt(330, side * 8)]), [tint(p.accent, 0.1), shade(p.accent, 0.3)])
            }
            fill(c, rounded(CGRect(x: 340, y: -14, width: 40, height: 28), 8), hex(p.secondary))
        }
    }

    static func bridge(_ c: CGContext, _ p: IconPalette) {
        c.saveGState()
        c.clip(to: CGRect(x: 0, y: 330, width: 1024, height: 700))
        glow(c, pt(512, 400), 330, hex(0xFFFFFF, alpha: 0.4))
        paint(c, circle(pt(512, 400), 175), [hex(0xFDE68A), hex(0xFB923C)])
        c.restoreGState()
        paint(c, CGPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 330), transform: nil), [mix(p.secondary, 0x6D28D9, 0.3), hex(p.secondary), shade(p.secondary, 0.4)])
        for (index, width) in ([280, 210, 150, 90] as [CGFloat]).enumerated() {
            fill(c, rounded(CGRect(x: 512 - width / 2, y: 300 - CGFloat(index) * 34, width: width, height: 10), 5), hex(0xFDBA74, alpha: 0.75 - CGFloat(index) * 0.12))
        }
        let spans: [(CGPoint, CGPoint, CGPoint)] = [(pt(100, 455), pt(226, 470), pt(352, 712)), (pt(352, 712), pt(512, 226), pt(672, 712)), (pt(672, 712), pt(798, 470), pt(924, 455))]
        layer(c, offset: -8, blur: 18, color: hex(p.secondary, alpha: 0.45)) {
            for (start, control, end) in spans {
                for x in stride(from: start.x + 26, to: end.x - 10, by: 26) {
                    let t = (x - start.x) / (end.x - start.x)
                    line(c, pt(x, 410), pt(x, (1 - t) * (1 - t) * start.y + 2 * t * (1 - t) * control.y + t * t * end.y), hex(p.accent, alpha: 0.85), width: 4, cap: .butt)
                }
                let cable = CGMutablePath()
                cable.move(to: start)
                cable.addQuadCurve(to: end, control: control)
                stroke(c, cable, hex(p.accent), width: 11)
            }
            for x in [352, 672] as [CGFloat] {
                for leg in [x - 36, x + 14] {
                    paint(c, CGPath(rect: CGRect(x: leg, y: 290, width: 22, height: 430), transform: nil), [tint(p.accent, 0.1), shade(p.accent, 0.25)], from: pt(leg, 0), to: pt(leg + 22, 0))
                }
                for y in [700, 600, 500] as [CGFloat] { fill(c, CGPath(rect: CGRect(x: x - 36, y: y, width: 72, height: 16), transform: nil), shade(p.accent, 0.1)) }
            }
            paint(c, CGPath(rect: CGRect(x: 80, y: 388, width: 864, height: 28), transform: nil), [tint(p.secondary, 0.15), shade(p.secondary, 0.2)])
        }
    }

    static func tesseract(_ c: CGContext, _ p: IconPalette) {
        glow(c, center, 380, hex(p.accent, alpha: 0.14))
        let outer = cube(scale: 190)
        let inner = cube(scale: 92)
        c.setBlendMode(.plusLighter)
        layer(c, offset: 0, blur: 24, color: hex(p.secondary, alpha: 0.8)) {
            for index in 0..<8 { line(c, outer[index].0, inner[index].0, mix(p.accent, p.secondary, 0.5, alpha: 0.6), width: 8) }
            for (from, to) in cubeEdges { line(c, inner[from].0, inner[to].0, hex(p.secondary), width: 13) }
        }
        layer(c, offset: 0, blur: 30, color: hex(p.accent, alpha: 0.9)) {
            for (from, to) in cubeEdges {
                line(c, outer[from].0, outer[to].0, hex(p.accent, alpha: (outer[from].1 + outer[to].1) < 0 ? 0.6 : 1), width: 18)
            }
        }
        c.setBlendMode(.normal)
        for (point, _) in outer { fill(c, circle(point, 13), tint(p.accent, 0.6)) }
        for (point, _) in inner { fill(c, circle(point, 9), tint(p.secondary, 0.6)) }
    }

    static var cubeEdges: [(Int, Int)] {
        (0..<8).flatMap { index in [1, 2, 4].compactMap { bit in index & bit == 0 ? (index, index | bit) : nil } }
    }

    static func cube(scale: CGFloat) -> [(CGPoint, CGFloat)] {
        (0..<8).map { index in
            let x: CGFloat = index & 1 == 0 ? -1 : 1
            let y: CGFloat = index & 2 == 0 ? -1 : 1
            let z: CGFloat = index & 4 == 0 ? -1 : 1
            let yaw: CGFloat = 0.62
            let pitch: CGFloat = 0.5
            let turned = z * cos(yaw) - x * sin(yaw)
            return (pt(512 + (x * cos(yaw) + z * sin(yaw)) * scale, 512 + (y * cos(pitch) - turned * sin(pitch)) * scale), y * sin(pitch) + turned * cos(pitch))
        }
    }

    static func shadow(_ context: CGContext, offset: CGSize, blur: CGFloat, color: CGColor?) {
        let scale = hypot(context.ctm.a, context.ctm.b)
        context.setShadow(offset: CGSize(width: offset.width * scale, height: offset.height * scale), blur: blur * scale, color: color)
    }

    static func layer(_ c: CGContext, offset: CGFloat, blur: CGFloat, color: CGColor, _ body: () -> Void) {
        c.saveGState()
        shadow(c, offset: CGSize(width: 0, height: offset), blur: blur, color: color)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        c.endTransparencyLayer()
        c.restoreGState()
    }

    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> CGColor {
        mix(value, value, 0, alpha: alpha)
    }

    static func mix(_ from: UInt32, _ to: UInt32, _ amount: CGFloat, alpha: CGFloat = 1) -> CGColor {
        func channel(_ shift: UInt32) -> CGFloat {
            (CGFloat((from >> shift) & 0xFF) * (1 - amount) + CGFloat((to >> shift) & 0xFF) * amount) / 255
        }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: alpha)
    }

    static func tint(_ value: UInt32, _ amount: CGFloat, alpha: CGFloat = 1) -> CGColor {
        mix(value, 0xFFFFFF, amount, alpha: alpha)
    }

    static func shade(_ value: UInt32, _ amount: CGFloat, alpha: CGFloat = 1) -> CGColor {
        mix(value, 0x000000, amount, alpha: alpha)
    }

    static func noise(_ seed: Int) -> CGFloat {
        let value = sin(CGFloat(seed) * 12.9898) * 43758.5453
        return value - floor(value)
    }

    static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    static func polar(_ origin: CGPoint, _ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        pt(origin.x + cos(angle) * radius, origin.y + sin(angle) * radius)
    }

    static func hexagon(center: CGPoint, radius: CGFloat, rotation: CGFloat) -> CGPath {
        polygon((0..<6).map { polar(center, radius, rotation + CGFloat($0) * .pi / 3) })
    }

    static func polygon(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        ellipse(center, radius, radius)
    }

    static func ellipse(_ center: CGPoint, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2), transform: nil)
    }

    static func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    static func arc(_ center: CGPoint, _ radius: CGFloat, start: CGFloat, end: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        return path
    }

    static func wedge(_ center: CGPoint, _ radius: CGFloat, start: CGFloat, end: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        path.closeSubpath()
        return path
    }

    static func outline(_ path: CGPath, _ width: CGFloat) -> CGPath {
        path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
    }

    static func wave(baseline: CGFloat, amplitude: CGFloat, length: CGFloat, phase: CGFloat) -> CGPath {
        polygon([pt(80, 0)] + stride(from: 80, through: 944, by: 8).map { pt($0, baseline + sin($0 / length * 2 * .pi + phase) * amplitude) } + [pt(944, 0)])
    }

    static func sparkle(_ center: CGPoint, _ size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: polar(center, size, 0))
        for index in 1...4 {
            path.addQuadCurve(to: polar(center, size, CGFloat(index) * .pi / 2), control: polar(center, size * 0.14, CGFloat(index) * .pi / 2 - .pi / 4))
        }
        path.closeSubpath()
        return path
    }

    static func sparkles(_ c: CGContext, _ items: [(CGFloat, CGFloat, CGFloat)], _ color: CGColor) {
        for (x, y, size) in items { fill(c, sparkle(pt(x, y), size), color) }
    }

    static func dots(_ c: CGContext, _ items: [(CGFloat, CGFloat, CGFloat)], _ color: CGColor) {
        for (x, y, radius) in items { fill(c, circle(pt(x, y), radius), color) }
    }

    static func fill(_ context: CGContext, _ path: CGPath, _ color: CGColor) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    static func stroke(_ context: CGContext, _ path: CGPath, _ color: CGColor, width: CGFloat) {
        context.addPath(path)
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.strokePath()
    }

    static func line(_ c: CGContext, _ from: CGPoint, _ to: CGPoint, _ color: CGColor, width: CGFloat, cap: CGLineCap = .round) {
        c.saveGState()
        c.move(to: from)
        c.addLine(to: to)
        c.setStrokeColor(color)
        c.setLineWidth(width)
        c.setLineCap(cap)
        c.strokePath()
        c.restoreGState()
    }

    static func paint(_ c: CGContext, _ path: CGPath, _ colors: [CGColor], from: CGPoint? = nil, to: CGPoint? = nil) {
        let box = path.boundingBoxOfPath
        c.saveGState()
        c.addPath(path)
        c.clip()
        linearGradient(c, colors: colors, from: from ?? pt(box.midX, box.maxY), to: to ?? pt(box.midX, box.minY))
        c.restoreGState()
    }

    static func paintRadial(_ c: CGContext, _ path: CGPath, _ colors: [CGColor], center: CGPoint, radius: CGFloat) {
        c.saveGState()
        c.addPath(path)
        c.clip()
        radialGradient(c, colors: colors, center: center, radius: radius)
        c.restoreGState()
    }

    static func glow(_ c: CGContext, _ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color, color.copy(alpha: 0)!] as CFArray, locations: nil) else { return }
        c.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    static func linearGradient(_ context: CGContext, colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    static func radialGradient(_ context: CGContext, colors: [CGColor], center: CGPoint, radius: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil) else { return }
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
    }
}
