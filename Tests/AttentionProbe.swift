import AppKit

@main
enum AttentionProbe {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        guard !app.isActive else { exit(2) }
        let informational = app.requestUserAttention(.informationalRequest)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.65))
        app.cancelUserAttentionRequest(informational)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        let critical = app.requestUserAttention(.criticalRequest)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.65))
        app.cancelUserAttentionRequest(critical)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    }
}
