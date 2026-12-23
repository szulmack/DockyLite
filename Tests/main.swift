import Foundation
import ServiceManagement

private var assertions = 0

private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    assertions += 1
    if try !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func importTests(_ root: URL) throws {
    let source = root.appendingPathComponent("Reference/Docky.plist")
    guard FileManager.default.fileExists(atPath: source.path) else {
        print("Skipped local private reference checks (no reference file).")
        return
    }
    let raw = try PropertyListSerialization.propertyList(from: Data(contentsOf: source), format: nil)
    let settings = raw as! [String: Any]
    func savedItems(_ key: String) throws -> [[String: Any]] {
        try JSONSerialization.jsonObject(with: settings["docky." + key] as! Data) as! [[String: Any]]
    }

    let layout = try DockyImport.read(source)
    let expectedPinned = try savedItems("pinnedItems")
    let expectedTrailing = try savedItems("trailingItems")
    try check(layout.pinned.dropFirst().map { $0.kind.rawValue } == expectedPinned.compactMap { $0["kind"] as? String },
              "exact imported tile order")
    try check(layout.pinned.first == .finder, "fixed Finder first")
    try check(layout.pinned.dropFirst().map(\.id) == expectedPinned.compactMap { $0["id"] as? String },
              "exact imported pinned identifiers")
    try check(layout.pinned.dropFirst().map(\.bundleID) == expectedPinned.map { $0["bundleIdentifier"] as? String },
              "exact app identifiers")
    try check(layout.pinned.dropFirst().map(\.members) == expectedPinned.map {
        $0["folderBundleIdentifiers"] as? [String] ?? []
    }, "all folder memberships, in order, without checking installed apps")
    try check(layout.pinned.filter { $0.kind == .appFolder }.map(\.name) ==
              expectedPinned.compactMap { $0["folderDisplayName"] as? String }, "folder names")
    try check(layout.trailing.map(\.kind) == [.downloads, .trash], "trailing tile order")
    try check(layout.trailing.map(\.id) == expectedTrailing.compactMap { $0["id"] as? String },
              "exact imported trailing identifiers")
}

private func modelTests(_ root: URL) throws {
    let one = Tile.app("test.one")
    let two = Tile.app("test.two")
    let three = Tile.app("test.three")
    let folder = Tile(id: "test.folder", kind: .appFolder, name: "Folder", members: ["test.member"])
    var layout = Layout.standard
    layout.pinned.append(folder)
    layout.pin(one, before: Tile.finder.id)
    layout.pin(two)
    layout.pin(three, before: folder.id)
    layout.pin(.app("test.member"))
    layout.pin(two)
    try check(layout.pinned == [.finder, one, three, folder, two], "pin placement and de-duplication")
    layout.move(two.id, before: one.id)
    try check(layout.pinned == [.finder, two, one, three, folder], "drag to earlier insertion point")
    layout.move(two.id, before: nil)
    try check(layout.pinned == [.finder, one, three, folder, two], "drag to end")
    layout.move(Tile.finder.id, before: nil)
    layout.remove(Tile.finder.id)
    try check(layout.pinned.first == .finder, "Finder protection")
    layout.remove(one.id)
    layout.insertDivider(after: three.id)
    try check(layout.pinned.map(\.kind) == [.app, .app, .divider, .appFolder, .app], "unpin and add separator")
    let trailing = layout.trailing
    layout.move(trailing[1].id, before: trailing[0].id)
    try check(layout.trailing == trailing.reversed(), "trailing reorder")
    let files = WorkspaceFiles(root: root)
    layout.autoHide = false
    try files.save(layout)
    try check(try files.load() == layout, "atomic layout persistence round trip")

    let fallbackRoot = root.appendingPathComponent("fallback", isDirectory: true)
    let fixture = WorkspaceFiles(root: fallbackRoot)
    try FileManager.default.createDirectory(at: fixture.reference.deletingLastPathComponent(), withIntermediateDirectories: true)
    let folderItem: [String: Any] = ["id": "from-profile", "kind": "appFolder",
                                     "folderBundleIdentifiers": ["test.unavailable"]]
    let profile: [String: Any] = ["id": "test-profile", "pinnedItems": [folderItem], "trailingItems": [String]()]
    let data = try JSONSerialization.data(withJSONObject: [profile])
    let preferences: [String: Any] = ["docky.profiles": data, "docky.activeProfileID": "test-profile"]
    let plist = try PropertyListSerialization.data(fromPropertyList: preferences, format: .binary, options: 0)
    try plist.write(to: fixture.reference)
    let imported = try fixture.load()
    try check(imported.pinned.last?.members == ["test.unavailable"], "active profile fallback")
}

private func appBundleTests(_ root: URL) throws {
    func makeBundle(_ filename: String, package: String = "APPL", background: Bool = false,
                    executable: Bool = true) throws -> URL {
        let url = root.appendingPathComponent(filename, isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let binary = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: binary, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "test.dockylite." + url.deletingPathExtension().lastPathComponent,
            "CFBundleExecutable": "fixture",
            "CFBundlePackageType": package,
            "LSBackgroundOnly": background
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        if executable {
            let path = binary.appendingPathComponent("fixture")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: path)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        }
        return url
    }

    let app = try makeBundle("Regular.app")
    let background = try makeBundle("Background.app", background: true)
    let incorrectType = try makeBundle("Other.app", package: "BNDL")
    let noExecutable = try makeBundle("Missing.app", executable: false)
    let service = try makeBundle("Agent.xpc")
    let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    try check(Apps.applicationBundle(at: finder)?.bundleIdentifier == "com.apple.finder", "Ventura Finder is eligible")
    try check(Apps.applicationBundle(at: app) != nil, "regular runnable app is eligible")
    try check(Apps.applicationBundle(at: background) == nil, "background-only app is excluded")
    try check(Apps.applicationBundle(at: incorrectType) == nil, "generic bundle is excluded")
    try check(Apps.applicationBundle(at: noExecutable) == nil, "broken app is excluded")
    try check(Apps.applicationBundle(at: service) == nil, "XPC service is excluded")
}

private func trashTests(_ root: URL) throws {
    let trash = root.appendingPathComponent("trash-fixture", isDirectory: true)
    try check(TrashState.read(trash) == .unavailable, "unreadable Trash has an unknown state")
    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
    try check(TrashState.readFromMetadata(trash) == .empty, "an empty directory reports empty metadata")
    let finderMetadata = trash.appendingPathComponent(".DS_Store")
    try Data().write(to: finderMetadata)
    try check(TrashState.readFromMetadata(trash) == .empty, "Finder metadata does not fill the Trash")
    let item = trash.appendingPathComponent(".trashed-file")
    try Data().write(to: item)
    try check(TrashState.readFromMetadata(trash) == .full, "multiple entries include a real Trash item")
    try FileManager.default.removeItem(at: finderMetadata)
    try check(TrashState.readFromMetadata(trash) == .full, "a single hidden Trash item counts")
    try FileManager.default.removeItem(at: item)
    try check(TrashState.read(trash) == .empty, "removing the last item empties the Trash")

    func wait(for expected: TrashState.Status, in trash: TrashState, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while trash.status != expected && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return trash.status == expected
    }

    let observed = TrashState(url: trash)
    observed.setVisible(true)
    try Data().write(to: item)
    try check(wait(for: .full, in: observed, timeout: 1.5), "file notifications update the Trash from empty to full")
    try FileManager.default.removeItem(at: item)
    try check(wait(for: .empty, in: observed, timeout: 1.5), "file notifications update the Trash from full to empty")
    let moved = root.appendingPathComponent("trash-moved", isDirectory: true)
    try FileManager.default.moveItem(at: trash, to: moved)
    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
    try Data().write(to: item)
    try check(wait(for: .full, in: observed, timeout: 1.5), "the watcher follows a recreated Trash directory")
    observed.setVisible(false)

    let withoutEvents = TrashState(url: trash, openForEvents: { _ in -1 })
    withoutEvents.setVisible(true)
    try check(withoutEvents.status == .full, "attachments denied still get an initial Trash state")
    try FileManager.default.removeItem(at: item)
    try check(wait(for: .empty, in: withoutEvents), "the visible Trash refreshes when notifications are denied")
    withoutEvents.setVisible(false)
    try Data().write(to: item)
    try check(!wait(for: .full, in: withoutEvents), "the fallback timer stops when the dock is hidden")
    withoutEvents.setVisible(true)
    try check(withoutEvents.status == .full, "showing the dock refreshes the Trash immediately")
    withoutEvents.setVisible(false)
}

private func releaseStorageTests(_ scratch: URL) throws {
    let directory = scratch.appendingPathComponent("release-support", isDirectory: true)
    let files = WorkspaceFiles(root: directory, workspace: false)
    try check(files.directory == directory && files.state == directory.appendingPathComponent("layout.json"),
              "a packaged app uses its Application Support folder directly")
    try check(try files.load() == .standard, "a fresh release starts without private configuration")
    var layout = Layout.standard
    var options = layout.preferences
    options.dockSize = -200
    options.transparency = 100_000
    options.autoHideDelay = 99
    layout.dockPreferences = options
    try files.save(layout)
    let restored = try files.load().preferences
    try check(restored.dockSize == 42 && restored.transparency == 90 && restored.autoHideDelay == 4,
              "invalid saved geometry is bounded before it reaches AppKit")

    let original = directory.appendingPathComponent("unrelated.json")
    try FileManager.default.moveItem(at: files.state, to: original)
    try FileManager.default.createSymbolicLink(at: files.state, withDestinationURL: original)
    var rejectedLink = false
    do { _ = try files.load() } catch { rejectedLink = true }
    try check(rejectedLink, "the release does not follow a symlink used as its layout input")

    let oversized = directory.appendingPathComponent("oversized")
    try Data(repeating: 0, count: 16).write(to: oversized)
    var rejectedOversize = false
    do { _ = try WorkspaceFiles.readRegularFile(oversized, limit: 8) } catch { rejectedOversize = true }
    try check(rejectedOversize, "local files larger than their limit are rejected")
}

private func preferenceTests(_ root: URL) throws {
    let files = WorkspaceFiles(root: root.appendingPathComponent("preferences-fixture"))
    try check(try files.load().preferences == .standard, "older layouts use current dock defaults")
    var layout = Layout.standard
    layout.insertSpacer(after: Tile.finder.id)
    guard let spacer = layout.pinned.last else { preconditionFailure("missing spacer") }
    try check(spacer.kind == .spacer, "a spacer can be inserted after a pin")
    layout.pin(.app("test.after-spacer"))
    layout.move(spacer.id, before: nil)
    try check(layout.pinned.last?.id == spacer.id, "spacers follow normal drag ordering")
    layout.remove(spacer.id)
    try check(!layout.pinned.contains(where: { $0.id == spacer.id }), "spacers can be removed")
    var options = layout.preferences
    try check(options.itemSpacing == 0, "older preferences retain their original spacing")
    try check(options.blur == 100, "older preferences retain full system blur")
    try check(layout.windowThumbnails != true, "window thumbnails require opt-in")
    layout.windowThumbnails = true
    options.dockSize = 48
    options.iconPadding = 6
    options.itemSpacing = 16
    options.transparency = 38
    options.backgroundMode = .custom
    options.backgroundColor = DockBackgroundColor(red: 63, green: 110, blue: 169)
    options.darkness = 27
    options.blur = 42
    options.followPointer = false
    options.showOnAllSpaces = false
    options.hideInFullscreen = false
    try check(options.effectiveIconSize == 36, "icon size fits inside the chosen dock and padding")
    layout.dockPreferences = options
    layout.startAtLoginAndHideDock = true
    try files.save(layout)
    try check(try files.load() == layout, "Preferences and the explicit autostart choice survive relaunch")
    try check(try files.load().preferences.itemSpacing == 16 && files.load().preferences.effectiveIconSize == 36,
              "extra spacing persists independently of icon size")
    try check(try files.load().preferences.darkness == 27 && files.load().preferences.transparency == 38,
              "background darkness and transparency persist independently")
    try check(try files.load().preferences.blur == 42, "blur strength survives relaunch")
    options.blur = -20
    try check(options.bounded.blur == 0, "blur can be turned off")
    options.blur = 120
    try check(options.bounded.blur == 100, "blur is bounded to full strength")
    options.darkness = 110
    options.itemSpacing = 500
    try check(options.bounded.itemSpacing == 24, "item spacing is bounded")
    try check(options.bounded.darkness == 100 && DockPreferences.standard.darkness == 0,
              "darkness is bounded and older preferences use the system appearance")
}

private func flexibleSpacingTests(_ root: URL) throws {
    let compact = DockWidth(naturalWidth: 400, availableWidth: 800, flexibleCount: 0)
    try check(compact.width == 400 && compact.scale == 1, "fixed spacers keep a compact dock")
    let expanded = DockWidth(naturalWidth: 400, availableWidth: 800, flexibleCount: 2)
    try check(expanded.width == 800 && expanded.scale == 1 && expanded.tileWidth(22, flexible: true) == 222,
              "two flexible spacers share the available space equally")
    try check(expanded.tileWidth(22, flexible: false) == 22, "flexible space does not stretch fixed tiles")
    let crowded = DockWidth(naturalWidth: 800, availableWidth: 600, flexibleCount: 2)
    try check(crowded.width == 600 && crowded.scale == 0.75 && crowded.tileWidth(22, flexible: true) == 16.5,
              "crowded docks shrink and retain a flexible spacer hit area")

    var layout = Layout.standard
    layout.insertFlexibleSpacer(after: Tile.finder.id)
    guard let spacer = layout.pinned.last else { preconditionFailure("missing flexible spacer") }
    layout.addUtility(.launchpad)
    layout.addUtility(.missionControl)
    layout.addUtility(.missionControl)
    try check(layout.pinned.map(\.kind) == [.app, .flexibleSpacer, .launchpad, .missionControl],
              "utilities and flexible spacers keep insertion order without utility duplicates")
    try check(Tile.Kind.launchpad.systemUtility.flatMap { Bundle(url: $0)?.bundleIdentifier } == "com.apple.launchpad.launcher",
              "Launchpad resolves to the Ventura system application")
    try check(Tile.Kind.missionControl.systemUtility.flatMap { Bundle(url: $0)?.bundleIdentifier } == "com.apple.exposelauncher",
              "Mission Control resolves to the Ventura system application")
    layout.move(spacer.id, before: nil)
    try check(layout.pinned.last?.id == spacer.id, "flexible spacers can be moved")
    layout.insertDivider()
    layout.pinned[layout.pinned.count - 1].separatorStyle = .dots
    var preferences = layout.preferences
    preferences.separatorStyle = .bold
    layout.dockPreferences = preferences
    let files = WorkspaceFiles(root: root.appendingPathComponent("spacing-fixture"))
    try files.save(layout)
    try check(try files.load() == layout, "flexible spacer, utilities and separator styles survive a save")
    layout.remove(spacer.id)
    try check(!layout.pinned.contains { $0.id == spacer.id }, "flexible spacers can be removed")

    let importedFiles = WorkspaceFiles(root: root.appendingPathComponent("import-flex-fixture"))
    try FileManager.default.createDirectory(at: importedFiles.reference.deletingLastPathComponent(), withIntermediateDirectories: true)
    let importedItems = try JSONSerialization.data(withJSONObject: [
        ["kind": "flexibleSpacer", "id": "test-flex"], ["kind": "spacer", "id": "test-fixed"]
    ])
    let data = try PropertyListSerialization.data(fromPropertyList: ["docky.pinnedItems": importedItems],
                                                     format: .binary, options: 0)
    try data.write(to: importedFiles.reference)
    let imported = try importedFiles.load()
    try check(imported.pinned.map(\.kind) == [.app, .flexibleSpacer, .spacer], "import preserves the two spacer kinds")
}

private func loginItemTests() throws {
    var status = SMAppService.Status.notRegistered
    var registers = 0
    var unregisters = 0
    var failRegister = false
    var failUnregister = false
    var optedIn = false
    let mock = LoginItemAccess(status: { status }, register: {
        registers += 1
        if failRegister { throw CocoaError(.fileWriteNoPermission) }
        status = .requiresApproval
    }, unregister: {
        unregisters += 1
        if failUnregister { throw CocoaError(.fileWriteNoPermission) }
        status = .notRegistered
    })
    try mock.setEnabled(true) { optedIn = $0 }
    try check(optedIn && registers == 1, "the checkbox registers the main app")
    try check(!mock.shouldHideDock(optedIn: optedIn), "pending approval leaves the native Dock visible")
    status = .enabled
    try check(mock.shouldHideDock(optedIn: optedIn), "approval and opt-in start native Dock hiding")
    try check(!mock.shouldHideDock(optedIn: false), "external login registration alone leaves the Dock visible")
    status = .requiresApproval
    try check(!mock.shouldHideDock(optedIn: optedIn), "revoked approval ends automatic Dock hiding")
    try mock.setEnabled(false) { optedIn = $0 }
    try check(!optedIn && unregisters == 1 && status == .notRegistered, "unticking removes registration")
    do {
        try mock.setEnabled(true) { _ in throw CocoaError(.fileWriteNoPermission) }
        preconditionFailure("save failure must propagate")
    } catch { }
    try check(status == .notRegistered && unregisters == 2, "persistence failure rolls back new registration")
    failRegister = true
    do {
        try mock.setEnabled(true) { optedIn = $0 }
        preconditionFailure("registration failure must propagate")
    } catch { }
    try check(!optedIn && status == .notRegistered, "registration failure does not persist consent")
    status = .enabled
    optedIn = true
    failUnregister = true
    do {
        try mock.setEnabled(false) { optedIn = $0 }
        preconditionFailure("a failed unregister must be reported")
    } catch { }
    try check(!optedIn && !mock.shouldHideDock(optedIn: optedIn),
              "unticking restores native Dock eligibility even if unregister fails")
}

private func downloadsFeedbackTests(_ root: URL) throws {
    func file(_ name: String, size: Int = 0) -> DownloadArrivalTracker.File {
        .init(name: name, date: Date(timeIntervalSince1970: 123), size: size)
    }
    let old = file("old.pdf")
    let partial = file("report.pdf.crdownload")
    let placeholder = file("report.pdf")
    let completed = file("report.pdf", size: 15)
    var tracker = DownloadArrivalTracker(initial: [old])
    try check(tracker.update([old]).isEmpty && !tracker.isSettling, "existing downloads leave the dock quiet")
    try check(tracker.update([old, partial, placeholder]).isEmpty && !tracker.isSettling,
              "an in-progress browser transfer and its placeholder do not animate")
    try check(tracker.update([old, placeholder]).isEmpty && tracker.isSettling,
              "an arriving file is checked for stability")
    try check(tracker.update([old, completed]).isEmpty && tracker.isSettling, "writing postpones the animation")
    try check(tracker.update([old, completed]) == ["report.pdf"], "a settled file is emitted once")
    try check(tracker.update([old, completed]).isEmpty && !tracker.isSettling, "settled files do not bounce again")

    let directory = root.appendingPathComponent("downloads-observer", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let seed = directory.appendingPathComponent("seed.pdf")
    try Data("old".utf8).write(to: seed)
    var preview: URL?
    var arrivals: [URL] = []
    let observer = DownloadsObserver(directory: directory) { recent, newFiles in
        preview = recent
        arrivals += newFiles
    }
    try observer.start()
    defer { observer.stop() }
    try check(preview == seed && arrivals.isEmpty, "watcher shows the existing latest icon quietly")
    let transient = directory.appendingPathComponent("new.pdf.crdownload")
    try Data("fixture".utf8).write(to: transient)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.1))
    try check(arrivals.isEmpty && preview == seed, "partial file events do not change the preview or signal arrival")
    let final = directory.appendingPathComponent("new.pdf")
    try FileManager.default.moveItem(at: transient, to: final)
    let deadline = Date(timeIntervalSinceNow: 3)
    while arrivals.isEmpty && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    try check(arrivals == [final] && preview == final, "filesystem rename emits a completed file and its preview")
    try FileManager.default.removeItem(at: final)
    let removal = Date(timeIntervalSinceNow: 3)
    while preview == final && Date() < removal {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    try check(preview == seed, "deleting the foreground file reveals the previous download")
}

private func dragLayoutTests(_ root: URL) throws {
    let a = Tile.app("test.drag.a"), b = Tile.app("test.drag.b"), c = Tile.app("test.drag.c")
    var layout = Layout.standard
    [a, b, c].forEach { layout.pin($0) }
    guard var grouped = layout.dropping(.tile(a.id), onto: .group(with: .tile(b.id)), folderID: "group")
    else { preconditionFailure("grouping failed") }
    try check(grouped.pinned.map(\.id) == [Tile.finder.id, "group", c.id], "app-on-app groups at the target position")
    try check(grouped.pinned[1].members == [b.bundleID!, a.bundleID!], "group order preserves target then source")
    try check(layout.dropping(.tile(a.id), onto: .group(with: .tile(a.id)), folderID: "nope") == nil,
              "an app cannot group with itself")
    var options = layout.preferences
    options.groupAppsByDragging = false
    layout.dockPreferences = options
    try check(layout.dropping(.tile(a.id), onto: .group(with: .tile(b.id)), folderID: "disabled") == nil,
              "the grouping preference disables app-on-app drops")
    grouped = grouped.dropping(.tile(c.id), onto: .folder("group", before: a.bundleID), folderID: "unused")!
    try check(grouped.pinned[1].members == [b.bundleID!, c.bundleID!, a.bundleID!],
              "dropping into a folder preserves member order and removes the old pin")
    grouped = grouped.dropping(.folderApp(folder: "group", bundleID: a.bundleID!),
                               onto: .folder("group", before: b.bundleID), folderID: "unused")!
    try check(grouped.pinned[1].members == [a.bundleID!, b.bundleID!, c.bundleID!], "folder members can be reordered")
    grouped.pinned.append(Tile(id: "other", kind: .appFolder, name: "Other", members: ["test.drag.missing"]))
    grouped = grouped.dropping(.folderApp(folder: "group", bundleID: b.bundleID!),
                               onto: .folder("other", before: nil), folderID: "unused")!
    try check(grouped.pinned[1].members == [a.bundleID!, c.bundleID!] &&
              grouped.pinned[2].members == ["test.drag.missing", b.bundleID!], "folder-to-folder drops retain unavailable members")
    grouped = grouped.dropping(.folderApp(folder: "other", bundleID: b.bundleID!),
                               onto: .pinned(before: "group"), folderID: "unused")!
    try check(grouped.pinned.map(\.id) == [Tile.finder.id, b.id, "group", "other"] &&
              grouped.pinned.last?.members == ["test.drag.missing"], "dragging a member to a dock gap makes it a pin")
    grouped.discard(.folderApp(folder: "group", bundleID: a.bundleID!))
    try check(grouped.pinned.first(where: { $0.id == "group" })?.members == [c.bundleID!] &&
              grouped.runningAppsExcludedFromDock.contains(a.bundleID!), "dragging a member off removes it and its running tile")
    grouped.discard(.tile(b.id))
    try check(!grouped.representedApps.contains(b.bundleID!) && grouped.runningAppsExcludedFromDock.contains(b.bundleID!),
              "dragging a running pin off removes it from both parts of the dock")
    grouped.discard(.availableApp("test.drag.running"))
    try check(grouped.runningAppsExcludedFromDock.contains("test.drag.running"), "unpinned running apps can be removed")
    grouped.discard(.tile("group"))
    try check(!grouped.pinned.contains(where: { $0.id == "group" }), "dragging a folder off removes its tile")
    grouped.discard(.tile("trash"))
    grouped.discard(.tile(Tile.finder.id))
    try check(!grouped.trailing.contains(where: { $0.kind == .trash }) &&
              !grouped.representedApps.contains(Tile.finder.bundleID!), "explicit drag-off removes Finder and built-in trailing items")
    grouped.restoreBuiltInTile(.trash)
    grouped.pin(.app(Tile.finder.bundleID!))
    try check(grouped.pinned.first == .finder && grouped.trailing.last?.kind == .trash, "built-ins are restorable")
    let dock = CGRect(x: 0, y: 0, width: 200, height: 80), popup = CGRect(x: 40, y: 90, width: 130, height: 100)
    let off = CGPoint(x: 250, y: 100)
    try check(DockDragRelease.shouldRemove(at: off, windows: [dock, popup], cancelled: false, accepted: false),
              "releasing well outside both surfaces removes a tile")
    try check(!DockDragRelease.shouldRemove(at: off, windows: [dock, popup], cancelled: true, accepted: false) &&
              !DockDragRelease.shouldRemove(at: CGPoint(x: 70, y: 120), windows: [dock, popup], cancelled: false, accepted: false) &&
              !DockDragRelease.shouldRemove(at: off, windows: [dock, popup], cancelled: false, accepted: true),
              "Escape, an invalid interior drop and an accepted operation preserve the source")
    let files = WorkspaceFiles(root: root.appendingPathComponent("drag-fixture"))
    try files.save(grouped)
    try check(try files.load() == grouped, "drag edits and dismissed running apps survive relaunch")
}

private func recoveryTests(_ directory: URL) throws {
    var values: [String: Any] = ["autohide": false, "tilesize": 58]
    var restarts = 0
    var syncAllowed = true
    let mock = DockPreferenceAccess(refresh: { syncAllowed }, read: { values[$0] },
                                    write: { values[$0] = $1 }, restart: { restarts += 1 })
    let journal = NativeDockJournal(directory: directory, preferences: mock)
    try journal.watch {
        precondition(values["autohide"] as? Bool == true)
        precondition(values["autohide-delay"] as? Double == 1000)
        precondition(FileManager.default.fileExists(atPath: journal.file.path))
        do {
            try journal.locked { preconditionFailure("An active watchdog must own the lock") }
        } catch { }
    }
    try check(values["autohide"] as? Bool == false, "restore a prior false preference")
    try check(values["autohide-delay"] == nil, "remove a key that was originally absent")
    try check(values["tilesize"] as? Int == 58, "leave unrelated preference alone")
    try check(restarts == 2, "restart on apply and restore")
    try check(!FileManager.default.fileExists(atPath: journal.file.path), "remove recovered journal")

    values = ["autohide-delay": 0.43]
    try journal.locked { try journal.begin() }
    syncAllowed = false
    do {
        try journal.locked { try journal.restore() }
        preconditionFailure("Recovery must report failure when synchronization fails")
    } catch { }
    try check(FileManager.default.fileExists(atPath: journal.file.path), "preserve journal after failed recovery")
    syncAllowed = true
    try journal.locked { try journal.restore() }
    try check(values["autohide"] == nil && values["autohide-delay"] as? Double == 0.43, "recover stale session exactly")

    let corrupt: [String: Any] = ["version": 1, "values": ["autohide": "invalid"]]
    try PropertyListSerialization.data(fromPropertyList: corrupt, format: .binary, options: 0).write(to: journal.file)
    var rejectedJournal = false
    let before = restarts
    do { try journal.locked { try journal.restore() } } catch { rejectedJournal = true }
    try check(rejectedJournal && restarts == before && values["autohide"] == nil,
              "invalid journal values leave native Dock settings and process alone")
    try FileManager.default.removeItem(at: journal.file)
}

private func waitForFile(_ file: URL) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + 4
    repeat {
        if FileManager.default.fileExists(atPath: file.path) { return true }
        usleep(10_000)
    } while ProcessInfo.processInfo.systemUptime < deadline
    return false
}

private func watchdogCrashTest(_ directory: URL) throws {
    let fixture = directory.appendingPathComponent("watchdog", isDirectory: true)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let owner = Process()
    owner.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    owner.arguments = ["--mock-owner", fixture.path]
    try owner.run()
    defer {
        if owner.isRunning { kill(owner.processIdentifier, SIGKILL) }
        owner.waitUntilExit()
    }
    let started = fixture.appendingPathComponent("started")
    let restored = fixture.appendingPathComponent("restored")
    try check(waitForFile(started), "mock watchdog applied its fixture")
    try check(kill(owner.processIdentifier, SIGKILL) == 0, "terminate only the mock watchdog's owner")
    owner.waitUntilExit()
    try check(waitForFile(restored), "watchdog restored after abrupt owner death")
    try check(!FileManager.default.fileExists(atPath: fixture.appendingPathComponent("dock-recovery.plist").path),
              "crash recovery cleared the fixture journal")
}

private func runMockWatchdog(_ directory: URL) throws {
    var values: [String: Any] = ["autohide": false]
    let mock = DockPreferenceAccess(refresh: { true }, read: { values[$0] },
                                    write: { values[$0] = $1 }, restart: {
        if values["autohide"] as? Bool == true, values["autohide-delay"] as? Double == 1000 {
            try Data().write(to: directory.appendingPathComponent("started"))
        }
    })
    let journal = NativeDockJournal(directory: directory, preferences: mock)
    try journal.watch(untilParentExits: NativeDockJournal.waitForOwner)
    guard values["autohide"] as? Bool == false, values["autohide-delay"] == nil else { exit(1) }
    try Data().write(to: directory.appendingPathComponent("restored"))
}

if CommandLine.arguments[1] == "--mock-owner" {
    let watchdog = Process()
    let ownerConnection = Pipe()
    watchdog.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    watchdog.arguments = ["--mock-watchdog", CommandLine.arguments[2]]
    watchdog.standardInput = ownerConnection
    try watchdog.run()
    withExtendedLifetime(ownerConnection) {
        while true { pause() }
    }
}
if CommandLine.arguments[1] == "--mock-watchdog" {
    try runMockWatchdog(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
    exit(0)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let scratch = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try importTests(root)
try modelTests(scratch)
try appBundleTests(scratch)
try trashTests(scratch)
try preferenceTests(scratch)
try releaseStorageTests(scratch)
try flexibleSpacingTests(scratch)
try downloadsFeedbackTests(scratch)
try dragLayoutTests(scratch)
try loginItemTests()
try recoveryTests(scratch)
try watchdogCrashTest(scratch)
print("Passed \(assertions) layout, Preferences, login-item, application filtering and mock Dock recovery assertions.")
