import AppKit

// After changing the production icon, run from the repo root with a local
// Release build. No app launch, signing identity or user preferences needed.
// swift scripts/capture_app_icon.swift "/path/to/Release/ShortcutCycle.app"
guard CommandLine.arguments.count == 2,
      let app = Bundle(path: CommandLine.arguments[1]),
      app.bundleIdentifier == "com.xcv58.ShortcutCycle",
      app.url(forResource: "AppIcon", withExtension: "icns") != nil else {
    fputs("Expected the path to a Release build of ShortcutCycle.app.\n", stderr)
    exit(1)
}

// Ask macOS for the same masked icon it supplies to the menu bar at 28pt @2x.
let icon = NSWorkspace.shared.icon(forFile: app.bundlePath)
icon.size = NSSize(width: 28, height: 28)
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 56, pixelsHigh: 56, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
) else { exit(1) }
bitmap.size = icon.size
guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
icon.draw(in: NSRect(origin: .zero, size: icon.size))
NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("ShortcutCycle/ShortcutCycle/Resources/ScreenshotAppIcon.png")
try png.write(to: output, options: .atomic)
