import Foundation
import CoreFoundation
import Darwin

// Docky 0.9.7 (Copyright (C) 2026 Jose Quintero, GPLv3) documented the
// delayed-autohide approach. Docky Lite journals only the keys it changes.
struct DockPreferenceAccess {
    var refresh: () -> Bool
    var read: (String) -> Any?
    var write: (String, Any?) -> Void
    var restart: () throws -> Void

    static var system: Self {
        let domain = "com.apple.dock" as CFString
        return Self(
            refresh: { CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) },
            read: { CFPreferencesCopyValue($0 as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) },
            write: { key, value in
                CFPreferencesSetValue(key as CFString, value as CFPropertyList?, domain,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            },
            restart: {
                let command = Process()
                command.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                command.arguments = ["-u", NSUserName(), "-TERM", "Dock"]
                command.standardOutput = FileHandle.nullDevice
                command.standardError = FileHandle.nullDevice
                try command.run()
                command.waitUntilExit()
                // If the Dock has already exited, the next instance reads the synchronized preferences.
            }
        )
    }
}

struct NativeDockJournal {
    private static let overrides: [String: Any] = ["autohide": true, "autohide-delay": 1000.0]
    let directory: URL
    let preferences: DockPreferenceAccess
    var file: URL { directory.appendingPathComponent("dock-recovery.plist") }

    func locked(_ work: () throws -> Void) throws {
        try WorkspaceFiles.validatePrivateDirectory(directory)
        let lock = directory.appendingPathComponent("dock-recovery.lock").path
        let fd = open(lock, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try work()
    }

    private static func validValues(_ values: [String: Any]) -> Bool {
        for (key, value) in values {
            guard let number = value as? NSNumber else { return false }
            switch key {
            case "autohide":
                guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
            case "autohide-delay":
                guard CFGetTypeID(number) == CFNumberGetTypeID(), number.doubleValue.isFinite else { return false }
            default:
                return false
            }
        }
        return true
    }

    func begin() throws {
        try restore()
        guard preferences.refresh() else { throw CocoaError(.fileReadNoPermission) }
        var values: [String: Any] = [:]
        for key in Self.overrides.keys { values[key] = preferences.read(key) }
        guard Self.validValues(values) else { throw CocoaError(.fileReadCorruptFile) }
        let propertyList: [String: Any] = ["version": 1, "values": values]
        let data = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .binary, options: 0)
        try data.write(to: file, options: .atomic)
        for (key, value) in Self.overrides { preferences.write(key, value) }
        guard preferences.refresh() else { throw CocoaError(.fileWriteNoPermission) }
        try preferences.restart()
    }

    func restore() throws {
        guard let data = try WorkspaceFiles.readRegularFile(file, limit: 4096) else { return }
        guard let propertyList = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              propertyList["version"] as? Int == 1, let values = propertyList["values"] as? [String: Any],
              Self.validValues(values) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard preferences.refresh() else { throw CocoaError(.fileReadNoPermission) }
        for key in Self.overrides.keys { preferences.write(key, values[key]) }
        guard preferences.refresh() else { throw CocoaError(.fileWriteNoPermission) }
        try preferences.restart()
        try FileManager.default.removeItem(at: file)
    }

    static func waitForOwner() {
        var byte: UInt8 = 0
        while true {
            let result = read(STDIN_FILENO, &byte, 1)
            if result == 0 || (result < 0 && errno != EINTR) { return }
        }
    }

    func watch(untilParentExits: () -> Void) throws {
        try locked {
            do {
                try begin()
            } catch {
                try restore()
                throw error
            }
            untilParentExits()
            try restore()
        }
    }
}

final class NativeDockSession {
    private var writer: FileHandle?
    private var process: Process?
    var isEngaged: Bool { process != nil }
    var isStopping: Bool { process != nil && writer == nil }

    func start(completion: @escaping (Bool) -> Void) throws {
        guard process == nil, let executable = Bundle.main.executableURL else { return }
        let worker = Process()
        let pipe = Pipe()
        worker.executableURL = executable
        worker.arguments = ["--native-dock-watch", String(getpid())]
        worker.standardInput = pipe
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice
        worker.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                try? self?.writer?.close()
                self?.writer = nil
                self?.process = nil
                completion(task.terminationStatus == 0)
            }
        }
        try worker.run()
        writer = pipe.fileHandleForWriting
        process = worker
    }

    func stop() {
        try? writer?.close()
        writer = nil
    }
}
