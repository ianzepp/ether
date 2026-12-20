import AppKit
import Foundation

// Three offset build layers on a dark rounded tile.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
func rgb(_ value: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
        blue: CGFloat(value & 255) / 255, alpha: 1)
}
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = points * scale
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 52, y: 52, width: 920, height: 920), xRadius: 205, yRadius: 205)
        NSGradient(starting: rgb(0x111923), ending: rgb(0x314358))!.draw(in: tile, angle: 70)
        rgb(0x495d70).setStroke()
        tile.lineWidth = 6
        tile.stroke()
        for (i, h) in [84, 220, 356, 490, 310, 570, 340, 172, 88].enumerated() {
            let rect = NSRect(x: CGFloat(184 + i * 76), y: CGFloat(512 - h / 2), width: 48, height: CGFloat(h))
            let bar = NSBezierPath(roundedRect: rect, xRadius: 24, yRadius: 24)
            NSGradient(starting: rgb(0x43A5F9), ending: rgb(0x62FFCB))!.draw(in: bar, angle: 88)
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name))
    }
}
