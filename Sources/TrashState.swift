import Foundation
import Darwin

final class TrashState {
    enum Status: String { case empty, full, unavailable }

    let url: URL
    private(set) var status: Status = .unavailable
    private let openForEvents: (URL) -> Int32
    private var source: DispatchSourceFileSystemObject?
    private var refreshTimer: Timer?
    private var isVisible = false
    var onChange: (() -> Void)?

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true),
         openForEvents: @escaping (URL) -> Int32 = { open($0.path, O_EVTONLY | O_CLOEXEC) }) {
        self.url = url
        self.openForEvents = openForEvents
    }

    deinit {
        source?.cancel()
        refreshTimer?.invalidate()
    }

    static func read(_ url: URL) -> Status {
        let metadata = readFromMetadata(url)
        if metadata != .unavailable { return metadata }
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

    // Finder may leave one metadata entry in an otherwise empty directory.
    static func readFromMetadata(_ url: URL) -> Status {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.dirattr = UInt32(ATTR_DIR_ENTRYCOUNT)
        var lengthAndCount: [UInt32] = [0, 0]
        let result = lengthAndCount.withUnsafeMutableBytes { buffer in
            getattrlist(url.path, &request, buffer.baseAddress, buffer.count, 0)
        }
        guard result == 0, lengthAndCount[0] == 2 * MemoryLayout<UInt32>.size else { return .unavailable }
        switch lengthAndCount[1] {
        case 0:
            return .empty
        case 1:
            var info = stat()
            let metadataPath = url.appendingPathComponent(".DS_Store").path
            if lstat(metadataPath, &info) == 0 { return .empty }
            return errno == ENOENT ? .full : .unavailable
        default:
            return .full
        }
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible {
            refresh()
        } else {
            updateRefreshTimer()
        }
    }

    private func refresh() {
        // Attach first so changes during the read can trigger a fresh snapshot.
        if source == nil { watchDirectory() }
        let next = Self.read(url)
        if next != status {
            status = next
            onChange?()
        }
        updateRefreshTimer()
    }

    private func watchDirectory() {
        let fd = openForEvents(url)
        guard fd >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                         eventMask: [.write, .attrib, .rename, .delete, .revoke], queue: .main)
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

    private func updateRefreshTimer() {
        guard isVisible, source == nil || status == .unavailable else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            return
        }
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = 0.3
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
