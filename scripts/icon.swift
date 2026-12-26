// Draws Padlark's icon into an .iconset directory: a trackpad with its two edge
// sliders, three buttons and a drawn stroke, in graphite, white and black.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw() {   // on a 1024 point canvas
    let background = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(white: 0.09, alpha: 1),
               ending: NSColor(white: 0.27, alpha: 1))!.draw(in: background, angle: 90)

    func fill(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    fill(NSRect(x: 182, y: 272, width: 660, height: 480), 56, NSColor(white: 0.97, alpha: 1))
    let zone = NSColor(white: 0, alpha: 0.17)
    for index in 0..<3 { fill(NSRect(x: 214 + index * 204, y: 640, width: 188, height: 80), 24, zone) }
    fill(NSRect(x: 214, y: 304, width: 72, height: 312), 30, zone)
    fill(NSRect(x: 738, y: 304, width: 72, height: 312), 30, zone)

    let stroke = NSBezierPath()
    stroke.move(to: NSPoint(x: 370, y: 390))
    stroke.curve(to: NSPoint(x: 512, y: 540), controlPoint1: NSPoint(x: 430, y: 390), controlPoint2: NSPoint(x: 440, y: 540))
    stroke.curve(to: NSPoint(x: 654, y: 430), controlPoint1: NSPoint(x: 590, y: 540), controlPoint2: NSPoint(x: 590, y: 430))
    stroke.lineWidth = 40
    stroke.lineCapStyle = .round
    NSColor(white: 0.08, alpha: 1).set()
    stroke.stroke()
    fill(NSRect(x: 618, y: 394, width: 72, height: 72), 36, NSColor(white: 0.08, alpha: 1))
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        draw()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
