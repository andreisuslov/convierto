import AppKit

/// Entry point of ConviertoAgent, the background helper inside Convierto.app
/// (Contents/Helpers). It has no Dock icon or window: it converts what the
/// Finder menu sends it, then quits.
@main
enum AgentMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AgentDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AgentDelegate: NSObject, NSApplicationDelegate {
    /// How long to stay alive with nothing to do, so a quick second request
    /// doesn't pay the launch cost again.
    private let idleTimeout: TimeInterval = 20
    private var idleTimer: Timer?

    private let log = ConviertoLog(category: "Helper")

    func applicationWillFinishLaunching(_ notification: Notification) {
        log.info("Helper launched")
        let handler = FinderConversionHandler.shared
        handler.register()
        handler.onIdle = { [weak self] in self?.scheduleQuit() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched without a request (for example, opened by hand): quit after the timeout.
        scheduleQuit()
    }

    func applicationWillTerminate(_ notification: Notification) {
        CacheManager.shared.cleanupOldFiles()
    }

    private func scheduleQuit() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: idleTimeout, repeats: false) { _ in
            Task { @MainActor in
                if FinderConversionHandler.shared.isBusy {
                    return  // a new request arrived; onIdle reschedules when it finishes
                }
                self.log.info("Idle, quitting")
                NSApp.terminate(nil)
            }
        }
    }
}
