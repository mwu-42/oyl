import AppKit
import SwiftUI

/// Snapping windows: where the targets are, which one's pointed at, where a window goes, and
/// Accessibility's coordinates; pictures in both looks. No window's moved, nothing's posted.
@MainActor
enum WindowSnapTest {
    static func run(render folder: String?) {
        let check = Harness.check
        // A 1512×982 screen, its menu bar 37 deep and the Dock hidden.
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 945)
        let targets = WindowSnap.targets(in: visible, middle: 756)
        check(targets.map(\.place) == [.left, .center, .right], "left, middle, right")
        check(abs(targets[1].rect.midX - 756) < 0.5 && targets.allSatisfy { $0.rect.maxY == 945 - WindowSnap.targetDrop }, "under the notch, under the menu bar")
        check(WindowSnap.place(at: CGPoint(x: targets[0].rect.midX, y: targets[0].rect.midY), in: targets) == .left
              && WindowSnap.place(at: CGPoint(x: targets[2].rect.maxX + 2, y: targets[2].rect.midY), in: targets) == .right
              && WindowSnap.place(at: CGPoint(x: 756, y: 500), in: targets) == nil, "the one pointed at, a little room round it, and none away from them")
        check(WindowSnap.isNearTop(CGPoint(x: 700, y: 900), of: visible) && !WindowSnap.isNearTop(CGPoint(x: 700, y: 600), of: visible),
              "near the top, or not")
        let window = CGRect(x: 100, y: 200, width: 900, height: 600)
        check(WindowSnap.frame(for: .left, window: window, in: visible) == CGRect(x: 0, y: 0, width: 756, height: 945)
              && WindowSnap.frame(for: .right, window: window, in: visible) == CGRect(x: 756, y: 0, width: 756, height: 945), "the halves")
        check(WindowSnap.frame(for: .center, window: window, in: visible) == CGRect(x: 306, y: 173, width: 900, height: 600), "the middle, as big as it is")
        check(WindowSnap.frame(for: .center, window: CGRect(x: 0, y: 0, width: 2000, height: 1200), in: visible).size == visible.size,
              "too big for it: as big as the screen has room")
        let odd = CGRect(x: -1512, y: 120, width: 1511, height: 800)
        check(WindowSnap.frame(for: .right, window: window, in: odd).maxX == odd.maxX && WindowSnap.frame(for: .left, window: window, in: odd).minX == odd.minX,
              "on a screen to the left, its own edges")
        let ax = WindowSnap.flipped(CGRect(x: 10, y: 20, width: 300, height: 200), primaryHeight: 982)
        check(ax == CGRect(x: 10, y: 762, width: 300, height: 200) && WindowSnap.flipped(ax, primaryHeight: 982) == CGRect(x: 10, y: 20, width: 300, height: 200),
              "Accessibility's coordinates, and back")
        check(WindowSnap.isMove(from: window, to: window.offsetBy(dx: 30, dy: -4)) && !WindowSnap.isMove(from: window, to: window)
              && !WindowSnap.isMove(from: window, to: CGRect(x: 80, y: 200, width: 920, height: 600)), "moved, not resized from its left edge")

        guard let folder else { return }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let model = WindowSnapModel()
            model.theme = look
            model.shown = true
            model.hovered = .left
            let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
            let local = { (rect: CGRect) in CGRect(x: rect.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height) }
            model.targets = targets.map { ($0.place, local($0.rect)) }
            model.preview = local(WindowSnap.frame(for: .left, window: window, in: visible))
            let view = WindowSnapView(model: model)
                .frame(width: screen.width, height: screen.height)
                .background(look == .midnight ? Color(red: 0.16, green: 0.18, blue: 0.24) : Color(white: 0.55))
                .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: view.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 1
            guard let image = renderer.cgImage else { check(false, "snap \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("snap-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "snap-\(name) drawn")
        }
    }
}
