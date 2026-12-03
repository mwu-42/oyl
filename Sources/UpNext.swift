import AppKit
import Combine
import SwiftUI

/// What Spotify plays next, at a moment's notice: hold the pointer at the screen's right edge,
/// just above where screenshots are held (see `ScreenshotHold`), and a panel comes out from the
/// edge there with the song playing now at the top and the next two in Spotify's queue under it,
/// each smaller than the last, their covers at the edge and their names right-aligned against
/// them (see `SpotifyQueue`). Away again once the pointer's left it. Only while Spotify's the
/// player, with a song, and connected; up next, in the settings, off to begin with. In Oyl's look
/// a piece of the notch in black, flush with the edge, rounded on its inner side; in Midnight
/// Oyl's a patch of night with no edge, the covers glowing faintly.
@MainActor
final class UpNext {
    static let shared = UpNext()

    var theme = NotchTheme.standard {
        didSet { model.theme = theme }
    }

    private let model = UpNextModel()
    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var calling: DispatchWorkItem?
    private var leaving: DispatchWorkItem?
    private weak var nowPlaying: NowPlaying?
    private var following: AnyCancellable?

    nonisolated static let width: CGFloat = 300
    nonisolated static let height: CGFloat = 184
    /// Over the held screenshot's place: its tallest, and its margin, and a little more.
    nonisolated static let overHeld: CGFloat = 14 + 164 + 10
    /// How long the pointer stays at the edge first, so passing it doesn't bring it out.
    static let dwell: TimeInterval = 0.35

    func start(nowPlaying: NowPlaying) {
        self.nowPlaying = nowPlaying
        SpotifyQueue.shared.start()
        for monitor in [
            NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in MainActor.assumeIsolated { self?.moved() } },
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                MainActor.assumeIsolated { self?.moved() }
                return event
            },
        ] {
            if let monitor { monitors.append(monitor) }
        }
        // A new song: the queue read a moment on (Spotify's a beat behind a skip), ready to come out.
        following = nowPlaying.$track.map { $0?.id }.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let self, self.isWanted else { return }
                SpotifyQueue.shared.refresh(force: true)
            }
        }
    }

    private var isWanted: Bool {
        Feature.upNext.isOn && SpotifyQueue.shared.status == .connected && nowPlaying?.player == .spotify && nowPlaying?.track != nil
    }

    /// Where it comes out on `screen`: flush with its right edge, over the held screenshot's place.
    nonisolated static func frame(screen: NSRect, visible: NSRect) -> NSRect {
        NSRect(x: screen.maxX - width, y: visible.minY + overHeld, width: width, height: height)
    }

    /// Whether the pointer at `point` is calling it out: at the screen's very right edge, beside it.
    nonisolated static func calls(_ point: NSPoint, screen: NSRect, frame: NSRect) -> Bool {
        point.x >= screen.maxX - 3 && point.y >= frame.minY && point.y <= frame.maxY
    }

    private func moved() {
        let point = NSEvent.mouseLocation
        if model.shown, let panel {
            if panel.frame.insetBy(dx: -24, dy: -24).contains(point) {
                leaving?.cancel()
                leaving = nil
            } else if leaving == nil {
                let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
                leaving = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
            return
        }
        guard isWanted, NSEvent.pressedMouseButtons == 0,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }),
              Self.calls(point, screen: screen.frame, frame: Self.frame(screen: screen.frame, visible: screen.visibleFrame)) else {
            calling?.cancel()
            calling = nil
            return
        }
        guard calling == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.calling = nil
                let now = NSEvent.mouseLocation
                guard self.isWanted, Self.calls(now, screen: screen.frame, frame: Self.frame(screen: screen.frame, visible: screen.visibleFrame))
                else { return }
                self.show(on: screen)
            }
        }
        calling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dwell, execute: work)
    }

    private func show(on screen: NSScreen) {
        SpotifyQueue.shared.refresh()
        let panel = self.panel ?? makePanel()
        panel.setFrame(Self.frame(screen: screen.frame, visible: screen.visibleFrame), display: false)
        model.shown = false
        panel.orderFrontRegardless()
        EverySpace.rejoin(panel, on: screen)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(Self.ease(self.theme)) { self.model.shown = true }
        }
    }

    private func hide() {
        leaving = nil
        withAnimation(Self.ease(theme)) { model.shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.model.shown else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        model.theme = theme
        let host = NSHostingView(rootView: UpNextView(model: model, queue: .shared))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        return panel
    }

    static func ease(_ theme: NotchTheme) -> Animation {
        theme == .midnight ? .timingCurve(0.45, 0, 0.25, 1, duration: 0.4) : .easeOut(duration: 0.2)
    }
}

@MainActor
final class UpNextModel: ObservableObject {
    @Published var shown = false
    @Published var theme = NotchTheme.standard
}

/// The panel: the song now, then the next two, each smaller, covers at the edge.
struct UpNextView: View {
    @ObservedObject var model: UpNextModel
    @ObservedObject var queue: SpotifyQueue
    /// In place of what's read (for a picture of it).
    var given: [(item: SpotifyQueue.Item, cover: NSImage?)]?

    /// Each row's cover, title and who it's by, from the song now down.
    static let sizes: [(cover: CGFloat, title: CGFloat, by: CGFloat, bright: Double)] = [(54, 13.5, 11, 1), (40, 12, 10, 0.8), (30, 11, 9.5, 0.62)]

    private var rows: [(item: SpotifyQueue.Item, cover: NSImage?)] {
        given ?? ([queue.current].compactMap { $0 } + queue.next).map { ($0, $0.cover.flatMap { queue.covers[$0] }) }
    }

    var body: some View {
        let midnight = model.theme == .midnight
        VStack(alignment: .trailing, spacing: 10) {
            if rows.isEmpty {
                Text("nothing queued")
                    .notchFont(size: 11, weight: .medium)
                    .foregroundStyle(.white.opacity(0.5))
            }
            ForEach(Array(rows.prefix(3).enumerated()), id: \.element.item.id) { index, row in
                line(row.item, cover: row.cover, size: Self.sizes[index], first: index == 0, midnight: midnight)
            }
        }
        .padding(.vertical, 14)
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .background(alignment: .trailing) { ground(midnight: midnight) }
        .offset(x: model.shown ? 0 : (midnight ? 24 : UpNext.width))
        .opacity(model.shown ? 1 : 0)
        .blur(radius: midnight && !model.shown ? 6 : 0)
        .environment(\.notchTheme, model.theme)
        .animation(.easeOut(duration: 0.25), value: queue.current)
        .animation(.easeOut(duration: 0.25), value: queue.next)
    }

    private func line(_ item: SpotifyQueue.Item, cover: NSImage?, size: (cover: CGFloat, title: CGFloat, by: CGFloat, bright: Double),
                      first: Bool, midnight: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.title)
                    .notchFont(size: size.title, weight: first ? .semibold : .medium)
                    .foregroundStyle((midnight ? Midnight.white : .white).opacity(size.bright))
                if !item.by.isEmpty {
                    Text(item.by)
                        .notchFont(size: size.by)
                        .foregroundStyle(.white.opacity(0.5 * size.bright))
                }
            }
            .lineLimit(1)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: UpNext.width - 60 - size.cover, alignment: .trailing)
            Group {
                if let cover {
                    Image(nsImage: cover).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                } else {
                    // A local file, or one without art.
                    ZStack {
                        Color.white.opacity(0.1)
                        Image(systemName: "music.note").notchSymbol(size: size.cover * 0.36, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
            }
            .frame(width: size.cover, height: size.cover)
            .clipShape(RoundedRectangle(cornerRadius: midnight ? size.cover * 0.12 : 4, style: .continuous))
            .opacity(size.bright == 1 ? 1 : 0.4 + 0.6 * size.bright)
            .shadow(color: midnight ? Midnight.moonlight.opacity(first ? 0.35 : 0.2) : .black.opacity(0.35), radius: midnight ? 6 : 3)
        }
    }

    @ViewBuilder private func ground(midnight: Bool) -> some View {
        if midnight {
            EllipticalGradient(colors: [Midnight.ink.opacity(0.92), Midnight.ink.opacity(0.6), Midnight.ink.opacity(0)], center: .trailing,
                               startRadiusFraction: 0.1, endRadiusFraction: 0.75)
        } else {
            UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, style: .continuous)
                .fill(.black)
                .shadow(color: .black.opacity(0.4), radius: 8)
        }
    }
}

/// Connecting Spotify, from the settings: what to do once on Spotify's dashboard, and its client ID.
@MainActor
enum SpotifyConnect {
    static func ask() {
        let queue = SpotifyQueue.shared
        if queue.status == .connected {
            queue.disconnect()
            return
        }
        var typed = queue.clientID ?? ""
        // Up again after the dashboard's opened or the address copied, what's typed kept.
        while true {
            let alert = NSAlert()
            alert.messageText = "connect Spotify"
            alert.informativeText = """
            so Oyl can read what's up next in Spotify's queue (Spotify asks this of any app that reads it):

            1. on Spotify's developer dashboard, create an app (any name), with the Web API ticked and this redirect URI (copy it below):
            \(SpotifyQueue.redirect)
            2. paste the app's client ID here, and connect.
            3. sign in to Spotify in the browser, and allow it.

            Spotify needs the app's owner (you) to have Premium.
            """
            let field = PastingField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.placeholderString = "client ID"
            field.stringValue = typed
            alert.accessoryView = field
            alert.addButton(withTitle: "connect")
            alert.addButton(withTitle: "copy redirect URI")
            alert.addButton(withTitle: "open the dashboard")
            alert.addButton(withTitle: "cancel")
            NSApp.activate()
            alert.window.initialFirstResponder = field
            let answer = alert.runModal()
            typed = field.stringValue
            switch answer {
            case .alertFirstButtonReturn:
                queue.connect(clientID: typed)
                return
            case .alertSecondButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(SpotifyQueue.redirect, forType: .string)
            case .alertThirdButtonReturn:
                if let url = URL(string: "https://developer.spotify.com/dashboard") { NSWorkspace.shared.open(url) }
            default:
                return
            }
        }
    }

    /// A field cut, copied and pasted into from the keyboard: Oyl has no Edit menu to answer
    /// ⌘X, ⌘C and ⌘V (see `EditKeys`).
    private final class PastingField: NSTextField {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            EditKeys.perform(event) || super.performKeyEquivalent(with: event)
        }
    }

    /// What its row says of it.
    static func said(_ status: SpotifyQueue.Status) -> String {
        switch status {
        case .connected: return "connected: what's up next in Spotify's queue is read with your sign-in. Click to disconnect"
        case .connecting: return "waiting for Spotify's sign-in in the browser"
        case .notConnected: return "for up next: Spotify's queue needs your sign-in, through a Spotify developer app of your own (Spotify asks the app's owner have Premium). Click for how"
        case .failed(let why): return why + ". Click to try again"
        }
    }
}
