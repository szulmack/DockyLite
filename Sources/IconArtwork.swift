import AppKit

enum IconArtwork {
    // App icons often include unequal transparent padding or shadows. Measure
    // their visible pixels before fitting the resulting artwork into a tile.
    static func centered(_ image: NSImage, roundSquareCorners: Bool = false) -> NSImage {
        let count = 160
        var rect = NSRect(x: 0, y: 0, width: count, height: count)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let canvas = CGContext(data: nil, width: count, height: count, bitsPerComponent: 8,
                  bytesPerRow: count * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        let factor = CGFloat(count) / CGFloat(max(source.width, source.height))
        let width = CGFloat(source.width) * factor
        let height = CGFloat(source.height) * factor
        canvas.interpolationQuality = .high
        canvas.draw(source, in: CGRect(x: (CGFloat(count) - width) / 2, y: (CGFloat(count) - height) / 2,
                                      width: width, height: height))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(y * count + x) * 4 + 3] }
        var x0 = count, y0 = count, x1 = -1, y1 = -1
        for y in 0..<count {
            for x in 0..<count where alpha(x, y) >= 117 {
                x0 = min(x0, x); x1 = max(x1, x)
                y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        guard x0 < x1 && y0 < y1 else { return image }
        let inset = max(2, min(x1 - x0, y1 - y0) / 20)
        let filledCorners = [alpha(x0 + inset, y0 + inset), alpha(x1 - inset, y0 + inset),
                             alpha(x0 + inset, y1 - inset), alpha(x1 - inset, y1 - inset)].allSatisfy { $0 > 178 }
        let crop = CGRect(x: max(0, x0 - 2), y: max(0, y0 - 2),
                          width: min(count, x1 + 3) - max(0, x0 - 2), height: min(count, y1 + 3) - max(0, y0 - 2))
        guard let cropped = canvas.makeImage()?.cropping(to: crop) else { return image }
        let result = NSImage(cgImage: cropped, size: crop.size)
        guard roundSquareCorners, filledCorners, abs(crop.width - crop.height) < crop.width * 0.13 else { return result }
        return NSImage(size: crop.size, flipped: false) { bounds in
            let radius = bounds.width * 0.21
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
            result.draw(in: bounds)
            return true
        }
    }
}
