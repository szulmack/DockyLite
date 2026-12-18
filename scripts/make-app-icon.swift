import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size: CGFloat = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
}

func fill(_ context: CGContext, _ path: CGPath, _ colors: [CGColor], from start: CGPoint, to end: CGPoint) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient(colors), start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func glow(_ context: CGContext, _ hex: UInt32, at center: CGPoint, radius: CGFloat, alpha: CGFloat) {
    context.drawRadialGradient(gradient([color(hex, alpha: alpha), color(hex, alpha: 0)]),
        startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

func stroke(_ context: CGContext, _ path: CGPath, _ tint: CGColor, width: CGFloat) {
    context.setStrokeColor(tint)
    context.setLineWidth(width)
    context.addPath(path)
    context.strokePath()
}

func drawTile(_ context: CGContext) {
    let tile = CGRect(x: 76, y: 76, width: 872, height: 872)
    let outline = rounded(tile, 190)
    fill(context, outline, [color(0x080F23), color(0x122F50), color(0x245779)],
         from: point(620, 104), to: point(320, 934))

    context.saveGState()
    context.addPath(outline)
    context.clip()
    glow(context, 0x55CDF3, at: point(255, 862), radius: 690, alpha: 0.26)
    glow(context, 0x615BF8, at: point(842, 203), radius: 530, alpha: 0.22)
    stroke(context, rounded(tile.insetBy(dx: 2, dy: 2), 188), color(0xA9E9FF, alpha: 0.33), width: 4)
    stroke(context, rounded(tile.insetBy(dx: 9, dy: 9), 181), color(0x0B1935, alpha: 0.35), width: 2)
    context.restoreGState()
}

func drawDock(_ context: CGContext) {
    let shelf = CGRect(x: 181, y: 320, width: 662, height: 288)
    let profile = rounded(shelf, 94)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -19), blur: 39, color: color(0x010919, alpha: 0.72))
    context.addPath(profile)
    context.setFillColor(color(0x122B49))
    context.fillPath()
    context.restoreGState()

    fill(context, profile, [color(0x10254B), color(0x276287), color(0x90DBEA)],
         from: point(575, 296), to: point(418, 624))

    let inner = shelf.insetBy(dx: 7, dy: 8)
    let inset = rounded(inner, 87)
    fill(context, inset, [color(0x122F61), color(0x22577A), color(0x4C8FAA)],
         from: point(600, 305), to: point(410, 624))

    context.saveGState()
    context.addPath(inset)
    context.clip()
    glow(context, 0x7CECF4, at: point(339, 586), radius: 254, alpha: 0.40)
    glow(context, 0x9688FF, at: point(771, 361), radius: 242, alpha: 0.29)
    let shine = CGMutablePath()
    shine.move(to: point(170, 508))
    shine.addQuadCurve(to: point(865, 539), control: point(506, 582))
    shine.addLine(to: point(865, 625))
    shine.addLine(to: point(170, 625))
    shine.closeSubpath()
    fill(context, shine, [color(0xCDF7FF, alpha: 0), color(0xCDF7FF, alpha: 0.20)],
         from: point(512, 518), to: point(512, 620))
    context.restoreGState()
    stroke(context, inset, color(0xD4F5FF, alpha: 0.19), width: 2.5)

    for (x, bottom, top) in [(321.0, 0x56BFD6 as UInt32, 0xE2FFFF as UInt32),
                             (512.0, 0x478ECE as UInt32, 0xC6FAFF as UInt32),
                             (703.0, 0x7774CD as UInt32, 0xDEDBFF as UInt32)] {
        let rect = CGRect(x: x - 65, y: 427, width: 130, height: 130)
        let icon = rounded(rect, 34)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -8), blur: 15, color: color(0x091937, alpha: 0.53))
        context.setFillColor(color(bottom))
        context.addPath(icon)
        context.fillPath()
        context.restoreGState()
        fill(context, icon, [color(bottom), color(top)], from: point(x + 33, 422), to: point(x - 31, 560))
        stroke(context, rounded(rect.insetBy(dx: 2, dy: 2), 32), color(0xFFFFFF, alpha: 0.54), width: 2.5)
    }

    context.saveGState()
    glow(context, 0xFF995A, at: point(512, 372), radius: 57, alpha: 0.35)
    let marker = rounded(CGRect(x: 491, y: 361, width: 42, height: 21), 10.5)
    fill(context, marker, [color(0xFF8C5F), color(0xFFE0A6)], from: point(512, 357), to: point(512, 384))
    context.restoreGState()
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: make-app-icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = base * scale
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let factor = CGFloat(pixels) / size
        context.scaleBy(x: factor, y: factor)
        drawTile(context)
        drawDock(context)
        let suffix = scale == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
