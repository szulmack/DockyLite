import AppKit
import ApplicationServices
import ServiceManagement
import UniformTypeIdentifiers

final class DockController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let files: WorkspaceFiles
    private let smoke: Bool
    private var layout = Layout.standard
    private var layoutLoaded = false
    private let apps = Apps()
    private let nativeDock = NativeDockSession()
    private lazy var loginItem = LoginItemAccess.system
    private var automaticDockRequested = false
    private var preferencesWindow: PreferencesWindow?
    private var awaitingQuit = false
    private let panel = DockPanel()
    private var popup: DockPanel?
    private weak var thumbnailTile: TileView?
    private var hoverTimer: Timer?
    private let thumbnailQueue = DispatchQueue(label: "DockyLite.thumbnails", qos: .userInitiated)
    private var expandedFolders = Set<String>()
    private var screen: NSScreen?
    private var hideTimer: Timer?
    private var eventMonitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var positions: [(tile: Tile, frame: NSRect)] = []
    private var dockFrame = NSRect.zero
    private var visible = true
    private var openMenus = Set<ObjectIdentifier>()
    private var menuOpen: Bool { !openMenus.isEmpty }
    private let trashState = TrashState()
    private lazy var downloadsIcon = systemIcon("DownloadsFolder") ?? NSWorkspace.shared.icon(for: UTType.folder)
    private lazy var trashEmpty = systemIcon("TrashIcon") ?? NSImage(named: NSImage.trashEmptyName)
    private lazy var trashFull = systemIcon("FullTrashIcon") ?? NSImage(named: NSImage.trashFullName)
    private var dockMotion: Timer?
    private var stackEntries: [StackEntry]?
    private var stackAnchor: NSPoint?

    private func systemIcon(_ name: String) -> NSImage? {
        NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/" + name + ".icns")
            .map { IconArtwork.centered($0) }
    }
    private var downloadsPreview: NSImage?
    private var previewURL: URL?
    private lazy var downloadsObserver = DownloadsObserver(directory: downloadsURL) { [weak self] recent, arrivals in
        guard let self = self else { return }
        self.updateDownloadsPreview(recent, force: recent.map { arrivals.contains($0) } ?? false)
        if let latest = recent.flatMap({ arrivals.contains($0) ? $0 : nil }) ?? arrivals.last {
            self.playFeedback(.downloads, arriving: StackEntry.preview(for: latest))
        }
    }
    private lazy var attentionObserver = AppAttentionObserver { [weak self] id in self?.playFeedback(.application(id)) }
    private static let attentionFixtureID = "local.dockylite.attentionfixture"
    private let attentionFixture: URL?
    private var attentionFixtureEvents: [Bool] = []
    private lazy var nativeAttention = NativeAttentionObserver { [weak self] pid, wants in
        self?.nativeAttentionChanged(pid: pid, wants: wants)
    }
    private lazy var feedback = DockFeedback(locate: { [weak self] in self?.feedbackTile($0) },
        allSpaces: { [weak self] in self?.layout.preferences.showOnAllSpaces ?? true },
        ended: { [weak self] in self?.updateVisibility(verifyFullscreen: false) })

    private var activeDrag: DockDragItem?
    private weak var folderDropSurface: DockContents?

    private var wasAtEdge = false
    private var inspection: FullscreenObserver?

    init(files: WorkspaceFiles, smoke: Bool, attentionFixture: URL? = nil) {
        self.files = files
        self.smoke = smoke
        self.attentionFixture = attentionFixture
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            layout = try files.load()
            layoutLoaded = true
        } catch {
            report("Docky Lite could not read the saved layout", error.localizedDescription)
        }
        if smoke {
            layout.pin(.finder)
            layout.restoreBuiltInTile(.downloads)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observe(ws, name) { [weak self] _ in
                guard let self = self, !self.smoke else { return }
                self.apps.resetCache()
                if !self.nativeAttention.isListening {
                    self.attentionObserver.refresh(apps: self.apps.running)
                }
                self.render()
            }
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observe(ws, name) { [weak self] _ in self?.workspaceChanged() }
        }
        observe(ws, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] _ in
            guard let self = self else { return }
            self.render(on: self.screen)
            self.refreshPreferencesWindow()
        }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in
            self?.screen = nil
            self?.workspaceChanged()
        }

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                             .leftMouseDown, .rightMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.pointerEvent(event, isGlobal: true)
        }) { eventMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.pointerEvent(event, isGlobal: false)
            return event
        }) { eventMonitors.append(local) }

        let mainMenu = NSMenu()
        let root = NSMenuItem()
        mainMenu.addItem(root)
        root.submenu = settingsMenu()
        NSApp.mainMenu = mainMenu
        if !smoke {
            trashState.onChange = { [weak self] in
                guard let self = self, let tile = self.currentContents?.tiles.first(where: { $0.tile.kind == .trash })
                else { return }
                tile.face = self.face(tile.tile)
            }
            recoverNativeDock()
            reconcileLoginDock()
            inspection = FullscreenObserver { [weak self] in self?.updateVisibility(verifyFullscreen: true) }
            inspection?.trackFrontmost()
            if !nativeAttention.start() { attentionObserver.refresh(apps: apps.running) }
            configureDownloadsObservation()
        }
        render()
        if screen != nil { showPanel() }
        updateVisibility(verifyFullscreen: true)

        if smoke {
            Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.verifySmoke() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard nativeDock.isEngaged else { return .terminateNow }
        awaitingQuit = true
        nativeDock.stop()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        nativeDock.stop()
        dockMotion?.invalidate()
        hideTimer?.invalidate()
        nativeAttention.stop()
        feedback.stop()
        downloadsObserver.stop()
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         using action: @escaping (Notification) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: action)))
    }

    private func workspaceChanged() {
        guard !smoke, activeDrag == nil else { return }
        closePopup()
        reconcileLoginDock()
        refreshPreferencesWindow()
        inspection?.trackFrontmost()
        if !nativeAttention.isListening { attentionObserver.refresh(apps: apps.running) }
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            feedback.dismiss(.application(id))
        }
        render()
        updateVisibility(verifyFullscreen: true)
    }

    private func pointerScreen(_ point: NSPoint) -> NSScreen? {
        if !layout.preferences.followPointer { return NSScreen.screens.first ?? NSScreen.main }
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func pointerEvent(_ event: NSEvent, isGlobal: Bool) {
        guard !smoke, activeDrag == nil else { return }
        if event.type == .mouseMoved {
            trackThumbnailHover()
        } else if event.window !== popup || isGlobal {
            cancelThumbnails()
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if isGlobal { closePopup() }
            if let stack = popup?.contentView as? DownloadsStack,
               event.window === popup, let hit = stack.hitTest(event.locationInWindow), hit === stack {
                closePopup()
            }
        }
        if let target = pointerScreen(NSEvent.mouseLocation), target != screen, popup == nil, !menuOpen,
           event.type != .leftMouseDragged, event.type != .rightMouseDragged {
            render(on: target)
            updateVisibility(verifyFullscreen: true)
        } else {
            updateVisibility(verifyFullscreen: false)
        }
    }

    private func showPanel() {
        visible = true
        if !panel.isVisible {
            if !smoke { trashState.setVisible(true) }
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        closePopup()
        visible = false
        if !smoke { trashState.setVisible(false) }
        panel.orderOut(nil)
        feedback.stop()
    }

    private func updateVisibility(verifyFullscreen: Bool) {
        guard activeDrag == nil, let screen = screen else { return }
        if smoke { showPanel(); return }
        let mouse = NSEvent.mouseLocation
        let isAtEdge = abs(mouse.y - screen.frame.minY) <= 4 && mouse.x >= dockFrame.minX && mouse.x <= dockFrame.maxX
        let enteredEdge = isAtEdge && !wasAtEdge
        wasAtEdge = isAtEdge
        if verifyFullscreen || enteredEdge {
            if layout.preferences.hideInFullscreen && FullscreenObserver.covers(screen) {
                fullscreen = true
                hideTimer?.invalidate()
                hideTimer = nil
                hidePanel()
                return
            }
            fullscreen = false
        }
        guard !fullscreen else { return }
        if !layout.autoHide || isAtEdge || menuOpen || popup != nil ||
            preferencesWindow?.window?.isVisible == true || feedback.isActive || (visible && dockFrame.insetBy(dx: -3, dy: -10).contains(mouse)) {
            hideTimer?.invalidate()
            hideTimer = nil
            showPanel()
        } else if visible, hideTimer == nil {
            let timer = Timer(timeInterval: layout.preferences.autoHideDelay, repeats: false) { [weak self] _ in
                self?.hideTimer = nil
                self?.hidePanel()
            }
            hideTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private var fullscreen = false

    private func sectionWidth(_ tiles: [Tile], preferences: DockPreferences) -> CGFloat {
        tiles.reduce(0) { $0 + tileWidth($1, preferences: preferences) }
    }

    private func tileWidth(_ tile: Tile, preferences: DockPreferences) -> CGFloat {
        let baseWidth: CGFloat
        switch tile.kind {
        case .divider: baseWidth = 13
        case .spacer, .flexibleSpacer: baseWidth = preferences.spacerWidth
        default: baseWidth = preferences.dockSize
        }
        return baseWidth + preferences.itemSpacing
    }

    private var currentContents: DockContents? {
        panel.contentView?.subviews.compactMap { $0 as? DockContents }.first
    }

    private func render(on target: NSScreen? = nil, animateFolders: Bool = false) {
        guard activeDrag == nil, let target = target ?? pointerScreen(NSEvent.mouseLocation) else { return }
        cancelThumbnails()
        dockMotion?.invalidate()
        dockMotion = nil
        let previous = screen == target && panel.isVisible ? currentContents : nil
        let oldFrame = panel.frame
        screen = target
        let preferences = layout.preferences
        panel.setAllSpaces(preferences.showOnAllSpaces)
        var seen = layout.runningAppsExcludedFromDock
        let running = (preferences.showUnpinnedApps ? apps.running : []).compactMap { app -> Tile? in
            guard let id = app.bundleIdentifier, seen.insert(id).inserted, apps.location(id) != nil else { return nil }
            return Tile(id: "running:" + id, kind: .app, name: app.localizedName ?? id, bundleID: id)
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }

        let pinned = layout.pinned.filter { tile in
            tile.kind != .app || tile.bundleID.flatMap(apps.location) != nil
        }
        var inlineMembers: [String: [Tile]] = [:]
        for folder in pinned where folder.kind == .appFolder && folder.expandsInline == true && expandedFolders.contains(folder.id) {
            let members = installedMembers(of: folder).map { member in
                Tile(id: "inline:" + member.id, kind: .app, name: member.name, bundleID: member.bundleID)
            }
            if !members.isEmpty { inlineMembers[folder.id] = members }
        }
        expandedFolders.formIntersection(inlineMembers.keys)
        let groupPadding: CGFloat = running.isEmpty ? 0 : (preferences.shadeRunningGroup ? 7 : 3)
        let tiles = pinned.flatMap { [$0] + (inlineMembers[$0.id] ?? []) } + running + layout.trailing
        let natural = tiles.isEmpty ? 110 : DockMetrics.inset * 2
            + sectionWidth(tiles, preferences: preferences) + groupPadding * 2 + 5
        let safeFrame = target.visibleFrame
        let sizing = DockWidth(naturalWidth: natural, availableWidth: safeFrame.width - 24,
                               flexibleCount: tiles.filter { $0.kind == .flexibleSpacer }.count)
        let scale = sizing.scale
        let size = NSSize(width: ceil(sizing.width), height: ceil((preferences.dockSize + DockMetrics.indicatorSpace + 12) * scale))
        // visibleFrame preserves room for the user's native bottom Dock.
        let xOrigin = min(max(target.frame.midX - size.width / 2, safeFrame.minX + 8),
                          safeFrame.maxX - size.width - 8)
        let frame = NSRect(x: xOrigin.rounded(), y: safeFrame.minY + 8, width: size.width, height: size.height)
        let glass = DockGlass(radius: min(preferences.cornerRadius, size.height / 2), preferences: preferences)
        let contents = DockContents(frame: NSRect(origin: .zero, size: size))
        positions.removeAll(keepingCapacity: true)
        let height = (preferences.dockSize + DockMetrics.indicatorSpace) * scale
        let inlineY = (size.height - height) / 2
        var x = DockMetrics.inset * scale
        func add(_ tiles: [Tile], inFolder folderID: String? = nil) {
            for tile in tiles {
                let width = sizing.tileWidth(tileWidth(tile, preferences: preferences),
                                             flexible: tile.kind == .flexibleSpacer)
                let frame = NSRect(x: x, y: folderID == nil ? 6 * scale : inlineY, width: width, height: height)
                let member = folderID.flatMap { folder in
                    tile.bundleID.map { DockDragItem.folderApp(folder: folder, bundleID: $0) }
                }
                let view = makeTile(tile, frame: frame, source: member ?? dragItem(for: tile))
                contents.addSubview(view)
                positions.append((tile, frame))
                x = frame.maxX
            }
        }
        for tile in pinned {
            add([tile])
            guard let members = inlineMembers[tile.id] else { continue }
            let startX = x
            add(members, inFolder: tile.id)
            let row = NSRect(x: startX, y: inlineY, width: x - startX, height: height)
            let inset = DockMetrics.inlineGroupInset * scale
            let backdrop = InlineFolderBackdrop(frame: row.insetBy(dx: inset, dy: inset), scale: scale,
                                                backgroundOpacity: glass.backdrop.backgroundOpacity,
                                                dockDarkness: preferences.darkness)
            contents.inlineFolderBackdrops[tile.id] = backdrop
            contents.addSubview(backdrop, positioned: .below, relativeTo: nil)
        }
        if !running.isEmpty {
            if preferences.shadeRunningGroup {
                let backdrop = NSView(frame: NSRect(x: x + 2 * scale, y: 10 * scale,
                                                    width: (sectionWidth(running, preferences: preferences) + 8) * scale,
                                                    height: size.height - 20 * scale))
                backdrop.wantsLayer = true
                backdrop.layer?.cornerRadius = 23 * scale
                backdrop.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
                backdrop.alphaValue = glass.backdrop.backgroundOpacity
                contents.groupBackdrop = backdrop
                contents.addSubview(backdrop)
            }
            x += groupPadding * scale
            add(running)
            x += groupPadding * scale
        }
        x += 5 * scale
        add(layout.trailing)
        glass.addSubview(contents)
        configureDropSurface(contents) { [weak self, weak contents] source, point in
            guard let surfaces = contents else { return nil }
            return self?.dockDrop(source, at: point, in: surfaces)
        }
        contents.menu = settingsMenu()
        panel.contentView = glass
        if animateFolders, let previous = previous, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateDock(from: previous, at: oldFrame, to: contents, at: frame)
        } else {
            dockFrame = frame
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
            reanchorStack()
        }
    }

    private func animateDock(from previous: DockContents, at oldFrame: NSRect,
                             to contents: DockContents, at newFrame: NSRect) {
        func absolute(_ rect: NSRect, in frame: NSRect) -> NSRect {
            rect.offsetBy(dx: frame.minX, dy: frame.minY)
        }
        func indexedTiles(_ views: [TileView]) -> [DockDragItem: TileView] {
            Dictionary(views.compactMap { view in view.dragItem.map { ($0, view) } },
                       uniquingKeysWith: { first, _ in first })
        }
        let oldTiles = indexedTiles(previous.tileViews)
        let newTiles = indexedTiles(contents.tiles)
        var motion = contents.tiles.map { tile -> DockMotion in
            let old = tile.dragItem.flatMap { oldTiles[$0] }
            let folder = tile.inlineFolderID.flatMap { oldTiles[.tile($0)] }
            let end = absolute(tile.frame, in: newFrame)
            let start = (old ?? folder).map { absolute($0.frame, in: oldFrame) } ?? end
            return DockMotion(view: tile, start: start, end: end, startAlpha: old?.alphaValue ?? 0, endAlpha: 1)
        }
        for old in previous.tileViews {
            guard let item = old.dragItem, let id = old.inlineFolderID, newTiles[item] == nil,
                  let folder = newTiles[.tile(id)] else { continue }
            let from = absolute(old.frame, in: oldFrame)
            old.retire()
            contents.addSubview(old, positioned: .below, relativeTo: folder)
            motion.append(DockMotion(view: old, start: from, end: absolute(folder.frame, in: newFrame),
                                     startAlpha: old.alphaValue, endAlpha: 0))
        }
        let closingBackdrops = Set(previous.inlineFolderBackdrops.keys).subtracting(contents.inlineFolderBackdrops.keys)
        for id in closingBackdrops {
            guard let old = previous.inlineFolderBackdrops[id], let folder = newTiles[.tile(id)] else { continue }
            let start = absolute(old.frame, in: oldFrame)
            let end = absolute(folder.frame, in: newFrame)
            contents.inlineFolderBackdrops[id] = old
            contents.addSubview(old, positioned: .below, relativeTo: nil)
            motion.append(DockMotion(view: old, start: start, end: end, startAlpha: old.alphaValue, endAlpha: 0))
        }
        for (id, new) in contents.inlineFolderBackdrops where !closingBackdrops.contains(id) {
            let old = previous.inlineFolderBackdrops[id]
            let end = absolute(new.frame, in: newFrame)
            let start = ((old as NSView?) ?? oldTiles[.tile(id)]).map { absolute($0.frame, in: oldFrame) } ?? end
            motion.append(DockMotion(view: new, start: start, end: end, startAlpha: old?.alphaValue ?? 0, endAlpha: 1))
        }
        if let old = previous.groupBackdrop, let new = contents.groupBackdrop {
            motion.append(DockMotion(view: new, start: absolute(old.frame, in: oldFrame),
                                     end: absolute(new.frame, in: newFrame), startAlpha: old.alphaValue, endAlpha: new.alphaValue))
        }

        func apply(_ value: CGFloat) {
            let frame = DockMotion.mix(oldFrame, newFrame, value)
            dockFrame = frame
            panel.setFrame(frame, display: false)
            contents.frame = NSRect(origin: .zero, size: frame.size)
            for item in motion {
                item.view.frame = DockMotion.mix(item.start, item.end, value).offsetBy(dx: -frame.minX, dy: -frame.minY)
                item.view.alphaValue = item.startAlpha + (item.endAlpha - item.startAlpha) * value
            }
            followStackAnchor()
            panel.displayIfNeeded()
        }
        apply(0)
        let began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak contents] timer in
            guard let self = self, let contents = contents else { timer.invalidate(); return }
            let t = min(1, CGFloat((ProcessInfo.processInfo.systemUptime - began) / 0.27))
            apply(t * t * (3 - 2 * t))
            if t == 1 {
                timer.invalidate()
                self.dockMotion = nil
                for item in motion where item.endAlpha == 0 { item.view.removeFromSuperview() }
                for id in closingBackdrops { contents.inlineFolderBackdrops.removeValue(forKey: id) }
                self.panel.invalidateShadow()
                self.reanchorStack()
            }
        }
        dockMotion = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func dragItem(for tile: Tile) -> DockDragItem {
        if tile.id.hasPrefix("running:"), let id = tile.bundleID { return .availableApp(id) }
        return .tile(tile.id)
    }

    private func makeTile(_ tile: Tile, frame: NSRect, source: DockDragItem?, caption: Bool = false) -> TileView {
        let view = TileView(tile: tile, face: face(tile), frame: frame, dragItem: source, caption: caption,
                            options: caption ? .standard : layout.preferences)
        view.click = { [weak self, weak view] in
            guard let view = view else { return }
            self?.clicked(tile, anchor: view)
        }
        view.context = { [weak self] in self?.contextMenu(tile) }
        view.dragBegan = { [weak self] in
            self?.activeDrag = $0
            self?.hideTimer?.invalidate()
            self?.hideTimer = nil
        }
        view.dragEnded = { [weak self] source, point, cancelled, accepted in
            self?.finishDrag(source, at: point, cancelled: cancelled, accepted: accepted)
        }
        return view
    }

    private func installedMembers(of folder: Tile) -> [Tile] {
        folder.members.compactMap { id in
            apps.details(id).map { .app(id, name: $0.name) }
        }
    }

    private func face(_ tile: Tile) -> Face {
        switch tile.kind {
        case .app:
            guard let id = tile.bundleID, let details = apps.details(id) else { return Face(title: tile.name) }
            let running = apps.runningApp(id) != nil
            let appearance = layout.preferences
            return Face(title: details.name, image: details.image, running: running && appearance.showRunningIndicators,
                        dim: !running && appearance.dimIdleIcons)
        case .appFolder:
            let members = installedMembers(of: tile).compactMap(\.bundleID)
            let expanded = expandedFolders.contains(tile.id)
            return Face(title: tile.name, mosaic: members.prefix(4).compactMap { apps.details($0)?.image },
                        expanded: expanded,
                        running: layout.preferences.showRunningIndicators && !expanded &&
                            members.contains { apps.runningApp($0) != nil })
        case .downloads:
            return Face(title: tile.name, image: downloadsIcon, foregroundImage: downloadsPreview)
        case .trash:
            let status = trashState.status
            let image = status == .full ? trashFull : trashEmpty
            return Face(title: status == .unavailable && !smoke ? "Trash (state unavailable)" : tile.name,
                        image: image ?? NSWorkspace.shared.icon(for: UTType.folder))
        case .launchpad, .missionControl:
            let image = tile.kind.systemUtility.map { NSWorkspace.shared.icon(forFile: $0.path) }
            return Face(title: tile.name, image: image)
        case .divider, .spacer, .flexibleSpacer: return Face(title: tile.name)
        }
    }

    private var downloadsURL: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    private func clicked(_ tile: Tile, anchor: NSView) {
        switch tile.kind {
        case .app:
            closePopup()
            if let id = tile.bundleID {
                feedback.dismiss(.application(id))
                apps.activate(id: id)
            }
        case .appFolder:
            if tile.expandsInline == true, !installedMembers(of: tile).isEmpty {
                closePopup()
                if expandedFolders.remove(tile.id) == nil { expandedFolders.insert(tile.id) }
                render(on: screen, animateFolders: true)
            } else {
                showAppGrid(tile, anchor: anchor)
            }
        case .downloads:
            showDownloads(anchor: anchor)
        case .trash:
            closePopup()
            openTrash()
        case .launchpad, .missionControl:
            closePopup()
            if !smoke, let url = tile.kind.systemUtility { apps.open(url) }
        case .divider, .spacer, .flexibleSpacer: break
        }
    }

    private func openTrash() {
        NSWorkspace.shared.open(trashState.url)
    }

    private func edit(_ change: (inout Layout) -> Void) {
        guard layoutLoaded else {
            report("The layout could not be edited", "Move the unreadable local layout aside and relaunch Docky Lite.")
            return
        }
        var next = layout
        change(&next)
        guard next != layout else { return }
        do {
            try files.save(next)
            let downloadsChanged = layout.watchDownloads != next.watchDownloads
            layout = next
            if downloadsChanged { configureDownloadsObservation(reportFailure: true) }
            hideTimer?.invalidate()
            hideTimer = nil
            render()
            updateVisibility(verifyFullscreen: true)
        } catch { report("Docky Lite could not save the layout", error.localizedDescription) }
        refreshPreferencesWindow()
    }

    private var loginDockState: LoginDockState {
        guard layout.startAtLoginAndHideDock == true, !smoke else { return .off }
        return loginItem.shouldHideDock(optedIn: true) ? .enabled : .pending
    }

    private func reconcileLoginDock(retry: Bool = false) {
        guard !smoke, !awaitingQuit else { return }
        let requested = loginDockState == .enabled
        guard requested != automaticDockRequested || retry else { return }
        automaticDockRequested = requested
        if requested {
            if !nativeDock.isEngaged { startNativeDock() }
        } else {
            nativeDock.stop()
        }
    }

    private func toggleLoginDock() {
        guard !smoke, layoutLoaded else { return }
        let enable = layout.startAtLoginAndHideDock != true
        do {
            try loginItem.setEnabled(enable) { enabled in
                var next = self.layout
                next.startAtLoginAndHideDock = enabled
                try self.files.save(next)
                self.layout = next
            }
        } catch {
            report(enable ? "Could not enable start at login" : "Could not disable start at login",
                   error.localizedDescription)
        }
        reconcileLoginDock()
        refreshPreferencesWindow()
    }

    private func refreshPreferencesWindow() {
        preferencesWindow?.update(layout: layout, login: loginDockState)
    }

    private func requestWindowSwitching() {
        guard !smoke else { return }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
        inspection?.trackFrontmost()
    }

    private func showPreferences() {
        closePopup()
        if preferencesWindow == nil {
            preferencesWindow = PreferencesWindow(change: { [weak self] change in
                guard let self = self else { return }
                if self.smoke {
                    change(&self.layout)
                    self.render(on: self.screen)
                    self.refreshPreferencesWindow()
                } else {
                    self.edit(change)
                }
            }, toggleLogin: { [weak self] in self?.toggleLoginDock() },
                openLoginItems: { [weak self] in
                    guard self?.smoke == false else { return }
                    SMAppService.openSystemSettingsLoginItems()
                },
                enableWindowSwitching: { [weak self] in self?.requestWindowSwitching() })
            preferencesWindow?.onClose = { [weak self] in self?.updateVisibility(verifyFullscreen: false) }
        }
        reconcileLoginDock()
        refreshPreferencesWindow()
        if smoke {
            preferencesWindow?.window?.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            preferencesWindow?.showWindow(nil)
            preferencesWindow?.window?.makeKeyAndOrderFront(nil)
        }
        updateVisibility(verifyFullscreen: true)
    }

    private func configureDropSurface(_ surface: DockContents, proposal: @escaping (DockDragItem, NSPoint) -> DockDropPreview?) {
        surface.proposedDrop = proposal
        surface.performDrop = { [weak self] source, target in self?.commitDrop(source, target: target) ?? false }
        surface.appFromFile = { path in
            guard let url = URL(string: path), url.isFileURL,
                  let id = Apps.applicationBundle(at: url)?.bundleIdentifier else { return nil }
            return .availableApp(id)
        }
    }

    private func preview(_ target: DockDropTarget, for source: DockDragItem, marker: CGRect,
                         highlight: Bool = false) -> DockDropPreview? {
        guard layoutLoaded, layout.dropping(source, onto: target, folderID: "preview-folder") != nil else { return nil }
        return DockDropPreview(target: target, marker: marker, highlight: highlight)
    }

    private func insertionMarker(x: CGFloat, in surface: DockContents) -> CGRect {
        CGRect(x: x - 1, y: 8, width: 2, height: max(1, surface.bounds.height - 16))
    }

    private func dockDrop(_ source: DockDragItem, at point: NSPoint, in surface: DockContents) -> DockDropPreview? {
        let tiles = surface.tiles
        let hit = tiles.first { $0.frame.contains(point) }
        let trailingIDs = Set(layout.trailing.map(\.id))
        let trailing = tiles.filter { trailingIDs.contains($0.tile.id) }
        let trailingStart = trailing.first?.frame.minX ?? surface.bounds.maxX
        if case .tile(let id) = source, trailingIDs.contains(id), point.x >= trailingStart - 4 {
            let neighbor = trailing.first { $0.frame.midX > point.x }
            let edge = neighbor?.frame.minX ?? trailing.last?.frame.maxX ?? point.x
            return preview(.trailing(before: neighbor?.tile.id), for: source, marker: insertionMarker(x: edge, in: surface))
        }
        if let hit = hit, case .folderApp(let id, let member) = hit.dragItem,
           let folder = layout.pinned.first(where: { $0.id == id }) {
            let before = point.x < hit.frame.midX ? member : followingMember(member, in: folder)
            let x = point.x < hit.frame.midX ? hit.frame.minX : hit.frame.maxX
            return preview(.folder(id, before: before), for: source, marker: insertionMarker(x: x, in: surface))
        }
        if let hit = hit, hit.frame.insetBy(dx: hit.frame.width * 0.24, dy: 3).contains(point) {
            if hit.tile.kind == .appFolder,
               case .folderApp(let owner, _) = source, owner == hit.tile.id {
                return preview(.folder(owner, before: nil), for: source, marker: hit.frame, highlight: true)
            }
            let target: DockDropTarget?
            if hit.tile.kind == .appFolder {
                target = .folder(hit.tile.id, before: nil)
            } else if let other = hit.dragItem, hit.tile.kind == .app {
                target = .group(with: other)
            } else {
                target = nil
            }
            if let target = target, let candidate = preview(target, for: source, marker: hit.frame, highlight: true) {
                return candidate
            }
        }
        guard point.x <= trailingStart + 2 else { return nil }
        let pinned = tiles.filter { view in layout.pinned.contains { $0.id == view.tile.id } }
        let neighbor = pinned.first { $0.frame.midX > point.x }
        let edge = neighbor?.frame.minX ?? pinned.last?.frame.maxX ?? max(8, point.x)
        return preview(.pinned(before: neighbor?.tile.id), for: source, marker: insertionMarker(x: edge, in: surface))
    }

    private func followingMember(_ member: String, in folder: Tile) -> String? {
        folder.members.firstIndex(of: member).flatMap { folder.members.dropFirst($0 + 1).first }
    }

    private func folderDrop(_ source: DockDragItem, at point: CGPoint, in surface: DockContents,
                            folderID: String) -> DockDropPreview? {
        guard let folder = layout.pinned.first(where: { $0.id == folderID && $0.kind == .appFolder }) else { return nil }
        if let hit = surface.tiles.first(where: { $0.frame.contains(point) }), let id = hit.tile.bundleID {
            let before = point.x < hit.frame.midX ? id : followingMember(id, in: folder)
            let edge = point.x < hit.frame.midX ? hit.frame.minX : hit.frame.maxX
            let marker = NSRect(x: edge - 1, y: hit.frame.minY + 4, width: 2, height: hit.frame.height - 8)
            return preview(.folder(folderID, before: before), for: source, marker: marker)
        }
        return preview(.folder(folderID, before: nil), for: source, marker: surface.visibleRect.insetBy(dx: 4, dy: 4),
                       highlight: true)
    }

    private func commitDrop(_ source: DockDragItem, target: DockDropTarget) -> Bool {
        guard let next = layout.dropping(source, onto: target, folderID: UUID().uuidString) else { return false }
        applyDragLayout(next)
        return next == layout
    }

    private func applyDragLayout(_ next: Layout) {
        if smoke {
            layout = next
            render(on: screen)
        } else {
            edit { $0 = next }
        }
        if activeDrag == nil { refreshFolderAfterDrag() }
    }

    private func finishDrag(_ source: DockDragItem, at point: NSPoint, cancelled: Bool, accepted: Bool) {
        guard activeDrag == source else { return }
        var frames = panel.isVisible ? [panel.frame] : []
        if let popup = popup, popup.isVisible { frames.append(popup.frame) }
        if DockDragRelease.shouldRemove(at: point, windows: frames, cancelled: cancelled, accepted: accepted) {
            var next = layout
            next.discard(source)
            if next != layout { applyDragLayout(next) }
        }
        activeDrag = nil
        render(on: screen)
        refreshFolderAfterDrag()
        updateVisibility(verifyFullscreen: true)
    }

    private func refreshFolderAfterDrag() {
        guard folderDropSurface != nil, let id = popupSource else { return }
        let oldOffset = folderDropSurface?.enclosingScrollView?.contentView.bounds.origin
        guard let folder = layout.pinned.first(where: { $0.id == id }),
              let anchor = currentContents?.tiles.first(where: { $0.tile.id == id }) else {
            closePopup()
            return
        }
        showAppGrid(folder, anchor: anchor, reopen: true)
        if let scroll = folderDropSurface?.enclosingScrollView, let offset = oldOffset {
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(
                NSRect(origin: offset, size: scroll.contentView.bounds.size)).origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private func report(_ title: String, _ details: String) {
        if smoke {
            fputs(title + " — " + details + "\n", stderr)
            exit(1)
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.runModal()
    }

    private func add(_ title: String, to menu: NSMenu, enabled: Bool = true, _ action: @escaping () -> Void) {
        let item = ActionItem(title: title, action: action)
        item.isEnabled = enabled
        menu.addItem(item)
    }

    func menuWillOpen(_ menu: NSMenu) {
        openMenus.insert(ObjectIdentifier(menu))
        hideTimer?.invalidate()
        hideTimer = nil
    }

    func menuDidClose(_ menu: NSMenu) {
        openMenus.remove(ObjectIdentifier(menu))
        updateVisibility(verifyFullscreen: false)
    }

    private func recoverNativeDock() {
        let journal = NativeDockJournal(directory: files.directory, preferences: .system)
        guard FileManager.default.fileExists(atPath: journal.file.path) else { return }
        do {
            try journal.locked { try journal.restore() }
        } catch let error as POSIXError where error.code == .EWOULDBLOCK {
            // The previous watchdog still owns recovery.
        } catch {
            report("Docky Lite could not recover the macOS Dock", error.localizedDescription)
        }
    }

    private func toggleNativeDock() {
        guard !smoke, !automaticDockRequested else { return }
        if nativeDock.isEngaged {
            nativeDock.stop()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Hide the macOS Dock for this session?"
        alert.informativeText = "Docky Lite will restart the macOS Dock and restore its prior auto-hide settings when you quit."
        alert.addButton(withTitle: "Hide macOS Dock")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        startNativeDock()
    }

    private func startNativeDock() {
        do {
            try files.prepare()
            try nativeDock.start { [weak self] success in
                guard let self = self else { return }
                if !success {
                    self.report("The macOS Dock session ended unexpectedly",
                                "See the README for recovery instructions.")
                }
                if self.awaitingQuit {
                    NSApp.reply(toApplicationShouldTerminate: true)
                } else if success && self.automaticDockRequested {
                    self.reconcileLoginDock(retry: true)
                }
            }
        } catch { report("Docky Lite could not start the macOS Dock session", error.localizedDescription) }
    }

    private func settingsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        add(layout.autoHide ? "Turn Off Auto-Hide" : "Turn On Auto-Hide", to: menu) { [weak self] in
            self?.edit { $0.autoHide.toggle() }
        }
        add("Enable Window Switching…", to: menu, enabled: !AXIsProcessTrusted()) { [weak self] in
            self?.requestWindowSwitching()
        }
        if !smoke {
            if automaticDockRequested {
                if !nativeDock.isEngaged {
                    add("Retry Hiding the macOS Dock", to: menu) { [weak self] in self?.reconcileLoginDock(retry: true) }
                }
            } else {
                add(nativeDock.isEngaged ? "Restore macOS Dock" : "Hide macOS Dock for This Session…", to: menu,
                    enabled: !nativeDock.isStopping) { [weak self] in self?.toggleNativeDock() }
            }
        }
        let preferences = ActionItem(title: "Preferences…") { [weak self] in self?.showPreferences() }
        preferences.keyEquivalent = ","
        menu.addItem(preferences)
        if layout.removedRunningBundleIDs?.isEmpty == false {
            add("Show Removed Running Apps", to: menu) { [weak self] in
                self?.edit { $0.removedRunningBundleIDs = nil }
            }
        }
        if !layout.representedApps.contains(Tile.finder.bundleID ?? "") {
            add("Restore Finder", to: menu) { [weak self] in self?.edit { $0.pin(.finder) } }
        }
        for item in Layout.standard.trailing where !layout.trailing.contains(where: { $0.kind == item.kind }) {
            add("Restore " + item.name, to: menu) { [weak self] in self?.edit { $0.restoreBuiltInTile(item.kind) } }
        }
        menu.addItem(.separator())
        add("Quit Docky Lite", to: menu) { NSApp.terminate(nil) }
        return menu
    }

    private func contextMenu(_ tile: Tile) -> NSMenu {
        let menu = settingsMenu()
        let controls = NSMenu()
        controls.autoenablesItems = false
        controls.delegate = self
        if let id = tile.bundleID, let details = apps.details(id) {
            add("Open " + details.name, to: controls) { [weak self] in
                self?.apps.activate(id: id)
            }
            if let url = apps.location(id) {
                add("Show in Finder", to: controls) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if let app = apps.runningApp(id), id != Tile.finder.bundleID {
                add("Hide", to: controls) { app.hide() }
                add("Quit Application", to: controls) { app.terminate() }
            }
        }
        if tile.kind == .appFolder {
            add("Rename Folder…", to: controls) { [weak self] in self?.renameFolder(tile) }
            let inline = tile.expandsInline == true
            add(inline ? "Use Pop-Up Grid" : "Use Inline Rollout", to: controls) { [weak self] in
                guard let self = self else { return }
                self.closePopup()
                self.expandedFolders.remove(tile.id)
                self.edit { layout in
                    guard let index = layout.pinned.firstIndex(where: { $0.id == tile.id }) else { return }
                    layout.pinned[index].expandsInline = inline ? nil : true
                }
            }
        }
        if tile.kind == .downloads {
            add("Open Downloads in Finder", to: controls) { [weak self] in
                if let url = self?.downloadsURL { NSWorkspace.shared.open(url) }
            }
        }
        if tile.kind == .trash {
            add("Open Trash in Finder", to: controls) { [weak self] in self?.openTrash() }
        }
        if tile.id.hasPrefix("running:"), let id = tile.bundleID {
            add("Keep in Docky Lite", to: controls) { [weak self] in
                self?.edit { $0.pin(.app(id, name: tile.name)) }
            }
        }
        if layout.trailing.contains(where: { $0.id == tile.id && $0.kind.isSpacer }) {
            add("Remove " + tile.name, to: controls) { [weak self] in
                self?.edit { $0.remove(tile.id) }
            }
        }
        if layout.pinned.contains(where: { $0.id == tile.id }) {
            if tile.id != Tile.finder.id {
                add(tile.kind == .app ? "Remove from Docky Lite" : "Remove " + tile.name, to: controls) { [weak self] in
                    self?.edit { $0.remove(tile.id) }
                }
            }
            add("Insert Spacer After", to: controls) { [weak self] in
                self?.edit { $0.insertSpacer(after: tile.id) }
            }
            add("Insert Flexible Spacer After", to: controls) { [weak self] in
                self?.edit { $0.insertFlexibleSpacer(after: tile.id) }
            }
            add("Insert Separator After", to: controls) { [weak self] in
                self?.edit { $0.insertDivider(after: tile.id) }
            }
        }
        if tile.kind == .divider {
            let item = NSMenuItem(title: "Separator Style", action: nil, keyEquivalent: "")
            let styles = NSMenu()
            let choices: [SeparatorStyle?] = [nil] + SeparatorStyle.allCases.map(Optional.some)
            for style in choices {
                let choice = ActionItem(title: style?.title ?? "Use Default") { [weak self] in
                    self?.edit {
                        if let index = $0.pinned.firstIndex(where: { $0.id == tile.id }) {
                            $0.pinned[index].separatorStyle = style
                        }
                    }
                }
                choice.state = tile.separatorStyle == style ? .on : .off
                styles.addItem(choice)
            }
            item.submenu = styles
            controls.addItem(item)
        }
        if controls.items.isEmpty { return menu }
        controls.addItem(.separator())
        let item = NSMenuItem(title: "Docky Lite", action: nil, keyEquivalent: "")
        item.submenu = menu
        controls.addItem(item)
        return controls
    }

    private func renameFolder(_ folder: Tile) {
        let alert = NSAlert()
        alert.messageText = "Rename Folder"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = folder.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        edit {
            if let index = $0.pinned.firstIndex(where: { $0.id == folder.id }) { $0.pinned[index].name = name }
        }
    }

    private func cancelThumbnails() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        thumbnailTile = nil
        if popup?.contentView is ThumbnailStrip { closePopup() }
    }

    private func trackThumbnailHover() {
        guard visible, layout.windowThumbnails == true, !menuOpen, dockMotion == nil,
              popup == nil || popup?.contentView is ThumbnailStrip else { return }
        let mouse = NSEvent.mouseLocation
        if let frame = popup?.frame, let anchor = thumbnailTile,
           ThumbnailStrip.containsPointer(mouse, popup: frame, tile: panel.convertToScreen(anchor.frame)) { return }
        let point = panel.convertPoint(fromScreen: mouse)
        let tile = currentContents?.tiles.first { $0.tile.kind == .app && $0.frame.contains(point) }
        guard tile !== thumbnailTile else { return }
        cancelThumbnails()
        guard let tile = tile, let id = tile.tile.bundleID, let app = apps.runningApp(id) else { return }
        thumbnailTile = tile
        let timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak tile] timer in
            guard let self = self, let tile = tile, self.hoverTimer === timer,
                  !app.isTerminated, CGPreflightScreenCaptureAccess() else { return }
            let pid = app.processIdentifier
            self.thumbnailQueue.async { [weak self, weak tile] in
                let images = WindowThumbnail.snapshots(for: pid) {
                    DispatchQueue.main.sync { self?.hoverTimer !== timer || app.isTerminated }
                }
                DispatchQueue.main.async { [weak self, weak tile] in
                    guard let self = self, let tile = tile, self.hoverTimer === timer,
                          !app.isTerminated, self.popup == nil, !self.menuOpen, !images.isEmpty,
                          let usable = self.screen?.visibleFrame, let center = self.popupAnchor(for: tile) else { return }
                    let strip = ThumbnailStrip(windows: images, appName: tile.face.title,
                                               available: usable.width - 16) { [weak self] item in
                        self?.closePopup()
                        item.select(in: app)
                    }
                    let x = min(max(usable.minX + 8, center.x - strip.frame.width / 2),
                                usable.maxX - strip.frame.width - 8)
                    let frame = NSRect(origin: NSPoint(x: x, y: self.dockFrame.maxY + 8), size: strip.frame.size)
                    self.present(strip, frame: frame, id: tile.tile.id, shadow: true)
                }
            }
        }
        hoverTimer = timer
    }

    private func closePopup() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        thumbnailTile = nil
        popup?.orderOut(nil)
        popup = nil
        popupSource = nil
        folderDropSurface = nil
        stackEntries = nil
        stackAnchor = nil
    }

    private var popupSource: String?

    private func popupAnchor(for tile: NSView) -> NSPoint? {
        guard let window = tile.window else { return nil }
        let art = (tile as? TileView)?.iconBounds ?? tile.bounds
        let center = tile.convert(NSPoint(x: art.midX, y: art.midY), to: nil)
        return window.convertPoint(toScreen: center)
    }

    @discardableResult
    private func present(_ content: NSView, frame: NSRect, id: String, shadow: Bool) -> DockPanel {
        let pop = DockPanel(allSpaces: layout.preferences.showOnAllSpaces)
        pop.hasShadow = shadow
        pop.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        pop.contentView = content
        pop.setFrame(frame, display: true)
        popup = pop
        popupSource = id
        hideTimer?.invalidate()
        hideTimer = nil
        pop.orderFrontRegardless()
        return pop
    }

    private func showAppGrid(_ tile: Tile, anchor: NSView, reopen: Bool = false) {
        if !reopen && popupSource == tile.id { closePopup(); return }
        closePopup()
        guard let usable = screen?.visibleFrame, let center = popupAnchor(for: anchor) else { return }
        let members = installedMembers(of: tile)
        let cols = min(4, max(1, members.count))
        let cell: CGFloat = min(83, (usable.width - 48) / CGFloat(cols))
        let rows = max(1, (members.count + cols - 1) / cols)
        let rowHeight: CGFloat = 77
        let gridHeight = members.isEmpty ? 49 : CGFloat(rows) * rowHeight + 10
        let visibleHeight = min(gridHeight, max(rowHeight + 10, usable.maxY - dockFrame.maxY - 55))
        let width = max(212, CGFloat(cols) * cell + 24)
        let size = NSSize(width: width, height: visibleHeight + 38)
        let glass = Glass(radius: 22)
        glass.frame.size = size
        let heading = NSTextField(labelWithString: tile.name)
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.textColor = .labelColor
        heading.alignment = .center
        heading.lineBreakMode = .byTruncatingTail
        heading.frame = NSRect(x: 14, y: size.height - 32, width: size.width - 28, height: 20)
        glass.addSubview(heading)

        let grid = DockContents(frame: NSRect(x: 0, y: 0, width: width, height: gridHeight))
        if gridHeight > visibleHeight {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: visibleHeight))
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = grid
            scroll.contentView.scroll(to: NSPoint(x: 0, y: gridHeight - visibleHeight))
            scroll.reflectScrolledClipView(scroll.contentView)
            glass.addSubview(scroll)
        } else {
            glass.addSubview(grid)
        }
        folderDropSurface = grid
        configureDropSurface(grid) { [weak self, weak grid] source, point in
            guard let grid = grid else { return nil }
            return self?.folderDrop(source, at: point, in: grid, folderID: tile.id)
        }
        for (index, member) in members.enumerated() {
            guard let id = member.bundleID else { continue }
            let row = index / cols
            let count = min(cols, members.count - row * cols)
            let x = (width - CGFloat(count) * cell) / 2 + CGFloat(index % cols) * cell
            let y = gridHeight - CGFloat(row + 1) * rowHeight
            let frame = NSRect(x: x, y: y, width: cell, height: rowHeight - 3)
            grid.addSubview(makeTile(member, frame: frame, source: .folderApp(folder: tile.id, bundleID: id), caption: true))
        }
        if members.isEmpty {
            let message = NSTextField(labelWithString: "No installed applications")
            message.font = .systemFont(ofSize: 12)
            message.textColor = .secondaryLabelColor
            message.alignment = .center
            message.frame = NSRect(x: 12, y: 19, width: width - 24, height: 19)
            grid.addSubview(message)
        }
        let x = min(max(center.x - width / 2, usable.minX + 8), usable.maxX - width - 8)
        let y = min(dockFrame.maxY + 9, usable.maxY - size.height - 8)
        let frame = NSRect(origin: NSPoint(x: x.rounded(), y: y), size: size)
        let pop = present(glass, frame: frame, id: tile.id, shadow: true)
        if !reopen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pop.alphaValue = 0
            pop.setFrame(frame.offsetBy(dx: 0, dy: -9), display: false)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.17
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                pop.animator().alphaValue = 1
                pop.animator().setFrame(frame, display: true)
            }
        }
    }

    private func nativeAttentionChanged(pid: pid_t, wants: Bool) {
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              let id = app.bundleIdentifier, !smoke || id == Self.attentionFixtureID else { return }
        let target = FeedbackTarget.application(id)
        if wants && !app.isActive {
            if feedbackTile(target) == nil {
                // Initial attention can arrive before AppKit publishes the launch notification.
                apps.resetCache()
                render(on: screen)
            }
            playFeedback(target)
        } else {
            feedback.dismiss(target)
        }

        if smoke {
            if wants {
                guard let tile = feedbackTile(target), tile.tile.bundleID == id,
                      let icon = DockFeedback.iconFrame(tile) else {
                    return failSmoke("the native attention fixture did not have a visible app tile")
                }
                guard let cue = feedback.windowFrame(for: target) else {
                    return failSmoke("the native attention event did not start a tile bounce")
                }
                guard abs(cue.midX - icon.midX) < 1, cue.midY >= icon.midY - 1, cue.midY <= icon.midY + 23 else {
                    return failSmoke("the native attention bounce center \(cue.origin) missed tile \(icon.origin)")
                }
            } else if feedback.windowFrame(for: target) != nil {
                return failSmoke("a native cancellation left its feedback active")
            }
            attentionFixtureEvents.append(wants)
        }
    }

    private func feedbackTile(_ target: FeedbackTarget) -> TileView? {
        let tiles = currentContents?.tiles ?? []
        switch target {
        case .downloads: return tiles.first { $0.tile.kind == .downloads }
        case .application(let id):
            return tiles.first { $0.tile.bundleID == id }
                ?? folderDropSurface?.tiles.first { $0.tile.bundleID == id }
                ?? tiles.first { $0.tile.kind == .appFolder && $0.tile.members.contains(id) }
        }
    }

    private func playFeedback(_ cue: FeedbackTarget, arriving image: NSImage? = nil) {
        guard feedbackTile(cue) != nil else { return }
        updateVisibility(verifyFullscreen: true)
        guard !fullscreen else { return }
        showPanel()
        feedback.play(cue, arriving: image)
        updateVisibility(verifyFullscreen: false)
    }

    private func configureDownloadsObservation(reportFailure: Bool = false) {
        guard layout.watchDownloads == true else { downloadsObserver.stop(); return }
        do { try downloadsObserver.start() }
        catch {
            if reportFailure {
                report("Could not watch Downloads", error.localizedDescription)
            }
        }
    }

    private func updateDownloadsPreview(_ file: URL?, force: Bool = false) {
        guard previewURL != file || force else { return }
        previewURL = file
        downloadsPreview = file.map(StackEntry.preview)
        if let view = feedbackTile(.downloads) { view.face = face(view.tile) }
    }

    private func showDownloads(anchor: NSView) {
        if popupSource == "downloads" { closePopup(); return }
        closePopup()
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .localizedNameKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: downloadsURL, includingPropertiesForKeys: Array(keys),
                                                               options: [.skipsHiddenFiles])
        } catch {
            NSWorkspace.shared.open(downloadsURL)
            return
        }
        let files = urls.map { url -> DownloadArrivalTracker.File in
            let values = try? url.resourceValues(forKeys: keys)
            return DownloadArrivalTracker.File(name: url.lastPathComponent,
                date: values?.addedToDirectoryDate ?? values?.creationDate, size: nil)
        }
        let eligible = Set(DownloadArrivalTracker.finishedCandidates(files).map(\.name))
        let dates = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.date ?? .distantPast) })
        let recent = urls.filter { eligible.contains($0.lastPathComponent) }.sorted { a, b in
            let lhs = dates[a.lastPathComponent] ?? .distantPast
            let rhs = dates[b.lastPathComponent] ?? .distantPast
            if lhs != rhs { return lhs > rhs }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }.prefix(DownloadsStack.maximum)
        updateDownloadsPreview(recent.first)
        configureDownloadsObservation()
        let entries = recent.map { url in
            let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
            return StackEntry(title: name, icon: StackEntry.preview(for: url)) { [weak self] in
                self?.closePopup()
                NSWorkspace.shared.open(url)
            }
        }
        showStack(entries, anchor: anchor)
    }

    private func followStackAnchor() {
        guard let old = stackAnchor, let popup = popup,
              let tile = currentContents?.tiles.first(where: { $0.tile.kind == .downloads }),
              let center = popupAnchor(for: tile) else { return }
        popup.setFrameOrigin(NSPoint(x: popup.frame.minX + center.x - old.x,
                                     y: popup.frame.minY + center.y - old.y))
        stackAnchor = center
    }

    private func reanchorStack() {
        guard let entries = stackEntries,
              let tile = currentContents?.tiles.first(where: { $0.tile.kind == .downloads }) else { return }
        if let old = stackAnchor, let center = popupAnchor(for: tile), old == center,
           let frame = popup?.frame, screen?.visibleFrame.contains(frame) == true { return }
        closePopup()
        showStack(entries, anchor: tile, animate: false)
    }

    private func showStack(_ entries: [StackEntry], anchor: NSView, animate: Bool = true) {
        guard let usable = screen?.visibleFrame, let center = popupAnchor(for: anchor) else { return }
        let finder = StackEntry(title: "Open in Finder", icon: downloadsIcon) { [weak self] in
            guard let self = self else { return }
            self.closePopup()
            NSWorkspace.shared.open(self.downloadsURL)
        }
        let stack = DownloadsStack(entries: entries, finder: finder, anchor: center, dockTop: panel.frame.maxY, within: usable)
        let frame = stack.frame
        stack.frame.origin = .zero
        let rollsOut = animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if rollsOut { stack.prepareRollout() }
        let window = present(stack, frame: frame, id: "downloads", shadow: false)
        let actualOrigin = stack.convert(window.convertPoint(fromScreen: center), from: nil)
        stack.prepareRollout(at: actualOrigin)
        if rollsOut { stack.reveal() } else { stack.settle() }
        stackEntries = entries
        stackAnchor = center
    }

    private func verifyItemSpacingSmoke(_ slider: NSSlider) -> Bool {
        let saved = layout
        defer {
            layout = saved
            render(on: screen)
            refreshPreferencesWindow()
        }
        layout = .standard
        var options = layout.preferences
        options.showUnpinnedApps = false
        layout.dockPreferences = options
        layout.pin(.app("com.apple.TextEdit"))
        layout.insertDivider()
        render(on: screen)
        guard let before = currentContents?.tiles,
              before.map(\.tile.kind) == [.app, .app, .divider, .downloads, .trash] else { return false }
        let width = panel.frame.width

        slider.doubleValue = 16
        slider.sendAction(slider.action, to: slider.target)
        guard layout.preferences.itemSpacing == 16, let after = currentContents?.tiles,
              before.map(\.tile.id) == after.map(\.tile.id),
              panel.frame.width == width + 16 * CGFloat(before.count) else { return false }
        for (old, new) in zip(before, after) where old.tile.kind != .divider {
            guard old.iconBounds.size == new.iconBounds.size else { return false }
        }
        for index in 1..<before.count {
            let oldDistance = before[index].frame.midX - before[index - 1].frame.midX
            let newDistance = after[index].frame.midX - after[index - 1].frame.midX
            guard abs(newDistance - oldDistance - 16) < 0.01 else { return false }
        }
        return true
    }

    private func verifyPreferencesSmoke() -> Bool {
        let saved = layout
        showPreferences()
        defer {
            preferencesWindow?.window?.close()
            layout = saved
            render(on: screen)
        }
        guard let window = preferencesWindow?.window, window.isVisible,
              let tabs = window.contentView?.subviews.first as? NSTabView,
              tabs.tabViewItems.map(\.label) == ["Appearance", "Behavior", "Layout"] else { return false }
        func controls(in view: NSView) -> [NSControl] {
            view.subviews.flatMap { child in
                if let control = child as? NSControl { return [control] }
                return controls(in: child)
            }
        }
        let appearance = tabs.tabViewItem(at: 0)
        tabs.selectTabViewItem(appearance)
        guard let appearanceView = appearance.view,
              let slider = controls(in: appearanceView).compactMap({ $0 as? NSSlider })
                  .first(where: { $0.accessibilityLabel() == "Dock Size" }) else { return false }
        let size = saved.preferences.dockSize == 72 ? 65.0 : 72.0
        slider.doubleValue = size
        slider.sendAction(slider.action, to: slider.target)
        guard layout.preferences.dockSize == size,
              let itemSpacing = controls(in: appearanceView).compactMap({ $0 as? NSSlider })
                  .first(where: { $0.accessibilityLabel() == "Item Spacing" }),
              verifyItemSpacingSmoke(itemSpacing) else { return false }
        print("Verified wider spacing between icons and separators with the same icon size.")
        let appearanceControls = controls(in: appearanceView)
        let sliders = appearanceControls.compactMap { $0 as? NSSlider }
        guard let transparency = sliders.first(where: { $0.accessibilityLabel() == "Background Transparency" }),
              let blur = sliders.first(where: { $0.accessibilityLabel() == "Background Blur" }) else { return false }
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        guard blur.isEnabled == !reduceTransparency else { return false }
        if blur.isEnabled {
            blur.doubleValue = 100
            blur.sendAction(blur.action, to: blur.target)
        }
        let amount = saved.preferences.transparency == 75 ? 35.0 : 75.0
        transparency.doubleValue = amount
        transparency.sendAction(transparency.action, to: transparency.target)
        guard layout.preferences.transparency == amount,
              let glass = panel.contentView as? DockGlass, let contents = currentContents,
              contents.superview === glass, glass.backdrop.superview === glass,
              glass.alphaValue == 1, contents.alphaValue == 1,
              contents.tiles.allSatisfy({ $0.alphaValue == 1 }) else { return false }
        func maskAlpha(_ backdrop: Glass) -> CGFloat? {
            guard let data = backdrop.maskImage?.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: data) else { return nil }
            return bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent
        }
        let expected = reduceTransparency ? 1 : 1 - amount / 100
        guard abs(glass.backdrop.backgroundOpacity - expected) < 0.001,
              let alpha = maskAlpha(glass.backdrop),
              abs(alpha - 1) < 0.015 else { return false }
        guard let background = appearanceControls.compactMap({ $0 as? NSPopUpButton })
                  .first(where: { $0.accessibilityLabel() == "Background Style" }),
              let colorWell = appearanceControls.compactMap({ $0 as? NSColorWell }).first,
              let darkness = appearanceControls.compactMap({ $0 as? NSSlider })
                  .first(where: { $0.accessibilityLabel() == "Darkness" }) else { return false }

        for (mode, name) in [(DockBackgroundMode.system, nil), (.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            background.selectItem(withTitle: mode.title)
            background.sendAction(background.action, to: background.target)
            guard layout.preferences.backgroundMode == mode, !colorWell.isEnabled,
                  panel.contentView?.appearance?.name == name else { return false }
        }
        background.selectItem(withTitle: DockBackgroundMode.custom.title)
        background.sendAction(background.action, to: background.target)
        guard layout.preferences.backgroundMode == .custom, colorWell.isEnabled else { return false }
        let tint = DockBackgroundColor(red: 208, green: 74, blue: 45)
        colorWell.color = tint.appKitColor
        colorWell.sendAction(colorWell.action, to: colorWell.target)
        guard layout.preferences.backgroundColor == tint else { return false }

        func backgroundPixel() -> NSColor? {
            guard let surface = (panel.contentView as? DockGlass)?.sheen,
                  let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else { return nil }
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            return bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        }
        transparency.doubleValue = 0
        transparency.sendAction(transparency.action, to: transparency.target)
        darkness.doubleValue = 0
        darkness.sendAction(darkness.action, to: darkness.target)
        guard let bright = backgroundPixel(), bright.redComponent > bright.greenComponent + 0.2 else { return false }
        darkness.doubleValue = 80
        darkness.sendAction(darkness.action, to: darkness.target)
        guard let shaded = backgroundPixel(), shaded.redComponent < bright.redComponent - 0.2,
              layout.preferences.darkness == 80, layout.preferences.transparency == 0,
              currentContents?.tiles.allSatisfy({ $0.alphaValue == 1 }) == true else { return false }
        transparency.doubleValue = amount
        transparency.sendAction(transparency.action, to: transparency.target)
        guard layout.preferences.darkness == 80, layout.preferences.transparency == amount,
              layout.preferences.backgroundColor == tint, let tintWithDarkness = backgroundPixel() else { return false }
        if blur.isEnabled {
            for value in [0.0, 40, 100] {
                blur.doubleValue = value
                blur.sendAction(blur.action, to: blur.target)
                guard layout.preferences.blur == value, layout.preferences.transparency == amount,
                      layout.preferences.darkness == 80, layout.preferences.backgroundColor == tint,
                      let glass = panel.contentView as? DockGlass,
                      glass.backdrop.isHidden == (value == 0),
                      let alpha = maskAlpha(glass.backdrop), abs(alpha - value / 100) < 0.015,
                      backgroundPixel() == tintWithDarkness,
                      currentContents?.tiles.allSatisfy({ $0.alphaValue == 1 }) == true else { return false }
            }
        }
        print("Verified the background blur control and its material mask.")
        print("Verified the dock background modes, color picker, and independent darkness and transparency.")

        let behavior = tabs.tabViewItem(at: 1)
        tabs.selectTabViewItem(behavior)
        guard let behaviorView = behavior.view,
              let login = controls(in: behaviorView).compactMap({ $0 as? NSButton })
                  .first(where: { $0.title == "Start at login and hide the macOS Dock" }),
              login.state == .off else { return false }
        guard let toggle = controls(in: behaviorView).compactMap({ $0 as? NSButton })
            .first(where: { $0.title == "Show window thumbnails on hover" }) else { return false }
        let enabled = layout.windowThumbnails == true
        toggle.performClick(nil)
        guard layout.windowThumbnails == !enabled else { return false }
        toggle.performClick(nil)
        window.displayIfNeeded()
        let sample: WindowThumbnail
        if CGPreflightScreenCaptureAccess() {
            var snapshots: [WindowThumbnail]?
            let pid = ProcessInfo.processInfo.processIdentifier
            thumbnailQueue.async {
                let result = WindowThumbnail.snapshots(for: pid)
                DispatchQueue.main.async { snapshots = result }
            }
            let deadline = Date(timeIntervalSinceNow: 5)
            while snapshots == nil && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            guard let preview = snapshots?.first, preview.image.size.width <= 352, preview.image.size.height <= 216 else {
                fputs("Unable to capture the Preferences test window.\n", stderr)
                return false
            }
            sample = preview
            print("Captured Preferences with a desktop-independent window filter.")
        } else {
            print("Screen Recording unavailable. Using a thumbnail layout fixture.")
            sample = WindowThumbnail(title: "Fixture", bounds: window.frame, image: NSImage(size: NSSize(width: 176, height: 108)))
        }
        var selected = false
        let strip = ThumbnailStrip(windows: [sample, sample], appName: "Fixture", available: 320) { _ in
            selected = true
        }
        let tileFrame = NSRect(x: 120, y: 6, width: 65, height: 72)
        let popupFrame = strip.frame.offsetBy(dx: 0, dy: 92)
        for y in 78...110 {
            guard ThumbnailStrip.containsPointer(NSPoint(x: 150, y: y), popup: popupFrame, tile: tileFrame) else {
                return false
            }
        }
        guard !ThumbnailStrip.containsPointer(NSPoint(x: 150, y: 45), popup: popupFrame, tile: tileFrame),
              strip.frame.width == 320, let button = controls(in: strip).compactMap({ $0 as? NSButton }).first else { return false }
        button.performClick(nil)
        guard selected else { return false }
        print("Verified window thumbnail sizing and selection.")
        let layoutTab = tabs.tabViewItem(at: 2)
        tabs.selectTabViewItem(layoutTab)
        guard let layoutView = layoutTab.view,
              let spacer = controls(in: layoutView).compactMap({ $0 as? NSButton })
                  .first(where: { $0.title == "Add Spacer" }) else { return false }
        let before = layout.pinned.count
        spacer.performClick(nil)
        guard layout.pinned.count == before + 1, layout.pinned.last?.kind == .spacer else { return false }
        let layoutControls = controls(in: layoutView)
        guard let grouping = layoutControls.compactMap({ $0 as? NSButton })
            .first(where: { $0.title == "Create folders by dropping one app onto another" }) else { return false }
        let originallyGrouped = grouping.state == .on
        grouping.performClick(nil)
        guard layout.preferences.groupAppsByDragging == !originallyGrouped else { return false }
        grouping.performClick(nil)
        guard layout.preferences.groupAppsByDragging == originallyGrouped else { return false }
        guard let flexible = layoutControls.compactMap({ $0 as? NSButton })
            .first(where: { $0.title == "Add Flexible Spacer" }),
              let picker = layoutControls.compactMap({ $0 as? NSPopUpButton })
                .first(where: { $0.accessibilityLabel() == "Default Separator Style" }) else { return false }
        flexible.performClick(nil)
        flexible.performClick(nil)
        guard layout.pinned.count == before + 3,
              layout.pinned.suffix(2).allSatisfy({ $0.kind == .flexibleSpacer }),
              let target = screen, abs(dockFrame.width - ceil(target.visibleFrame.width - 24)) < 1 else { return false }
        let flexFrames = positions.filter { $0.tile.kind == .flexibleSpacer }.map(\.frame)
        guard let first = flexFrames.first, flexFrames.count >= 2,
              flexFrames.allSatisfy({ abs($0.width - first.width) < 0.001 }) else { return false }
        for style in SeparatorStyle.allCases {
            picker.selectItem(withTitle: style.title)
            picker.sendAction(picker.action, to: picker.target)
            guard layout.preferences.defaultSeparatorStyle == style else { return false }
        }
        for (kind, title) in [(Tile.Kind.launchpad, "Add Launchpad"), (.missionControl, "Add Mission Control")] {
            guard let button = layoutControls.compactMap({ $0 as? NSButton }).first(where: { $0.title == title })
            else { return false }
            if button.isEnabled { button.performClick(nil) }
            guard layout.pinned.filter({ $0.kind == kind }).count == 1, !button.isEnabled,
                  currentContents?.tiles.contains(where: { $0.tile.kind == kind && $0.face.image != nil }) == true
            else { return false }
        }
        return verifySeparatorArtwork()
    }

    private func verifySeparatorArtwork() -> Bool {
        func pixels(for style: SeparatorStyle) -> (solid: Int, bands: Int)? {
            let frame = NSRect(x: 0, y: 0, width: 14, height: 72)
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 14, pixelsHigh: 72,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(frame)
            style.draw(in: frame, scale: 1)
            NSGraphicsContext.restoreGraphicsState()
            var count = 0, bands = 0
            var previous = false
            for y in 0..<72 {
                let pixels = (0..<14).filter { (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.08 }
                count += pixels.count
                if !pixels.isEmpty && !previous { bands += 1 }
                previous = !pixels.isEmpty
            }
            return (count, bands)
        }
        guard let thin = pixels(for: .line), let bold = pixels(for: .bold), let dots = pixels(for: .dots) else {
            return false
        }
        return thin.bands == 1 && bold.bands == 1 && bold.solid > thin.solid && dots.bands == 3
    }

    private func verifyDockDragSmoke() -> Bool {
        let saved = layout
        defer {
            activeDrag = nil
            closePopup()
            layout = saved
            render(on: screen)
        }
        let text = "com.apple.TextEdit", safari = "com.apple.Safari", calculator = "com.apple.calculator"
        layout = .standard
        var options = layout.preferences
        options.showUnpinnedApps = false
        layout.dockPreferences = options
        layout.pin(.app(text))
        layout.pin(.app(safari))
        render(on: screen)

        func drop(_ source: TileView, onto surface: DockContents, at point: CGPoint) -> Bool {
            let drag = DockDragSmokeFixture(surface: surface, point: point, source: source)
            guard let item = source.dragItem else { return false }
            source.dragBegan?(item)
            let accepted = surface.draggingEntered(drag) == .move && surface.prepareForDragOperation(drag)
                && surface.performDragOperation(drag)
            let location = surface.window?.convertPoint(toScreen: drag.draggingLocation) ?? .zero
            source.dragEnded?(item, location, false, accepted)
            return accepted
        }
        guard let dock = currentContents, let a = dock.tiles.first(where: { $0.tile.bundleID == text }),
              let b = dock.tiles.first(where: { $0.tile.bundleID == safari }) else { return false }

        // An edge remains a reorder target even when grouping is enabled.
        guard drop(b, onto: dock, at: CGPoint(x: a.frame.minX + 1, y: a.frame.midY)),
              layout.pinned.map(\.bundleID) == [Tile.finder.bundleID, safari, text],
              let reordered = currentContents,
              let source = reordered.tiles.first(where: { $0.tile.bundleID == text }),
              let target = reordered.tiles.first(where: { $0.tile.bundleID == safari }),
              drop(source, onto: reordered, at: CGPoint(x: target.frame.midX, y: target.frame.midY)),
              let folder = layout.pinned.last, folder.kind == .appFolder, folder.members == [safari, text],
              let groupedDock = currentContents,
              let folderTile = groupedDock.tiles.first(where: { $0.tile.id == folder.id }),
              let calculatorURL = apps.location(calculator) else { return false }

        // The folder center also accepts an app bundle from Finder.
        let external = DockDragSmokeFixture(surface: groupedDock, point: CGPoint(x: folderTile.frame.midX, y: folderTile.frame.midY),
                                            appURL: calculatorURL)
        guard groupedDock.draggingEntered(external) == .copy, groupedDock.prepareForDragOperation(external),
              groupedDock.performDragOperation(external),
              let updated = layout.pinned.last, updated.members == [safari, text, calculator],
              let anchor = currentContents?.tiles.first(where: { $0.tile.id == updated.id }) else { return false }
        showAppGrid(updated, anchor: anchor, reopen: true)
        guard let grid = folderDropSurface,
              let first = grid.tiles.first(where: { $0.tile.bundleID == safari }),
              let last = grid.tiles.first(where: { $0.tile.bundleID == calculator }),
              drop(last, onto: grid, at: CGPoint(x: first.frame.minX + 2, y: first.frame.midY)),
              layout.pinned.last?.members == [calculator, safari, text],
              let updatedGrid = folderDropSurface,
              let member = updatedGrid.tiles.first(where: { $0.tile.bundleID == text }),
              let nextDock = currentContents,
              let placement = nextDock.tiles.first(where: { $0.tile.id == updated.id }),
              drop(member, onto: nextDock, at: CGPoint(x: placement.frame.minX + 1, y: placement.frame.midY)),
              layout.pinned.map(\.bundleID) == [Tile.finder.bundleID, text, nil],
              layout.pinned.last?.members == [calculator, safari] else { return false }

        guard let current = folderDropSurface?.tiles.first(where: { $0.tile.bundleID == safari }),
              let item = current.dragItem else { return false }
        let outside = CGPoint(x: max(panel.frame.maxX, popup?.frame.maxX ?? 0) + 32, y: panel.frame.midY)
        current.dragBegan?(item)
        current.dragEnded?(item, outside, true, false)
        guard layout.pinned.last?.members == [calculator, safari],
              let refreshed = folderDropSurface?.tiles.first(where: { $0.tile.bundleID == safari }) else { return false }
        refreshed.dragBegan?(item)
        refreshed.dragEnded?(item, outside, false, false)
        guard layout.pinned.last?.members == [calculator],
              let trash = currentContents?.tiles.first(where: { $0.tile.kind == .trash }),
              let trashItem = trash.dragItem else { return false }
        trash.dragBegan?(trashItem)
        trash.dragEnded?(trashItem, outside, false, false)
        return !layout.trailing.contains(where: { $0.kind == .trash })
    }

    private func verifyInlineFoldersSmoke() -> Bool {
        let savedLayout = layout
        let savedFolders = expandedFolders
        defer {
            layout = savedLayout
            expandedFolders = savedFolders
            render(on: screen)
        }

        let text = "com.apple.TextEdit", safari = "com.apple.Safari", calculator = "com.apple.calculator"
        let first = Tile(id: "inline-fixture-first", kind: .appFolder, name: "First",
                         members: [text, safari], expandsInline: true)
        let second = Tile(id: "inline-fixture-second", kind: .appFolder, name: "Second",
                          members: [calculator, text], expandsInline: true)
        layout = .standard
        var options = layout.preferences
        options.showUnpinnedApps = false
        layout.dockPreferences = options
        layout.pinned += [first, Tile(id: "inline-fixture-separator", kind: .divider, name: "Separator"), second]
        expandedFolders = []
        render(on: screen)
        let collapsedFrame = panel.frame

        func press(_ folder: Tile) -> Bool {
            currentContents?.tiles.first(where: { $0.dragItem == .tile(folder.id) })?.accessibilityPerformPress() == true
        }

        func settle() -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + 1
            while dockMotion != nil && ProcessInfo.processInfo.systemUptime < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            return dockMotion == nil
        }

        func hasGroups(_ folders: [Tile]) -> Bool {
            let ids = Set(folders.map(\.id))
            guard let dock = currentContents, let screen = screen, screen.visibleFrame.contains(panel.frame),
                  expandedFolders == ids, Set(dock.inlineFolderBackdrops.keys) == ids,
                  dock.tiles.compactMap(\.inlineFolderID) == folders.flatMap({ folder in
                      folder.members.map { _ in folder.id }
                  }) else { return false }
            for folder in folders {
                let members = dock.tiles.filter { $0.inlineFolderID == folder.id }
                guard members.compactMap({ $0.tile.bundleID }) == folder.members,
                      let toggle = dock.tiles.first(where: { $0.dragItem == .tile(folder.id) }), toggle.face.expanded,
                      let backdrop = dock.inlineFolderBackdrops[folder.id], backdrop.alphaValue == 1,
                      let first = members.first, let last = members.last,
                      backdrop.frame.minX > toggle.frame.maxX, backdrop.frame.maxX > last.frame.midX,
                      first.frame.union(last.frame).contains(backdrop.frame),
                      backdrop.hitTest(NSPoint(x: backdrop.bounds.midX, y: backdrop.bounds.midY)) == nil else { return false }
                guard abs(backdrop.frame.midY - dock.bounds.midY) < 0.01 else {
                    fputs("Inline folder is not vertically centered.\n", stderr)
                    return false
                }
                for member in members {
                    let iconAndPill = member.convert(member.iconBounds.union(member.runningIndicatorBounds), to: dock)
                    let upper = backdrop.frame.maxY - iconAndPill.maxY
                    let lower = iconAndPill.minY - backdrop.frame.minY
                    guard upper > 0, abs(upper - lower) < 0.01,
                          member.runningIndicatorBounds.maxY < member.iconBounds.minY else {
                        fputs("Inline padding mismatch (top \(upper), bottom \(lower)).\n", stderr)
                        return false
                    }
                }
            }
            return true
        }

        guard press(first) else { return false }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard dockMotion != nil, panel.frame == collapsedFrame else { return false }
        }
        guard settle(), hasGroups([first]), panel.frame.width > collapsedFrame.width else { return false }
        let oneFolderWidth = panel.frame.width
        guard press(second), currentContents?.inlineFolderBackdrops[first.id]?.alphaValue == 1,
              settle(), hasGroups([first, second]), panel.frame.width > oneFolderWidth,
              let dock = currentContents,
              let a = dock.tiles.first(where: { $0.dragItem == .folderApp(folder: first.id, bundleID: safari) }),
              let b = dock.tiles.first(where: { $0.dragItem == .folderApp(folder: second.id, bundleID: text) }),
              let source = a.dragItem,
              dockDrop(source, at: NSPoint(x: b.frame.minX + 1, y: b.frame.midY), in: dock)?.target
                == .folder(second.id, before: text),
              let firstBackdrop = dock.inlineFolderBackdrops[first.id],
              let secondBackdrop = dock.inlineFolderBackdrops[second.id],
              !firstBackdrop.frame.intersects(secondBackdrop.frame),
              let bitmap = secondBackdrop.bitmapImageRepForCachingDisplay(in: secondBackdrop.bounds) else { return false }
        secondBackdrop.cacheDisplay(in: secondBackdrop.bounds, to: bitmap)
        guard let center = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2),
              center.alphaComponent > 0 else { return false }

        let variations: [(mode: DockBackgroundMode, color: DockBackgroundColor?, darkness: Double, brighter: Bool)] = [
            (.light, nil, 0, false),
            (.dark, nil, 0, true),
            (.custom, DockBackgroundColor(red: 220, green: 175, blue: 115), 0, false),
            (.custom, DockBackgroundColor(red: 220, green: 175, blue: 115), 80, true),
        ]
        for variation in variations {
            var appearance = options
            appearance.backgroundMode = variation.mode
            appearance.backgroundColor = variation.color
            appearance.darkness = variation.darkness
            appearance.transparency = 90
            appearance.iconPadding = 0
            appearance.iconSize = 90
            appearance.itemSpacing = 12
            layout.dockPreferences = appearance
            render(on: screen)
            guard hasGroups([first, second]),
                  let group = currentContents?.inlineFolderBackdrops[first.id],
                  let image = group.bitmapImageRepForCachingDisplay(in: group.bounds) else { return false }
            group.cacheDisplay(in: group.bounds, to: image)
            guard let sample = image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
                fputs("Could not sample the inline group tint.\n", stderr)
                return false
            }
            let grayRange: ClosedRange<CGFloat> = variation.brighter ? 0.60...0.96 : 0.19...0.48
            guard (0.12...0.28).contains(sample.alphaComponent),
                  grayRange.contains(sample.redComponent) else {
                fputs("Unexpected inline tint for \(variation.mode.title): gray \(sample.redComponent), alpha \(sample.alphaComponent).\n", stderr)
                return false
            }
        }
        layout.dockPreferences = options
        render(on: screen)

        guard press(first), press(first), settle(), hasGroups([first, second]),
              press(first), settle(), hasGroups([second]), panel.frame.width == oneFolderWidth,
              press(second), settle(), hasGroups([]), panel.frame == collapsedFrame,
              currentContents?.tileViews.contains(where: { $0.isRetiring }) == false else { return false }
        return true
    }

    private func verifySmoke() {
        guard let screen = screen else { return failSmoke("no desktop display available") }
        guard panel.isVisible else { return failSmoke("panel was not visible") }
        guard positions.first?.tile.id == Tile.finder.id else { return failSmoke("Finder tile did not resolve") }
        guard screen.visibleFrame.contains(dockFrame) else {
            return failSmoke("panel frame \(dockFrame) exceeds visible screen \(screen.visibleFrame)")
        }
        guard (panel.contentView as? DockGlass)?.backdrop.maskImage != nil else {
            return failSmoke("the dock material is not rounded")
        }
        guard verifyPreferencesSmoke() else { return failSmoke("Preferences did not open or apply fixture controls") }
        guard verifyDockDragSmoke() else { return failSmoke("drag grouping, folder transfers or drag-off removal failed") }
        print("Verified AppKit drag targets, folder transfer, cancellation and removal.")
        guard verifyInlineFoldersSmoke() else { return failSmoke("multiple inline folders did not roll out independently") }
        print("Verified the inline folder backdrops, independent toggles, and drop targets.")
        verifyStackSmoke()
    }

    private func verifyStackSmoke() {
        if let downloads = currentContents?.tiles.first(where: { $0.tile.kind == .downloads }) {
            let icon = NSWorkspace.shared.icon(for: UTType.pdf)
            let fixtures = ["Example.pdf", "A longer download filename.png", "Archive.zip"].map {
                StackEntry(title: $0, icon: icon, open: {})
            }
            showStack(fixtures, anchor: downloads)
            guard popup?.isVisible == true, popup?.hasShadow == false,
                  popup?.contentView?.subviews.count == 4 else {
                return failSmoke("the Downloads fan did not open over its tile")
            }
            guard let stack = popup?.contentView as? DownloadsStack else {
                return failSmoke("Downloads used the wrong container")
            }
            guard let popup = popup, let anchor = popupAnchor(for: downloads) else {
                return failSmoke("the Downloads icon was not attached to its window")
            }
            let source = popup.convertPoint(toScreen: stack.convert(stack.launchPoint, to: nil))
            guard hypot(source.x - anchor.x, source.y - anchor.y) < 0.5 else {
                return failSmoke("the Downloads animation did not start at the icon center")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) { [weak self, weak stack] in
                guard let self = self else { return }
                guard let stack = stack else { return self.failSmoke("the Downloads fan closed early") }
                let buttons = stack.subviews.sorted { $0.frame.minY < $1.frame.minY }
                guard buttons.allSatisfy({ stack.bounds.contains($0.frame) && $0.alphaValue == 1 }),
                      let first = buttons.first, let last = buttons.last,
                      last.frame.minY - first.frame.minY >= 3 * DownloadsStack.step else {
                    return self.failSmoke("the Downloads file buttons did not land within the fan")
                }
                self.closePopup()
                self.verifyFeedbackSmoke()
            }
            return
        }
        verifyFeedbackSmoke()
    }

    private func verifyFeedbackSmoke() {
        let app = FeedbackTarget.application("com.apple.finder")
        guard let finder = feedbackTile(app), let downloads = feedbackTile(.downloads) else {
            return failSmoke("the feedback targets were unavailable")
        }
        let preview = NSWorkspace.shared.icon(for: UTType.pdf)
        downloadsPreview = preview
        downloads.face = face(downloads.tile)
        guard downloads.face.foregroundImage === preview, downloads.face.image === downloadsIcon else {
            return failSmoke("Downloads did not keep its folder behind the recent-file icon")
        }
        feedback.play(app)
        feedback.play(.downloads, arriving: preview)
        func matches(_ target: FeedbackTarget, _ tile: TileView) -> Bool {
            guard let icon = DockFeedback.iconFrame(tile), let cue = feedback.windowFrame(for: target) else { return false }
            return abs(cue.midX - icon.midX) < 1 && cue.midY >= icon.midY - 1
        }
        guard matches(app, finder), matches(.downloads, downloads) else {
            return failSmoke("a feedback animation was not anchored to its tile")
        }
        let before = panel.frame.origin
        panel.setFrameOrigin(NSPoint(x: before.x + 5, y: before.y))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self else { return }
            guard matches(app, finder), matches(.downloads, downloads) else {
                return self.failSmoke("feedback did not follow the tiles when the dock moved")
            }
            self.panel.setFrameOrigin(before)
            self.feedback.stop()
            guard !finder.hideIconForFeedback else { return self.failSmoke("the Finder icon did not return after feedback") }
            self.verifyNativeAttentionSmoke()
        }
    }

    private func verifyNativeAttentionSmoke() {
        guard let fixture = attentionFixture else { return finishSmoke() }
        guard Bundle(url: fixture)?.bundleIdentifier == Self.attentionFixtureID, nativeAttention.start() else {
            return failSmoke("the Ventura attention listener could not start")
        }
        layout.pin(.app(Self.attentionFixtureID, name: "Attention Fixture"))
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-n", "-g", "-W", fixture.path]
        launcher.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard task.terminationStatus == 0, self.attentionFixtureEvents == [true, false, true, false] else {
                    return self.failSmoke("real informational and critical attention events did not match the fixture")
                }
                print("Verified native informational and critical requests at the requesting tile.")
                self.finishSmoke()
            }
        }
        do { try launcher.run() }
        catch { failSmoke("the background attention fixture could not open") }
    }

    private func finishSmoke() {
        print("Docky Lite smoke check passed (\(positions.count) tiles).")
        NSApp.terminate(nil)
    }

    private func failSmoke(_ reason: String) {
        fputs("Docky Lite smoke check failed: " + reason + ".\n", stderr)
        exit(1)
    }
}

private struct DockMotion {
    let view: NSView
    let start: NSRect
    let end: NSRect
    let startAlpha: CGFloat
    let endAlpha: CGFloat

    static func mix(_ a: NSRect, _ b: NSRect, _ t: CGFloat) -> NSRect {
        NSRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }
}

final class ActionItem: NSMenuItem {
    private let callback: () -> Void
    init(title: String, action: @escaping () -> Void) {
        callback = action
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("NSCoding is unavailable") }
    @objc private func invoke() { callback() }
}
