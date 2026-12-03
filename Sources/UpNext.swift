import AppKit
import Combine
import SwiftUI

/// What Spotify plays next, at a moment's notice: hold the pointer at the screen's right edge,
/// just above where screenshots are held (see `ScreenshotHold`), and it comes out from the edge
/// there: the song playing now at the top and the next two in Spotify's queue under it, each
/// smaller than the last, their covers at the edge and their names right-aligned against them (a
/// long title scrolling), with the music's spectrum running down the edge beside it, strongest by
/// it and tapering off up and down, to about halfway up the screen (see `SpotifyQueue`). Away
/// again once the pointer's left it. Only while Spotify's the player, with a song, and connected;
/// up next, in the settings, off to begin with. In Oyl's look it wells out of the edge as a drop
/// of dark liquid, no box, the words on it; in Midnight Oyl's the night blooms out of the edge as
/// the band does from the notch and the Dock's sky from the foot of the screen.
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
    /// The list's place while it's out (to stay out while the pointer's on it), and the panel's.
    private var shownList: NSRect?
    private var shownPanel: NSRect?
    private weak var nowPlaying: NowPlaying?
    private var following: AnyCancellable?
    private var playing: AnyCancellable?
    private var knowing: AnyCancellable?
    private var coloring: AnyCancellable?

    /// The list: its rows, at the edge.
    nonisolated static let width: CGFloat = 300
    nonisolated static let height: CGFloat = 184
    /// The strip along the edge that's pressed and dragged up or down for Spotify's volume.
    nonisolated static let strip: CGFloat = 90
    /// Over the held screenshot's place: its tallest, and its margin, and a little more.
    nonisolated static let overHeld: CGFloat = 14 + 164 + 10
    /// How far out from the edge it draws: the list, and room past it for the liquid or the sky.
    nonisolated static let reach: CGFloat = 360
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
        // Clicked: the song now played or paused, a later one skipped to (as many nexts, so the
        // queue after it stays as it is).
        model.play = { [weak nowPlaying] in nowPlaying?.togglePlayPause() }
        model.skip = { [weak nowPlaying] steps in
            for step in 0..<steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 * Double(step)) { nowPlaying?.next() }
            }
        }
        playing = nowPlaying.$isPlaying.removeDuplicates().sink { [weak self] isPlaying in self?.model.playing = isPlaying }
        coloring = nowPlaying.$accent.combineLatest(nowPlaying.$palette).sink { [weak self] accent, palette in
            self?.model.accent = accent
            self?.model.palette = palette
        }
        model.skipBack = { [weak nowPlaying] in nowPlaying?.previous() }
        model.loudness = { [weak self] volume in self?.turn(to: volume) }
        knowing = nowPlaying.$track.combineLatest(nowPlaying.$artwork).sink { [weak self, weak nowPlaying] track, artwork in
            guard let self else { return }
            self.model.now = track.map { UpNextModel.Now(id: $0.id, title: $0.title, by: nowPlaying?.artist(of: $0) ?? $0.artist, cover: artwork) }
        }
        // A new song: the queue read a moment on (Spotify's a beat behind a skip), ready to come out.
        following = nowPlaying.$track.map { $0?.id }.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                // (Not with the lid shut, or Oyl off: it's read as it comes out anyway.)
                guard let self, self.isWanted, self.nowPlaying?.resting == false else { return }
                SpotifyQueue.shared.refresh(force: true)
            }
        }
    }

    /// Out whenever Spotify's the player with a song: what's after it needs Spotify connected,
    /// but the song now, its volume, the spectrum and the swipes don't.
    /// Spotify's volume set, as it's dragged: at most every 0.08 s (each's an Apple Event to
    /// Spotify), the last value always sent.
    private var turned: Date = .distantPast
    private var turning: Double?

    private func turn(to volume: Double) {
        turning = volume
        let wait = 0.08 - Date().timeIntervalSince(turned)
        guard wait > 0 else {
            sendTurn()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.sendTurn() }
    }

    private func sendTurn() {
        guard let volume = turning else { return }
        turning = nil
        turned = Date()
        nowPlaying?.setSpotifyVolume(Int((volume * 100).rounded()))
    }

    private var isWanted: Bool {
        Feature.upNext.isOn && nowPlaying?.player == .spotify && nowPlaying?.track != nil
    }

    /// Where the list comes out on `screen`: flush with its right edge, over the held screenshot's place.
    nonisolated static func frame(screen: NSRect, visible: NSRect) -> NSRect {
        NSRect(x: screen.maxX - width, y: visible.minY + overHeld, width: width, height: height)
    }

    /// The panel it's all drawn in: out from the edge, from the screen's foot to about halfway up
    /// (where the spectrum runs out), the list in it.
    nonisolated static func panelFrame(screen: NSRect, visible: NSRect) -> NSRect {
        let list = frame(screen: screen, visible: visible)
        let top = max(screen.midY, list.maxY + 60)
        return NSRect(x: screen.maxX - reach, y: visible.minY, width: reach, height: top - visible.minY)
    }

    /// Whether the pointer at `point` is calling it out: at the screen's very right edge, beside it
    /// (and a little over and under it).
    nonisolated static func calls(_ point: NSPoint, screen: NSRect, frame: NSRect) -> Bool {
        point.x >= screen.maxX - 3 && point.y >= frame.minY - callSlack && point.y <= frame.maxY + callSlack
    }

    nonisolated static let callSlack: CGFloat = 30

    private func moved() {
        let point = NSEvent.mouseLocation
        if model.shown, let shownList {
            // The list, and the strip along the edge (dragged for the volume), take clicks while the
            // pointer's on them; elsewhere they go through. Out while either's pointed at, or dragged.
            let strip = shownPanel.map { NSRect(x: $0.maxX - Self.strip, y: $0.minY, width: Self.strip, height: $0.height) } ?? .zero
            let over = shownList.contains(point) || strip.contains(point)
            if let panel, panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
            if shownList.insetBy(dx: -24, dy: -24).contains(point) || strip.contains(point) || NSEvent.pressedMouseButtons != 0 {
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
        // Read again if it's stale, or behind the song that's playing.
        SpotifyQueue.shared.refresh(force: SpotifyQueue.shared.current?.uri != nowPlaying?.track?.id)
        let panel = self.panel ?? makePanel()
        let frame = Self.panelFrame(screen: screen.frame, visible: screen.visibleFrame)
        let list = Self.frame(screen: screen.frame, visible: screen.visibleFrame)
        panel.setFrame(frame, display: false)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            model.size = frame.size
            // In the panel's points, from its top left.
            model.list = CGRect(x: frame.width - list.width, y: frame.maxY - list.maxY, width: list.width, height: list.height)
            model.shown = false
        }
        shownList = list
        shownPanel = frame
        // Spotify's own volume, for the edge's drag (and the spectrum's height).
        Task { [weak self] in
            guard let volume = await self?.nowPlaying?.spotifyVolume() else { return }
            self?.model.volume = Double(volume) / 100
        }
        panel.orderFrontRegardless()
        EverySpace.rejoin(panel, on: screen)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            withAnimation(Self.opening(self.theme)) { self.model.shown = true }
        }
    }

    private func hide() {
        leaving = nil
        shownList = nil
        shownPanel = nil
        panel?.ignoresMouseEvents = true
        withAnimation(Self.closing(theme)) { model.shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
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
        let host = FirstClickHostingView(rootView: UpNextView(model: model, queue: .shared, spectrum: nowPlaying?.spectrum))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        return panel
    }

    /// Oyl's: a springy well, as liquid comes; Midnight's: the Dock's bloom.
    static func opening(_ theme: NotchTheme) -> Animation {
        theme == .midnight ? Midnight.dockBloom : .spring(response: 0.55, dampingFraction: 0.66)
    }

    static func closing(_ theme: NotchTheme) -> Animation {
        theme == .midnight ? Midnight.fold : .spring(response: 0.4, dampingFraction: 0.92)
    }
}

@MainActor
final class UpNextModel: ObservableObject {
    @Published var shown = false
    @Published var theme = NotchTheme.standard
    /// The panel's size, and the list's place in it (from its top left).
    @Published var size = CGSize(width: UpNext.reach, height: 500)
    @Published var list = CGRect(x: UpNext.reach - UpNext.width, y: 220, width: UpNext.width, height: UpNext.height)
    @Published var playing = true
    /// The song playing now as Oyl knows it (Spotify's scripting): shown at the top whatever the
    /// queue says, in case it's not been read yet, or is behind a skip.
    @Published var now: Now?
    struct Now: Equatable {
        let id: String
        let title: String
        let by: String
        let cover: NSImage?
    }
    /// The cover's colors, as the notch's spectrum is drawn in.
    @Published var accent: NSColor = .white
    @Published var palette: [NSColor] = []
    /// Spotify's own volume, 0 to 1, once it's read.
    @Published var volume: Double?
    var play: () -> Void = {}
    var skip: (Int) -> Void = { _ in }
    var skipBack: () -> Void = {}
    var loudness: (Double) -> Void = { _ in }
    /// Turned up or down just now, where along the edge: shown with an arrow there a moment.
    @Published var arrow: Arrow?
    struct Arrow: Equatable {
        let up: Bool
        let y: CGFloat
        let at: Date
    }
    /// When a drag for the volume last ended: a row's click that ends it isn't one.
    var dragged = Date.distantPast
}


/// What's drawn: the liquid (or the night), the spectrum down the edge, and the list on them.
struct UpNextView: View {
    @ObservedObject var model: UpNextModel
    @ObservedObject var queue: SpotifyQueue
    var spectrum: AudioSpectrum?
    /// In place of what's read (for a picture of it).
    var given: [(item: SpotifyQueue.Item, cover: NSImage?)]?
    /// In place of what's heard (for a picture of it).
    var heard: [Float]?
    @StateObject private var swiping = LocalState(SideSwipe())
    /// The volume a drag for it began at, while one's going.
    @StateObject private var turningFrom = LocalState<Double?>(nil)

    /// Each row's cover, title and who it's by, from the song now down.
    static let sizes: [(cover: CGFloat, title: CGFloat, by: CGFloat, bright: Double)] = [(54, 13.5, 11, 1), (40, 12, 10, 0.8), (30, 11, 9.5, 0.62)]

    /// The song now, then the next two: the queue's, if it's up with the song that's playing;
    /// if not (not read yet, or behind a skip), the song now as Oyl knows it, alone, till it is.
    private var rows: [(item: SpotifyQueue.Item, cover: NSImage?)] {
        if let given { return given }
        let read = ([queue.current].compactMap { $0 } + queue.next).map { ($0, $0.cover.flatMap { queue.covers[$0] }) }
        guard let now = model.now else { return read }
        guard queue.current?.uri == now.id else {
            return [(SpotifyQueue.Item(uri: now.id, title: now.title, by: now.by, cover: nil), now.cover)]
        }
        return read.enumerated().map { index, row in index == 0 && row.1 == nil ? (row.0, now.cover) : row }
    }

    var body: some View {
        let midnight = model.theme == .midnight
        let list = model.list
        ZStack(alignment: .topLeading) {
            if midnight {
                MidnightSideBloom(shown: model.shown, list: list, size: model.size)
            } else {
                LiquidWell(shown: model.shown, list: list, size: model.size)
            }
            SideSpectrum(spectrum: spectrum, heard: heard, shown: model.shown, center: list.midY, size: model.size, midnight: midnight,
                         accent: model.theme.tint(model.accent), loudness: model.volume ?? 1)
            // The edge, to press and drag up or down: Spotify's volume.
            Color.clear
                .contentShape(Rectangle())
                .frame(width: UpNext.strip, height: model.size.height)
                .offset(x: model.size.width - UpNext.strip)
                .help("drag up or down for Spotify's volume")
            rowsView(midnight: midnight)
                .frame(width: list.width, height: list.height)
                .offset(x: list.minX, y: list.minY)
                .opacity(model.shown ? 1 : 0)
                .offset(x: model.shown ? 0 : 30)
                .blur(radius: model.shown ? 0 : (midnight ? 8 : 3))
                .animation(model.shown ? .easeOut(duration: midnight ? 0.5 : 0.3).delay(midnight ? 0.25 : 0.12) : .easeIn(duration: 0.15), value: model.shown)
            if let arrow = model.arrow {
                // Turned up or down: an arrow by the spectrum's reach, where it's dragged.
                Image(systemName: arrow.up ? "arrow.up" : "arrow.down")
                    .notchSymbol(size: 11, weight: .bold)
                    .foregroundStyle(midnight ? Midnight.starlight : .white)
                    .shadow(color: midnight ? Midnight.moonlight.opacity(0.7) : .black.opacity(0.7), radius: midnight ? 5 : 3)
                    .position(x: model.size.width - 26 - SideSpectrum.depth * CGFloat(model.volume ?? 1), y: min(max(arrow.y, 12), model.size.height - 12))
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged(dragged).onEnded { _ in
            if turningFrom.value != nil { model.dragged = Date() }
            turningFrom.value = nil
        })
        .animation(.easeOut(duration: 0.2), value: model.arrow)
        .environment(\.notchTheme, model.theme)
    }

    /// Pressed and dragged up (louder) or down (quieter), from the volume it began at.
    private func dragged(_ drag: DragGesture.Value) {
        guard given == nil else { return }
        if turningFrom.value == nil {
            // Up or down, not across.
            guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
            turningFrom.value = model.volume ?? 0.5
        }
        turn(to: (turningFrom.value ?? 0.5) - Double(drag.translation.height) / 260, at: drag.location.y)
    }

    /// Spotify's volume to `volume`, said with an arrow (up or down) at `y` for a moment.
    private func turn(to volume: Double, at y: CGFloat) {
        let volume = min(max(volume, 0), 1), was = model.volume ?? volume
        guard abs(volume - was) > 0.003 else { return }
        model.volume = volume
        model.loudness(volume)
        let arrow = UpNextModel.Arrow(up: volume > was, y: y, at: Date())
        model.arrow = arrow
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if model.arrow == arrow { model.arrow = nil }
        }
    }

    private func rowsView(midnight: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 10) {
            if rows.isEmpty {
                Text("nothing queued")
                    .notchFont(size: 11, weight: .medium)
                    .foregroundStyle(.white.opacity(0.6))
            }
            ForEach(Array(rows.prefix(3).enumerated()), id: \.element.item.id) { index, row in
                // The song now: played or paused; a later one: skipped to.
                Button {
                    guard Date().timeIntervalSince(model.dragged) > 0.3 else { return }
                    index == 0 ? model.play() : model.skip(index)
                } label: {
                    line(row.item, cover: row.cover, size: Self.sizes[index], first: index == 0, midnight: midnight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .help(index == 0 ? (model.playing ? "click to pause" : "click to play") : "click to skip to it")
            }
            if given == nil, queue.status != .connected {
                // What's next needs Spotify connected: a click to.
                Button(action: SpotifyConnect.ask) {
                    Text(queue.status == .connecting ? "waiting for Spotify's sign-in…" : "connect Spotify for what's next")
                        .notchFont(size: 10.5, weight: .medium)
                        .foregroundStyle(.white.opacity(0.6))
                        .shadow(color: .black.opacity(midnight ? 0 : 0.8), radius: 3)
                }
                .buttonStyle(PressableStyle())
                .help(SpotifyConnect.said(queue.status))
            }
        }
        .offset(x: swiping.value.nudge)
        .padding(.vertical, 14)
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        // Two fingers across: the next song, or the one before, as the notch's cover does.
        .background { if given == nil { ScrollReader { swiped($0) } } }
        .animation(.easeOut(duration: 0.25), value: queue.current)
        .animation(.easeOut(duration: 0.25), value: queue.next)
    }

    /// Across the rows with two fingers: the next song (left) or the one before (right), once a
    /// swipe's gone far enough, the rows nudged along with it.
    private func swiped(_ input: ScrollInput) {
        guard !input.isMomentum else { return }
        var swipe = swiping.value
        if input.began || !swipe.active { swipe = SideSwipe(active: true) }
        swipe.travel.width += input.fingerDelta.width
        swipe.travel.height += input.fingerDelta.height
        if swipe.across == nil, hypot(swipe.travel.width, swipe.travel.height) >= 6 {
            swipe.across = abs(swipe.travel.width) > abs(swipe.travel.height)
        }
        if swipe.across == false {
            // Up or down: Spotify's volume, as the notch's cover turns the Mac's.
            turn(to: (model.volume ?? 0.5) - Double(input.fingerDelta.height) / 300, at: model.list.midY)
        }
        if swipe.across == true {
            swipe.nudge = 18 * tanh(swipe.travel.width / 70)
            if !swipe.skipped, abs(swipe.travel.width) > 60 {
                swipe.skipped = true
                if swipe.travel.width < 0 { model.skip(1) } else { model.skipBack() }
            }
        }
        if input.ended || !input.phased {
            swipe = SideSwipe()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { swiping.value = swipe }
        } else {
            swiping.value = swipe
        }
    }

    private func line(_ item: SpotifyQueue.Item, cover: NSImage?, size: (cover: CGFloat, title: CGFloat, by: CGFloat, bright: Double),
                      first: Bool, midnight: Bool) -> some View {
        let room = UpNext.width - 18 - 14 - 10 - size.cover
        // The words kept readable over whatever's behind: a soft shadow under them.
        let shade: Color = midnight ? Midnight.ink.opacity(0.9) : .black.opacity(0.85)
        return HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Marquee(text: item.title, size: size.title, weight: first ? .semibold : .medium,
                        color: (midnight ? Midnight.white : .white).opacity(size.bright), width: room, running: model.shown)
                if !item.by.isEmpty {
                    Text(item.by)
                        .notchFont(size: size.by)
                        .foregroundStyle(.white.opacity(0.62 * size.bright))
                        .lineLimit(1)
                        .frame(maxWidth: room, alignment: .trailing)
                }
            }
            .shadow(color: shade, radius: 3)
            .shadow(color: shade.opacity(0.6), radius: 8)
            Group {
                if let cover {
                    Image(nsImage: cover).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                } else {
                    // A local file, or one without art.
                    ZStack {
                        Color(white: 0.16)
                        Image(systemName: "music.note").notchSymbol(size: size.cover * 0.36, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
            .frame(width: size.cover, height: size.cover)
            // Dimmed further down, but solid, so the spectrum behind it doesn't show through.
            .overlay(Color.black.opacity(0.6 * (1 - size.bright)))
            // Paused, the song now says so on its cover.
            .overlay {
                if first && !model.playing {
                    ZStack {
                        Color.black.opacity(0.35)
                        Image(systemName: "pause.fill").notchSymbol(size: size.cover * 0.32, weight: .bold)
                            .foregroundStyle((midnight ? Midnight.white : .white).opacity(0.9))
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: model.playing)
            .clipShape(RoundedRectangle(cornerRadius: midnight ? size.cover * 0.12 : 5, style: .continuous))
            .shadow(color: midnight ? Midnight.moonlight.opacity(first ? 0.35 : 0.2) : .black.opacity(0.45), radius: midnight ? 6 : 4)
        }
    }
}

/// Oyl's look: a drop of dark liquid welling out of the screen's edge by the list, rounder than
/// an ellipse, its sides running back into the edge as a meniscus does, swelling past where it
/// rests and settling (on the spring it's shown with), its edge stirring slowly while it's out.
/// Dark enough to read on, and blurred soft, so it's never a box.
private struct LiquidWell: View {
    let shown: Bool
    let list: CGRect
    let size: CGSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !shown)) { context in
            LiquidShape(amount: shown ? 1 : 0, stir: context.date.timeIntervalSinceReferenceDate, center: list.midY,
                        span: list.height / 2 + 30, reach: list.width + 24, edge: size.width)
                .fill(Color.black.opacity(0.62))
                .blur(radius: 12)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// The drop's outline: `amount` 0 (in the edge) to 1 (out), past 1 as the spring overshoots.
struct LiquidShape: Shape {
    var amount: Double
    let stir: Double
    let center: CGFloat
    let span: CGFloat
    let reach: CGFloat
    let edge: CGFloat

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard amount > 0.002 else { return Path() }
        // Out first, then drawn along the edge, as a drop spreads.
        let out = reach * CGFloat(amount)
        let along = span * CGFloat(pow(max(amount, 0), 0.6))
        var path = Path()
        let steps = 64
        let limit = 1.45
        for index in 0...steps {
            let u = -limit + 2 * limit * Double(index) / Double(steps)
            // Full in the middle, its sides running back into the edge.
            let bulge = exp(-pow(abs(u), 3) * 1.3)
            let stirring = 1 + 0.045 * sin(u * 3.7 + stir * 1.1) + 0.025 * sin(u * 8.3 - stir * 1.9)
            let point = CGPoint(x: edge - out * CGFloat(bulge * stirring), y: center + CGFloat(u) * along)
            if index == 0 { path.move(to: CGPoint(x: edge + 20, y: point.y)) }
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: edge + 20, y: center + CGFloat(limit) * along))
        path.closeSubpath()
        return path
    }
}

/// Midnight Oyl's: the night blooming out of the edge by the list, as the band does from the
/// notch and the Dock's sky from the foot of the screen (the same sky, turned on its side), the
/// list's place in it kept quiet.
private struct MidnightSideBloom: View {
    let shown: Bool
    let list: CGRect
    let size: CGSize

    var body: some View {
        let reach = list.width + 20
        let along = size.height
        // In the sky's own points, turned: across it is down the edge, down it is out from the edge.
        let page = CGRect(x: list.minY, y: 0, width: list.height, height: list.width)
        MidnightBackdrop(bloom: shown ? 1 : 0, active: shown, notch: CGSize(width: 0, height: 10), reach: reach,
                         overflow: (side: 0, below: size.width - reach), page: page, flipped: false, charts: false,
                         bloomFrom: list.midY)
            .frame(width: along, height: reach)
            .rotationEffect(.degrees(90))
            .frame(width: reach, height: along)
            .offset(x: size.width - reach)
            .animation(shown ? Midnight.dockBloom : Midnight.fold, value: shown)
            .allowsHitTesting(false)
    }
}

/// A swipe across the list, as it goes: how far, which way, whether it's skipped yet.
struct SideSwipe {
    var active = false
    var travel = CGSize.zero
    var across: Bool?
    var skipped = false
    var nudge: CGFloat = 0
}

/// The music's spectrum down the screen's edge, drawn as the notch's is: a smooth curve out from
/// the edge filled in the cover's colors (sweeping toward a neighbouring hue, darkening toward the
/// edge as the notch's does toward its baseline), a bright line along it and a fainter one where it
/// last reached; in Midnight Oyl's, a fine line over a faint fill, the held line dotted. Mirrored
/// about the list (the lows by it, the highs off toward the ends both ways), quieted toward the
/// ends to nothing at the screen's foot and about halfway up. Live: redrawn with every frame the
/// spectrum sends while it's out.
struct SideSpectrum: View {
    let spectrum: AudioSpectrum?
    let heard: [Float]?
    let shown: Bool
    let center: CGFloat
    let size: CGSize
    let midnight: Bool
    var accent: NSColor = .white
    /// Spotify's volume, 0 to 1: the spectrum's as tall as it's loud (louder, taller).
    var loudness: Double = 1
    @StateObject private var side = SideLevels()

    /// How far out from the edge the loudest goes.
    nonisolated static let depth: CGFloat = 64

    var body: some View {
        Canvas { canvas, size in
            let levels = heard ?? side.levels
            let held = heard.map { $0.map { min($0 + 0.08, 1) } } ?? side.held
            guard !levels.isEmpty else { return }
            let reach = max(CGFloat(loudness), 0.06)
            let curve = Self.points(levels, center: center, height: size.height, edge: size.width, scale: reach)
            let fillPath = Self.path(curve, closedAt: size.width)
            let (color, neighbour) = Self.colors(accent)
            if midnight {
                canvas.fill(fillPath, with: .linearGradient(Gradient(colors: [Color(nsColor: color).opacity(0.03), Color(nsColor: neighbour).opacity(0.18)]),
                                                           startPoint: CGPoint(x: size.width, y: 0), endPoint: CGPoint(x: size.width - Self.depth, y: 0)))
            } else {
                canvas.fill(fillPath, with: .linearGradient(Gradient(colors: [Color(nsColor: neighbour), Color(nsColor: color), Color(nsColor: neighbour)]),
                                                           startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
                // Darker toward the edge, so it glows from its line in.
                canvas.fill(fillPath, with: .linearGradient(Gradient(colors: [.black.opacity(0.8), .black.opacity(0)]),
                                                           startPoint: CGPoint(x: size.width, y: 0), endPoint: CGPoint(x: size.width - Self.depth, y: 0)))
            }
            let trail = Self.path(Self.points(held, center: center, height: size.height, edge: size.width, scale: reach), closedAt: nil)
            canvas.stroke(trail, with: .color(midnight ? Midnight.silver.opacity(0.35) : .white.opacity(0.3)),
                          style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: midnight ? [0.1, 2.6] : []))
            canvas.stroke(Self.path(curve, closedAt: nil), with: .color(midnight ? Midnight.white.opacity(0.9) : .white.opacity(0.9)),
                          style: StrokeStyle(lineWidth: midnight ? 1 : 1.25, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size.width, height: size.height)
        .opacity(shown ? 1 : 0)
        .animation(shown ? .easeOut(duration: 0.5).delay(0.15) : .easeIn(duration: 0.2), value: shown)
        .allowsHitTesting(false)
        .onAppear { side.follow(spectrum, on: shown) }
        .onChange(of: shown) { _, shown in side.follow(spectrum, on: shown) }
    }

    /// The art's color and the neighbouring hue its fill sweeps toward, as the notch's does.
    static func colors(_ color: NSColor) -> (NSColor, NSColor) {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        (color.usingColorSpace(.sRGB) ?? color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let neighbour = NSColor(hue: (hue + 0.92).truncatingRemainder(dividingBy: 1), saturation: min(saturation + 0.1, 1), brightness: brightness, alpha: 1)
        return (color, neighbour)
    }

    /// The curve's points, from the top down: each band out from the edge by its level, quieted
    /// toward the ends; the lows by `center`, the highs toward the top and the foot.
    nonisolated static func points(_ levels: [Float], center: CGFloat, height: CGFloat, edge: CGFloat, scale: CGFloat = 1) -> [CGPoint] {
        guard levels.count > 1, height > 0 else { return [] }
        let count = levels.count
        func point(_ index: Int, up: Bool) -> CGPoint {
            let away = CGFloat(index) / CGFloat(count - 1)
            let quiet = pow(1 - away, 1.4)
            let y = up ? center - away * center : center + away * (height - center)
            return CGPoint(x: edge - 1.5 - CGFloat(min(max(levels[index], 0), 1)) * depth * scale * quiet, y: y)
        }
        return (0..<count).reversed().map { point($0, up: true) } + (1..<count).map { point($0, up: false) }
    }

    /// A smooth (Catmull-Rom) curve through `points`, as the notch's; closed back along the edge at
    /// `closedAt`, for the fill.
    static func path(_ points: [CGPoint], closedAt edge: CGFloat?) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        if let edge { path.move(to: CGPoint(x: edge, y: points[0].y)); path.addLine(to: points[0]) } else { path.move(to: points[0]) }
        for index in 0..<points.count - 1 {
            let p0 = points[max(index - 1, 0)], p1 = points[index]
            let p2 = points[index + 1], p3 = points[min(index + 2, points.count - 1)]
            path.addCurve(to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        if let edge, let last = points.last {
            path.addLine(to: CGPoint(x: edge, y: last.y))
            path.closeSubpath()
        }
        return path
    }
}

/// The spectrum's frames (and where it last reached, the held line), eased, while the side's
/// out: published with each, so it's redrawn.
@MainActor
final class SideLevels: ObservableObject {
    @Published private(set) var levels: [Float] = []
    @Published private(set) var held: [Float] = []
    private var watching: AnyCancellable?
    private let eased = EasedLevels()
    private let easedHeld = EasedLevels()

    func follow(_ spectrum: AudioSpectrum?, on: Bool) {
        guard on, let spectrum else {
            watching = nil
            return
        }
        guard watching == nil else { return }
        watching = spectrum.frames.receive(on: RunLoop.main).sink { [weak self] frame in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.levels = self.eased.step(toward: frame.curve)
                self.held = self.easedHeld.step(toward: frame.hold)
            }
        }
    }
}

/// The spectrum eased from frame to frame, so the bars glide rather than step.
final class EasedLevels {
    private var levels: [Float] = []

    func step(toward target: [Float]) -> [Float] {
        if levels.count != target.count { levels = target }
        // Quick up, a little slower down, as the notch's curve moves.
        for index in levels.indices {
            let rising = target[index] > levels[index]
            levels[index] += (target[index] - levels[index]) * (rising ? 0.65 : 0.3)
        }
        return levels
    }
}

/// A line of text that scrolls if it's too long for `width`, a pause at its start each time round,
/// faded at its ends; one that fits sits right-aligned and still.
struct Marquee: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let color: Color
    let width: CGFloat
    var running = true
    @StateObject private var measured = LocalState<CGFloat>(0)

    private static let gap: CGFloat = 40
    private static let speed: CGFloat = 26
    private static let pause: Double = 1.6

    var body: some View {
        let label = Text(text).notchFont(size: size, weight: weight).foregroundStyle(color).lineLimit(1).fixedSize()
        let long = measured.value > width + 0.5
        Group {
            if long {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { context in
                    let cycle = Double((measured.value + Self.gap) / Self.speed)
                    let time = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle + Self.pause)
                    let moved = time < Self.pause ? 0 : CGFloat(time - Self.pause) * Self.speed
                    HStack(spacing: Self.gap) { label; label }
                        .offset(x: -moved)
                        .frame(width: width, alignment: .leading)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                                     .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                             startPoint: .leading, endPoint: .trailing))
                }
            } else {
                label.frame(width: width, alignment: .trailing)
            }
        }
        .background(alignment: .trailing) {
            label.hidden()
                .background(GeometryReader { geometry in
                    Color.clear
                        .onAppear { measured.value = geometry.size.width }
                        .onChange(of: geometry.size.width) { _, width in measured.value = width }
                })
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
