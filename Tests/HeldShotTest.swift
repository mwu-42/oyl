import AppKit
import SwiftUI

/// The held screenshot's pin: pictures of it pointed at (pin offered) and pinned, in both looks,
/// on a made-up picture (no screenshot's taken or read).
@MainActor
enum HeldShotTest {
    static func run(render folder: String) {
        // Screenshots into a folder of their own and back, in scratch settings (never macOS's own).
        let domain = "local.scratch.oyl-shot-location" as CFString, store = UserDefaults(suiteName: "local.scratch.oyl-shot-location-kept")!
        store.removeObject(forKey: ScreenshotFolder.keptKey)
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-shots-\(UUID().uuidString)", isDirectory: true)
        func location() -> String? { CFPreferencesAppSynchronize(domain); return CFPreferencesCopyAppValue("location" as CFString, domain) as? String }
        CFPreferencesSetAppValue("location" as CFString, "~/Elsewhere" as CFString, domain)
        Harness.check(ScreenshotFolder.use(true, folder: place, in: domain, keeping: store) && location() == place.path
                      && FileManager.default.fileExists(atPath: place.path), "on: the folder made, screenshots saved there")
        Harness.check(!ScreenshotFolder.use(true, folder: place, in: domain, keeping: store), "on again (the next launch): nothing more")
        Harness.check(ScreenshotFolder.use(false, folder: place, in: domain, keeping: store) && location() == "~/Elsewhere", "off: where they went before")
        _ = ScreenshotFolder.use(true, folder: place, in: domain, keeping: store)
        CFPreferencesSetAppValue("location" as CFString, "/tmp/mine" as CFString, domain)
        Harness.check(!ScreenshotFolder.use(false, folder: place, in: domain, keeping: store) && location() == "/tmp/mine",
                      "moved yourself meanwhile, then off: left where you put it")
        CFPreferencesSetAppValue("location" as CFString, nil, domain)
        Harness.check(ScreenshotFolder.use(true, folder: place, in: domain, keeping: store) && ScreenshotFolder.use(false, folder: place, in: domain, keeping: store)
                      && location() == nil, "never set (the Desktop), on and off: unset again")
        try? FileManager.default.removeItem(at: place)
        store.removePersistentDomain(forName: "local.scratch.oyl-shot-location-kept")

        // Where the marks take a click: under each asking app's icon, the bar in the panel's middle.
        let layout = DockLayout(tiles: 5, firstOther: 5, tile: 44, screenWidth: 1512)
        let rects = AttentionMarks.rects(asking: ["b", "zz"], ids: ["a", "b", "c", "d", "e"], layout: layout, midX: 756, bottom: 0)
        Harness.check(rects.count == 1 && abs(rects[0].midX - (756 - layout.size.width / 2 + layout.frames[1].midX)) < 0.5
                      && rects[0].minY == 0 && rects[0].height == AttentionMark.height,
                      "one under the second icon, up from the foot (one not in the bar, none)")

        let picture = NSImage(size: NSSize(width: 400, height: 260), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            NSColor.white.setFill()
            NSRect(x: 40, y: 40, width: 200, height: 30).fill()
            return true
        }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let pointed = HeldShotModel(), kept = HeldShotModel()
            for (model, pinned) in [(pointed, false), (kept, true)] {
                model.image = picture
                model.theme = look
                model.shown = true
                model.hovered = !pinned
                model.kept = pinned
                model.left = 0.6
            }
            let size = HeldShotView.size(for: picture.size)
            let view = HStack(spacing: 0) {
                HeldShotView(model: pointed, handled: false).frame(width: size.width, height: size.height)
                HeldShotView(model: kept, handled: false).frame(width: size.width, height: size.height)
            }
            .background(look == .midnight ? Midnight.ink : Color(white: 0.3))
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            guard let image = renderer.cgImage else { Harness.check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-heldshot.png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            Harness.check(FileManager.default.fileExists(atPath: url.path), "\(name) drawn")

            // The 5-hour starts' drop-down (here for want of a pictures mode of its own).
            let times = MorningStart.laterTimes(from: 7 * 60)
            let drop = HStack(alignment: .top, spacing: 16) {
                LaterStarts(times: times, color: ClaudeWindowRow.color(0, theme: look), chained: true)
                LaterStarts(times: times, color: ClaudeWindowRow.color(1, theme: look), chained: false)
            }
            .padding(16)
            .background(look == .midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            let dropRenderer = ImageRenderer(content: drop)
            dropRenderer.scale = 3
            if let picture = dropRenderer.cgImage {
                let dropURL = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-laterstarts.png")
                try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: dropURL)
            }
            Harness.check(dropRenderer.cgImage != nil, "\(name): the starts' drop-down drawn")

            // An app asking for you, marked at the foot of the screen: bigger now, and to be clicked.
            let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Messages.app")
            let marks = HStack(alignment: .bottom, spacing: 30) {
                AttentionMark(glyph: nil, icon: icon, lifted: nil)
                AttentionMark(glyph: nil, icon: icon, lifted: nil).frame(width: AttentionMark.width, height: AttentionMark.height)
            }
            .padding(.horizontal, 30)
            .padding(.top, 20)
            .background(look == .midnight ? Midnight.ink : Color(white: 0.35))
            .environment(\.notchTheme, look)
            let markRenderer = ImageRenderer(content: marks)
            markRenderer.scale = 3
            if let picture = markRenderer.cgImage {
                try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-attention.png"))
            }
            Harness.check(markRenderer.cgImage != nil, "\(name): an app's mark drawn")
        }
    }
}
