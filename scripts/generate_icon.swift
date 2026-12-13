import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift scripts/generate_icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024
let rect = NSRect(x: 0, y: 0, width: size, height: size)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to create bitmap representation\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = context

let cg = context.cgContext

// Скругленный квадрат иконки в стиле macOS.
let iconInset: CGFloat = 64
let iconRect = rect.insetBy(dx: iconInset, dy: iconInset)
let outerPath = NSBezierPath(roundedRect: iconRect, xRadius: 196, yRadius: 196)
outerPath.addClip()

let bgGradient = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [
        NSColor(srgbRed: 0.08, green: 0.21, blue: 0.44, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.06, green: 0.45, blue: 0.72, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.16, green: 0.67, blue: 0.80, alpha: 1.0).cgColor
    ] as CFArray,
    locations: [0.0, 0.55, 1.0]
)
if let bgGradient {
    cg.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
        end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
        options: []
    )
}

// Легкая внутренняя рамка.
let borderPath = NSBezierPath(roundedRect: iconRect.insetBy(dx: 4, dy: 4), xRadius: 192, yRadius: 192)
borderPath.lineWidth = 8
NSColor.white.withAlphaComponent(0.28).setStroke()
borderPath.stroke()

// Две парящие панели (концепция двухпанельного менеджера).
let panelWidth: CGFloat = 330
let panelHeight: CGFloat = 520
let panelY: CGFloat = 252
let leftPanelRect = NSRect(x: 158, y: panelY, width: panelWidth, height: panelHeight)
let rightPanelRect = NSRect(x: 536, y: panelY, width: panelWidth, height: panelHeight)

func drawPanel(_ panelRect: NSRect, accent: NSColor) {
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 22
    shadow.set()

    let path = NSBezierPath(roundedRect: panelRect, xRadius: 42, yRadius: 42)
    NSColor.white.withAlphaComponent(0.92).setFill()
    path.fill()

    NSShadow().set()
    path.lineWidth = 6
    NSColor.white.withAlphaComponent(0.98).setStroke()
    path.stroke()

    let headerRect = NSRect(
        x: panelRect.minX + 28,
        y: panelRect.maxY - 82,
        width: panelRect.width - 56,
        height: 44
    )
    let headerPath = NSBezierPath(roundedRect: headerRect, xRadius: 14, yRadius: 14)
    accent.withAlphaComponent(0.22).setFill()
    headerPath.fill()

    for index in 0..<5 {
        let rowY = panelRect.maxY - 156 - CGFloat(index) * 68
        let dotRect = NSRect(x: panelRect.minX + 34, y: rowY + 4, width: 32, height: 24)
        let dotPath = NSBezierPath(roundedRect: dotRect, xRadius: 6, yRadius: 6)
        (index < 2 ? accent : NSColor.systemGray.withAlphaComponent(0.45)).setFill()
        dotPath.fill()

        let barWidth = panelRect.width - 122 - CGFloat((index % 3) * 28)
        let barRect = NSRect(x: panelRect.minX + 82, y: rowY + 8, width: barWidth, height: 16)
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.16, green: 0.24, blue: 0.36, alpha: index < 2 ? 0.85 : 0.45).setFill()
        barPath.fill()
    }
}

drawPanel(leftPanelRect, accent: NSColor(srgbRed: 0.10, green: 0.48, blue: 0.94, alpha: 1.0))
drawPanel(rightPanelRect, accent: NSColor(srgbRed: 0.08, green: 0.68, blue: 0.60, alpha: 1.0))

// Двусторонняя стрелка обмена между панелями.
let arrowBadge = NSRect(x: 458, y: 458, width: 108, height: 108)
let badgePath = NSBezierPath(ovalIn: arrowBadge)
NSColor(srgbRed: 0.08, green: 0.22, blue: 0.42, alpha: 0.96).setFill()
badgePath.fill()
badgePath.lineWidth = 6
NSColor.white.withAlphaComponent(0.95).setStroke()
badgePath.stroke()

let arrowPath = NSBezierPath()
arrowPath.move(to: NSPoint(x: 484, y: 526))
arrowPath.line(to: NSPoint(x: 540, y: 526))
arrowPath.line(to: NSPoint(x: 526, y: 540))
arrowPath.move(to: NSPoint(x: 540, y: 498))
arrowPath.line(to: NSPoint(x: 484, y: 498))
arrowPath.line(to: NSPoint(x: 498, y: 484))
arrowPath.lineWidth = 9
arrowPath.lineCapStyle = .round
arrowPath.lineJoinStyle = .round
NSColor.white.setStroke()
arrowPath.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG data\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try pngData.write(to: outputURL)
print("Generated icon PNG at \(outputPath)")
