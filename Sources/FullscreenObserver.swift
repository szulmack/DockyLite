import AppKit
import ApplicationServices

final class FullscreenObserver {
    private var observer: AXObserver?
    private var focused: AXUIElement?
    private var appElement: AXUIElement?
    private var pid: pid_t?
    private let changed: () -> Void

    init(changed: @escaping () -> Void) { self.changed = changed }
    deinit { stop() }

    func trackFrontmost() {
        let app = NSWorkspace.shared.frontmostApplication
        guard AXIsProcessTrusted(), let app = app else { stop(); return }
        if app.processIdentifier == pid { return }
        stop()
        var newObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, context in
            guard let context = context else { return }
            let selfReference = Unmanaged<FullscreenObserver>.fromOpaque(context).takeUnretainedValue()
            if notification as String == kAXFocusedWindowChangedNotification { selfReference.trackFocused() }
            selfReference.changed()
        }
        guard AXObserverCreate(app.processIdentifier, callback, &newObserver) == .success,
              let newObserver = newObserver else { return }
        observer = newObserver
        pid = app.processIdentifier
        let element = WindowAccess.element(for: app)
        appElement = element
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .commonModes)
        AXObserverAddNotification(newObserver, element, kAXFocusedWindowChangedNotification as CFString,
                                  Unmanaged.passUnretained(self).toOpaque())
        trackFocused()
    }

    private let windowNotifications = [kAXResizedNotification, kAXMovedNotification, kAXUIElementDestroyedNotification]

    private func trackFocused() {
        guard let observer = observer, let appElement = appElement else { return }
        if let focused = focused {
            for name in windowNotifications { AXObserverRemoveNotification(observer, focused, name as CFString) }
        }
        focused = WindowAccess.value(appElement, kAXFocusedWindowAttribute)
        if let focused = focused {
            for name in windowNotifications {
                AXObserverAddNotification(observer, focused, name as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
        }
    }

    private func stop() {
        if let observer = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        focused = nil
        appElement = nil
        pid = nil
    }

    static func covers(_ screen: NSScreen) -> Bool {
        guard let primary = NSScreen.screens.first,
              let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]] else { return false }
        let expected = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY,
                              width: screen.frame.width, height: screen.frame.height)
        for window in entries {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  abs(frame.minX - expected.minX) <= 2, abs(frame.minY - expected.minY) <= 2,
                  abs(frame.maxX - expected.maxX) <= 2, abs(frame.maxY - expected.maxY) <= 2 else { continue }
            return true
        }
        return false
    }
}
