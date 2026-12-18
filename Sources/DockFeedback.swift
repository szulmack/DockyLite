import AppKit

enum FeedbackTarget: Hashable {
    case application(String)
    case downloads
}

final class DockFeedback {
    private struct Animation {
        let began: TimeInterval
        let image: NSImage?
        let window: DockPanel
        let view: FeedbackView
        var covering: TileView?
    }

    private let locate: (FeedbackTarget) -> TileView?
    private let allSpaces: () -> Bool
    private let ended: () -> Void
    private var animations: [FeedbackTarget: Animation] = [:]
    private var timer: Timer?
    var isActive: Bool { !animations.isEmpty }

    init(locate: @escaping (FeedbackTarget) -> TileView?, allSpaces: @escaping () -> Bool, ended: @escaping () -> Void) {
        self.locate = locate
        self.allSpaces = allSpaces
        self.ended = ended
    }

    deinit { timer?.invalidate() }

    func play(_ target: FeedbackTarget, arriving image: NSImage? = nil) {
        guard animations[target] == nil, locate(target) != nil else { return }
        let window = DockPanel(allSpaces: allSpaces())
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        let view = FeedbackView()
        window.contentView = view
        animations[target] = Animation(began: ProcessInfo.processInfo.systemUptime, image: image, window: window, view: view)
        update()
        if timer == nil, isActive {
            let frameTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.update() }
            RunLoop.main.add(frameTimer, forMode: .common)
            timer = frameTimer
        }
    }

    func dismiss(_ target: FeedbackTarget) {
        guard let animation = animations.removeValue(forKey: target) else { return }
        animation.covering?.hideIconForFeedback = false
        animation.window.orderOut(nil)
        if animations.isEmpty {
            timer?.invalidate()
            timer = nil
            ended()
        }
    }

    func stop() {
        for target in Array(animations.keys) { dismiss(target) }
    }

    // Work in screen coordinates so the cue follows a tile during viewport and inline layout changes.
    static func iconFrame(_ tile: TileView) -> CGRect? {
        guard let window = tile.window, window.isVisible else { return nil }
        return window.convertToScreen(tile.convert(tile.iconBounds, to: nil))
    }

    func windowFrame(for target: FeedbackTarget) -> CGRect? { animations[target]?.window.frame }

    private func update() {
        let now = ProcessInfo.processInfo.systemUptime
        for target in Array(animations.keys) {
            guard var animation = animations[target] else { continue }
            let t = (now - animation.began) / 0.72
            guard t < 1, let tile = locate(target), let icon = Self.iconFrame(tile) else {
                dismiss(target)
                continue
            }
            let glyph = animation.image ?? tile.face.image
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || glyph == nil
            let side = icon.width
            let lift = min(22, side * 0.42)
            let offset: CGFloat
            let factor: CGFloat
            if reduced {
                offset = 0
                factor = 1
            } else if target == .downloads {
                offset = t < 0.68 ? lift * 1.8 * (1 - pow(t / 0.68, 2)) : lift * 0.28 * sin((t - 0.68) / 0.32 * .pi)
                factor = 0.78 - 0.36 * t
            } else {
                let falloff = 1 - t * 0.72
                offset = lift * abs(sin(t * 2 * .pi)) * falloff
                factor = 1
            }
            let coveredTile = target != .downloads && !reduced ? tile : nil
            if animation.covering !== coveredTile {
                animation.covering?.hideIconForFeedback = false
                coveredTile?.hideIconForFeedback = true
                animation.covering = coveredTile
                animations[target] = animation
            }
            animation.view.image = reduced ? nil : glyph
            animation.view.imageSide = side * factor
            animation.view.needsDisplay = true
            let extent = side + 10
            let frame = CGRect(x: icon.midX - extent / 2, y: icon.midY - extent / 2 + offset,
                               width: extent, height: extent)
            animation.window.setFrame(frame, display: true)
            animation.window.alphaValue = !reduced && target == .downloads && t > 0.84 ? (1 - t) / 0.16 : 1
            if !animation.window.isVisible { animation.window.orderFrontRegardless() }
        }
    }
}

private final class FeedbackView: NSView {
    var image: NSImage?
    var imageSide: CGFloat = 0

    override func draw(_ dirtyRect: NSRect) {
        if let image = image {
            let rect = CGRect(x: bounds.midX - imageSide / 2, y: bounds.midY - imageSide / 2,
                              width: imageSide, height: imageSide)
            image.drawFitted(in: rect)
        } else {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 13, yRadius: 13)
            NSColor.controlAccentColor.withAlphaComponent(0.9).setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
    }
}
