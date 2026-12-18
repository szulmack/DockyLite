import Foundation
import CoreFoundation
import Darwin

// Ventura Launch Services sends this event before the system Dock draws its
// bounce. Subscribe to that single read-only event. The ABI is verified by
// the GUI fixture and is gated to the Intel Ventura build.
final class NativeAttentionObserver {
    private static let wantsAttentionChanged: UInt32 = 563
    private typealias Callback = @convention(c) (UInt32, CFDictionary?, CFTypeRef?, UnsafeMutableRawPointer?,
                                                UInt32, OpaquePointer?, Double) -> Void
    private typealias Schedule = @convention(c) (Int32, Callback, UInt64, UnsafeMutableRawPointer?,
                                                CFRunLoop, CFString) -> OpaquePointer?
    private typealias Modify = @convention(c) (OpaquePointer, Int, UnsafePointer<UInt32>?, Int,
                                              UnsafePointer<UInt32>?, CFTypeRef?, CFTypeRef?) -> Int32
    private typealias Unschedule = @convention(c) (OpaquePointer) -> Int32
    private typealias CopyItem = @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?

    private static weak var current: NativeAttentionObserver?
    private let changed: (pid_t, Bool) -> Void
    private var handle: UnsafeMutableRawPointer?
    private var receiver: OpaquePointer?
    private var unschedule: Unschedule?
    private var copyItem: CopyItem?
    var isListening: Bool { receiver != nil }

    init(changed: @escaping (pid_t, Bool) -> Void) { self.changed = changed }
    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        #if arch(x86_64)
        if isListening { return true }
        guard Self.current == nil, ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 13,
              let framework = dlopen("/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
                                     RTLD_LAZY | RTLD_LOCAL) else { return false }
        guard let scheduleSymbol = dlsym(framework, "_LSScheduleNotificationFunction"),
              let modifySymbol = dlsym(framework, "_LSModifyNotification"),
              let unscheduleSymbol = dlsym(framework, "_LSUnscheduleNotificationFunction"),
              let copySymbol = dlsym(framework, "_LSCopyApplicationInformationItem") else {
            dlclose(framework)
            return false
        }
        let schedule = unsafeBitCast(scheduleSymbol, to: Schedule.self)
        let modify = unsafeBitCast(modifySymbol, to: Modify.self)
        let unschedule = unsafeBitCast(unscheduleSymbol, to: Unschedule.self)
        let callback: Callback = { code, data, asn, _, _, _, _ in
            guard code == NativeAttentionObserver.wantsAttentionChanged, let current = NativeAttentionObserver.current,
                  let wants = (data as? [String: Any])?["LSWantsAttention"] as? Bool,
                  let asn = asn else { return }
            current.received(asn: asn, wants: wants)
        }
        guard let receiver = schedule(-2, callback, 0, nil, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) else {
            dlclose(framework)
            return false
        }
        var code = Self.wantsAttentionChanged
        guard modify(receiver, 1, &code, 0, nil, nil, nil) == 0 else {
            _ = unschedule(receiver)
            dlclose(framework)
            return false
        }
        handle = framework
        self.receiver = receiver
        self.unschedule = unschedule
        copyItem = unsafeBitCast(copySymbol, to: CopyItem.self)
        Self.current = self
        return true
        #else
        return false
        #endif
    }

    func stop() {
        if Self.current === self { Self.current = nil }
        if let receiver = receiver { _ = unschedule?(receiver) }
        receiver = nil
        unschedule = nil
        copyItem = nil
        if let handle = handle { dlclose(handle) }
        handle = nil
    }

    private func received(asn: CFTypeRef, wants: Bool) {
        guard let number = copyItem?(-2, asn, "pid" as CFString)?.takeRetainedValue() as? NSNumber,
              number.int32Value > 0 else { return }
        changed(number.int32Value, wants)
    }
}
