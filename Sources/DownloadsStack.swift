import AppKit
import ImageIO

struct StackEntry {
    let title: String
    let icon: NSImage
    let open: () -> Void

    static func preview(for url: URL) -> NSImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 110
        ]
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey]),
           values.contentType?.conforms(to: .image) == true,
           let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

final class DownloadsStack: NSView {
    static let step: CGFloat = 47
    static let iconSide: CGFloat = 41
    static let maximum = 7

    private var rollout: [(row: StackButton, destination: NSRect)] = []
    private(set) var launchPoint: NSPoint = .zero

    init(entries: [StackEntry], finder: StackEntry, anchor: NSPoint, dockTop: CGFloat, within screen: NSRect) {
        let onLeft = anchor.x - screen.minX > 230 || screen.maxX - anchor.x < 230
        let labelWidth = min(210, screen.width * 0.30)
        let iconSide = Self.iconSide
        let width = labelWidth + iconSide + 46
        let y = anchor.y - iconSide / 2 - 3
        let lowerX = max(screen.minX + 8, anchor.x - width + iconSide / 2 + 3)
        let upperX = min(screen.maxX - width - 8, anchor.x - iconSide / 2 - 3)
        let preferredX = anchor.x - (onLeft ? labelWidth + 34 : 37)
        let x = lowerX <= upperX ? min(max(preferredX, lowerX), upperX)
            : min(max(preferredX, screen.minX), screen.maxX - width)
        let firstRow = max(iconSide + 6, dockTop - y + 5)
        let maxRows = max(0, Int((screen.maxY - y - firstRow - 53) / Self.step))
        let rows = Array(entries.prefix(min(Self.maximum, maxRows))) + [finder]
        let height = CGFloat(rows.count - 1) * Self.step + firstRow + 50
        super.init(frame: NSRect(x: x, y: y, width: width, height: height))
        launchPoint = NSPoint(x: anchor.x - x, y: anchor.y - y)
        let base = launchPoint.x

        for (index, entry) in rows.enumerated() {
            let progress = CGFloat(index) / CGFloat(max(1, rows.count - 1))
            let curve = 32 * pow(progress, 1.65) * (onLeft ? 1 : -1)
            let center = min(width - iconSide / 2 - 3, max(iconSide / 2 + 3, base + curve))
            let isFinder = index == rows.count - 1
            let row = StackButton(entry: entry, iconOnRight: onLeft, iconSide: isFinder ? 28 : iconSide,
                                  maxLabelWidth: labelWidth)
            let side = row.iconSide
            let left = onLeft ? center - row.frame.width + side / 2 + 3 : center - side / 2 - 3
            row.frame.origin = NSPoint(x: min(width - row.frame.width, max(0, left.rounded())), y: CGFloat(index) * Self.step + firstRow)
            rollout.append((row, row.frame))
            addSubview(row)
        }
    }

    required init?(coder: NSCoder) { nil }

    func prepareRollout(at point: NSPoint? = nil) {
        if let point = point { launchPoint = point }
        for (row, destination) in rollout {
            let iconCenterX = row.iconOnRight ? destination.width - row.iconSide / 2 - 3 : row.iconSide / 2 + 3
            row.frame.origin = NSPoint(x: launchPoint.x - iconCenterX, y: launchPoint.y - row.bounds.midY)
            row.alphaValue = 0
        }
    }

    func settle() {
        for (row, destination) in rollout {
            row.frame = destination
            row.alphaValue = 1
        }
    }

    func reveal() {
        for (row, destination) in rollout {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.23 + Double(destination.minY / Self.step) * 0.018
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                row.animator().setFrameOrigin(destination.origin)
                row.animator().alphaValue = 1
            }
        }
    }
}

private final class StackButton: NSButton {
    let iconSide: CGFloat
    let iconOnRight: Bool
    private let entry: StackEntry
    private static let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private let chipWidth: CGFloat

    init(entry: StackEntry, iconOnRight: Bool, iconSide: CGFloat, maxLabelWidth: CGFloat) {
        self.entry = entry
        self.iconOnRight = iconOnRight
        self.iconSide = iconSide
        chipWidth = min(maxLabelWidth, ceil((entry.title as NSString).size(withAttributes: [.font: Self.labelFont]).width) + 22)
        super.init(frame: NSRect(x: 0, y: 0, width: chipWidth + iconSide + 13, height: 45))
        isBordered = false
        title = entry.title
        toolTip = entry.title
        target = self
        action = #selector(selectItem)
        setAccessibilityLabel(entry.title)
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func selectItem() { entry.open() }

    override func draw(_ dirtyRect: NSRect) {
        let chip = NSRect(x: iconOnRight ? 1 : iconSide + 12, y: bounds.midY - 12, width: chipWidth, height: 24)
        let path = NSBezierPath(roundedRect: chip, xRadius: 12, yRadius: 12)
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        NSColor(white: isHighlighted ? 0.29 : 0.12, alpha: solid ? 1 : 0.90).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.20).setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        entry.title.draw(in: NSRect(x: chip.minX + 11, y: chip.minY + 4, width: chip.width - 22, height: 16),
                         withAttributes: [.font: Self.labelFont, .foregroundColor: NSColor.white, .paragraphStyle: style])

        let iconX = iconOnRight ? bounds.maxX - iconSide - 3 : 3
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
        shadow.set()
        entry.icon.drawFitted(in: NSRect(x: iconX, y: bounds.midY - iconSide / 2, width: iconSide, height: iconSide))
        NSGraphicsContext.restoreGraphicsState()
    }
}
