import Foundation
import Darwin

final class TrashState {
    enum Status: Equatable { case empty, full, unavailable }

    let url: URL
    private(set) var status: Status = .unavailable
    private var source: DispatchSourceFileSystemObject?
    var onChange: (() -> Void)?

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)) {
        self.url = url
    }

    deinit { source?.cancel() }

    // Read one entry at most, apart from filesystem metadata Finder leaves behind.
    static func read(_ url: URL) -> Status {
        guard let directory = opendir(url.path) else { return .unavailable }
        defer { closedir(directory) }
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 ? .empty : .unavailable }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." && name != ".DS_Store" { return .full }
        }
    }

    func refresh() {
        let next = Self.read(url)
        if next != status {
            status = next
            onChange?()
        }
        guard source == nil, next != .unavailable else { return }
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                         eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        watcher.setEventHandler { [weak self] in
            guard let self = self else { return }
            if let event = self.source?.data, !event.intersection([.rename, .delete, .revoke]).isEmpty {
                self.source?.cancel()
                self.source = nil
            }
            self.refresh()
        }
        watcher.setCancelHandler { close(fd) }
        source = watcher
        watcher.resume()
    }
}
