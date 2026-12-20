import AppKit

let bundle = Bundle.main
let files: WorkspaceFiles
if let path = bundle.object(forInfoDictionaryKey: "DockyLiteWorkspace") as? String {
    files = WorkspaceFiles(root: URL(fileURLWithPath: path, isDirectory: true))
} else {
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Docky Lite", isDirectory: true)
    files = WorkspaceFiles(root: root, workspace: false)
}
let arguments = CommandLine.arguments
if arguments.dropFirst().elementsEqual(["--trash-status"]) {
    let trash = TrashState()
    print(TrashState.read(trash.url).rawValue)
    exit(0)
}
if arguments.contains("--restore-native-dock") {
    let journal = NativeDockJournal(directory: files.directory, preferences: .system)
    do {
        if FileManager.default.fileExists(atPath: journal.file.path) {
            try journal.locked { try journal.restore() }
        }
        exit(0)
    } catch {
        fputs("Unable to restore the macOS Dock: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
if arguments.count == 3, arguments[1] == "--native-dock-watch" {
    var info = stat()
    guard getppid() > 1, Int32(arguments[2]) == getppid(), fstat(STDIN_FILENO, &info) == 0,
          (info.st_mode & S_IFMT) == S_IFIFO else { exit(64) }
    signal(SIGHUP, SIG_IGN)
    let journal = NativeDockJournal(directory: files.directory, preferences: .system)
    do {
        try journal.watch(untilParentExits: NativeDockJournal.waitForOwner)
        exit(0)
    } catch {
        exit(1)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let smoke = arguments.contains("--smoke-test")
let attentionFixture = smoke ? arguments.firstIndex(of: "--attention-fixture").flatMap { index in
    arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1]) : nil
} : nil
let controller = DockController(files: files, smoke: smoke, attentionFixture: attentionFixture)
app.delegate = controller
app.run()
