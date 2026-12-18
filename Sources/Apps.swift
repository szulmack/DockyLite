import AppKit
import ApplicationServices
import UniformTypeIdentifiers

final class Apps {
    private let workspace = NSWorkspace.shared
    private let windows = WindowAccess()
    struct Details {
        let url: URL
        let name: String
        let image: NSImage
    }

    private var cache: [String: Details] = [:]
    private var artwork: [URL: NSImage] = [:]
    private var unresolved = Set<String>()

    var running: [NSRunningApplication] {
        workspace.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleIdentifier != nil &&
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
    }

    func runningApp(_ id: String) -> NSRunningApplication? {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        return matches.first(where: { $0.isActive && !$0.isTerminated }) ?? matches.first { !$0.isTerminated }
    }

    static func applicationBundle(at url: URL) -> Bundle? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
              bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true else { return nil }
        let type = bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String ?? "APPL"
        // Finder uses its historic FNDR package type on Ventura.
        guard type == "APPL" || (type == "FNDR" && bundle.bundleIdentifier == "com.apple.finder") else { return nil }
        return bundle
    }

    func location(_ id: String) -> URL? { details(id)?.url }

    func details(_ id: String) -> Details? {
        if let item = cache[id] { return item }
        guard !unresolved.contains(id) else { return nil }
        let running = runningApp(id)
        let candidates = [running?.bundleURL, workspace.urlForApplication(withBundleIdentifier: id)].compactMap { $0 }
            + workspace.urlsForApplications(withBundleIdentifier: id)
        guard let url = candidates.first(where: { Self.applicationBundle(at: $0)?.bundleIdentifier == id }) else {
            unresolved.insert(id)
            return nil
        }
        let values = try? url.resourceValues(forKeys: [.localizedNameKey])
        let name = running?.localizedName
            ?? values?.localizedName.map { ($0 as NSString).deletingPathExtensionIfApp }
            ?? url.deletingPathExtension().lastPathComponent
        let image = artwork[url] ?? IconArtwork.centered(workspace.icon(forFile: url.path), roundSquareCorners: true)
        artwork[url] = image
        let item = Details(url: url, name: name, image: image)
        cache[id] = item
        return item
    }

    func resetCache() {
        cache.removeAll()
        unresolved.removeAll()
    }

    func activate(id: String) {
        if let app = runningApp(id) {
            let wasFront = app.isActive
            if !wasFront {
                app.unhide()
                app.activate(options: [.activateIgnoringOtherApps])
            }
            if AXIsProcessTrusted(), windows.focus(app, cycle: wasFront) { return }
            if let url = location(id) { open(url) }
        } else if let url = location(id) {
            open(url)
        } else {
            NSSound.beep()
        }
    }

    func open(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        workspace.openApplication(at: url, configuration: config) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }
}

private extension NSString {
    var deletingPathExtensionIfApp: String {
        pathExtension.lowercased() == "app" ? deletingPathExtension : self as String
    }
}
