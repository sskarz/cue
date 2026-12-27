#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO

// Draws Aere Cue's app icon (Icon A: "Cue + Scribble Cursor") and writes every
// icon file made from it. Run it from the repo root:
//
//     swift scripts/generate_icon.swift
//
// On 1024-point coordinates with (0, 0) at the top left:
// - Regular cut (>= 48 px): warm dot-grid paper tile, tilted vertical Cue index card
//   with hard 50% checkerboard shadow, and a bold hand-drawn Aere Scribble pointer
//   cursor with a cursor-red click ring in the lower-right foreground.
// - Small cut (< 48 px, including linux/resources/tray.png): clean paper tile without
//   dots or checkerboard shadows and bolder strokes so it stays crisp with zero moiré.
//
// Mac files keep the usual margin and soft drop shadow around the tile; Windows and
// Linux files fill the whole square.

enum Palette {
    static var variant = "light"
    static var paper: UInt32 { variant == "dark" ? 0x1A1C21 : variant == "tinted" ? 0x241B1C : 0xF7F5EF }
    static var card: UInt32 { variant == "dark" ? 0x262931 : variant == "tinted" ? 0x2F2325 : 0xFFFDF8 }
    static var ink: UInt32 { variant == "dark" ? 0xF4F1EA : variant == "tinted" ? 0xF7D4D4 : 0x151515 }
    static var dots: UInt32 { variant == "dark" ? 0x30343E : variant == "tinted" ? 0x3E2D2F : 0xD9D5CB }
    static var accent: UInt32 { variant == "dark" ? 0xFF6B6B : variant == "tinted" ? 0xFF7575 : 0xC92A2A }
    static var squircleEdge: UInt32 { variant == "dark" ? 0x363A45 : variant == "tinted" ? 0x5A3A3D : 0xCFCAC0 }
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
        green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// A square with continuous corners, like macOS system icons.
let tile: CGPath = {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 671.8, y: 0))
    let curves: [[CGFloat]] = [
        [773.21, 0, 823.92, 0, 878.5, 17.26], [938.1, 38.95, 985.05, 85.9, 1006.74, 145.5],
        [1024, 200.08, 1024, 250.79, 1024, 352.2], [1024, 671.8],
        [1024, 773.21, 1024, 823.92, 1006.74, 878.5], [985.05, 938.1, 938.1, 985.05, 878.5, 1006.74],
        [823.92, 1024, 773.21, 1024, 671.8, 1024], [352.2, 1024],
        [250.79, 1024, 200.08, 1024, 145.5, 1006.74], [85.9, 985.05, 38.95, 938.1, 17.26, 878.5],
        [0, 823.92, 0, 773.21, 0, 671.8], [0, 352.2],
        [0, 250.79, 0, 200.08, 17.26, 145.5], [38.95, 85.9, 85.9, 38.95, 145.5, 17.26],
        [200.08, 0, 250.79, 0, 352.2, 0]
    ]
    for c in curves {
        if c.count == 2 {
            path.addLine(to: CGPoint(x: c[0], y: c[1]))
        } else {
            path.addCurve(
                to: CGPoint(x: c[4], y: c[5]),
                control1: CGPoint(x: c[0], y: c[1]),
                control2: CGPoint(x: c[2], y: c[3])
            )
        }
    }
    path.closeSubpath()
    return path
}()

/// Canonical vertical Cue index card from Aere Browser's `FirstRunDrawing.swift` (tilted -6°).
let cueCardPath: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 180.4, y: 357.8))
    p.addLine(to: CGPoint(x: 735.3, y: 299.5))
    p.addCurve(to: CGPoint(x: 862.8, y: 402.7), control1: CGPoint(x: 799, y: 292.8), control2: CGPoint(x: 856.1, y: 339))
    p.addLine(to: CGPoint(x: 938.9, y: 1126.7))
    p.addCurve(to: CGPoint(x: 835.6, y: 1254.2), control1: CGPoint(x: 945.6, y: 1190.4), control2: CGPoint(x: 899.4, y: 1247.5))
    p.addLine(to: CGPoint(x: 280.7, y: 1312.5))
    p.addCurve(to: CGPoint(x: 153.2, y: 1209.3), control1: CGPoint(x: 217, y: 1319.2), control2: CGPoint(x: 159.9, y: 1273))
    p.addLine(to: CGPoint(x: 77.1, y: 485.3))
    p.addCurve(to: CGPoint(x: 180.4, y: 357.8), control1: CGPoint(x: 70.4, y: 421.6), control2: CGPoint(x: 116.6, y: 364.5))
    p.closeSubpath()
    return p
}()

/// Bold edge-to-edge cursor-red top rule inside the Cue card.
let cueRulePath: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 80.0, y: 549.4))
    p.addLine(to: CGPoint(x: 874.0, y: 465.9))
    return p
}()

/// Hand-drawn Aere Scribble pointer cursor from artifact `a5`.
let scribbleArrowPath: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 28, y: 24))
    p.addLine(to: CGPoint(x: 34, y: 234))
    p.addCurve(to: CGPoint(x: 53, y: 241), control1: CGPoint(x: 34, y: 244), control2: CGPoint(x: 46, y: 249))
    p.addLine(to: CGPoint(x: 103, y: 186))
    p.addLine(to: CGPoint(x: 138, y: 260))
    p.addCurve(to: CGPoint(x: 163, y: 268), control1: CGPoint(x: 143, y: 270), control2: CGPoint(x: 154, y: 273))
    p.addLine(to: CGPoint(x: 188, y: 255))
    p.addCurve(to: CGPoint(x: 195, y: 229), control1: CGPoint(x: 197, y: 250), control2: CGPoint(x: 200, y: 239))
    p.addLine(to: CGPoint(x: 160, y: 155))
    p.addLine(to: CGPoint(x: 228, y: 147))
    p.addCurve(to: CGPoint(x: 234, y: 126), control1: CGPoint(x: 238, y: 146), control2: CGPoint(x: 242, y: 133))
    p.addLine(to: CGPoint(x: 46, y: 15))
    p.addCurve(to: CGPoint(x: 28, y: 24), control1: CGPoint(x: 38, y: 10), control2: CGPoint(x: 28, y: 15))
    p.closeSubpath()
    return p
}()

/// Fills the currently clipped region with a crisp 50% ink checkerboard shadow.
func fillCheckerboard(in context: CGContext, cellSize: CGFloat, bounds: CGRect, fillColor: CGColor) {
    context.saveGState()
    context.setFillColor(fillColor)
    let startX = floor(bounds.minX / cellSize) * cellSize
    let startY = floor(bounds.minY / cellSize) * cellSize
    var row = Int(floor(startY / cellSize))
    var y = startY
    while y < bounds.maxY {
        var col = Int(floor(startX / cellSize))
        var x = startX
        while x < bounds.maxX {
            if (row + col) & 1 == 0 {
                context.fill(CGRect(x: x, y: y, width: cellSize, height: cellSize))
            }
            x += cellSize
            col += 1
        }
        y += cellSize
        row += 1
    }
    context.restoreGState()
}

func drawCueEyes(in context: CGContext) {
    let eyes: [(cx: CGFloat, cy: CGFloat, hx: CGFloat, hy: CGFloat)] = [
        (347.0, 766.6, 366.3, 720.3),
        (657.3, 734.0, 676.6, 687.7)
    ]
    let angle = -6.0 * CGFloat.pi / 180.0
    for eye in eyes {
        context.saveGState()
        context.translateBy(x: eye.cx, y: eye.cy)
        context.rotate(by: angle)
        context.setFillColor(color(Palette.ink))
        context.fillEllipse(in: CGRect(x: -98, y: -126, width: 196, height: 252))
        context.restoreGState()

        context.setFillColor(color(Palette.card))
        context.fillEllipse(in: CGRect(x: eye.hx - 46, y: eye.hy - 46, width: 92, height: 92))
    }
}

func drawDotGrid(in context: CGContext) {
    let pitch: CGFloat = 76
    let radius: CGFloat = 4.9
    context.setFillColor(color(Palette.dots))
    var y: CGFloat = 38
    while y < 1024 {
        var x: CGFloat = 38
        while x < 1024 {
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            x += pitch
        }
        y += pitch
    }
}

func drawIconA(in context: CGContext, isSmall: Bool) {
    context.saveGState()
    context.addPath(tile)
    context.clip()

    // Warm paper background
    context.setFillColor(color(Palette.paper))
    context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    // Subtle 18pt-proportion dot grid (omitted on small cut for clarity)
    if !isSmall {
        drawDotGrid(in: context)
    }

    // --- Vertical Cue Index Card (left-of-center, tilted -6°) ---
    context.saveGState()
    if isSmall {
        context.translateBy(x: 24, y: -90)
        context.scaleBy(x: 0.67, y: 0.67)
    } else {
        context.translateBy(x: 34, y: -74)
        context.scaleBy(x: 0.65, y: 0.65)
    }

    // Hard 50% checkerboard offset shadow on regular cut
    if !isSmall {
        context.saveGState()
        context.translateBy(x: 48, y: 46)
        context.addPath(cueCardPath)
        context.clip()
        fillCheckerboard(
            in: context,
            cellSize: 16,
            bounds: cueCardPath.boundingBoxOfPath.insetBy(dx: -20, dy: -20),
            fillColor: color(Palette.ink, alpha: 0.85)
        )
        context.restoreGState()
    }

    // Card fill
    context.addPath(cueCardPath)
    context.setFillColor(color(Palette.card))
    context.fillPath()

    // Bold edge-to-edge cursor-red top rule, clipped cleanly inside the card
    context.saveGState()
    context.addPath(cueCardPath)
    context.clip()
    context.addPath(cueRulePath)
    context.setStrokeColor(color(Palette.accent))
    context.setLineWidth(isSmall ? 84 : 68)
    context.setLineCap(.butt)
    context.strokePath()
    context.restoreGState()

    // Bold ink card outline
    context.addPath(cueCardPath)
    context.setStrokeColor(color(Palette.ink))
    context.setLineWidth(isSmall ? 74 : 58)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.strokePath()

    // Big vertical oval eyes + crisp paper highlights
    drawCueEyes(in: context)
    context.restoreGState()

    // --- Cursor-Red Click Ring (at the pointer tip, behind the cursor body) ---
    let tip = isSmall ? CGPoint(x: 628, y: 582) : CGPoint(x: 638, y: 576)
    let arrowScale: CGFloat = isSmall ? 1.66 : 1.56
    let ringRadius: CGFloat = isSmall ? 88 : 84
    context.saveGState()
    context.setStrokeColor(color(Palette.accent))
    context.setLineWidth(isSmall ? 34 : 26)
    context.setLineCap(.round)
    context.strokeEllipse(in: CGRect(
        x: tip.x - ringRadius,
        y: tip.y - ringRadius,
        width: ringRadius * 2,
        height: ringRadius * 2
    ))
    context.restoreGState()

    // --- Bold Hand-Drawn Aere Scribble Pointer Cursor (lower-right foreground) ---
    let localTip = CGPoint(x: 34, y: 21)
    let arrowOrigin = CGPoint(x: tip.x - localTip.x * arrowScale, y: tip.y - localTip.y * arrowScale)
    context.saveGState()
    context.translateBy(x: arrowOrigin.x, y: arrowOrigin.y)
    context.scaleBy(x: arrowScale, y: arrowScale)

    // Hard 50% checkerboard offset shadow on regular cut
    if !isSmall {
        context.saveGState()
        context.translateBy(x: 16, y: 15)
        context.addPath(scribbleArrowPath)
        context.clip()
        fillCheckerboard(
            in: context,
            cellSize: 6.5,
            bounds: scribbleArrowPath.boundingBoxOfPath.insetBy(dx: -10, dy: -10),
            fillColor: color(Palette.ink, alpha: 0.88)
        )
        context.restoreGState()
    }

    // Cursor body fill & bold ink outline
    context.addPath(scribbleArrowPath)
    context.setFillColor(color(Palette.card))
    context.fillPath()

    context.addPath(scribbleArrowPath)
    context.setStrokeColor(color(Palette.ink))
    context.setLineWidth(isSmall ? 23 : 18)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.strokePath()
    context.restoreGState()

    // Clean rim around the squircle tile
    context.addPath(tile)
    context.setStrokeColor(color(isSmall ? Palette.ink : Palette.squircleEdge))
    // Stroke is clipped to tile interior, so double the desired visible border width.
    context.setLineWidth(isSmall ? 56 : 32)
    context.strokePath()

    context.restoreGState()
}

func png(size: Int, macMargin: Bool) -> Data {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    var scale = CGFloat(size) / 1024
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)
    let isSmall = size < 48
    if macMargin {
        context.setShadow(
            offset: CGSize(width: 0, height: -12 * scale),
            blur: 28 * scale,
            color: color(0x000000, alpha: 0.24)
        )
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: 0.8047, y: 0.8047)
        scale *= 0.8047
        drawIconA(in: context, isSmall: isSmall)
        context.endTransparencyLayer()
    } else {
        drawIconA(in: context, isSmall: isSmall)
    }

    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination), "The image could not be written as a PNG")
    return data as Data
}

func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value) { Data($0) } }

/// A Mac icon file, written by Apple's own tool. It has no 16 and 32 px pictures for screens that are not Retina: macOS
/// makes those from the larger ones. Given its own, it draws a PNG as coloured noise and puts a grey plate behind the rest.
func icns() throws -> Data {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cue-icon-\(UUID().uuidString)")
    let iconset = folder.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for points in [16, 32, 128, 256, 512] {
        if points > 32 {
            try png(size: points, macMargin: true).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
        }
        try png(size: points * 2, macMargin: true).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
    }
    let result = folder.appendingPathComponent("AppIcon.icns")
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", result.path]
    try tool.run()
    tool.waitUntilExit()
    precondition(tool.terminationStatus == 0, "iconutil could not write the Mac icon")
    return try Data(contentsOf: result)
}

/// A Windows icon file: one PNG per size.
func ico() -> Data {
    let sizes = [16, 24, 32, 48, 64, 128, 256]
    var header = bytes(UInt16(0).littleEndian) + bytes(UInt16(1).littleEndian) + bytes(UInt16(sizes.count).littleEndian)
    var body = Data()
    for size in sizes {
        let image = png(size: size, macMargin: false)
        let side = UInt8(size == 256 ? 0 : size)
        header += Data([side, side, 0, 0]) + bytes(UInt16(1).littleEndian) + bytes(UInt16(32).littleEndian)
        header += bytes(UInt32(image.count).littleEndian) + bytes(UInt32(6 + 16 * sizes.count + body.count).littleEndian)
        body += image
    }
    return header + body
}

if CommandLine.arguments.contains("--appearance-variants") {
    for variant in ["dark", "tinted"] {
        Palette.variant = variant
        let path = "Resources/AppIcon-\(variant).png"
        try png(size: 1024, macMargin: true).write(to: URL(fileURLWithPath: path), options: .atomic)
        print("Wrote \(path)")
    }
    exit(0)
}

let extensionOnly = CommandLine.arguments.contains("--extension-only")
let files: [(path: String, data: Data)] = extensionOnly ? [
    ("browser-extension/extension/icons/icon16.png", png(size: 16, macMargin: false)),
    ("browser-extension/extension/icons/icon32.png", png(size: 32, macMargin: false)),
    ("browser-extension/extension/icons/icon48.png", png(size: 48, macMargin: false)),
    ("browser-extension/extension/icons/icon128.png", png(size: 128, macMargin: false))
] : [
    ("Resources/AppIcon.icns", try icns()),
    ("docs/icon.png", png(size: 512, macMargin: true)),
    ("windows/resources/AppIcon.ico", ico()),
    ("windows/docs/icon.png", png(size: 512, macMargin: false)),
    ("linux/resources/icon.png", png(size: 512, macMargin: false)),
    ("linux/resources/tray.png", png(size: 32, macMargin: false))
]
for file in files {
    let url = URL(fileURLWithPath: file.path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try file.data.write(to: url, options: .atomic)
    print("Wrote \(file.path) (\(file.data.count) bytes)")
}
