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

/// The PC on the tailnet: Tailscale's status read, its stats, the Taildrop and RustDesk commands,
/// and the Computer page's part for it in both looks. Nothing's sent, nothing's opened.
@MainActor
enum PCLinkTest {
    static func run(render folder: String?) {
        let check = Harness.check
        // (Made-up addresses, in Tailscale's ranges.)
        let status = #"{"Self":{"OS":"macOS"},"Peer":{"a":{"OS":"iOS","Online":true,"TailscaleIPs":["100.64.0.9"]},"b":{"OS":"windows","Online":false,"LastSeen":"2026-11-29T20:10:00Z","TailscaleIPs":["100.64.0.7","fd7a:115c:a1e0::7"]}}}"#
        let peer = TailnetPC.peer(fromStatus: Data(status.utf8))
        check(peer?.address == "100.64.0.7" && peer?.online == false && peer?.lastSeen != nil, "the Windows device, its IPv4 address, away")
        let online = #"{"Peer":{"b":{"OS":"windows","Online":true,"LastSeen":"0001-01-01T00:00:00Z","TailscaleIPs":["100.64.0.7"]}}}"#
        check(TailnetPC.peer(fromStatus: Data(online.utf8)).map { $0.online && $0.lastSeen == nil } == true, "online: no last seen")
        check(TailnetPC.peer(fromStatus: Data(#"{"Peer":{"a":{"OS":"iOS"}}}"#.utf8)) == nil && TailnetPC.peer(fromStatus: Data("x".utf8)) == nil,
              "no Windows device, or not a status: none")
        let seen = ISO8601DateFormatter().date(from: "2026-11-29T20:10:00Z")!
        check(TailnetPC.said(peer, now: seen.addingTimeInterval(3 * 3600)) == "away, last seen 3 h ago"
              && TailnetPC.said(TailnetPC.Peer(online: true, lastSeen: nil, address: "x"), now: seen) == "online"
              && TailnetPC.said(nil, now: seen) == "not on your tailnet", "said")
        check(TailnetPC.taildropArguments(name: "Shot 1.png", address: "100.64.0.7") == ["file", "cp", "--name=Shot 1.png", "-", "100.64.0.7:"],
              "Taildrop: the file on its input, named as it is")
        check(TailnetPC.rustdesk("100.64.0.7")?.absoluteString == "rustdesk://connection/new/100.64.0.7", "RustDesk's link to it")

        let body = #"{"device":"PC","cpu":23,"memUsed":17179869184,"memTotal":34359738368,"battery":180,"gpu":{"name":"NVIDIA GeForce RTX 4070","util":41,"memUsedMB":3072,"memTotalMB":12282,"temp":58}}"#
        let decoded = RemoteUsage.decodeStats(Data(body.utf8))
        check(decoded?.0 == "PC" && decoded?.1.cpu == 23 && decoded?.1.gpu?.util == 41 && decoded?.1.battery == nil,
              "its stats read, one past reason left out")
        check(RemoteUsage.decodeStats(Data(#"{"cpu":3}"#.utf8)) == nil && RemoteUsage.decodeStats(Data(#"{"device":"PC","memUsed":9,"memTotal":4}"#.utf8))?.1.memUsed == nil,
              "no name: nothing; more memory used than there is: left out")
        if let stats = decoded?.1 {
            check(RemoteUsage.rows(stats) == 3 && PCSection.height(rows: 3) == 96, "rows for what it has")
            check(PCSection.gpuSaid(stats.gpu!).hasPrefix("41% · ") && PCSection.gpuSaid(stats.gpu!).hasSuffix("3.0 / 12 GB"), "the card said")
        }
        check(PCSection.ago(4) == "just now" && PCSection.ago(40) == "40 s ago" && PCSection.ago(300) == "5 min ago", "how long since")

        guard let folder, let stats = decoded?.1 else { return }
        let latest = RemoteUsage.Latest(stats: stats, at: seen, cpu: (0..<30).map { 0.15 + 0.12 * sin(Double($0) / 2.5) })
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let view = VStack(alignment: .leading, spacing: 14) {
                PCSection(given: (latest, TailnetPC.Peer(online: true, lastSeen: nil, address: "x"), seen.addingTimeInterval(4)))
                PCSection(given: (latest, TailnetPC.Peer(online: false, lastSeen: seen, address: "x"), seen.addingTimeInterval(600)))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .frame(width: Layout.expandedWidth, alignment: .topLeading)
            .background(look == .midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: view.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "pc \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("pc-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "pc-\(name) drawn")
        }
    }
}

/// Each account's morning start: the second two and a half hours after the first, round the clock.
/// Nothing's sent; each is made on a scratch store, never started.
@MainActor
enum MorningStaggerTest {
    static func run() {
        let check = Harness.check
        check(MorningStart.offset(7 * 60, by: MorningStart.stagger) == 9 * 60 + 30, "7:00 and 2½ hours: 9:30")
        check(MorningStart.offset(22 * 60 + 30, by: 150) == 60 && MorningStart.offset(0, by: -150) == 21 * 60 + 30,
              "round midnight, either way")
        check(MorningStart.offset(23 * 60 + 50, by: 0) == 23 * 60 + 45 && MorningStart.offset(7 * 60 + 7, by: 150) == 9 * 60 + 30,
              "on a quarter hour, before 23:45")
        let suite = "local.scratch.oyl-morning-stagger"
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        defer { scratch.removePersistentDomain(forName: suite) }
        let first = MorningStart(account: .default, prefix: "t", morning: .morningClaude, chain: .claudeChain, defaults: scratch)
        let other = ClaudeAccount(name: "personal", folder: URL(fileURLWithPath: "/tmp/none"))
        let second = MorningStart(account: other, prefix: "t.personal", morning: .morningClaudePersonal, chain: .claudeChainPersonal,
                                  after: first.minutes, defaults: scratch)
        check(first.minutes == 7 * 60 && second.minutes == 9 * 60 + 30, "the second begins 2½ hours after the first")
        check(first.morningFeature != second.morningFeature && first.chainFeature != second.chainFeature, "each its own switches")
        scratch.set(11 * 60, forKey: "t.personal.minutes")
        let kept = MorningStart(account: other, prefix: "t.personal", morning: .morningClaudePersonal, chain: .claudeChainPersonal,
                                after: first.minutes, defaults: scratch)
        check(kept.minutes == 11 * 60, "its own time kept, once it has one")
        check(Feature.offToBegin.contains(.morningClaudePersonal) && Feature.offToBegin.contains(.claudeChainPersonal), "off to begin with")
    }
}

/// The notch's row of tabs, the stats grouped in an outline, in both looks.
@MainActor
enum TabsTest {
    static func run(render folder: String?) {
        let check = Harness.check
        check(PageTabs.stats == [.usage, .github, .activity, .pc], "the stats: Claude, GitHub, the MacBook, the PC")
        check(Layout.githubPageHeight > 22 && Layout.pcPageHeight >= 22 + 16, "GitHub's and the PC's pages have room")
        guard let folder else { return }
        let all: [NotchPage] = [.agents, .music, .timers, .inbox, .awake, .usage, .github, .activity, .pc, .mirror, .settings]
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let view = VStack(spacing: 10) {
                PageTabs(page: .constant(.github), agent: nil, skin: .white, tabs: all)
                PageTabs(page: .constant(.music), agent: nil, skin: .white, tabs: all)
            }
            .padding(12)
            .background(look == .midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            let starts = MorningRow()
                .padding(.horizontal, 24).padding(.vertical, 8)
                .frame(width: Layout.expandedWidth, alignment: .leading)
                .background(look == .midnight ? Midnight.ink : Color.black)
                .environment(\.notchTheme, look)
            if let image = ImageRenderer(content: starts).cgImage {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("starts-\(name).png"))
            }
            let renderer = ImageRenderer(content: view.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "tabs \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("tabs-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "tabs-\(name) drawn")
        }
    }
}
