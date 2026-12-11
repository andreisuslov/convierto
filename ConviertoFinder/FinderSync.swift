import Cocoa
import FinderSync

/// Adds "Convert with Convierto" to Finder's right-click menu.
///
/// The extension only builds the menu. Choosing a format sends the selected files
/// to ConviertoAgent, the background helper inside Convierto.app, which converts
/// them and saves the results next to the originals.
final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        // Finder only asks for menus inside monitored folders, so monitor everything.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems,
              let files = FIFinderSyncController.default().selectedItemURLs(),
              !files.isEmpty
        else { return nil }

        let available = FinderConversion.targets(forFiles: files)
        guard !available.isEmpty else { return nil }

        let formats = NSMenu(title: "Convert with Convierto")
        for target in available {
            guard let index = FinderConversion.targets.firstIndex(of: target) else { continue }
            // Finder copies these items and keeps only the title, action, tag and image,
            // so the tag carries the chosen format.
            let item = NSMenuItem(title: target.title, action: #selector(convert(_:)), keyEquivalent: "")
            item.tag = index
            formats.addItem(item)
        }

        let root = NSMenuItem(title: "Convert with Convierto", action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        root.submenu = formats

        let menu = NSMenu(title: "")
        menu.addItem(root)
        return menu
    }

    @objc func convert(_ sender: NSMenuItem) {
        guard FinderConversion.targets.indices.contains(sender.tag),
              let files = FIFinderSyncController.default().selectedItemURLs(),
              !files.isEmpty,
              let url = FinderConversion.Request(
                  target: FinderConversion.targets[sender.tag].type,
                  files: files
              ).url
        else { return }

        // Convert in the background helper so Convierto doesn't open a window or
        // appear in the Dock.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: Self.agentURL, configuration: configuration) { _, error in
            if let error {
                NSLog("Convierto: couldn't start the conversion helper: %@", error.localizedDescription)
            }
        }
    }

    /// Convierto.app/Contents/Helpers/ConviertoAgent.app. This extension lives in
    /// Convierto.app/Contents/PlugIns.
    private static var agentURL: URL {
        Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Helpers/ConviertoAgent.app")
    }
}
