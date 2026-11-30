import AppKit
import SwiftUI

/// The held screenshot's pin: pictures of it pointed at (pin offered) and pinned, in both looks,
/// on a made-up picture (no screenshot's taken or read).
@MainActor
enum HeldShotTest {
    static func run(render folder: String) {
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
        }
    }
}
