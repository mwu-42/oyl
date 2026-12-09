import ServiceManagement
import SwiftUI

struct NotchView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var timers: TimerStore
    @ObservedObject var awake: AwakeManager
    @ObservedObject var agents: AgentMonitor
    @ObservedObject var bedtime: Bedtime
    let gestures: GestureWatcher
    let stats: SystemStats

    // Atoll's timing: a bouncy pop on hover, critically damped springs to open and close, and
    // content that swaps with a blur.
    static let pop = Animation.bouncy.speed(1.2)
    static let open = Animation.spring(response: 0.31, dampingFraction: 1)
    static let close = Animation.spring(response: 0.45, dampingFraction: 1)
    /// A timer that's done pops the notch out on its own, with a bounce, so it's noticed.
    static let announce = Animation.spring(response: 0.5, dampingFraction: 0.6)
    static let swap = AnyTransition(.blurReplace).animation(.interactiveSpring(dampingFraction: 1.2))
    /// The open page, closing: opening in reverse. It blurs away at once (in the first third of
    /// the close, a tenth of a second) and, at its own size and unfaded, the shape shrinks over it.
    static let closing = AnyTransition.asymmetric(
        insertion: swap,
        removal: .modifier(active: Shutting(amount: 1, blur: 12), identity: Shutting(amount: 0, blur: 12)).animation(close))

    var body: some View {
        // In Midnight Oyl, open is the bloom, over the notch, which stays as it is closed. (With
        // the lid shut, there's no bloom either.)
        ZStack(alignment: .top) {
            notch(state.isBlooming ? state.closedMode : state.mode)
            if state.isBlooming && !state.isResting {
                MidnightNotch(state: state, nowPlaying: nowPlaying, timers: timers, awake: awake, agents: agents,
                              bedtime: bedtime, gestures: gestures, stats: stats)
                    .frame(width: state.bloomSize.width, height: state.bloomSize.height, alignment: .top)
                    // It blooms by itself as it comes, and wilts as it goes.
                    .transition(MidnightNotch.transition)
            }
        }
        .contextMenu {
            Text("\(Motto.name) · \(Motto.words)")
            Divider()
            // The app (or the site) in front, as an agent.
            if let front = state.front {
                let radar = AgentRadar.shared
                if radar.knows(front.id), radar.isOn(front) {
                    Button("stop watching \(front.name)") { radar.remove(front) }
                } else {
                    Button("watch \(front.name) as an agent") { radar.add(front) }
                }
                Divider()
            }
            // Claude's sounds, all of them, or this desktop's.
            FeatureToggle(.agentSounds, "Claude's sounds")
            if Feature.agentSounds.isOn, let here = state.here {
                Toggle("mute Claude on \(here.name)", isOn: Binding { ChimeSettings.shared.isMuted(here.space) } set: { ChimeSettings.shared.mute(here.space, $0) })
            }
            Divider()
            Button("settings…") {
                state.page = .settings
                state.isRevealing = true
            }
            if state.showsProjects {
                Button("projects…") { state.openProjects(nil) }
            }
            Toggle("Midnight Oyl", isOn: Binding { state.theme == .midnight } set: { state.theme = $0 ? .midnight : .standard })
            Toggle("Oyl's Dock", isOn: $state.showsDock)
            // toyl's to-dos, ideas, timers and lists in Oyl, or none of them.
            if TodStore.hasToyl {
                Toggle("toyl in Oyl", isOn: Binding { Feature.useToyl.isOn } set: { Features.shared.set(.useToyl, $0) })
            }
            Divider()
            Button("quit Oyl") { Quitting.quit(awake) }
            Button("turn off Oyl") { Quitting.turnOff(awake) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The pages both looks share set their type and accents by it.
        .environment(\.notchTheme, state.theme)
        // A right-click's Settings… opens the settings page on its section.
        .environment(\.openSettings, { [state] section in
            state.settingsSection = section
            state.page = .settings
        })
    }

    /// Oyl's own notch: black, flared into the menu bar at the top, rounded at the bottom.
    private func notch(_ mode: NotchMode) -> some View {
        let size = state.size(for: mode)
        let topRadius = NotchState.topRadius(mode)
        let lifted = mode == .expanded || state.isPopped

        // Content is laid out at its final size and revealed by the growing clip shape. With the
        // lid shut, there's none (so none of it animates for no one).
        return ZStack(alignment: .top) {
            switch state.isResting ? .idle : mode {
            case .expanded:
                ExpandedNotch(state: state, nowPlaying: nowPlaying, timers: timers, awake: awake, agents: agents,
                              bedtime: bedtime, gestures: gestures, stats: stats)
                    .transition(Self.closing)
            case .compact:
                CompactNotch(layout: state.compact, size: size, notchWidth: state.metrics.size.width, timers: timers)
                    .transition(Self.swap)
            case .idle:
                EmptyView()
            }
        }
        .frame(width: size.width + 2 * topRadius, height: size.height, alignment: .top)
        .background(Color.black)
        .clipShape(NotchShape(topRadius: topRadius, bottomRadius: NotchState.bottomRadius(mode)))
        // Shadow only while lifted (popped or open), cast by the plain shape behind it all: cast
        // by what's in it, it was worked out again each time anything there moved (the music's
        // bars, a timer, a field's cursor), and flickered.
        .background {
            NotchShape(topRadius: topRadius, bottomRadius: NotchState.bottomRadius(mode))
                .fill(Color.black)
                .shadow(color: .black.opacity(lifted ? 0.5 : 0), radius: lifted ? (mode == .expanded ? 14 : 6) : 0, y: lifted ? 4 : 0)
        }
        // Gone at rest, but only once it's back to the notch's size: it shrinks away, not fades.
        .modifier(Shutting(amount: mode == .idle && !state.isPopped ? 1 : 0))
        // Innermost wins when several change at once: opening/closing beats the pop.
        .animation(mode == .expanded ? (state.isAnnouncing ? Self.announce : Self.open) : Self.close, value: mode)
        .animation(Self.pop, value: state.isPopped)
        .animation(Self.open, value: size)
    }
}


/// The closed notch's going, as it shrinks back to the hardware notch's size: solid until the
/// last 3% of the way (a few points from the notch's size by then, black on black), and gone at the end.
/// With `blur`, the open page's: blurred that much by the first third of the way.
struct Shutting: ViewModifier, Animatable {
    var amount: Double
    var blur: CGFloat = 0

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content
            .blur(radius: blur * Wilting.smooth(amount / 0.33))
            .opacity(1 - Wilting.smooth((amount - 0.97) / 0.03))
    }
}

/// Flat top with flared corners that blend into the menu bar, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let top = topRadius
        let bottom = max(0, min(bottomRadius, rect.height - top, (rect.width - 2 * top) / 2))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addArc(tangent1End: CGPoint(x: rect.minX + top, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX + top + bottom, y: rect.maxY), radius: bottom)
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX - top, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom), radius: bottom)
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Closed

struct CompactNotch: View {
    let layout: CompactLayout
    let size: CGSize
    let notchWidth: CGFloat
    @ObservedObject var timers: TimerStore

    var body: some View {
        if let watch = layout.watch {
            WatchedHand(watch: watch, size: size, notchWidth: notchWidth)
        } else if let timer = layout.focus.flatMap({ focus in timers.timers.first { $0.id == focus.id } }) {
            HeldTimer(timer: timer, size: size, notchWidth: notchWidth)
        }
    }
}

/// The timer held on the closed notch: its ring and name (if it has one) on the left, its time on
/// the right, ticking each second.
struct HeldTimer: View {
    let timer: ReminderTimer
    let size: CGSize
    let notchWidth: CGFloat
    @Environment(\.notchTheme) private var theme

    /// Its name, if it was given one.
    private var name: String { timer.label.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Countdown(timer: timer) { remaining, left in
            let tint = timer.tint(fractionLeft: left, theme: theme)
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    TimerRing(fraction: left, lineWidth: theme == .midnight ? 1.25 : 2, color: tint)
                        .frame(width: 14, height: 14)
                    // An unnamed one has just its ring: no stand-in name.
                    if !name.isEmpty {
                        Text(name)
                            .notchFont(size: 11, weight: .medium)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .frame(width: CompactLayout.timerWing - 12, alignment: .leading)
                Spacer(minLength: notchWidth)
                Text(ReminderTimer.format(remaining))
                    .notchFont(size: 13, weight: .semibold, design: .rounded, digits: true)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .frame(width: CompactLayout.timerWing - 12, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(width: size.width, height: size.height)
        }
        .help("\(timer.title), held on the notch")
    }
}

/// The right Shift held, the camera on: on the closed notch, symbols only, the hand's shape it sees
/// on the left (a hand breathing while it sees none) and what that does on the right (an eye,
/// watching, till then), lit as it's done.
struct WatchedHand: View {
    let watch: GestureWatch
    let size: CGSize
    let notchWidth: CGFloat
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let midnight = theme == .midnight
        let shown = watch.acted ?? watch.seen
        let done = watch.acted != nil
        let lit: Color = done ? (midnight ? Midnight.starlight : .white) : .white.opacity(0.62)
        HStack(spacing: 0) {
            Group {
                if let shown {
                    Image(systemName: shown.shapeSymbol)
                        .foregroundStyle(.white.opacity(done ? 1 : 0.85))
                } else {
                    Image(systemName: "hand.raised")
                        .foregroundStyle(.white.opacity(0.5))
                        .symbolEffect(.pulse)
                }
            }
            .notchSymbol(size: 12, weight: .semibold)
            .id(shown?.shapeSymbol ?? "none")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .frame(width: CompactLayout.watchWing - 10, alignment: .leading)
            Spacer(minLength: notchWidth)
            Group {
                if let action = shown?.actionSymbol {
                    Image(systemName: action)
                        .foregroundStyle(lit)
                        .shadow(color: done && midnight ? Midnight.starlight.opacity(0.6) : .clear, radius: 3)
                } else {
                    Image(systemName: "eye")
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .notchSymbol(size: 11.5, weight: .semibold)
            .id(shown?.actionSymbol ?? "eye")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .frame(width: CompactLayout.watchWing - 10, alignment: .trailing)
        }
        .padding(.horizontal, 5)
        .frame(width: size.width, height: size.height)
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: watch)
        .help(shown.map { "\($0.name): \($0.action)" } ?? "the camera's watching for gestures while the right Shift key's held")
    }
}

/// The lit part of a moon `fraction` of the way to full, lit from the right: a crescent to a
/// half to full, its edge (where light meets dark) an ellipse's half.
struct WaxingMoon: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(max(fraction, 0), 1)
        let r = min(rect.width, rect.height) / 2, c = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        guard f > 0.005 else { return path }
        // The lit right half, top to bottom; then back up along the edge, bulging right (a
        // crescent) before half, left (gibbous) after.
        path.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        let edge = r * CGFloat(abs(1 - 2 * f)), side: CGFloat = f < 0.5 ? 1 : -1
        let steps = 24
        for step in 0...steps {
            let angle = Double.pi / 2 - Double.pi * Double(step) / Double(steps)
            path.addLine(to: CGPoint(x: c.x + side * edge * CGFloat(cos(angle)), y: c.y + r * CGFloat(sin(angle))))
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Open

struct ExpandedNotch: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var timers: TimerStore
    @ObservedObject var awake: AwakeManager
    @ObservedObject var agents: AgentMonitor
    @ObservedObject var bedtime: Bedtime
    let gestures: GestureWatcher
    let stats: SystemStats
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let notch = state.metrics.size
        let width = state.openWidth

        VStack(spacing: 0) {
            // In a fullscreen app the band beside the hardware notch is the menu bar's (it slides
            // down there), so the tabs' strip goes in a row below it.
            if state.inFullscreen {
                Color.clear.frame(width: width, height: notch.height)
            }
            // The strip beside the hardware notch: page tabs left; right, the next timer and the
            // awake indicator (unless their own page is showing), the hand gestures toggle, then
            // the look's switch.
            HStack(spacing: 0) {
                if !state.isAlerting {
                    PageTabs(page: $state.page, agent: agents.lead?.activity,
                             skin: agents.lead.map { Oyl.pastel($0.skin) } ?? Oyl.white, tabs: state.tabs)
                }
                Spacer(minLength: state.inFullscreen ? 16 : notch.width + 16)
                if timers.ringing == nil {
                    HStack(spacing: 6) {
                        if state.page != .timers, let next = timers.next {
                            Countdown(timer: next) { remaining, left in
                                let tint = next.tint(fractionLeft: left, theme: theme)
                                HStack(spacing: 5) {
                                    TimerRing(fraction: left, lineWidth: theme == .midnight ? 1.25 : 2, color: tint)
                                        .frame(width: 13, height: 13)
                                    Text(ReminderTimer.format(remaining))
                                        .notchFont(size: 12, weight: .semibold, design: .rounded, digits: true)
                                        .foregroundStyle(tint)
                                }
                            }
                        }
                        if state.page != .awake, awake.isActive {
                            Image(systemName: AwakePage.symbol)
                                .notchSymbol(size: 11, weight: .semibold)
                                .foregroundStyle(theme.tint(AwakePage.tint))
                        }
                        GestureToggle(gestures: gestures)
                    }
                    .transition(.opacity)
                }
                // The look's own switch, always there, last: Oyl's or Midnight Oyl's.
                ThemeSwitch(midnight: theme == .midnight, compact: true) {
                    state.theme = theme == .midnight ? .standard : .midnight
                }
                .padding(.leading, 8)
                .help(theme == .midnight ? "back to Oyl's look" : "Midnight Oyl: a celestial atlas, for looking at")
            }
            // A little tighter on the right, where an hour-long timer, the awake indicator, the
            // toggle and the look's switch all have to fit beside the notch.
            .padding(.leading, Layout.stripPadding)
            .padding(.trailing, 16)
            .frame(width: width, height: state.inFullscreen ? Layout.fullscreenStripHeight : notch.height)

            ZStack(alignment: .top) {
                // Each clicked (anywhere but its buttons): seen to, and what it's about opened.
                if let ringing = timers.ringing {
                    AlertPage(timer: ringing, timers: timers, opened: {
                        timers.dismissRinging()
                        state.openFromAlert(.timers)
                    })
                    .transition(NotchView.swap)
                } else if bedtime.reminding {
                    BedtimeAlert(bedtime: bedtime)
                        .transition(NotchView.swap)
                } else if state.showsProjects, let task = state.projects.ringing {
                    ProjectAlert(task: task, projects: state.projects, opened: {
                        state.projects.dismissRinging()
                        state.openProjects(task.id)
                    })
                    .transition(NotchView.swap)
                } else {
                    switch state.page {
                    case .music:
                        MusicPage(nowPlaying: nowPlaying, state: state, hands: gestures)
                            .settingsMenu(.notch) {
                                Toggle("lyrics", isOn: $state.showsLyrics)
                                Toggle("lyrics on the bar", isOn: Binding { state.showsLyricsClosed } set: { on in
                                    state.showsLyricsClosed = on
                                    // On the bar, they need the lyrics on to show at all.
                                    if on { state.showsLyrics = true }
                                })
                                FeatureToggle(.visualizer, "visualizer")
                                FeatureToggle(.songTitleOpensPlayer, "song name opens its player")
                                FeatureToggle(.musicOyl, "music Oyl on the bar")
                            }
                            .transition(NotchView.swap)
                    case .timers:
                        TimersPage(timers: timers, state: state)
                            .settingsMenu(.oyls) {
                                FeatureToggle(.timerOyls, "timer Oyls on the bar")
                                Toggle("countdowns over them", isOn: $state.showsCountdowns)
                            }
                            .transition(NotchView.swap)
                    case .inbox:
                        InboxPage(tod: state.tod, state: state)
                            .settingsMenu(.notch) {
                                if TodStore.hasToyl { FeatureToggle(.useToyl, "toyl in Oyl") }
                            }
                            .transition(NotchView.swap)
                    case .awake:
                        AwakePage(awake: awake, state: state)
                            .settingsMenu(.oyls) {
                                FeatureToggle(.awakeOyl, "awake Oyl on the bar")
                                FeatureToggle(.batteryOyl, "battery Oyl, when it's low")
                            }
                            .transition(NotchView.swap)
                    case .agents:
                        OylsPage(state: state, nowPlaying: nowPlaying, timers: timers, awake: awake, agents: agents,
                                 bedtime: bedtime)
                            .settingsMenu(.agents) {
                                FeatureToggle(.claudeCode, "Claude Code")
                                FeatureToggle(.claudeChats, "Claude app chats")
                                FeatureToggle(.cowork, "Cowork tasks")
                                FeatureToggle(.agentOyls, "agent Oyls on the bar")
                                Divider()
                                FeatureToggle(.agentSounds, "🔔 sound when Claude's done")
                                ForEach(MorningStart.all, id: \.account.id) { start in
                                    FeatureToggle(start.morningFeature, MorningStart.all.count > 1
                                        ? "☀ \(start.account.name)'s window started each morning"
                                        : "☀ Claude's window started each morning")
                                }
                            }
                            .transition(NotchView.swap)
                    case .activity:
                        ActivityPage(stats: stats)
                            .transition(NotchView.swap)
                    case .github:
                        GitHubPage()
                            .settingsMenu(.notch) {
                                FeatureToggle(.githubGrid, "GitHub's grid")
                                FeatureToggle(.commitTimeline, "commits")
                            }
                            .transition(NotchView.swap)
                    case .pc:
                        PCPage()
                            .settingsMenu(.notch) { FeatureToggle(.remoteUsage, "other computers") }
                            .transition(NotchView.swap)
                    case .usage:
                        UsagePage()
                            .settingsMenu(.notch) {
                                FeatureToggle(.claudeLimit, "Claude's 5 hours here")
                                FeatureToggle(.claudeLimitBar, "5 hours on the bar")
                            }
                            .transition(NotchView.swap)
                    case .mirror:
                        MirrorPage(gestures: gestures)
                            .transition(NotchView.swap)
                    case .settings:
                        SettingsPage(state: state)
                            .transition(NotchView.swap)
                    }
                }
            }
            .frame(width: width, height: state.contentHeight, alignment: .top)
        }
        .frame(width: width, height: state.headerHeight + state.contentHeight, alignment: .top)
    }
}

struct PageTabs: View {
    @Binding var page: NotchPage
    /// What the lead agent is doing, if any is running; its tab acts it out.
    let agent: AgentActivity?
    let skin: Color
    /// Those turned on, Oyl's first and the settings last.
    let tabs: [NotchPage]
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let midnight = theme == .midnight
        return HStack(spacing: 2) {
            // Oyl's own tab, first, wide enough to see what he's up to; in Midnight Oyl, his moyl,
            // turning as the lead agent works.
            tab(.agents, width: Layout.oylsTabWidth) {
                Oyl(activity: agent ?? .idle, hat: agent != nil, skin: skin)
                    .frame(width: 36, height: 19)
                    .opacity(agent == nil && page != .agents ? 0.6 : 1)
            }
            if tabs.contains(.music) { tab(.music, symbol: "music.note") }
            if tabs.contains(.timers) { tab(.timers, symbol: "timer") }
            if tabs.contains(.inbox) { tab(.inbox, symbol: "tray.and.arrow.down") }
            if tabs.contains(.awake) { tab(.awake, symbol: AwakePage.symbol) }
            // The stats, together in an outline of their own: Claude, GitHub, the MacBook, the PC.
            let stats = Self.stats.filter(tabs.contains)
            if !stats.isEmpty {
                HStack(spacing: 2) {
                    ForEach(stats, id: \.self) { page in tab(page, symbol: Self.symbol(of: page)) }
                }
                .padding(Self.groupPadding / 2)
                .overlay(Capsule().strokeBorder(midnight ? Midnight.silver.opacity(0.35) : Color.white.opacity(0.28), lineWidth: 0.75))
                .help("stats")
            }
            if tabs.contains(.mirror) { tab(.mirror, symbol: "camera.fill") }
            tab(.settings, symbol: "gearshape")
        }
        .padding(2)
        // Midnight Oyl's is engraved: an outline, not a fill.
        .background(Capsule().fill(.white.opacity(midnight ? 0 : 0.08)))
        .overlay(Capsule().strokeBorder(Midnight.silver.opacity(midnight ? 0.22 : 0), lineWidth: 0.5))
    }

    /// The stats' pages, in their group's order.
    static let stats: [NotchPage] = [.usage, .github, .activity, .pc]
    /// What the outline round them adds, either side.
    static let groupPadding: CGFloat = 4

    static func symbol(of page: NotchPage) -> String {
        switch page {
        case .usage: return "sparkle"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .activity: return "laptopcomputer"
        case .pc: return "pc"
        default: return "circle"
        }
    }

    /// All alike, unselected; staying awake has its own indicator at the other end of the strip.
    private func tab(_ target: NotchPage, symbol: String) -> some View {
        tab(target) {
            Image(systemName: symbol)
                .notchSymbol(size: 11, weight: .semibold)
                .foregroundStyle(page == target ? (theme == .midnight ? Midnight.white : Color.black)
                                 : Color.white.opacity(theme == .midnight ? 0.55 : 0.6))
        }
    }

    private func tab<Icon: View>(_ target: NotchPage, width: CGFloat = Layout.tabWidth,
                                  @ViewBuilder icon: () -> Icon) -> some View {
        Button {
            withAnimation(NotchView.open) { page = target }
        } label: {
            icon()
                .frame(width: width, height: 20)
                // White Oyl would vanish on the usual white highlight. Midnight Oyl's is an
                // outline round a faint fill, so the icon stays white.
                .background(Capsule().fill(selection(target)))
                .overlay(Capsule().strokeBorder(Midnight.silver.opacity(theme == .midnight && page == target ? 0.7 : 0),
                                                lineWidth: 0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .modifier(TabMenu(target: target))
    }

    private func selection(_ target: NotchPage) -> Color {
        guard page == target else { return .clear }
        if theme == .midnight { return Midnight.silver.opacity(0.14) }
        return .white.opacity(target == .agents ? 0.25 : 0.9)
    }
}

/// A tab's right-click: its page hidden (its tab with it; Settings brings it back).
private struct TabMenu: ViewModifier {
    let target: NotchPage

    func body(content: Content) -> some View {
        if let feature = PageMenu.feature(of: target) {
            content.settingsMenu(.notch) {
                Button("hide the \(PageMenu.name(of: target)) page") { Features.shared.set(feature, false) }
            }
        } else {
            content
        }
    }
}

// MARK: - Pieces

/// Top right of the open notch: turns hand gestures on and off. It pulses while the camera
/// watches, and shows each gesture as it's acted on (a pinch for as long as it's held).
struct GestureToggle: View {
    @ObservedObject var gestures: GestureWatcher

    var body: some View {
        Button { gestures.isEnabled.toggle() } label: {
            ZStack {
                if !gestures.isEnabled {
                    Image(systemName: "hand.raised.slash")
                        .foregroundStyle(.white.opacity(0.35))
                } else if let scrub = gestures.scrubOffset {
                    Image(systemName: scrub < 0 ? "gobackward" : "goforward")
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if gestures.isTurning {
                    Image(systemName: HandGesture.pinch.symbol)
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if let sighting = gestures.sighting {
                    Image(systemName: sighting.gesture.symbol)
                        .foregroundStyle(.white)
                        .id(sighting.id)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if gestures.isWatching {
                    Image(systemName: "hand.raised")
                        .foregroundStyle(.white.opacity(0.55))
                        .symbolEffect(.pulse)
                        .transition(.opacity)
                } else {
                    // On, but the camera's resting (after an OK, or without permission).
                    Image(systemName: "hand.raised")
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .notchFont(size: 12, weight: .semibold)
            .frame(width: 16, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(gestures.isEnabled ? "turn off hand gestures" : "turn on hand gestures")
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: gestures.sighting)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: gestures.isTurning)
        .animation(.easeInOut(duration: 0.2), value: gestures.isWatching)
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { geometry in
                    Image(systemName: "music.note")
                        .notchSymbol(size: geometry.size.width * 0.42, weight: .medium)
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .animation(.easeInOut(duration: 0.3), value: image.map(ObjectIdentifier.init))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Stands in for `@State`: the Command Line Tools SDK ships SwiftUI's `@State` macro without
/// its compiler plugin, so `@State` doesn't build outside Xcode.
/// Quitting Oyl, for now or for good.
@MainActor
enum Quitting {
    /// Quits, ending any keep-awake (it opens again at login).
    static func quit(_ awake: AwakeManager) {
        awake.stop()
        NSApp.terminate(nil)
    }

    /// Off altogether: quits, and leaves Login Items till it's opened again by hand (which puts it
    /// back).
    static func turnOff(_ awake: AwakeManager) {
        try? SMAppService.mainApp.unregister()
        quit(awake)
    }
}

final class LocalState<Value>: ObservableObject {
    @Published var value: Value

    init(_ value: Value) {
        self.value = value
    }
}
