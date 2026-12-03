import AppKit
import SwiftUI

/// Up next: signing in to Spotify by PKCE, reading its queue, where the panel comes out, and
/// pictures of it in both looks. (No network, no Keychain, no browser: only the pieces.)
@MainActor
enum UpNextTest {
    static func run(render folder: String?) {
        let check = Harness.check
        // RFC 7636, appendix B.
        check(SpotifyQueue.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
              "PKCE's S256, as the RFC's example has it")
        let verifier = SpotifyQueue.randomString(64)
        check(verifier.count == 64 && verifier.allSatisfy { $0.isLetter || $0.isNumber || "-._~".contains($0) }, "a verifier of unreserved characters")
        let url = SpotifyQueue.authorizeURL(clientID: "abc", challenge: "xyz", state: "s1")
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        check(url?.host == "accounts.spotify.com" && query["response_type"] == "code" && query["code_challenge_method"] == "S256"
              && query["redirect_uri"] == "http://127.0.0.1:47690/spotify" && query["state"] == "s1" && query["scope"]?.contains("user-read-playback-state") == true,
              "the sign-in's address: \(url?.absoluteString ?? "none")")
        check(SpotifyQueue.formEncoded(["b": "x y", "a": "1/2"]) == "a=1%2F2&b=x%20y", "a form, sorted and escaped")

        // The sign-in kept: a file only you can read (in a scratch folder here, not Oyl's own).
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-spotify-\(getpid())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let kept = scratch.appendingPathComponent("nott/spotify-token")
        SpotifyToken.write("a-refresh-token", to: kept)
        let mode = (try? FileManager.default.attributesOfItem(atPath: kept.path)[.posixPermissions] as? NSNumber)?.intValue
        check(SpotifyToken.read(from: kept) == "a-refresh-token" && mode == 0o600, "kept, and only you can read it (\(String(mode ?? 0, radix: 8)))")
        SpotifyToken.write("a-shorter-one", to: kept)
        check(SpotifyToken.read(from: kept) == "a-shorter-one", "a new one in place of the last, nothing of it left over")
        SpotifyToken.write(nil, to: kept)
        check(SpotifyToken.read(from: kept) == nil, "taken away, gone")

        // The queue's answer.
        func track(_ name: String, _ artists: [String], images: [[String: Any]]) -> [String: Any] {
            ["type": "track", "uri": "spotify:track:\(name)", "name": name, "artists": artists.map { ["name": $0] }, "album": ["images": images]]
        }
        let images: [[String: Any]] = [["url": "https://i/640", "width": 640], ["url": "https://i/300", "width": 300], ["url": "https://i/64", "width": 64]]
        let answer: [String: Any] = [
            "currently_playing": track("now", ["A", "B"], images: images),
            "queue": [track("next", ["C"], images: []),
                      ["type": "episode", "uri": "spotify:episode:e", "name": "an episode", "show": ["name": "a show"], "images": [["url": "https://i/e", "width": 300]]],
                      track("third", ["D"], images: images)],
        ]
        let parsed = SpotifyQueue.parse(try! JSONSerialization.data(withJSONObject: answer))
        check(parsed?.current?.title == "now" && parsed?.current?.by == "A, B" && parsed?.current?.cover?.absoluteString == "https://i/300",
              "the song now, all its artists, the smallest cover big enough")
        check(parsed?.next.map(\.title) == ["next", "an episode", "third"] && parsed?.next[0].cover == nil && parsed?.next[1].by == "a show",
              "the queue after it: one without art, an episode by its show")
        let nothing = SpotifyQueue.parse(try! JSONSerialization.data(withJSONObject: ["currently_playing": NSNull(), "queue": []]))
        check(nothing != nil && nothing?.current == nil && nothing?.next.isEmpty == true, "nothing playing: nothing")

        // Where it comes out, and what calls it.
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982), visible = NSRect(x: 0, y: 0, width: 1512, height: 949)
        let frame = UpNext.frame(screen: screen, visible: visible)
        check(frame.maxX == screen.maxX && frame.minY >= visible.minY + 14 + 164, "flush with the right edge, over the held screenshot's place")
        check(UpNext.calls(NSPoint(x: 1511, y: frame.midY), screen: screen, frame: frame), "the pointer at the edge beside it calls it")
        check(!UpNext.calls(NSPoint(x: 1400, y: frame.midY), screen: screen, frame: frame) && !UpNext.calls(NSPoint(x: 1511, y: 40), screen: screen, frame: frame),
              "not off the edge, or down by the held screenshot")

        let panel = UpNext.panelFrame(screen: screen, visible: visible)
        check(panel.maxX == screen.maxX && panel.minY == visible.minY && abs(panel.maxY - screen.midY) < 1 && panel.contains(frame),
              "drawn from the screen's foot to about halfway up, the list in it")
        let curve = SideSpectrum.points([Float](repeating: 1, count: 48), center: 300, height: 500, edge: 360)
        let middle = curve.min { abs($0.y - 300) < abs($1.y - 300) }, ends = curve.filter { $0.y < 15 || $0.y > 485 }
        check(curve.count == 95 && (middle.map { 360 - $0.x } ?? 0) > SideSpectrum.depth * 0.95 && ends.allSatisfy { 360 - $0.x < 8 },
              "the spectrum's curve out furthest by the list, quieted to nothing up and down, top to foot")
        let quieter = SideSpectrum.points([Float](repeating: 1, count: 48), center: 300, height: 500, edge: 360, scale: 0.5)
        let quietMiddle = quieter.min { abs($0.y - 300) < abs($1.y - 300) }
        check(abs((360 - (quietMiddle?.x ?? 0)) - SideSpectrum.depth * 0.5) < 3, "at half the volume, the spectrum half as tall")
        check(UpNext.calls(NSPoint(x: 1511, y: frame.maxY + 20), screen: screen, frame: frame) && !UpNext.calls(NSPoint(x: 1511, y: frame.maxY + 40), screen: screen, frame: frame),
              "called a little over the list too, not far over it")

        guard let folder else { return }
        func cover(_ color: NSColor) -> NSImage {
            NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in color.setFill(); rect.fill(); return true }
        }
        let given: [(item: SpotifyQueue.Item, cover: NSImage?)] = [
            (SpotifyQueue.Item(uri: "1", title: "Bad Habit", by: "Steve Lacy", cover: nil), cover(.systemOrange)),
            (SpotifyQueue.Item(uri: "2", title: "Pink + White", by: "Frank Ocean", cover: nil), cover(.systemPink)),
            (SpotifyQueue.Item(uri: "3", title: "a very long song title that goes on and on", by: "Someone", cover: nil), nil),
        ]
        let heard: [Float] = (0..<48).map { index in Float(max(0.15, 0.95 - Double(index) * 0.018 + 0.12 * sin(Double(index) * 1.7))) }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let model = UpNextModel()
            model.theme = look
            model.size = CGSize(width: UpNext.reach, height: 520)
            model.list = CGRect(x: UpNext.reach - UpNext.width, y: 250, width: UpNext.width, height: UpNext.height)
            model.shown = true
            model.volume = 0.6
            model.accent = .systemOrange
            model.arrow = UpNextModel.Arrow(up: true, y: 200, at: Date())
            let view = UpNextView(model: model, queue: .shared, given: given, heard: heard)
                .padding(.leading, 40)
                .background(look == .midnight ? Color(white: 0.2) : Color(white: 0.45))
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "\(name): no picture"); continue }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("upnext-\(name).png"))
            check(true, "\(name) drawn")
        }
    }
}
