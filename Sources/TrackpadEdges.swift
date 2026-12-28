import AppKit
import ApplicationServices
import os

// The trackpad's right edge as a slider for the keyboard's light: a tap (or click) on the edge, then
// a second touch there within a double-click's time that slides up or down, each step a sixteenth
// (as the brightness keys step) and a tick of the trackpad under the finger; a bump at either end.
// Read off the trackpad's fingers (see `Trackpads`), as Brink reads its edges; while it slides the
// pointer's held where it was. Off, it doesn't read anything. The first step turns off macOS's
// "adjust keyboard brightness in low light": while it's on, the light sensor overrides any level set
// (in a lit room, it holds the light at 0), as keep-awake found (see `Awake.darkenKeyboard`).

/// One finger's tap on the right edge, then a second touch there sliding up or down: steps of it.
/// Fed each of the trackpad's frames (how many fingers, where one is), as `SwipeRecognizer` is.
struct EdgeSlide {
    enum Event: Equatable {
        /// The second touch has begun to slide.
        case began
        /// So many steps up (or, below 0, down).
        case step(Int)
    }

    /// The edge: from here across to the right (0 to 1).
    static let zone = 0.9
    /// A tap's: down no longer than this, and moved no further.
    static let tapTime = 0.3
    static let tapMove = 0.03
    /// Up or down this far (of the trackpad's height) before the second touch is a slide.
    static let startMove = 0.02
    /// Up or down this far for each step: the sixteen of them in about three-quarters of its height.
    static let step = 0.045

    /// How long after the tap's done the second touch can come (the double-click time).
    let gap: Double

    init(gap: Double = 0.5) { self.gap = gap }

    private enum Phase {
        case idle
        /// A finger down on the edge: a tap, if it's up soon enough without going far.
        case first(x: Double, y: Double, at: Double)
        /// Tapped: waiting for the second.
        case tapped(at: Double)
        /// The second down on the edge: a slide, once it moves up or down.
        case second(x: Double, y: Double)
        /// Sliding: where the last step was. Over the moment the finger's up.
        case sliding(last: Double)
        /// Not one of these: till every finger's off.
        case spent
    }

    private var phase = Phase.idle

    var isSliding: Bool {
        if case .sliding = phase { return true }
        return false
    }

    /// A frame: how many fingers are touching, where (with one) it is (0 to 1, from the lower left),
    /// and when, in seconds. What's come of it.
    mutating func frame(touching: Int, x: Double, y: Double, at time: Double) -> [Event] {
        switch phase {
        case .idle:
            return begin(touching: touching, x: x, y: y, at: time)
        case .first(let x0, let y0, let at):
            if touching == 0 {
                phase = time - at <= Self.tapTime ? .tapped(at: time) : .idle
            } else if touching > 1 || time - at > Self.tapTime || max(abs(x - x0), abs(y - y0)) > Self.tapMove {
                phase = .spent
            }
        case .tapped(let at):
            guard touching > 0 else {
                if time - at > gap { phase = .idle }
                return []
            }
            guard time - at <= gap else { return begin(touching: touching, x: x, y: y, at: time) }
            phase = touching == 1 && x >= Self.zone ? .second(x: x, y: y) : .spent
        case .second(let x0, let y0):
            if touching == 0 {
                phase = .idle
            } else if touching > 1 {
                phase = .spent
            } else if abs(y - y0) >= Self.startMove {
                guard abs(y - y0) > abs(x - x0) else {
                    phase = .spent
                    return []
                }
                phase = .sliding(last: y0)
                return [.began] + steps(from: y0, to: y)
            } else if abs(x - x0) >= Self.startMove {
                phase = .spent
            }
        case .sliding(let last):
            if touching == 0 {
                phase = .idle
            } else if touching > 1 {
                phase = .spent
            } else {
                return steps(from: last, to: y)
            }
        case .spent:
            if touching == 0 { phase = .idle }
        }
        return []
    }

    private mutating func begin(touching: Int, x: Double, y: Double, at time: Double) -> [Event] {
        switch touching {
        case 0: phase = .idle
        case 1: phase = x >= Self.zone ? .first(x: x, y: y, at: time) : .spent
        default: phase = .spent
        }
        return []
    }

    /// The whole steps from `last` to `y`, and where the last of them is now.
    private mutating func steps(from last: Double, to y: Double) -> [Event] {
        let count = Int(((y - last) / Self.step).rounded(.towardZero))
        phase = .sliding(last: last + Double(count) * Self.step)
        return count == 0 ? [] : [.step(count)]
    }
}

/// The pointer held still while the edge slides: an event tap that warps it back where it was as each
/// move comes, and doesn't pass the move on. On only while it's held (from its own thread, so a busy
/// main thread never lets it slip): let go the frame the finger's up (and, should that frame never
/// come, a moment after the last of the slide's); needs Oyl allowed in Accessibility (without it the
/// light still changes, and the pointer just moves too).
final class EdgeHold: @unchecked Sendable {
    static let shared = EdgeHold()

    /// How long it's held past the last frame of the slide, should the frame it's up in never come
    /// (they come every 10 ms or so while a finger's down).
    static let lingers = 0.1

    private let lock = NSLock()
    private var tap: CFMachPort?
    private var point: CGPoint?
    private var until = 0.0

    private static let log = Logger(subsystem: "local.nott", category: "trackpad-edges")

    /// Held from now, where the pointer is (or still where it was), for a moment more.
    func hold() {
        let now = ProcessInfo.processInfo.systemUptime
        let tap = lock.withLock { () -> CFMachPort? in
            if point == nil || until < now { point = CGEvent(source: nil)?.location }
            until = now + Self.lingers
            return self.tap
        }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Let go at once (the finger's up), if it was held.
    func release() {
        let tap = lock.withLock { () -> CFMachPort? in
            guard point != nil else { return nil }
            point = nil
            until = 0
            return self.tap
        }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    /// Made the first time it's wanted (once Oyl's allowed in Accessibility).
    @MainActor
    func install() {
        guard lock.withLock({ tap == nil }), AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1) << CGEventType.mouseMoved.rawValue | CGEventMask(1) << CGEventType.leftMouseDragged.rawValue
        let heard: CGEventTapCallBack = { _, type, event, _ in EdgeHold.shared.heard(type, event) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: heard, userInfo: nil) else {
            Self.log.notice("Couldn't hold the pointer: it'll move as the edge slides")
            return
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        lock.withLock { self.tap = tap }
        let thread = Thread { [self] in
            guard let tap = lock.withLock({ self.tap }), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Oyl's edge hold"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let now = ProcessInfo.processInfo.systemUptime
        let (tap, point, held) = lock.withLock { (self.tap, self.point, until > now) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, held { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard held, let point else {
            // The slide's over: off till the next.
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
            return Unmanaged.passUnretained(event)
        }
        CGWarpMouseCursorPosition(point)
        // A warp holds the pointer still for a quarter second after; this lets it go again at once,
        // so it moves the moment the slide's over.
        CGAssociateMouseAndMouseCursorPosition(1)
        return nil
    }
}

/// The right edge's slide, on the keyboard's light: read while it's on (and Oyl isn't resting).
@MainActor
final class TrackpadEdges {
    static let shared = TrackpadEdges()

    /// The keyboard light's steps, as its keys have them.
    nonisolated static let levels = 16

    var isOn = false { didSet { if isOn != oldValue { update() } } }
    var isResting = false { didSet { if isResting != oldValue { update() } } }

    /// Where the light is, in steps, while it slides (nil: no light to slide).
    private var level: Int?
    /// At an end, its bump given (till it comes off it).
    private var pinned = false

    private static let log = Logger(subsystem: "local.nott", category: "trackpad-edges")

    private func update() {
        let reading = isOn && !isResting && Trackpads.isAvailable
        if reading {
            EdgeHold.shared.install()
            Trackpads.shared.readEdges(gap: NSEvent.doubleClickInterval) { events, sliding in
                if sliding { EdgeHold.shared.hold() } else { EdgeHold.shared.release() }
                guard !events.isEmpty else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { TrackpadEdges.shared.slid(events) } }
            }
        } else {
            Trackpads.shared.readEdges(gap: 0, nil)
        }
        Trackpads.shared.want("edges", reading)
    }

    private func slid(_ events: [EdgeSlide.Event]) {
        for event in events {
            switch event {
            case .began:
                level = KeyboardLight.brightness.map { Int(($0 * Float(Self.levels)).rounded()) }
                pinned = false
                Self.log.notice("The right edge slid: the keyboard's light from \(self.level.map { "\($0)/\(Self.levels)" } ?? "none (no light to change)", privacy: .public)")
            case .step(let count):
                guard let level else { continue }
                let next = Self.next(level, count)
                if next != level {
                    self.level = next
                    // Left off after: on again, it'd pull the light straight back to the room's level.
                    if KeyboardLight.isAuto == true {
                        KeyboardLight.isAuto = false
                        Self.log.notice("The right edge slid: the keyboard's light taken off auto, so the level set stays")
                    }
                    KeyboardLight.brightness = Float(next) / Float(Self.levels)
                    pinned = false
                    Haptics.perform(.levelChange)
                } else if !pinned {
                    // Pushed past an end: one bump, not one a step.
                    pinned = true
                    Haptics.perform(.generic)
                }
            }
        }
    }

    /// `count` steps on from `level`, kept to the light's range.
    nonisolated static func next(_ level: Int, _ count: Int) -> Int { min(max(level + count, 0), levels) }
}
