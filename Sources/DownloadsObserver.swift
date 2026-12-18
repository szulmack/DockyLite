import Foundation
import Darwin

struct DownloadArrivalTracker {
    struct File: Equatable {
        let name: String
        let date: Date?
        let size: Int?
    }

    private var known: [String: Date?] = [:]
    private var pending: [String: File] = [:]
    var isSettling: Bool { !pending.isEmpty }

    init(initial: [File]) {
        for file in Self.finishedCandidates(initial) { known[file.name] = .some(file.date) }
    }

    mutating func update(_ files: [File]) -> [String] {
        let names = Set(files.map(\.name))
        known = known.filter { names.contains($0.key) }
        var next: [String: File] = [:]
        var arrived: [String] = []
        for file in Self.finishedCandidates(files) where known[file.name] != .some(file.date) {
            if pending[file.name] == file {
                known[file.name] = .some(file.date)
                arrived.append(file.name)
            } else {
                next[file.name] = file
            }
        }
        pending = next
        return arrived
    }

    static func isIncomplete(_ name: String) -> Bool {
        partialExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    private static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial", "filepart", "tmp"]

    static func finishedCandidates(_ files: [File]) -> [File] {
        let (partial, other) = files.reduce(into: ([String](), [File]())) { result, file in
            guard !file.name.hasPrefix(".") else { return }
            let name = file.name as NSString
            if isIncomplete(file.name) {
                result.0.append(name.deletingPathExtension)
            } else {
                result.1.append(file)
            }
        }
        return other.filter { file in
            !partial.contains { $0 == file.name || $0.hasPrefix(file.name + ".") }
        }
    }
}

final class DownloadsObserver {
    private let directory: URL
    private let changed: (URL?, [URL]) -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pendingScan: DispatchWorkItem?
    private var tracker: DownloadArrivalTracker?
    private var previousPreview: DownloadArrivalTracker.File?

    init(directory: URL, changed: @escaping (URL?, [URL]) -> Void) {
        self.directory = directory
        self.changed = changed
    }

    deinit {
        source?.cancel()
        pendingScan?.cancel()
    }

    func start() throws {
        guard source == nil else { return }
        let fd = open(directory.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        do {
            let initial = try snapshot()
            tracker = DownloadArrivalTracker(initial: initial)
            publishPreview(initial, arrivals: [])
        } catch {
            close(fd)
            throw error
        }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                         eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        watcher.setEventHandler { [weak self] in
            guard let self = self, let event = self.source?.data else { return }
            if event.intersection([.rename, .delete, .revoke]).isEmpty {
                self.scheduleScan()
            } else {
                self.stop()
                try? self.start()
            }
        }
        watcher.setCancelHandler { close(fd) }
        source = watcher
        watcher.resume()
        scheduleScan()
    }

    func stop() {
        source?.cancel()
        source = nil
        pendingScan?.cancel()
        pendingScan = nil
        tracker = nil
        previousPreview = nil
    }

    private func scheduleScan() {
        pendingScan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        pendingScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func scan() {
        pendingScan = nil
        guard let files = try? snapshot(), let newNames = tracker?.update(files) else { return }
        if tracker?.isSettling == true { scheduleScan() }
        publishPreview(files, arrivals: newNames)
    }

    private func publishPreview(_ files: [DownloadArrivalTracker.File], arrivals: [String]) {
        let newest = DownloadArrivalTracker.finishedCandidates(files).max {
            let lhs = $0.date ?? .distantPast, rhs = $1.date ?? .distantPast
            if lhs != rhs { return lhs < rhs }
            return $0.name.localizedStandardCompare($1.name) == .orderedDescending
        }
        guard newest != previousPreview || !arrivals.isEmpty else { return }
        previousPreview = newest
        changed(newest.map { directory.appendingPathComponent($0.name) },
                arrivals.map { directory.appendingPathComponent($0) })
    }

    private func snapshot() throws -> [DownloadArrivalTracker.File] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                                options: .skipsHiddenFiles)
        return urls.compactMap { url in
            guard let value = try? url.resourceValues(forKeys: keys) else { return nil }
            return DownloadArrivalTracker.File(name: url.lastPathComponent,
                date: value.addedToDirectoryDate ?? value.creationDate, size: value.fileSize)
        }
    }
}
