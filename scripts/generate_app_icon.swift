import Foundation

// Regenerate AppIcon.icns from the editable vector artwork:
// swift scripts/generate_app_icon.swift .build/AppIcon.iconset Sources/DM7SystemEQ/Resources/AppIcon.svg
let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let representations: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]

for (size, filename) in representations {
    let renderer = Process()
    renderer.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    renderer.arguments = ["rsvg-convert", "--width", "\(size)", "--height", "\(size)",
                          "--output", iconsetURL.appendingPathComponent(filename).path, sourceURL.path]
    try renderer.run()
    renderer.waitUntilExit()
    guard renderer.terminationStatus == 0 else {
        throw NSError(domain: "DM7Icon", code: Int(renderer.terminationStatus),
                      userInfo: [NSLocalizedDescriptionKey: "SVG rendering failed"])
    }
}
