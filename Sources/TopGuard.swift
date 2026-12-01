import AppKit
import os

/// In a fullscreen app, the pointer kept out of the strip along the very top over the closed
/// notch, where macOS slides the menu bar down (a white band, over the notch) as you reach for the
/// notch: held `margin` points down, still in the notch's top half, so the notch opens. Beside
/// the notch, where the bar's menus are, the bar comes down as ever. Done as each move comes in,
/// in an event tap on a thread of its own (so a busy main thread never holds the pointer up),
/// before the app in front sees the move: a nudge after it was too late. Needs Accessibility, as
/// Oyl's keys do; without it, `NotchController` nudges it after, which may not be in time.
final class TopGuard: @unchecked Sendable {
    static let shared = TopGuard()
    /// How far below the top the pointer's kept, in points (macOS reacts within the top few pixels,
    /// not just the top row).
    static let margin: CGFloat = 6

    /// Where it's kept off: the closed notch's span and its screen's top, in the window server's
    /// points (from the main screen's top left), and the screen's display, to ask if it's fullscreen.
    struct Zone: Equatable, Sendable {
        var minX: CGFloat
        var maxX: CGFloat
        var top: CGFloat
        var display: String?
    }

    private let zone = OSAllocatedUnfairLock<Zone?>(initialState: nil)
    private let tap = OSAllocatedUnfairLock<CFMachPort?>(initialState: nil)

    /// Where to keep it off, or nil (the guard's off, or Oyl is).
    func set(_ zone: Zone?) { self.zone.withLock { $0 = zone } }
    var isTapping: Bool { tap.withLock { $0 != nil } }

    /// Where a move to `point` goes instead, or nil to leave it be.
    static func held(_ point: CGPoint, in zone: Zone) -> CGPoint? {
        guard point.y < zone.top + margin, point.x > zone.minX, point.x < zone.maxX else { return nil }
        return CGPoint(x: point.x, y: zone.top + margin)
    }

    func start() {
        guard !isTapping, AXIsProcessTrusted() else { return }
        let thread = Thread { [self] in
            let heard: CGEventTapCallBack = { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<TopGuard>.fromOpaque(context).takeUnretainedValue().heard(type, event)
            }
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: CGEventMask(1 << CGEventType.mouseMoved.rawValue),
                                               callback: heard, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
            tap.withLock { $0 = port }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Oyl top guard"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS turns a tap off if it's slow, or while a password's typed: on again.
            if let port = tap.withLock({ $0 }) { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // The fullscreen question (under a millisecond) only once it's in the strip.
        guard let zone = zone.withLock({ $0 }), let held = Self.held(event.location, in: zone),
              FullscreenSpace.isShowing(display: zone.display) else { return Unmanaged.passUnretained(event) }
        event.location = held
        Self.warp(to: held)
        return Unmanaged.passUnretained(event)
    }

    static func warp(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        // Without this, macOS holds the pointer still a moment after a warp.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
