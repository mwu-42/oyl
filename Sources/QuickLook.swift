import AppKit
import Quartz

/// Files shown in Quick Look by Oyl itself, as the Finder's spacebar shows them, so no app opens for
/// a look (a screenshot opened in Preview put Preview's icon in the Dock): zoom, Markup, and its
/// own Open with Preview for when that's wanted. Oyl's made active while it's up, so Escape, the
/// spacebar and the arrows reach it, and the app you were in is put back in front as it closes; a
/// click elsewhere puts it away. Over a fullscreen app too, where you are.
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()

    private var urls: [URL] = []
    /// The app in front before it came up, given its place back as it closes.
    private var before: NSRunningApplication?
    private var watching = false

    func show(_ urls: [URL]) {
        let urls = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        let front = NSWorkspace.shared.frontmostApplication
        if front != .current { before = front }
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closed() }
            }
        }
        // Where you are, a fullscreen app's Space too, rather than off on a desktop of its own.
        panel.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func closed() {
        // Back to what you were in (unless you've gone to something else meanwhile).
        if NSWorkspace.shared.frontmostApplication == .current { before?.activate() }
        before = nil
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls.indices.contains(index) ? urls[index] as NSURL : nil }
    }
}
