import Foundation
import Darwin

struct Tile: Codable, Equatable {
    enum Kind: String, Codable {
        case app, appFolder, divider, spacer, flexibleSpacer, launchpad, missionControl, downloads, trash

        var isSpacer: Bool { self == .spacer || self == .flexibleSpacer }

        var systemUtility: URL? {
            switch self {
            case .launchpad: return URL(fileURLWithPath: "/System/Applications/Launchpad.app")
            case .missionControl: return URL(fileURLWithPath: "/System/Applications/Mission Control.app")
            default: return nil
            }
        }
    }
    let id: String
    let kind: Kind
    var name: String
    var bundleID: String? = nil
    var members: [String] = []
    var expandsInline: Bool?
    var separatorStyle: SeparatorStyle?

    static let finder = Tile(id: "fixed:finder", kind: .app, name: "Finder", bundleID: "com.apple.finder")
    static func app(_ bundleID: String, name: String? = nil) -> Tile {
        Tile(id: "app:" + bundleID, kind: .app, name: name ?? bundleID, bundleID: bundleID)
    }
}

enum SeparatorStyle: String, Codable, CaseIterable {
    case line, bold, dots

    var title: String {
        switch self {
        case .line: return "Thin Line"
        case .bold: return "Bold Line"
        case .dots: return "Dots"
        }
    }
}

struct DockWidth {
    let scale: CGFloat
    let extraPerSpacer: CGFloat
    let width: CGFloat

    init(naturalWidth: CGFloat, availableWidth: CGFloat, flexibleCount: Int) {
        let available = max(0, availableWidth)
        scale = min(1, available / max(1, naturalWidth))
        let fitted = naturalWidth * scale
        width = flexibleCount > 0 ? available : fitted
        extraPerSpacer = flexibleCount > 0 ? max(0, width - fitted) / CGFloat(flexibleCount) : 0
    }

    func tileWidth(_ natural: CGFloat, flexible: Bool) -> CGFloat {
        natural * scale + (flexible ? extraPerSpacer : 0)
    }
}

enum DockBackgroundMode: String, Codable, CaseIterable {
    case system, light, dark, custom

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        case .custom: return "Custom Color"
        }
    }
}

struct DockBackgroundColor: Codable, Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    static let standard = DockBackgroundColor(red: 77, green: 119, blue: 171)
}

struct DockPreferences: Codable, Equatable {
    var dockSize = 65.0
    var iconSize = 53.0
    var iconPadding = 3.0
    private var additionalItemSpacing: Double?
    var spacerWidth = 22.0
    var separatorStyle: SeparatorStyle?
    var groupAppsByDragging: Bool?
    var transparency = 0.0
    var backgroundMode: DockBackgroundMode?
    var backgroundColor: DockBackgroundColor?
    private var backgroundBlur: Double?
    private var backgroundDarkness: Double?

    var blur: Double {
        get { backgroundBlur ?? 100 }
        set { backgroundBlur = newValue }
    }

    var darkness: Double {
        get { backgroundDarkness ?? 0 }
        set { backgroundDarkness = newValue }
    }
    var cornerRadius = 31.0
    var dimIdleIcons = true
    var showRunningIndicators = true
    var showUnpinnedApps = true
    var shadeRunningGroup = true
    var autoHideDelay = 1.0
    var followPointer = true
    var showOnAllSpaces = true
    var hideInFullscreen = true

    static let standard = DockPreferences()

    var defaultSeparatorStyle: SeparatorStyle { separatorStyle ?? .line }

    var effectiveIconSize: Double { min(iconSize, dockSize - 2 * iconPadding) }

    var itemSpacing: Double {
        get { additionalItemSpacing ?? 0 }
        set { additionalItemSpacing = newValue }
    }

    var bounded: Self {
        var result = self
        func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        let defaults = Self.standard
        result.dockSize = clamp(dockSize, to: 42...96, fallback: defaults.dockSize)
        result.iconSize = clamp(iconSize, to: 24...90, fallback: defaults.iconSize)
        result.iconPadding = clamp(iconPadding, to: 0...8, fallback: defaults.iconPadding)
        if let spacing = additionalItemSpacing {
            result.itemSpacing = clamp(spacing, to: 0...24, fallback: defaults.itemSpacing)
        }
        result.spacerWidth = clamp(spacerWidth, to: 8...48, fallback: defaults.spacerWidth)
        result.transparency = clamp(transparency, to: 0...90, fallback: defaults.transparency)
        if let blur = backgroundBlur {
            result.blur = clamp(blur, to: 0...100, fallback: defaults.blur)
        }
        if let backgroundDarkness = backgroundDarkness {
            result.darkness = clamp(backgroundDarkness, to: 0...100, fallback: 0)
        }
        result.cornerRadius = clamp(cornerRadius, to: 12...48, fallback: defaults.cornerRadius)
        result.autoHideDelay = clamp(autoHideDelay, to: 0.2...4, fallback: defaults.autoHideDelay)
        return result
    }
}

struct Layout: Codable, Equatable {
    var pinned: [Tile]
    var trailing: [Tile]
    var autoHide = true
    var hiddenRunningBundleIDs: Set<String>?
    var removedRunningBundleIDs: Set<String>?
    var dockPreferences: DockPreferences?
    var startAtLoginAndHideDock: Bool?
    var watchDownloads: Bool?
    var windowThumbnails: Bool?

    var preferences: DockPreferences { dockPreferences?.bounded ?? .standard }

    static let standard = Layout(
        pinned: [.finder],
        trailing: [Tile(id: "downloads", kind: .downloads, name: "Downloads"),
                   Tile(id: "trash", kind: .trash, name: "Trash")]
    )

    var representedApps: Set<String> {
        Set(pinned.flatMap { $0.members + [$0.bundleID].compactMap { $0 } })
    }

    mutating func pin(_ tile: Tile, before target: String? = nil) {
        guard let id = tile.bundleID, !representedApps.contains(id) else { return }
        removedRunningBundleIDs?.remove(id)
        if id == Tile.finder.bundleID {
            pinned.insert(.finder, at: 0)
            return
        }
        let index = target.flatMap { key in pinned.firstIndex { $0.id == key } } ?? pinned.count
        let reserved = pinned.first?.id == Tile.finder.id ? 1 : 0
        pinned.insert(tile, at: max(reserved, index))
    }

    mutating func move(_ source: String, before target: String?) {
        guard source != Tile.finder.id, source != target else { return }
        if let index = pinned.firstIndex(where: { $0.id == source }) {
            let item = pinned.remove(at: index)
            let destination = target.flatMap { key in pinned.firstIndex { $0.id == key } } ?? pinned.count
            let reserved = pinned.first?.id == Tile.finder.id ? 1 : 0
            pinned.insert(item, at: max(reserved, destination))
        } else if let index = trailing.firstIndex(where: { $0.id == source }),
                  let target = target,
                  trailing.contains(where: { $0.id == target }) {
            let item = trailing.remove(at: index)
            let destination = trailing.firstIndex(where: { $0.id == target })!
            trailing.insert(item, at: destination)
        }
    }

    mutating func remove(_ id: String) {
        guard id != Tile.finder.id else { return }
        pinned.removeAll { $0.id == id }
        trailing.removeAll { $0.id == id && $0.kind.isSpacer }
    }

    mutating func insertDivider(after id: String? = nil) {
        insertTile(.divider, name: "Separator", after: id)
    }

    mutating func insertSpacer(after id: String? = nil) {
        insertTile(.spacer, name: "Spacer", after: id)
    }

    mutating func insertFlexibleSpacer(after id: String? = nil) {
        insertTile(.flexibleSpacer, name: "Flexible Spacer", after: id)
    }

    mutating func addUtility(_ kind: Tile.Kind) {
        guard let url = kind.systemUtility, !pinned.contains(where: { $0.kind == kind }) else { return }
        insertTile(kind, name: url.deletingPathExtension().lastPathComponent, after: nil)
    }

    private mutating func insertTile(_ kind: Tile.Kind, name: String, after id: String?) {
        let index = id.flatMap { key in pinned.firstIndex { $0.id == key }.map { $0 + 1 } } ?? pinned.count
        pinned.insert(Tile(id: UUID().uuidString, kind: kind, name: name), at: index)
    }
}

struct ImportItem: Decodable {
    let kind: String
    let id: String
    let bundleIdentifier: String?
    let folderDisplayName: String?
    let folderBundleIdentifiers: [String]?
    let folderContentViewMode: String?
}

struct ImportProfile: Decodable {
    let id: String
    let pinnedItems: [ImportItem]
    let trailingItems: [ImportItem]
}

enum DockyImport {
    static func read(_ url: URL) throws -> Layout {
        guard let data = try WorkspaceFiles.readRegularFile(url, limit: 8 * 1024 * 1024) else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard let settings = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        let decoder = JSONDecoder()
        let profiles = try (settings["docky.profiles"] as? Data).map {
            try decoder.decode([ImportProfile].self, from: $0)
        } ?? []
        let active = profiles.first { $0.id == settings["docky.activeProfileID"] as? String }
        func items(_ key: String, fallback: [ImportItem]?) throws -> [ImportItem]? {
            if let blob = settings[key] as? Data {
                return try decoder.decode([ImportItem].self, from: blob)
            }
            return fallback
        }
        let pinned = try items("docky.pinnedItems", fallback: active?.pinnedItems)
        let trailing = try items("docky.trailingItems", fallback: active?.trailingItems)
        var layout = Layout.standard
        layout.autoHide = settings["docky.autohidesWindow"] as? Bool ?? true
        if let hidden = settings["docky.hiddenAppBundleIdentifiers"] as? [String] {
            layout.hiddenRunningBundleIDs = Set(hidden)
        }
        if let pinned = pinned {
            layout.pinned += pinned.compactMap { item in
                switch item.kind {
                case "app":
                    guard let id = item.bundleIdentifier, id != Tile.finder.bundleID else { return nil }
                    return Tile(id: item.id, kind: .app, name: id, bundleID: id)
                case "appFolder":
                    return Tile(id: item.id, kind: .appFolder, name: item.folderDisplayName ?? "Applications",
                                members: item.folderBundleIdentifiers ?? [],
                                expandsInline: item.folderContentViewMode == "inline" ? true : nil)
                case "divider": return Tile(id: item.id, kind: .divider, name: "Separator")
                case "spacer": return Tile(id: item.id, kind: .spacer, name: "Spacer")
                case "flexibleSpacer": return Tile(id: item.id, kind: .flexibleSpacer, name: "Flexible Spacer")
                case "launchpad": return Tile(id: item.id, kind: .launchpad, name: "Launchpad")
                case "missionControl": return Tile(id: item.id, kind: .missionControl, name: "Mission Control")
                default: return nil
                }
            }
        }
        if let trailing = trailing {
            layout.trailing = trailing.compactMap { item in
                switch item.kind {
                case "folder": return Tile(id: item.id, kind: .downloads, name: "Downloads")
                case "trash": return Tile(id: item.id, kind: .trash, name: "Trash")
                case "flexibleSpacer": return Tile(id: item.id, kind: .flexibleSpacer, name: "Flexible Spacer")
                default: return nil
                }
            }
        }
        return layout
    }
}

struct WorkspaceFiles {
    let root: URL
    private let workspace: Bool

    init(root: URL, workspace: Bool = true) {
        self.root = root
        self.workspace = workspace
    }

    var directory: URL { workspace ? root.appendingPathComponent(".local", isDirectory: true) : root }
    var state: URL { directory.appendingPathComponent("layout.json") }
    var reference: URL { root.appendingPathComponent("Reference/Docky.plist") }

    func load() throws -> Layout {
        if let data = try Self.readRegularFile(state, limit: 8 * 1024 * 1024) {
            return try JSONDecoder().decode(Layout.self, from: data)
        }
        if FileManager.default.fileExists(atPath: reference.path) {
            return try DockyImport.read(reference)
        }
        return .standard
    }

    static func readRegularFile(_ url: URL, limit: Int) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    static func validatePrivateDirectory(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Self.validatePrivateDirectory(directory)
    }

    func save(_ layout: Layout) throws {
        try prepare()
        try JSONEncoder().encode(layout).write(to: state, options: .atomic)
    }
}
