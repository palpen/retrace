import AppKit

// Run from the project root with 'swift scripts/Icon.swift' to regenerate the icon set.
let output = URL(fileURLWithPath: ".build/Retrace.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let c = NSGraphicsContext.current!.cgContext
        c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 185, yRadius: 185)
        c.setShadow(offset: CGSize(width: 0, height: -15), blur: 26,
                    color: NSColor.black.withAlphaComponent(0.28).cgColor)
        NSColor.systemIndigo.setFill()
        tile.fill()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        let violet = NSColor(srgbRed: 0.52, green: 0.46, blue: 1, alpha: 1)
        let blue = NSColor(srgbRed: 0.16, green: 0.10, blue: 0.55, alpha: 1)
        NSGradient(starting: blue, ending: violet)!.draw(in: tile, angle: 68)
        NSColor.white.withAlphaComponent(0.25).setStroke()
        tile.lineWidth = 6
        tile.stroke()

        // A backtracking arrow inside a magnifying lens.
        c.setShadow(offset: CGSize(width: 0, height: -9), blur: 16,
                    color: NSColor.black.withAlphaComponent(0.24).cgColor)
        let lens = NSBezierPath(ovalIn: NSRect(x: 262, y: 349, width: 422, height: 422))
        NSColor.white.setStroke()
        lens.lineWidth = 73
        lens.stroke()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 625, y: 408))
        handle.line(to: NSPoint(x: 753, y: 280))
        handle.lineCapStyle = .round
        handle.lineWidth = 89
        handle.stroke()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 457, y: 644))
        arrow.line(to: NSPoint(x: 378, y: 565))
        arrow.line(to: NSPoint(x: 457, y: 486))
        arrow.move(to: NSPoint(x: 390, y: 565))
        arrow.line(to: NSPoint(x: 507, y: 565))
        arrow.curve(to: NSPoint(x: 575, y: 505),
                    controlPoint1: NSPoint(x: 552, y: 565), controlPoint2: NSPoint(x: 575, y: 548))
        arrow.lineJoinStyle = .round
        arrow.lineCapStyle = .round
        arrow.lineWidth = 46
        NSColor(srgbRed: 0.70, green: 0.99, blue: 0.94, alpha: 1).setStroke()
        arrow.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let path = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: path)
    }
}
