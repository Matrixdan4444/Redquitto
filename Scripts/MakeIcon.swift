import AppKit

func iconPNG(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 100, y: CGFloat(pixels) / 100)

    let tile = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 86, height: 86), xRadius: 22, yRadius: 22)
    NSGradient(starting: NSColor(srgbRed: 0.22, green: 0.24, blue: 0.30, alpha: 1),
               ending: NSColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1))!.draw(in: tile, angle: -90)
    let button = NSBezierPath(ovalIn: NSRect(x: 22, y: 22, width: 56, height: 56))
    NSGradient(starting: NSColor(srgbRed: 1, green: 0.39, blue: 0.38, alpha: 1),
               ending: NSColor(srgbRed: 0.79, green: 0.12, blue: 0.21, alpha: 1))!.draw(in: button, angle: -90)
    NSColor.white.setStroke()
    let mark = NSBezierPath()
    mark.lineWidth = 5.5
    mark.lineCapStyle = .round
    mark.move(to: NSPoint(x: 41, y: 41))
    mark.line(to: NSPoint(x: 59, y: 59))
    mark.move(to: NSPoint(x: 59, y: 41))
    mark.line(to: NSPoint(x: 41, y: 59))
    mark.stroke()
    NSGraphicsContext.restoreGraphicsState()

    return bitmap.representation(using: .png, properties: [:])!
}

func chunk(type: String, payload: Data) -> Data {
    var data = Data(type.utf8)
    let length = UInt32(payload.count + 8).bigEndian
    withUnsafeBytes(of: length) { data.append(contentsOf: $0) }
    data.append(payload)
    return data
}

let representations = [
    ("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024)
]
var contents = Data()
for (type, pixels) in representations {
    contents.append(chunk(type: type, payload: iconPNG(pixels: pixels)))
}
try chunk(type: "icns", payload: contents).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
