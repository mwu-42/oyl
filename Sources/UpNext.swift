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
    /// The list's place while it's out (to stay out while the pointer's on it).
    private var shownList: NSRect?
    private weak var nowPlaying: NowPlaying?
    private var following: AnyCancellable?
    private var playing: AnyCancellable?
    private var knowing: AnyCancellable?

    /// The list: its rows, at the edge.
    nonisolated static let width: CGFloat = 300
    nonisolated static let height: CGFloat = 184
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
        knowing = nowPlaying.$track.combineLatest(nowPlaying.$artwork).sink { [weak self, weak nowPlaying] track, artwork in
            guard let self else { return }
            self.model.now = track.map { UpNextModel.Now(id: $0.id, title: $0.title, by: nowPlaying?.artist(of: $0) ?? $0.artist, cover: artwork) }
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

    /// Whether the pointer at `point` is calling it out: at the screen's very right edge, beside it.
    nonisolated static func calls(_ point: NSPoint, screen: NSRect, frame: NSRect) -> Bool {
        point.x >= screen.maxX - 3 && point.y >= frame.minY && point.y <= frame.maxY
    }

    private func moved() {
        let point = NSEvent.mouseLocation
        if model.shown, let shownList {
            // The list takes clicks while the pointer's on it; elsewhere they go through.
            let over = shownList.contains(point)
            if let panel, panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
            if shownList.insetBy(dx: -24, dy: -24).contains(point) {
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
    var play: () -> Void = {}
    var skip: (Int) -> Void = { _ in }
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
            SideSpectrum(spectrum: spectrum, heard: heard, shown: model.shown, center: list.midY, size: model.size, midnight: midnight)
            rowsView(midnight: midnight)
                .frame(width: list.width, height: list.height)
                .offset(x: list.minX, y: list.minY)
                .opacity(model.shown ? 1 : 0)
                .offset(x: model.shown ? 0 : 30)
                .blur(radius: model.shown ? 0 : (midnight ? 8 : 3))
                .animation(model.shown ? .easeOut(duration: midnight ? 0.5 : 0.3).delay(midnight ? 0.25 : 0.12) : .easeIn(duration: 0.15), value: model.shown)
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .environment(\.notchTheme, model.theme)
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
                Button { index == 0 ? model.play() : model.skip(index) } label: {
                    line(row.item, cover: row.cover, size: Self.sizes[index], first: index == 0, midnight: midnight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .help(index == 0 ? (model.playing ? "click to pause" : "click to play") : "click to skip to it")
            }
        }
        .padding(.vertical, 14)
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .animation(.easeOut(duration: 0.25), value: queue.current)
        .animation(.easeOut(duration: 0.25), value: queue.next)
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

/// The music's spectrum down the screen's edge, as live as the notch's: redrawn with every frame
/// the spectrum sends while it's out, a bar out from the edge every few points, the lows by the
/// list and the highs off toward the ends both ways, and quieted toward the ends (to nothing at
/// the foot of the screen and about halfway up), so it's strongest by the list.
struct SideSpectrum: View {
    let spectrum: AudioSpectrum?
    let heard: [Float]?
    let shown: Bool
    let center: CGFloat
    let size: CGSize
    let midnight: Bool
    @StateObject private var side = SideLevels()

    var body: some View {
        Canvas { canvas, size in
            let levels = heard ?? side.levels
            guard !levels.isEmpty else { return }
            for bar in Self.bars(levels: levels, center: center, height: size.height) {
                let length = 2 + bar.level * 84 * bar.taper
                let rect = CGRect(x: size.width - 3 - length, y: bar.y - 1.25, width: length, height: 2.5)
                if midnight {
                    canvas.fill(Path(roundedRect: rect.insetBy(dx: 0, dy: 0.6), cornerRadius: 0.6),
                                with: .color(Midnight.silver.opacity(0.25 + 0.6 * bar.taper)))
                    let star = CGRect(x: rect.minX - 1.6, y: bar.y - 1.6, width: 3.2, height: 3.2)
                    canvas.fill(Path(ellipseIn: star), with: .color(Midnight.starlight.opacity(0.4 + 0.6 * bar.taper * bar.level)))
                } else {
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1.25), with: .color(.white.opacity(0.2 + 0.65 * bar.taper)))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .opacity(shown ? 1 : 0)
        .animation(shown ? .easeOut(duration: 0.5).delay(0.15) : .easeIn(duration: 0.2), value: shown)
        .allowsHitTesting(false)
        .onAppear { side.follow(spectrum, on: shown) }
        .onChange(of: shown) { _, shown in side.follow(spectrum, on: shown) }
    }

    /// Where each bar is, its level and how far it's quieted (1 by the list, 0 at the ends).
    nonisolated static func bars(levels: [Float], center: CGFloat, height: CGFloat, every: CGFloat = 6)
        -> [(y: CGFloat, level: CGFloat, taper: CGFloat)] {
        guard !levels.isEmpty, height > 0 else { return [] }
        // The lower four-fifths of the spectrum (the very top's seldom more than a whisper).
        let used = max(Int(Double(levels.count) * 0.8), 1)
        return stride(from: every / 2, to: height, by: every).compactMap { y in
            let away = y < center ? (center - y) / max(center, 1) : (y - center) / max(height - center, 1)
            let taper = pow(max(1 - away, 0), 1.4)
            guard taper > 0.01 else { return nil }
            let level = CGFloat(levels[min(Int(away * CGFloat(used)), used - 1)])
            return (y, min(max(level, 0), 1), taper)
        }
    }
}

/// The spectrum's frames, eased, while the side's out: published with each, so it's redrawn.
@MainActor
final class SideLevels: ObservableObject {
    @Published private(set) var levels: [Float] = []
    private var watching: AnyCancellable?
    private let eased = EasedLevels()

    func follow(_ spectrum: AudioSpectrum?, on: Bool) {
        guard on, let spectrum else {
            watching = nil
            return
        }
        guard watching == nil else { return }
        watching = spectrum.frames.receive(on: RunLoop.main).sink { [weak self] frame in
            MainActor.assumeIsolated { self?.levels = self?.eased.step(toward: frame.curve) ?? [] }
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
