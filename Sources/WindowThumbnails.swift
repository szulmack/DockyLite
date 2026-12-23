import AppKit
import ScreenCaptureKit
import CoreImage

// Ventura delivers desktop-independent window images through SCStream.
// Wait only on the thumbnail worker and stop as soon as one frame arrives.
private final class WindowFrame: NSObject, SCStreamOutput, SCStreamDelegate {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private let ready = DispatchSemaphore(value: 0)
    private let output = DispatchQueue(label: "DockyLite.windowFrame")
    private var image: CGImage?

    func capture(_ window: SCWindow) -> CGImage? {
        let config = SCStreamConfiguration()
        let size = window.frame.size
        let ratio = min(352 / size.width, 216 / size.height)
        config.width = max(2, Int(size.width * ratio))
        config.height = max(2, Int(size.height * ratio))
        config.showsCursor = false
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: output)
        } catch { return nil }
        stream.startCapture { [ready] error in
            if error != nil { ready.signal() }
        }
        defer {
            stream.stopCapture { _ in }
            try? stream.removeStreamOutput(self, type: .screen)
        }
        guard ready.wait(timeout: .now() + 0.8) == .success else { return nil }
        return output.sync { image }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        ready.signal()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard image == nil, type == .screen, sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              info.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer else { return }
        let frame = CIImage(cvPixelBuffer: buffer)
        image = Self.context.createCGImage(frame, from: frame.extent)
        ready.signal()
    }
}

struct WindowThumbnail {
    let title: String
    let bounds: CGRect
    let image: NSImage

    static func snapshots(for pid: pid_t, cancelled: () -> Bool = { false }) -> [WindowThumbnail] {
        let ready = DispatchSemaphore(value: 0)
        var content: SCShareableContent?
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { result, _ in
            content = result
            ready.signal()
        }
        guard ready.wait(timeout: .now() + 2) == .success, let windows = content?.windows else { return [] }
        var result: [WindowThumbnail] = []
        for window in windows {
            guard !cancelled() else { break }
            guard window.owningApplication?.processID == pid, window.windowLayer == 0,
                  window.frame.width >= 80, window.frame.height >= 48,
                  window.isOnScreen || !(window.title ?? "").isEmpty else { continue }
            if let capture = WindowFrame().capture(window) {
                result.append(WindowThumbnail(title: window.title ?? "", bounds: window.frame,
                                              image: NSImage(cgImage: capture, size: .zero)))
            }
        }
        return result
    }

    func select(in app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        app.unhide()
        app.activate(options: [.activateIgnoringOtherApps])
        guard AXIsProcessTrusted(),
              let windows: [AXUIElement] = WindowAccess.value(WindowAccess.element(for: app), kAXWindowsAttribute) else { return }
        let matches = windows.filter { window in
            var point = CGPoint.zero
            var size = CGSize.zero
            guard let position: AXValue = WindowAccess.value(window, kAXPositionAttribute),
                  let dimensions: AXValue = WindowAccess.value(window, kAXSizeAttribute),
                  AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(dimensions, .cgSize, &size) else { return false }
            return abs(point.x - bounds.minX) < 2 && abs(point.y - bounds.minY) < 2 &&
                   abs(size.width - bounds.width) < 2 && abs(size.height - bounds.height) < 2
        }
        let named = matches.first { !title.isEmpty && WindowAccess.value($0, kAXTitleAttribute, as: String.self) == title }
        // Stage Manager can change a window's position while the app activates.
        let titled = matches.isEmpty && !title.isEmpty ? windows.filter {
            WindowAccess.value($0, kAXTitleAttribute, as: String.self) == title
        } : []
        let candidates = matches.isEmpty ? titled : matches
        if let target = named ?? (candidates.count == 1 ? candidates.first : nil) {
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        }
    }
}

final class ThumbnailStrip: NSView {
    static func containsPointer(_ point: NSPoint, popup: NSRect, tile: NSRect) -> Bool {
        // Include both the panel margin above the tile and the gap to the strip.
        let bridge = NSRect(x: popup.minX, y: tile.maxY, width: popup.width,
                            height: max(0, popup.minY - tile.maxY))
        return popup.contains(point) || bridge.contains(point)
    }

    private let select: (WindowThumbnail) -> Void
    private let windows: [WindowThumbnail]

    init(windows: [WindowThumbnail], appName: String, available: CGFloat, select: @escaping (WindowThumbnail) -> Void) {
        self.windows = windows
        self.select = select
        let width = CGFloat(windows.count) * 188
        super.init(frame: NSRect(x: 0, y: 0, width: min(width + 20, available), height: 160))
        let glass = Glass(radius: 20)
        glass.frame = bounds
        addSubview(glass)
        let scroll = NSScrollView(frame: bounds.insetBy(dx: 10, dy: 8))
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = width > scroll.frame.width
        scroll.scrollerStyle = .overlay
        let row = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 144))
        for (index, window) in windows.enumerated() {
            let name = window.title.isEmpty ? "\(appName) · \(index + 1)" : window.title
            let button = NSButton(title: name, image: window.image, target: self, action: #selector(choose(_:)))
            button.tag = index
            button.isBordered = false
            button.imagePosition = .imageAbove
            button.imageScaling = .scaleProportionallyUpOrDown
            button.lineBreakMode = .byTruncatingTail
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.frame = NSRect(x: 6 + CGFloat(index) * 188, y: 8, width: 176, height: 130)
            row.addSubview(button)
        }
        scroll.documentView = row
        addSubview(scroll)
    }

    @objc private func choose(_ sender: NSButton) { select(windows[sender.tag]) }
    required init?(coder: NSCoder) { nil }
}
