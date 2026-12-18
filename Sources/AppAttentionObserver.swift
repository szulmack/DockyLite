import AppKit
import ApplicationServices

final class AppAttentionObserver {
    private let appeared: (String) -> Void
    private var observations: [pid_t: AXObserver] = [:]
    private let notifications = [kAXWindowCreatedNotification, kAXSheetCreatedNotification]

    init(appeared: @escaping (String) -> Void) { self.appeared = appeared }

    deinit { for observer in observations.values { detach(observer) } }

    func refresh(apps: [NSRunningApplication]) {
        let eligible = AXIsProcessTrusted() ? apps : []
        let pids = Set(eligible.map(\.processIdentifier))
        for pid in observations.keys.filter({ !pids.contains($0) }) {
            if let observer = observations.removeValue(forKey: pid) { detach(observer) }
        }
        for app in eligible where observations[app.processIdentifier] == nil { attach(app) }
    }

    private func attach(_ app: NSRunningApplication) {
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, name, context in
            guard let context = context else { return }
            Unmanaged<AppAttentionObserver>.fromOpaque(context).takeUnretainedValue().windowCreated(element, name as String)
        }
        guard AXObserverCreate(app.processIdentifier, callback, &observer) == .success,
              let observer = observer else { return }
        let root = WindowAccess.element(for: app)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var registered = false
        for name in notifications {
            if AXObserverAddNotification(observer, root, name as CFString, context) == .success { registered = true }
        }
        guard registered else { return }
        observations[app.processIdentifier] = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func detach(_ observer: AXObserver) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func windowCreated(_ element: AXUIElement, _ name: String) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              let app = NSRunningApplication(processIdentifier: pid), !app.isActive,
              let id = app.bundleIdentifier else { return }
        AXUIElementSetMessagingTimeout(element, 0.1)
        let subrole: String? = WindowAccess.value(element, kAXSubroleAttribute)
        if name == kAXSheetCreatedNotification || subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole ||
            WindowAccess.value(element, kAXModalAttribute, as: Bool.self) == true {
            appeared(id)
        }
    }
}
