import Foundation
import HexoArt

let arguments = CommandLine.arguments.dropFirst()
guard let output = arguments.first else {
    FileHandle.standardError.write(Data("usage: IconGen <output-dir> [default-style]\n".utf8))
    exit(64)
}
let outputURL = URL(fileURLWithPath: output, isDirectory: true)
let defaultStyle = arguments.dropFirst().first.flatMap(IconStyle.init(rawValue:)) ?? .graphite
let fileManager = FileManager.default
try fileManager.createDirectory(at: outputURL, withIntermediateDirectories: true)

for style in IconStyle.allCases {
    guard let data = IconArtwork.pngData(style, size: 1024) else {
        FileHandle.standardError.write(Data("failed to render \(style.rawValue)\n".utf8))
        exit(1)
    }
    try data.write(to: outputURL.appendingPathComponent("AppIcon-\(style.rawValue).png"))
}

let iconset = outputURL.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? fileManager.removeItem(at: iconset)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        guard let data = IconArtwork.pngData(defaultStyle, size: base * scale) else { exit(1) }
        try data.write(to: iconset.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}
print("Rendered \(IconStyle.allCases.count) icons to \(outputURL.path)")
