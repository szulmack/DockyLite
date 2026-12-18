import Foundation

enum DockDragItem: Codable, Equatable {
    case tile(String)
    case folderApp(folder: String, bundleID: String)
    case availableApp(String)
}

enum DockDropTarget: Equatable {
    case pinned(before: String?)
    case trailing(before: String?)
    case folder(String, before: String?)
    case group(with: DockDragItem)
}

extension Layout {
    var runningAppsExcludedFromDock: Set<String> {
        (hiddenRunningBundleIDs ?? []).union(removedRunningBundleIDs ?? []).union(representedApps)
    }

    private func app(for source: DockDragItem) -> Tile? {
        switch source {
        case .tile(let id):
            return pinned.first { $0.id == id && $0.kind == .app && $0.bundleID != nil }
        case .availableApp(let id):
            return !id.isEmpty && !representedApps.contains(id) ? .app(id) : nil
        case .folderApp(let folder, let bundleID):
            return pinned.contains { $0.id == folder && $0.kind == .appFolder && $0.members.contains(bundleID) }
                ? .app(bundleID) : nil
        }
    }

    private mutating func detach(_ source: DockDragItem) {
        switch source {
        case .tile(let id):
            pinned.removeAll { $0.id == id }
            trailing.removeAll { $0.id == id }
        case .folderApp(let folder, let bundleID):
            if let index = pinned.firstIndex(where: { $0.id == folder && $0.kind == .appFolder }) {
                pinned[index].members.removeAll { $0 == bundleID }
            }
        case .availableApp:
            break
        }
    }

    func dropping(_ source: DockDragItem, onto target: DockDropTarget, folderID: String) -> Layout? {
        var next = self
        switch target {
        case .pinned(let before):
            guard before.map({ id in pinned.contains { $0.id == id } }) ?? true else { return nil }
            if case .tile(let id) = source {
                guard pinned.contains(where: { $0.id == id }) else { return nil }
                next.move(id, before: before)
            } else {
                guard let tile = app(for: source), let bundleID = tile.bundleID else { return nil }
                next.detach(source)
                guard !next.representedApps.contains(bundleID) else { return nil }
                next.pin(tile, before: before)
            }
        case .trailing(let before):
            guard case .tile(let id) = source, id != before,
                  let item = trailing.first(where: { $0.id == id }),
                  before.map({ key in trailing.contains { $0.id == key } }) ?? true else { return nil }
            next.detach(source)
            let destination = before.flatMap { key in next.trailing.firstIndex { $0.id == key } } ?? next.trailing.count
            next.trailing.insert(item, at: destination)
        case .folder(let id, let before):
            guard let folder = pinned.first(where: { $0.id == id && $0.kind == .appFolder }),
                  let bundleID = app(for: source)?.bundleID, bundleID != Tile.finder.bundleID,
                  bundleID != before, before.map({ folder.members.contains($0) }) ?? true else { return nil }
            if folder.members.contains(bundleID) && source != .folderApp(folder: id, bundleID: bundleID) { return nil }
            next.detach(source)
            guard let index = next.pinned.firstIndex(where: { $0.id == id }) else { return nil }
            let destination = before.flatMap { next.pinned[index].members.firstIndex(of: $0) }
                ?? next.pinned[index].members.count
            next.pinned[index].members.insert(bundleID, at: destination)
            next.removedRunningBundleIDs?.remove(bundleID)
        case .group(let destination):
            guard dockPreferences?.groupAppsByDragging != false,
                  let from = app(for: source)?.bundleID, let to = app(for: destination)?.bundleID,
                  from != to, from != Tile.finder.bundleID, to != Tile.finder.bundleID,
                  !folderID.isEmpty, !pinned.contains(where: { $0.id == folderID }) else { return nil }
            if case .folderApp = destination { return nil }
            let following: [Tile]
            if case .tile(let id) = destination, let index = pinned.firstIndex(where: { $0.id == id }) {
                following = Array(pinned.dropFirst(index + 1))
            } else {
                following = []
            }
            next.detach(source)
            next.detach(destination)
            let index = following.compactMap { tile in next.pinned.firstIndex { $0.id == tile.id } }.first ?? next.pinned.count
            next.pinned.insert(Tile(id: folderID, kind: .appFolder, name: "Apps", members: [to, from]), at: index)
            next.removedRunningBundleIDs?.remove(from)
            next.removedRunningBundleIDs?.remove(to)
        }
        return next == self ? nil : next
    }

    mutating func discard(_ source: DockDragItem) {
        let hidden: [String]
        switch source {
        case .tile(let id):
            guard let tile = (pinned + trailing).first(where: { $0.id == id }) else { return }
            hidden = tile.members + [tile.bundleID].compactMap { $0 }
        default:
            guard let bundleID = app(for: source)?.bundleID else { return }
            hidden = [bundleID]
        }
        detach(source)
        if !hidden.isEmpty { removedRunningBundleIDs = (removedRunningBundleIDs ?? []).union(hidden) }
    }

    mutating func restoreBuiltInTile(_ kind: Tile.Kind) {
        guard let tile = Self.standard.trailing.first(where: { $0.kind == kind }),
              !trailing.contains(where: { $0.kind == kind }) else { return }
        if kind == .downloads, let trashIndex = trailing.firstIndex(where: { $0.kind == .trash }) {
            trailing.insert(tile, at: trashIndex)
        } else {
            trailing.append(tile)
        }
    }
}

enum DockDragRelease {
    static func shouldRemove(at point: CGPoint, windows: [CGRect], cancelled: Bool, accepted: Bool) -> Bool {
        !cancelled && !accepted && !windows.isEmpty && windows.allSatisfy {
            !$0.insetBy(dx: -16, dy: -16).contains(point)
        }
    }
}
