import AppKit
import ApplicationServices

final class WindowAccess {
    private var cyclePID: pid_t?
    private var orderedWindows: [AXUIElement] = []

    static func value<T>(_ element: AXUIElement, _ key: String, as type: T.Type = T.self) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result as? T
    }

    static func element(for app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.15)
        return element
    }

    func focus(_ app: NSRunningApplication, cycle: Bool) -> Bool {
        let element = Self.element(for: app)
        guard let windows: [AXUIElement] = Self.value(element, kAXWindowsAttribute) else { return false }
        let usable = windows.filter { window in
            let subrole: String? = Self.value(window, kAXSubroleAttribute)
            return subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole
        }
        if cyclePID != app.processIdentifier || !cycle {
            cyclePID = app.processIdentifier
            orderedWindows = usable
        } else {
            orderedWindows = orderedWindows.filter { old in usable.contains { CFEqual(old, $0) } }
            orderedWindows += usable.filter { new in !orderedWindows.contains { CFEqual(new, $0) } }
        }
        let focused: AXUIElement? = Self.value(element, kAXFocusedWindowAttribute)
        let visible = usable.filter { Self.value($0, kAXMinimizedAttribute, as: Bool.self) != true }
        let target: AXUIElement?
        if cycle, !orderedWindows.isEmpty {
            if let focused = focused, let index = orderedWindows.firstIndex(where: { CFEqual($0, focused) }) {
                target = orderedWindows[(index + 1) % orderedWindows.count]
            } else {
                target = visible.first ?? usable.first
            }
        } else {
            target = focused ?? visible.first ?? usable.first
        }
        guard let window = target else { return false }
        var restored = false
        if Self.value(window, kAXMinimizedAttribute, as: Bool.self) == true {
            restored = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
        }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success || restored
    }
}
