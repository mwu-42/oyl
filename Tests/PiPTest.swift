import AppKit
import SwiftUI

@MainActor
enum PiPTest {
    static func close(_ a: CGFloat, _ b: CGFloat, _ e: CGFloat = 0.01) -> Bool { abs(a - b) < e }
    static func close(_ a: CGRect, _ b: CGRect, _ e: CGFloat = 0.01) -> Bool {
        close(a.minX, b.minX, e) && close(a.minY, b.minY, e) && close(a.width, b.width, e) && close(a.height, b.height, e)
    }

    static func run() {
        let check = Harness.check
        // Framing.
        let source = CGSize(width: 1600, height: 1000), size = CGSize(width: 320, height: 200)
        let plain = PiPFraming()
        check(close(plain.placement(source: source, size: size), CGRect(x: 0, y: 0, width: 320, height: 200)), "fit: all of it")
        var two = PiPFraming(); two.zoom = 2
        check(close(two.placement(source: source, size: size), CGRect(x: -160, y: -100, width: 640, height: 400)), "zoom 2 about the middle")
        let topLeft = plain.zoomed(by: 2, at: .zero, source: source, size: size)
        check(close(topLeft.placement(source: source, size: size), CGRect(x: 0, y: 0, width: 640, height: 400)), "zoom at the top left keeps it: \(topLeft)")
        let bottomRight = plain.zoomed(by: 2, at: CGPoint(x: 320, y: 200), source: source, size: size)
        let br = bottomRight.placement(source: source, size: size)
        check(close(br.maxX, 320) && close(br.maxY, 200), "zoom at the bottom right keeps it: \(br)")
        check(plain.zoomed(by: 100, at: .zero, source: source, size: size).zoom == PiPFraming.deepest, "deepest")
        check(two.zoomed(by: 0.1, at: .zero, source: source, size: size).zoom == 1, "never out past fit")
        // The point under the pointer stays put.
        let p = CGPoint(x: 210, y: 70)
        let before = two.placement(source: source, size: size)
        let deeper = two.zoomed(by: 1.7, at: p, source: source, size: size)
        let after = deeper.placement(source: source, size: size)
        let u0 = (p.x - before.minX) / before.width, u1 = (p.x - after.minX) / after.width
        let v0 = (p.y - before.minY) / before.height, v1 = (p.y - after.minY) / after.height
        check(close(u0, u1, 0.0001) && close(v0, v1, 0.0001), "under the pointer stays: \(u0) \(u1) \(v0) \(v1)")
        check(plain.panned(by: CGSize(width: 50, height: 50), source: source, size: size) == plain, "nothing to pan at fit")
        let panned = two.panned(by: CGSize(width: 50, height: 0), source: source, size: size)
        check(close(panned.center.x, 0.5 - 50.0 / 640), "pan: \(panned.center)")
        let edge = two.panned(by: CGSize(width: 5000, height: -5000), source: source, size: size)
        check(close(edge.center.x, 0.25) && close(edge.center.y, 0.75), "pan stops at the edges: \(edge.center)")
        // Reshaped wider: cropped top and bottom, which can be scrolled to.
        let wide = CGSize(width: 320, height: 120)
        check(close(plain.placement(source: source, size: wide), CGRect(x: 0, y: -40, width: 320, height: 200)), "wider: fills, cropped")
        let down = plain.panned(by: CGSize(width: 0, height: -1000), source: source, size: wide)
        check(close(down.center.y, 0.7) && close(down.center.x, 0.5), "scrolled to its bottom: \(down.center)")
        check(close(PiPFraming.content(reported: nil, of: source, inFrame: CGSize(width: 1600, height: 1000)), CGRect(x: 0, y: 0, width: 1, height: 1)), "frame: all content")
        check(close(PiPFraming.content(reported: nil, of: source, inFrame: CGSize(width: 1000, height: 1000)), CGRect(x: 0, y: 0.1875, width: 1, height: 0.625)), "frame letterboxed, nothing said")
        let wideFrame = CGSize(width: 2000, height: 1000)
        let saidPixels = PiPFraming.content(reported: CGRect(x: 0, y: 0, width: 1600, height: 1000), of: CGSize(width: 1512, height: 90), inFrame: wideFrame)
        check(close(saidPixels, CGRect(x: 0, y: 0, width: 0.8, height: 1)), "as it says, in the top left: \(saidPixels)")
        let saidPoints = PiPFraming.content(reported: CGRect(x: 0, y: 0, width: 800, height: 500), of: source, inFrame: wideFrame)
        check(close(saidPoints, CGRect(x: 0, y: 0, width: 0.8, height: 1)), "whatever its units: \(saidPoints)")
        let saidMiddle = PiPFraming.content(reported: CGRect(x: 200, y: 0, width: 1600, height: 1000), of: source, inFrame: wideFrame)
        check(close(saidMiddle, CGRect(x: 0.1, y: 0, width: 0.8, height: 1)), "in the middle if it says: \(saidMiddle)")
        let saidTall = PiPFraming.content(reported: CGRect(x: 0, y: 0, width: 1000, height: 1000), of: source, inFrame: CGSize(width: 1000, height: 2000))
        check(close(saidTall, CGRect(x: 0, y: 0, width: 1, height: 0.5)), "top of a tall frame: \(saidTall)")
        check(close(PiPFraming.layerRect(CGRect(x: 0, y: 0, width: 1, height: 0.5)), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)), "layer's way up")
        let small = PiPFraming.capture(source: source, sourceScale: 2, picture: size, scale: 2, zoom: 1)
        check(small == CGSize(width: 736, height: 460), "capture at the picture's size: \(small)")
        let zoomed = PiPFraming.capture(source: source, sourceScale: 2, picture: size, scale: 2, zoom: 8)
        check(zoomed == CGSize(width: 3200, height: 2000), "zoomed: all the window has: \(zoomed)")
        let huge = PiPFraming.capture(source: CGSize(width: 5000, height: 3000), sourceScale: 2, picture: CGSize(width: 2000, height: 1200), scale: 2, zoom: 4)
        check(huge.width == 4096 && close(huge.height, 2458, 1), "capped: \(huge)")

        // Grips.
        check(PiPGrip(at: CGPoint(x: 2, y: 100), in: size) == PiPGrip(left: true), "left edge")
        check(PiPGrip(at: CGPoint(x: 100, y: 2), in: size) == PiPGrip(top: true), "top edge")
        check(PiPGrip(at: CGPoint(x: 2, y: 2), in: size) == PiPGrip(left: true, top: true), "top left corner")
        check(PiPGrip(at: CGPoint(x: 310, y: 190), in: size) == PiPGrip(right: true, bottom: true), "bottom right corner")
        check(PiPGrip(at: CGPoint(x: 160, y: 100), in: size).isEmpty, "middle: moves")
        let start = CGRect(x: 100, y: 100, width: 320, height: 200)
        let smallest = CGSize(width: 160, height: 90), largest = CGSize(width: 1200, height: 760)
        let corner = PiPGrip(right: true, bottom: true).resized(start, by: CGSize(width: 64, height: -40), smallest: smallest, largest: largest)
        check(close(corner, CGRect(x: 100, y: 60, width: 384, height: 240)), "corner: shape kept, top left stays: \(corner)")
        let tiny = PiPGrip(right: true, bottom: true).resized(start, by: CGSize(width: -1000, height: 1000), smallest: smallest, largest: largest)
        check(close(tiny.width, 160) && close(tiny.height, 100), "corner: no smaller than smallest: \(tiny)")
        let big = PiPGrip(left: true, top: true).resized(start, by: CGSize(width: -5000, height: 5000), smallest: smallest, largest: largest)
        check(close(big.width, 1200) && close(big.height, 750) && close(big.maxX, start.maxX) && close(big.minY, start.minY), "corner: no bigger, bottom right stays: \(big)")
        check(close(PiPGrip(right: true).resized(start, by: CGSize(width: 50, height: 9), smallest: smallest, largest: largest), CGRect(x: 100, y: 100, width: 370, height: 200)), "right edge")
        check(close(PiPGrip(top: true).resized(start, by: CGSize(width: 9, height: 30), smallest: smallest, largest: largest), CGRect(x: 100, y: 100, width: 320, height: 230)), "top edge")
        check(close(PiPGrip(left: true).resized(start, by: CGSize(width: 50, height: 0), smallest: smallest, largest: largest), CGRect(x: 150, y: 100, width: 270, height: 200)), "left edge")
        check(close(PiPGrip(bottom: true).resized(start, by: CGSize(width: 0, height: -30), smallest: smallest, largest: largest), CGRect(x: 100, y: 70, width: 320, height: 230)), "bottom edge")

        let strip = CGRect(x: 0, y: 0, width: 1400, height: 100)
        check(PiPGrip(right: true, bottom: true).resized(strip, by: CGSize(width: 30, height: -30), smallest: smallest, largest: largest) == strip, "a strip's corner: stays")

        // Placement.
        let area = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let first = PiPPlacement.first(aspect: 1.6, width: nil, middle: nil, in: area)
        check(close(first, CGRect(x: 1512 - 20 - 362.88, y: 20, width: 362.88, height: 226.8)), "first: low right: \(first)")
        let again = PiPPlacement.first(aspect: 1.6, width: 400, middle: CGPoint(x: 0.5, y: 0.5), in: area)
        check(close(again.midX, 756) && close(again.midY, 475) && close(again.width, 400), "where the last was: \(again)")
        let tall = PiPPlacement.first(aspect: 0.5, width: nil, middle: nil, in: area)
        check(close(tall.height, 475) && close(tall.width, 237.5), "tall: half the screen high at most: \(tall)")
        let wasHuge = PiPPlacement.first(aspect: 1.6, width: 1365, middle: CGPoint(x: 0.5, y: 0.9), in: area)
        check(close(wasHuge.width, 756) && wasHuge.maxY <= area.maxY + 0.01, "a huge last one: half the screen at most: \(wasHuge)")
        let reshaped = PiPPlacement.shaped(CGRect(x: 70, y: 800, width: 1365, height: 100), aspect: 1.6, in: area)
        check(close(reshaped.width / reshaped.height, 1.6) && reshaped.width <= 1209.61 && area.contains(reshaped), "a strip made the window's shape: \(reshaped)")
        let narrow = PiPPlacement.shaped(CGRect(x: 100, y: 100, width: 400, height: 250), aspect: 0.3, in: area)
        check(close(narrow.height, 760) && close(narrow.width, 228) , "tall: as tall as it gets: \(narrow)")
        let off = PiPPlacement.kept(CGRect(x: 1400, y: -50, width: 300, height: 200), within: area)
        check(close(off, CGRect(x: 1212, y: 0, width: 300, height: 200)), "kept on screen: \(off)")
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        check(close(PiPPlacement.kept(CGRect(x: 1000, y: 10, width: 300, height: 200), within: second).minX, 1512), "onto another screen")

        // Windows.
        func info(_ n: Int, pid: Int = 42, layer: Int = 0, w: Double = 800, h: Double = 600, title: String? = "Doc",
                  onScreen: Bool = true, sharing: Int = 1, alpha: Double = 1) -> [String: Any] {
            var d: [String: Any] = [kCGWindowNumber as String: n, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
                                    kCGWindowBounds as String: ["X": 10.0, "Y": 30.0, "Width": w, "Height": h],
                                    kCGWindowIsOnscreen as String: onScreen, kCGWindowSharingState as String: sharing,
                                    kCGWindowAlpha as String: alpha]
            if let title { d[kCGWindowName as String] = title }
            return d
        }
        let list = [info(1), info(2, layer: 3), info(3, w: 100, h: 50), info(4, pid: 7), info(5, title: "Other Space", onScreen: false),
                    info(6, title: "", onScreen: false), info(7, sharing: 0), info(8, alpha: 0), info(9, title: nil)]
        let shown = PiPWindows.shown(list, pids: [42])
        check(shown.map(\.id) == [1, 5], "windows to watch (a nameless one dropped beside named): \(shown.map(\.id))")
        check(shown.first == PiPWindow(id: 1, pid: 42, title: "Doc", bounds: CGRect(x: 10, y: 30, width: 800, height: 600)), "read whole")
        check(PiPWindows.shown(list, pids: [42], onScreenOnly: true).map(\.id) == [1], "here only")
        let nameless = PiPWindows.shown([info(1, title: nil), info(2, title: "")], pids: [42])
        check(nameless.map(\.id) == [1, 2], "an app with no names: all kept")
        check(PiPWindows.menuTitle(of: nameless[1], at: 1, app: "Editor") == "Editor 2" && PiPWindows.menuTitle(of: shown[0], at: 0, app: "Editor") == "Doc", "menu titles")
        // Chrome in fullscreen: its toolbar a nameless window the screen's width, in front.
        let chrome = [info(20, w: 1512, h: 90, title: nil), info(21, w: 1512, h: 982, title: "Page")]
        check(PiPWindows.shown(chrome, pids: [42], onScreenOnly: true).map(\.id) == [21], "toolbar strip passed over")
        check(PiPWindows.shown([info(22, w: 1512, h: 90, title: "Bar"), info(23, title: "Doc")], pids: [42]).map(\.id) == [23], "a named strip too")
        check(PiPWindows.shown([info(24, w: 1512, h: 90, title: nil)], pids: [42]).map(\.id) == [24], "a strip, if that's all")
        check(PiPWindows.shown([info(25, title: nil), info(26, pid: 43, title: "Other app")], pids: [42, 43]).map(\.id) == [25, 26], "by app")
        check(PiPWindows.bounds(of: 0) == nil && PiPWindows.bounds(of: 0x7fff_fff0) == nil, "no such window")

        // The key.
        let both: CGEventFlags = [.maskControl, .maskAlternate]
        check(KeyTap.isPictureInPictureKey("p", flags: both), "⌃⌥P")
        check(KeyTap.isPictureInPictureKey("P", flags: both), "⌃⌥P, caps")
        check(KeyTap.isPictureInPictureKey("p", flags: both.union([.maskSecondaryFn, .maskNonCoalesced])), "⌃⌥P with fn marks")
        check(!KeyTap.isPictureInPictureKey("p", flags: both.union(.maskCommand)), "not ⌃⌥⌘P")
        check(!KeyTap.isPictureInPictureKey("p", flags: both.union(.maskShift)), "not ⌃⌥⇧P")
        check(!KeyTap.isPictureInPictureKey("p", flags: .maskControl), "not ⌃P")
        check(!KeyTap.isPictureInPictureKey("o", flags: both), "not ⌃⌥O")
        check(KeyTap.direction(code: KeyTap.right, flags: both) == true, "songs' keys still")

        // Midnight's edge.
        if let image = PiPPictureView.featherImage(feather: 16, scale: 2),
           let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) {
            check(image.width == 68 && image.height == 68, "feather size \(image.width)")
            let row = image.bytesPerRow
            func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[y * row + x * 4 + 3]) }
            check(alpha(34, 34) == 255, "solid in the middle: \(alpha(34, 34))")
            check(alpha(0, 0) == 0 && alpha(0, 34) < 8, "clear at the edge: \(alpha(0, 0)) \(alpha(0, 34))")
            check(alpha(16, 34) > 60 && alpha(16, 34) < 200, "fading between: \(alpha(16, 34))")
            check(alpha(6, 6) < alpha(6, 34), "corners round: \(alpha(6, 6)) < \(alpha(6, 34))")
        } else {
            check(false, "feather image")
        }
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        check(PiPStarlight.point(along: 0, of: rect) == .zero && PiPStarlight.point(along: 1.0 / 3, of: rect) == CGPoint(x: 100, y: 0)
              && PiPStarlight.point(along: 0.5, of: rect) == CGPoint(x: 100, y: 50), "motes go round")
        check(Feature.pictureInPicture.key == "feature.pictureInPicture", "feature key")
    }

    /// The overlay and the picture, both looks, as PNGs into `folder`.
    static func render(to folder: String) {
        let size = CGSize(width: 360, height: 225)
        for theme in [NotchTheme.standard, .midnight] {
            for (name, hovering, cropped, permission) in [("rest", false, false, false), ("hover", true, false, false),
                                                          ("cropped", true, true, false), ("permission", false, false, true)] {
                let model = PiPModel()
                model.theme = theme
                model.shown = true
                model.hovering = hovering
                model.cropped = cropped
                model.needsPermission = permission
                model.app = "Editor"
                model.title = "Lecture 12 — notes"
                let view = PiPPictureView(model: model)
                view.frame = CGRect(origin: .zero, size: size)
                view.applyLook(midnight: theme == .midnight)
                view.source = CGSize(width: 1600, height: 1000)
                // As ScreenCaptureKit gave it in the bug: the window in the left of a wider frame.
                if !permission, let surface = makeSurface(width: 1000, height: 500, padded: 200) {
                    let content = PiPFraming.content(reported: CGRect(x: 0, y: 0, width: 800, height: 500), of: CGSize(width: 1512, height: 90),
                                                     inFrame: CGSize(width: 1000, height: 500))
                    view.show(surface, content: PiPFraming.layerRect(content))
                }
                view.layout()
                view.appear(midnight: false)
                let renderer = ImageRenderer(content: PiPOverlay(model: model).frame(width: size.width, height: size.height))
                renderer.scale = 2
                // The picture's layers, then what's over it.
                let scale: CGFloat = 2
                guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                context.scaleBy(x: scale, y: scale)
                view.stage.removeAllAnimations()
                view.stage.opacity = 1
                view.stage.filters = nil
                view.stage.render(in: context)
                if let over = renderer.cgImage {
                    context.draw(over, in: CGRect(origin: .zero, size: size))
                }
                if let image = context.makeImage() {
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("pip-\(theme.rawValue)-\(name).png")
                    if let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(destination, image, nil)
                        CGImageDestinationFinalize(destination)
                    }
                }
            }
        }
        print("rendered to \(folder)")
    }

    /// A made-up window: a sky-blue page with a dark bar along its top and a red block in it.
    static func makeSurface(width: Int, height: Int, padded: Int = 0) -> IOSurface? {
        guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4,
                                                   .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        surface.lock(options: [], seed: nil)
        let base = surface.baseAddress.assumingMemoryBound(to: UInt8.self), row = surface.bytesPerRow
        for y in 0..<height {
            for x in 0..<width {
                let i = y * row + x * 4
                var (r, g, b): (UInt8, UInt8, UInt8) = (150, 190, 230)
                if y < 40 { (r, g, b) = (40, 40, 48) }
                if x > 300 && x < 500 && y > 150 && y < 350 { (r, g, b) = (220, 60, 60) }
                if x >= width - padded { (r, g, b) = (0, 0, 0) }
                base[i] = b; base[i + 1] = g; base[i + 2] = r; base[i + 3] = 255
            }
        }
        surface.unlock(options: [], seed: nil)
        return surface
    }
}
