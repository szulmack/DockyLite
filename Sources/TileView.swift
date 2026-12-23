import AppKit

enum DockMetrics {
    static let inset: CGFloat = 8
    static let indicatorSpace: CGFloat = 7
    static let indicatorHeight: CGFloat = 2.5
    static let inlineGroupInset: CGFloat = 2
    static let inlineIndicatorGap: CGFloat = 2.5
    static let inlineContentPadding: CGFloat = 2

}

extension DockBackgroundColor {
    init?(color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> UInt8 {
            UInt8((max(0, min(1, value)) * 255).rounded())
        }
        self.init(red: byte(rgb.redComponent), green: byte(rgb.greenComponent), blue: byte(rgb.blueComponent))
    }

    var appKitColor: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}

final class DockGlass: NSView {
    let backdrop: Glass
    let sheen: NSView

    init(radius: CGFloat, preferences: DockPreferences) {
        let material = Glass(radius: radius, dockAppearance: preferences)
        backdrop = material
        sheen = GlassSheen(radius: radius, dockAppearance: preferences, backgroundOpacity: material.backgroundOpacity)
        super.init(frame: .zero)
        switch preferences.backgroundMode ?? .system {
        case .system: break
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .custom:
            let color = preferences.backgroundColor ?? .standard
            let luma = 0.2126 * Double(color.red) + 0.7152 * Double(color.green) + 0.0722 * Double(color.blue)
            appearance = NSAppearance(named: luma < 128 ? .darkAqua : .aqua)
        }
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        addSubview(backdrop)
        // Keep the tint and border visible even when the blur is off.
        sheen.frame = bounds
        sheen.autoresizingMask = [.width, .height]
        addSubview(sheen)
    }

    required init?(coder: NSCoder) { nil }
}

final class Glass: NSVisualEffectView {
    let backgroundOpacity: CGFloat

    init(radius: CGFloat, dockAppearance: DockPreferences? = nil) {
        let transparency = dockAppearance?.transparency ?? 0
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let opacity = reduceTransparency ? 1 : 1 - transparency / 100
        let blurOpacity = reduceTransparency ? 1 : (dockAppearance?.blur ?? 100) / 100
        backgroundOpacity = opacity
        super.init(frame: .zero)
        material = dockAppearance == nil ? .popover : .sidebar
        blendingMode = .behindWindow
        state = .active

        // The effect draws outside its backing layer on Ventura. Mask the
        // material itself so both the blur and WindowServer shadow round off.
        let edge = ceil(radius)
        let mask = NSImage(size: NSSize(width: edge * 2 + 2, height: edge * 2 + 2), flipped: false) { rect in
            NSColor.white.withAlphaComponent(blurOpacity).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: edge, left: edge, bottom: edge, right: edge)
        mask.resizingMode = .stretch
        maskImage = mask
        isHidden = blurOpacity == 0

        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        if dockAppearance == nil {
            let surface = GlassSheen(radius: radius, dockAppearance: nil, backgroundOpacity: opacity)
            surface.frame = bounds
            surface.autoresizingMask = [.width, .height]
            addSubview(surface)
        }
    }

    required init?(coder: NSCoder) { nil }
}

private final class GlassSheen: NSView {
    let radius: CGFloat
    let dock: Bool
    let backgroundOpacity: CGFloat
    private let customTint: NSColor?
    private let darkness: CGFloat

    init(radius: CGFloat, dockAppearance: DockPreferences?, backgroundOpacity: CGFloat) {
        self.radius = radius
        self.dock = dockAppearance != nil
        self.backgroundOpacity = backgroundOpacity
        self.customTint = dockAppearance.flatMap { options in
            options.backgroundMode == .custom ? (options.backgroundColor ?? .standard).appKitColor : nil
        }
        self.darkness = (dockAppearance?.darkness ?? 0) / 100
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: max(1, radius - 0.5), yRadius: max(1, radius - 0.5))
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if dock && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let top = NSColor.white.withAlphaComponent((dark ? 0.11 : 0.29) * backgroundOpacity)
            let bottom = NSColor(white: dark ? 0 : 1, alpha: (dark ? 0.19 : 0.055) * backgroundOpacity)
            NSGradient(starting: bottom, ending: top)?.draw(in: path, angle: 90)
        }
        if let customTint = customTint {
            customTint.withAlphaComponent(0.76 * backgroundOpacity).setFill()
            path.fill()
        }
        if darkness > 0 {
            NSColor.black.withAlphaComponent(0.84 * darkness * backgroundOpacity).setFill()
            path.fill()
        }
        let highlight = NSColor.white.withAlphaComponent(dock ? (dark ? 0.47 : 0.82) : 0.24)
        let shadow = NSColor.black.withAlphaComponent(dock ? 0.25 : 0.10)
        if let ring = NSGradient(starting: shadow, ending: highlight) {
            NSGraphicsContext.saveGraphicsState()
            let inset: CGFloat = dock ? 1 : 0.6
            let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5 + inset, dy: 0.5 + inset),
                                     xRadius: max(1, radius - inset), yRadius: max(1, radius - inset))
            path.append(inner)
            path.windingRule = .evenOdd
            path.addClip()
            ring.draw(in: bounds, angle: 90)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(allSpaces: Bool = true) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        level = .floating
        setAllSpaces(allSpaces)
        isReleasedWhenClosed = false
    }

    func setAllSpaces(_ allSpaces: Bool) {
        let behavior: NSWindow.CollectionBehavior = allSpaces
            ? [.canJoinAllSpaces, .transient, .ignoresCycle] : [.transient, .ignoresCycle]
        if collectionBehavior != behavior { collectionBehavior = behavior }
    }
}

struct Face {
    let title: String
    var image: NSImage? = nil
    var mosaic: [NSImage] = []
    var foregroundImage: NSImage?
    var expanded = false
    var running = false
    var dim = false
}

final class TileView: NSView, NSDraggingSource {
    static let dragType = NSPasteboard.PasteboardType("local.dockylite.tile")
    let tile: Tile
    var face: Face {
        didSet {
            toolTip = face.title
            setAccessibilityLabel(face.title)
            needsDisplay = true
        }
    }
    var click: (() -> Void)?
    var context: (() -> NSMenu?)?
    var hideIconForFeedback = false {
        didSet { if oldValue != hideIconForFeedback { needsDisplay = true } }
    }
    let dragItem: DockDragItem?
    var inlineFolderID: String? {
        guard case .folderApp(let folder, _) = dragItem else { return nil }
        return folder
    }
    private(set) var isRetiring = false
    var dragBegan: ((DockDragItem) -> Void)?
    var dragEnded: ((DockDragItem, NSPoint, Bool, Bool) -> Void)?
    private let caption: Bool
    private let appearanceOptions: DockPreferences
    private var down: NSPoint?
    private var dragStarted = false

    init(tile: Tile, face: Face, frame: NSRect, dragItem: DockDragItem?, caption: Bool = false,
         options: DockPreferences = .standard) {
        self.caption = caption
        appearanceOptions = options
        self.tile = tile
        self.face = face
        self.dragItem = dragItem
        super.init(frame: frame)
        toolTip = face.title
        if !tile.kind.isSpacer && tile.kind != .divider {
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(face.title)
        }
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { isRetiring ? nil : super.hitTest(point) }

    func retire() {
        isRetiring = true
        setAccessibilityElement(false)
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isRetiring, let click = click else { return false }
        click()
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? { context?() }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = context?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        down = convert(event.locationInWindow, from: nil)
        dragStarted = false
    }

    override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        guard down != nil, !dragStarted, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        click?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let source = dragItem, !dragStarted, let down = down,
              let data = try? JSONEncoder().encode(source) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - down.x, point.y - down.y) > 4 else { return }
        dragStarted = true
        let payload = NSPasteboardItem()
        payload.setData(data, forType: Self.dragType)
        let item = NSDraggingItem(pasteboardWriter: payload)
        let image = face.image ?? NSImage(systemSymbolName: tile.kind == .divider ? "line.vertical" : "square.dashed",
                                          accessibilityDescription: nil) ?? NSImage()
        let side = min(54, max(20, min(bounds.width, bounds.height)))
        let ghost = NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        item.setDraggingFrame(ghost, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation { context == .withinApplication ? .move : [] }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        if let source = dragItem { dragBegan?(source) }
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let source = dragItem {
            let event = NSApp.currentEvent
            let cancelled = NSEvent.pressedMouseButtons & 1 != 0 || (event?.type == .keyDown && event?.keyCode == 53)
            dragEnded?(source, screenPoint, cancelled, !operation.isEmpty)
        }
        down = nil
        dragStarted = false
    }

    private var isInlineMember: Bool { inlineFolderID != nil && !caption }

    var iconBounds: NSRect {
        let baseline = caption ? 22.0 : 0
        let band = max(0, bounds.height - baseline)
        let scale = band / (appearanceOptions.dockSize + DockMetrics.indicatorSpace)
        var side = min(bounds.width - 2 * appearanceOptions.iconPadding * scale,
                       appearanceOptions.effectiveIconSize * scale)
        var centerY = baseline + band / 2 + 1.5 * scale
        if isInlineMember {
            // Reserve room for the pill even when the app is idle.
            let indicatorBand = DockMetrics.inlineIndicatorGap + DockMetrics.indicatorHeight
            let margins = 2 * (DockMetrics.inlineGroupInset + DockMetrics.inlineContentPadding)
            side = min(side, band - (indicatorBand + margins) * scale)
            centerY = band / 2 + indicatorBand * scale / 2
        }
        side = max(0, side)
        return NSRect(x: bounds.midX - side / 2, y: centerY - side / 2, width: side, height: side)
    }

    var runningIndicatorBounds: NSRect {
        let baseline = caption ? 22.0 : 0
        let scale = (bounds.height - baseline) / (appearanceOptions.dockSize + DockMetrics.indicatorSpace)
        let height = DockMetrics.indicatorHeight * scale
        let y = isInlineMember ? iconBounds.minY - DockMetrics.inlineIndicatorGap * scale - height
                               : baseline + 1.5 * scale
        return NSRect(x: bounds.midX - 4 * scale, y: y, width: 8 * scale, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tileHeight = caption ? bounds.height - 22 : bounds.height
        let scale = tileHeight / (appearanceOptions.dockSize + DockMetrics.indicatorSpace)
        if tile.kind == .divider {
            let style = tile.separatorStyle ?? appearanceOptions.defaultSeparatorStyle
            style.draw(in: bounds, scale: scale)
            return
        }
        guard !tile.kind.isSpacer else { return }
        let rect = iconBounds
        if tile.kind == .appFolder {
            let plate = rect.insetBy(dx: 1 * scale, dy: 1 * scale)
            let path = NSBezierPath(roundedRect: plate, xRadius: 15 * scale, yRadius: 15 * scale)
            let top = NSColor.white.withAlphaComponent(face.expanded ? 0.20 : 0.14)
            let bottom = NSColor.labelColor.withAlphaComponent(0.055)
            NSGradient(starting: bottom, ending: top)?.draw(in: path, angle: 90)
            NSColor.labelColor.withAlphaComponent(0.12).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            if !face.mosaic.isEmpty && !face.expanded {
                let side = plate.width * 0.32
                let step = plate.width * 0.37
                for (i, image) in face.mosaic.prefix(4).enumerated() {
                    let countInRow = min(2, face.mosaic.count - (i / 2) * 2)
                    let x = plate.midX + (CGFloat(i % 2) - CGFloat(countInRow - 1) / 2) * step
                    let y = plate.midY + (face.mosaic.count > 2 ? (i < 2 ? step / 2 : -step / 2) : 0)
                    image.drawFitted(in: NSRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
                }
            } else {
                let symbol = face.expanded ? "chevron.left" : "folder"
                let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))
                image?.drawFitted(in: plate.insetBy(dx: 13 * scale, dy: 13 * scale))
            }
        } else if !hideIconForFeedback {
            face.image?.drawFitted(in: rect, opacity: face.dim && !caption ? 0.78 : 1)
            if let preview = face.foregroundImage {
                let side = rect.width * 0.61
                let front = CGRect(x: rect.midX - side / 2, y: rect.minY - 0.5 * scale, width: side, height: side)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowBlurRadius = 3 * scale
                shadow.shadowOffset = NSSize(width: 0, height: -1 * scale)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.47)
                shadow.set()
                preview.drawFitted(in: front)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        if face.running {
            let pill = runningIndicatorBounds
            NSColor.labelColor.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        }
        if caption {
            face.title.draw(in: NSRect(x: 4, y: 1, width: bounds.width - 8, height: 17), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: captionStyle
            ])
        }
    }

    private var captionStyle: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        return paragraph
    }
}

extension SeparatorStyle {
    func draw(in bounds: NSRect, scale: CGFloat) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        switch self {
        case .line, .bold:
            let width = self == .bold ? 2.5 * scale : 1
            let height = (self == .bold ? 30.0 : 36.0) * scale
            let rect = NSRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            NSColor.labelColor.withAlphaComponent(self == .bold ? 0.48 : 0.29).setFill()
            NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
        case .dots:
            let diameter = 3.2 * scale
            NSColor.labelColor.withAlphaComponent(0.48).setFill()
            for offset in [-9.0, 0, 9.0] {
                let rect = NSRect(x: center.x - diameter / 2, y: center.y + offset * scale - diameter / 2,
                                  width: diameter, height: diameter)
                NSBezierPath(ovalIn: rect).fill()
            }
        }
    }
}

struct DockDropPreview {
    let target: DockDropTarget
    let marker: NSRect
    var highlight = false
}

final class InlineFolderBackdrop: NSView {
    private let radius: CGFloat
    private let backgroundOpacity: CGFloat
    private let dockDarkness: Double

    init(frame: NSRect, scale: CGFloat, backgroundOpacity: CGFloat, dockDarkness: Double) {
        self.radius = 16 * scale
        self.backgroundOpacity = backgroundOpacity
        self.dockDarkness = dockDarkness
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard rect.width > 0, rect.height > 0 else { return }
        let corner = min(radius, rect.width / 2, rect.height / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
        let darkAppearance = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let lift = darkAppearance || dockDarkness >= 55
        let tint = NSColor(srgbRed: lift ? 0.79 : 0.28, green: lift ? 0.79 : 0.28,
                           blue: lift ? 0.79 : 0.28, alpha: 1)
        let strength = 0.78 + 0.22 * backgroundOpacity
        let top = tint.withAlphaComponent((lift ? 0.24 : 0.29) * strength)
        let bottom = tint.withAlphaComponent((lift ? 0.15 : 0.18) * strength)
        NSGradient(starting: bottom, ending: top)?.draw(in: path, angle: 90)
        tint.withAlphaComponent(lift ? 0.36 : 0.32).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }
}

final class DockContents: NSView {
    var tileViews: [TileView] { subviews.compactMap { $0 as? TileView } }
    var tiles: [TileView] { tileViews.filter { !$0.isRetiring } }
    var groupBackdrop: NSView?
    var inlineFolderBackdrops: [String: InlineFolderBackdrop] = [:]
    var proposedDrop: ((DockDragItem, NSPoint) -> DockDropPreview?)?
    var performDrop: ((DockDragItem, DockDropTarget) -> Bool)?
    var appFromFile: ((String) -> DockDragItem?)?
    private var indicator: DropIndicator?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([TileView.dragType, .fileURL])
    }

    required init?(coder: NSCoder) { nil }

    private func dragItem(from sender: NSDraggingInfo) -> (DockDragItem, NSDragOperation)? {
        let board = sender.draggingPasteboard
        if let source = sender.draggingSource as? TileView,
           let data = board.data(forType: TileView.dragType),
           let item = try? JSONDecoder().decode(DockDragItem.self, from: data),
           item == source.dragItem { return (item, .move) }
        if let path = board.string(forType: .fileURL), let item = appFromFile?(path) { return (item, .copy) }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let event = NSApp.currentEvent, enclosingScrollView != nil { autoscroll(with: event) }
        guard let (item, operation) = dragItem(from: sender),
              let proposal = proposedDrop?(item, convert(sender.draggingLocation, from: nil)) else {
            clearIndicator()
            return []
        }
        if let indicator = indicator {
            indicator.highlight = proposal.highlight
            indicator.frame = proposal.marker
            indicator.needsDisplay = true
        } else {
            let indicator = DropIndicator(frame: proposal.marker)
            indicator.highlight = proposal.highlight
            addSubview(indicator, positioned: .above, relativeTo: nil)
            self.indicator = indicator
        }
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { clearIndicator() }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let (item, _) = dragItem(from: sender) else { return false }
        return proposedDrop?(item, convert(sender.draggingLocation, from: nil)) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearIndicator() }
        guard let (item, _) = dragItem(from: sender),
              let proposal = proposedDrop?(item, convert(sender.draggingLocation, from: nil)) else { return false }
        return performDrop?(item, proposal.target) ?? false
    }

    private func clearIndicator() {
        indicator?.removeFromSuperview()
        indicator = nil
    }
}

private final class DropIndicator: NSView {
    var highlight = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = highlight ? 11 : 1
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: highlight ? 1 : 0, dy: highlight ? 1 : 0),
                                xRadius: radius, yRadius: radius)
        NSColor.controlAccentColor.withAlphaComponent(highlight ? 0.21 : 0.93).setFill()
        path.fill()
        if highlight {
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
    }
}

extension NSImage {
    func drawFitted(in area: NSRect, opacity: CGFloat = 1) {
        guard size.width > 0, size.height > 0, area.width > 0, area.height > 0 else { return }
        let factor = min(area.width / size.width, area.height / size.height)
        let fitted = NSSize(width: size.width * factor, height: size.height * factor)
        let rect = NSRect(x: area.midX - fitted.width / 2, y: area.midY - fitted.height / 2,
                          width: fitted.width, height: fitted.height)
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity,
             respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
}
