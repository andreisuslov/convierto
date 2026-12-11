import AppKit
import UniformTypeIdentifiers

/// Runs conversions requested from Finder's "Convert format" menu.
///
/// The Finder extension opens a `convierto://convert` URL with this helper. Each
/// file is converted with the app's normal `FileProcessor` and saved next to the
/// original; existing files are never overwritten. While it works, a menu bar
/// item shows progress. When a batch finishes, Finder selects the new files.
@MainActor
final class FinderConversionHandler: NSObject {
    static let shared = FinderConversionHandler()

    /// Called when there's nothing left to convert.
    var onIdle: (() -> Void)?

    private let log = ConviertoLog(category: "Helper")
    private var pending: [FinderConversion.Request] = []
    private var isRunning = false
    private var statusItem: NSStatusItem?

    /// Call from `applicationWillFinishLaunching` so the URL that launched the helper is caught too.
    func register() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    var isBusy: Bool { isRunning || !pending.isEmpty }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string),
              let request = FinderConversion.Request(url: url)
        else {
            let received = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue ?? "(none)"
            log.error("Ignoring unrecognized request: \(received)")
            return
        }
        log.info("Received request: \(request.files.count) file(s) to \(request.target.identifier)")
        enqueue(request)
    }

    func enqueue(_ request: FinderConversion.Request) {
        pending.append(request)
        guard !isRunning else { return }
        isRunning = true
        Task {
            while !pending.isEmpty {
                await run(pending.removeFirst())
            }
            isRunning = false
            hideProgress()
            onIdle?()
        }
    }

    private func run(_ request: FinderConversion.Request) async {
        var created: [URL] = []
        var failures: [(file: URL, reason: String)] = []

        for (index, file) in request.files.enumerated() {
            // A mixed selection (say PNG + JPG → JPEG) can include files already in the target format.
            if FinderConversion.type(ofFile: file)?.conforms(to: request.target) == true {
                log.info("Skipping \(file.lastPathComponent): already \(request.target.identifier)")
                continue
            }
            showProgress(file: file, index: index, total: request.files.count)
            do {
                let output = try await convert(file, to: request.target)
                log.info("Saved \(output.path)")
                created.append(output)
            } catch {
                log.error("Couldn't convert \(file.path): \(error.localizedDescription) [\(error)]")
                failures.append((file, error.localizedDescription))
            }
        }

        if !created.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(created)
        }
        if !failures.isEmpty {
            hideProgress()
            showFailures(failures, total: request.files.count)
        }
    }

    private func convert(_ file: URL, to target: UTType) async throws -> URL {
        guard FileManager.default.isReadableFile(atPath: file.path) else {
            throw ConversionError.fileAccessDenied(path: file.path)
        }
        let result = try await FileProcessor().processFile(file, outputFormat: target)
        let destination = Self.availableDestination(for: file, type: target)
        try FileManager.default.moveItem(at: result.outputURL, to: destination)
        return destination
    }

    /// `photo.heic` → `photo.jpg`, or `photo 2.jpg`, `photo 3.jpg`… if that name is taken.
    static func availableDestination(for source: URL, type: UTType) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = FinderConversion.target(for: type)?.fileExtension
            ?? type.preferredFilenameExtension
            ?? "out"
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return candidate
    }

    // MARK: - Feedback

    private func showProgress(file: URL, index: Int, total: Int) {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: "Convierto is converting files"
            )
            item.button?.imagePosition = .imageLeading
            statusItem = item
        }
        statusItem?.button?.title = total > 1 ? " \(index + 1)/\(total)" : ""
        statusItem?.button?.toolTip = "Convierto: converting \(file.lastPathComponent)"
    }

    private func hideProgress() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    private func showFailures(_ failures: [(file: URL, reason: String)], total: Int) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failures.count == total
            ? (total == 1 ? "Couldn't convert the file" : "Couldn't convert the files")
            : "Couldn't convert \(failures.count) of \(total) files"
        alert.informativeText = failures.prefix(10)
            .map { "\($0.file.lastPathComponent): \($0.reason)" }
            .joined(separator: "\n")
            + (failures.count > 10 ? "\n…and \(failures.count - 10) more" : "")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
