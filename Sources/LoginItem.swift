import Foundation
import ServiceManagement

struct LoginItemAccess {
    var status: () -> SMAppService.Status
    var register: () throws -> Void
    var unregister: () throws -> Void

    static var system: Self {
        let service = SMAppService.mainApp
        return Self(status: { service.status }, register: { try service.register() },
                    unregister: { try service.unregister() })
    }

    var isRegistered: Bool {
        let current = status()
        return current == .enabled || current == .requiresApproval
    }

    func shouldHideDock(optedIn: Bool) -> Bool {
        optedIn && status() == .enabled
    }

    func setEnabled(_ enable: Bool, persist: (Bool) throws -> Void) throws {
        let wasRegistered = isRegistered
        if enable {
            if !wasRegistered {
                do { try register() }
                catch { if !isRegistered { throw error } }
            }
            do { try persist(true) }
            catch {
                if !wasRegistered { try? unregister() }
                throw error
            }
        } else {
            // Withdraw permission to hide the Dock even if macOS fails to remove the login item.
            try persist(false)
            if wasRegistered {
                do { try unregister() }
                catch { if isRegistered { throw error } }
            }
        }
    }
}
