import AppKit
import SwiftUI
import os

// Your desktops' groups (see `SpaceGroups`), marked over macOS's own Mission Control while it's open:
// under its row of desktops, each group's run of them bracketed and named; a group whose desktops
// aren't next to each other there marked split, its parts linked, so they can be dragged back
// together (macOS keeps the order; only dragging in Mission Control changes it). Only read: Mission
// Control's row is looked at through accessibility, nothing's pressed or dragged, and the marks let
// every click through.

/// Mission Control's row of desktops, as its accessibility has it, on each display: read only.
enum MissionControlRow {
    struct Row: Equatable {
        /// The display's number, if it said.
        let display: CGDirectDisplayID?
        /// Each desktop's frame, left to right, in the screen's top-left coordinates (as the
        /// window server's).
        let frames: [CGRect]
    }

    /// Each display's row, while Mission Control's open (none, while it isn't). Off the main thread.
    nonisolated static func read(dock: pid_t) -> [Row] {
        guard let group = missionControl(dock) else { return [] }
        return children(group).filter { identifier($0) == "mc.display" }.compactMap { display in
            guard let spaces = children(display).first(where: { identifier($0) == "mc.spaces" }),
                  let list = children(spaces).first(where: { identifier($0) == "mc.spaces.list" }) else { return nil }
            let frames = children(list).compactMap(frame).sorted { $0.minX < $1.minX }
            return Row(display: number(display, "AXDisplayID").map { CGDirectDisplayID($0) }, frames: frames)
        }
    }

    /// Whether Mission Control (or App Exposé) is open, as the Dock's accessibility has it.
    nonisolated static func isOpen(dock: pid_t) -> Bool { missionControl(dock) != nil }

    private nonisolated static func missionControl(_ dock: pid_t) -> AXUIElement? {
        let element = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard let group = children(element).first(where: { identifier($0) == "mc" }), !children(group).isEmpty else { return nil }
        return group
    }

    private nonisolated static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private nonisolated static func identifier(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXIdentifierAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private nonisolated static func number(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0 else { return nil }
        return CGRect(origin: point, size: extent)
    }
}

/// A desktop called in Mission Control's row as Oyl's list calls it, over macOS's own name:
/// shut, the row's a name to a desktop, covered where it is; opened out, macOS's name is under each
/// desktop's picture, covered there by a bar of the row's own grey as wide as the picture.
struct MissionName: Identifiable, Equatable {
    let id: String
    let name: String
    /// The desktop's place in the row, in the screen's top-left coordinates.
    let frame: CGRect

    /// The row's shut (each desktop a name, not yet a picture): its name's covered by Oyl's.
    var isShut: Bool { frame.height < 44 }

    /// How tall the bar under an opened-out desktop is, from just under its picture: room for
    /// macOS's name there and a little over.
    static let barHeight: CGFloat = 20
    /// The gap between a picture and its bar, so the grey doesn't cut into the picture's edge.
    static let barGap: CGFloat = 3

    /// The one long bar under the row's names: theirs end to end, 16 points past either end and a
    /// few under (not over: that's the pictures), so all of macOS's names under it are covered
    /// (nil, with none).
    static func strip(_ names: [MissionName]) -> CGRect? {
        guard let first = names.first else { return nil }
        let all = names.dropFirst().reduce(first.bar) { $0.union($1.bar) }
        return CGRect(x: all.minX - 16, y: all.minY, width: all.width + 32, height: all.height + 3)
    }

    /// Where Oyl's name goes: over the shut row's name, or under the picture, where macOS's is.
    var bar: CGRect {
        isShut ? frame.insetBy(dx: -2, dy: 0).union(CGRect(x: frame.midX - 1, y: frame.midY - 10, width: 2, height: 20))
            : CGRect(x: frame.minX, y: frame.maxY + Self.barGap, width: frame.width, height: Self.barHeight)
    }

    /// Those of `named` (each desktop's given name, in the row's order, nil for none) along `frames`.
    nonisolated static func names(frames: [CGRect], named: [(id: String, name: String?)]) -> [MissionName] {
        guard frames.count == named.count else { return [] }
        return zip(frames, named).compactMap { frame, desk in desk.name.map { MissionName(id: desk.id, name: $0, frame: frame) } }
    }
}

/// A group's run of desktops next to each other in Mission Control's row: what's marked.
struct MissionMark: Identifiable, Equatable {
    let group: String
    let name: String
    /// The run's desktops together, in the screen's top-left coordinates.
    let frame: CGRect
    /// Where each desktop in it is across, for Midnight's stars.
    let centers: [CGFloat]
    /// Which part of the group this is, of how many (more than one: it's split).
    let part: Int
    let parts: Int

    var id: String { "\(group)#\(part)" }
    var isSplit: Bool { parts > 1 }

    /// The runs of `groups` (each desktop's group, in the row's order) along `frames`: each group's
    /// desktops that are next to each other one mark, numbered among the group's parts. Desktops in
    /// no group have none.
    nonisolated static func marks(frames: [CGRect], groups: [(id: String, name: String)?]) -> [MissionMark] {
        guard frames.count == groups.count else { return [] }
        var runs: [(group: String, name: String, indices: [Int])] = []
        for (index, group) in groups.enumerated() {
            guard let group else { continue }
            if let last = runs.last, last.group == group.id, last.indices.last == index - 1 {
                runs[runs.count - 1].indices.append(index)
            } else {
                runs.append((group.id, group.name, [index]))
            }
        }
        var counts: [String: Int] = [:]
        for run in runs { counts[run.group, default: 0] += 1 }
        var seen: [String: Int] = [:]
        return runs.map { run in
            let part = seen[run.group, default: 0]
            seen[run.group] = part + 1
            let rects = run.indices.map { frames[$0] }
            let union = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
            return MissionMark(group: run.group, name: run.name, frame: union, centers: rects.map(\.midX), part: part,
                               parts: counts[run.group] ?? 1)
        }
    }
}

extension MissionMark {
    /// Amber, for a split group (paler in Midnight's, as its colors are).
    nonisolated static func amber(_ theme: NotchTheme) -> Color { theme.tint(Color(red: 1, green: 0.76, blue: 0.36)) }
}

@MainActor
final class MissionMarksModel: ObservableObject {
    @Published var marks: [MissionMark] = []
    @Published var names: [MissionName] = []
    /// The desktop being renamed, by its key, what's typed, and whether it's all still picked out
    /// (nothing typed yet: the first key replaces it).
    @Published var editing: String?
    @Published var draft = ""
    @Published var fresh = true
    @Published var theme = NotchTheme.standard
    @Published var shown = false
    @Published var size = CGSize(width: 1440, height: 900)
}

/// Over Mission Control while it's open, on every screen with groups to mark: watching its row (a
/// few times a second, as desktops are dragged about and the row opens out under the pointer) and
/// marking it afresh.
@MainActor
final class MissionGroups {
    private var panels: [CGDirectDisplayID: (panel: NSPanel, model: MissionMarksModel)] = [:]
    private var timer: Timer?
    private var reading = false
    private var hiding: DispatchWorkItem?
    /// Looked for till then, though it isn't there yet (its swipe's begun, or the Dock's said so).
    private var expecting: Date?
    /// When its row was last there: it's gone once it hasn't been for a moment.
    private var lastSeen: Date?
    /// Reads in a row Mission Control's own windows weren't up, though its row could still be
    /// read (it lingers a moment as it closes).
    private var downs = 0
    /// The Dock's said Mission Control's open, and not yet that it's gone: its row's trusted as it
    /// is (only a row found after a swipe, with no word from the Dock, needs its windows seen too).
    private var told = false
    /// When its row and windows were first seen together this time (for when the Dock says nothing),
    /// and when the Dock said it's open.
    private var rowSince: Date?
    private var toldAt: Date?
    /// What was last noted (for the log, which notes each change, not each read).
    private var lastNoted = ""
    /// The row's desktops last seen, in the window server's points (from the main screen's top
    /// left): a click on one (or anywhere off the row) leaves Mission Control.
    private var rowFrames: [CGRect] = []
    private var pressedAt: CGPoint?
    private var monitors: [Any] = []
    /// Clicks, heard as they're made (a global monitor isn't told of clicks in Mission Control).
    private var clickTap: CFMachPort?
    /// Each desktop in the row by its key, to rename it by; and the one being renamed, on which display.
    private var spacesByKey: [String: CurrentSpace] = [:]
    private var renaming: (space: CurrentSpace, display: CGDirectDisplayID)?

    var theme = NotchTheme.standard {
        didSet { for entry in panels.values { entry.model.theme = theme } }
    }

    /// The Dock says Mission Control's open, or that it's gone (as you go to a desktop, or come back
    /// to the one you were on): open, it's looked for; gone, the marks go at once.
    func showing(_ on: Bool) {
        told = on
        toldAt = on ? Date() : nil
        note(on ? "the Dock says Mission Control's open" : "the Dock says it's gone: marks away")
        if on { expect() } else {
            stop()
            // Desktops put together in it: a group now all one is done away with.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { SpaceGroups.tidy() }
        }
    }

    init() {
        // And as you go to another Space (a window tiled into another's, too). (Not a sign of
        // leaving Mission Control: opening it from a fullscreen app changes the Space too.)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SpaceGroups.tidy() }
        }
        // The Dock says it's gone only once it's finished going: they go as soon as you leave it
        // instead, by a click, a key or a swipe.
        if !tapClicks(), let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] event in
            let down = event.type == .leftMouseDown
            let location = NSEvent.mouseLocation
            let point = CGPoint(x: location.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - location.y)
            MainActor.assumeIsolated { self?.clicked(down: down, at: point) }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let code = Int(event.keyCode), control = event.modifierFlags.contains(.control)
            MainActor.assumeIsolated { if Self.leaves(key: code, control: control) { self?.leaving("a key") } }
        }) { monitors.append(monitor) }
        Trackpads.shared.threeDown = { [weak self] in self?.leaving("three fingers down") }
    }

    /// Whether a key leaves Mission Control: Escape, the Mission Control key, or Control and an
    /// arrow (to another desktop, or out).
    nonisolated static func leaves(key: Int, control: Bool) -> Bool {
        key == 53 || key == 160 || (control && (123...126).contains(key))
    }

    /// Whether a click at `point` leaves Mission Control: anywhere but the row's own strip off its
    /// desktops and their names (there, its + and the gaps, which don't); a drag doesn't (desktops
    /// are dragged about).
    nonisolated static func leaves(clickAt point: CGPoint, pressedAt: CGPoint?, row: [CGRect]) -> Bool {
        guard let pressedAt, hypot(point.x - pressedAt.x, point.y - pressedAt.y) < 5 else { return false }
        guard let bottom = row.map(\.maxY).max() else { return true }
        // A desktop, or its name under it (which goes there too).
        let onOne = row.contains { $0.contains(point) || CGRect(x: $0.minX, y: $0.maxY, width: $0.width, height: MissionName.barGap + MissionName.barHeight).contains(point) }
        return point.y > bottom + 30 || onOne
    }

    /// A listen-only tap of clicks (it holds nothing up): with Accessibility, as Oyl's keys have.
    /// Whether it's made.
    private func tapClicks() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue) | CGEventMask(1 << CGEventType.leftMouseUp.rawValue)
            | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
        let heard: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let groups = Unmanaged<MissionGroups>.fromOpaque(context).takeUnretainedValue()
            let point = event.location
            MainActor.assumeIsolated { groups.heard(type, at: point) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                                          callback: heard, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        clickTap = tap
        note("clicks heard by an event tap")
        return true
    }

    private func heard(_ type: CGEventType, at point: CGPoint) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let clickTap { CGEvent.tapEnable(tap: clickTap, enable: true) }
        case .leftMouseDown: clicked(down: true, at: point)
        case .leftMouseUp: clicked(down: false, at: point)
        case .rightMouseDown: rightClicked(at: point)
        default: break
        }
    }

    /// A right-click on a desktop's name in the row: it's renamed there. `point` in the window
    /// server's points.
    private func rightClicked(at point: CGPoint) {
        guard timer != nil, let primary = NSScreen.screens.first else { return }
        for screen in NSScreen.screens {
            guard let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  let entry = panels[number], entry.model.shown else { continue }
            let local = CGPoint(x: point.x - screen.frame.minX, y: point.y - (primary.frame.maxY - screen.frame.maxY))
            guard let name = entry.model.names.first(where: { $0.bar.contains(local) }) else { continue }
            if renaming != nil { finishRenaming(keeping: true) }
            startRenaming(name, on: number)
            return
        }
    }

    /// `point` in the window server's points (from the main screen's top left).
    private func clicked(down: Bool, at point: CGPoint) {
        guard timer != nil else { return }
        if down {
            pressedAt = point
        } else if Self.leaves(clickAt: point, pressedAt: pressedAt, row: rowFrames) {
            leaving("a click")
        } else {
            note("a click that stays (a drag, or the row's + or a gap)")
        }
    }

    /// You're leaving Mission Control: the marks away at once, without waiting for the Dock's word.
    private func leaving(_ how: String) {
        guard timer != nil || panels.values.contains(where: { $0.panel.isVisible }) else { return }
        note("left by \(how): marks away")
        stop()
    }

    /// Mission Control may be coming (three fingers began up, or the Dock said so): its row looked
    /// for a few seconds, and marked for as long as it's there.
    func expect() {
        guard (Feature.missionControlGroups.isOn && !SpaceGroups().all.isEmpty) || Feature.missionControlNames.isOn else { return }
        expecting = Date().addingTimeInterval(3)
        if timer == nil { note("looking for its row") }
        start()
    }

    private func start() {
        hiding?.cancel()
        hiding = nil
        guard timer == nil else { return }
        // Ten times a second, so they keep up as the row opens out under the pointer.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    private func stop() {
        // Mission Control left mid-rename: what's typed is kept.
        if renaming != nil { finishRenaming(keeping: true) }
        if timer != nil { note("done looking") }
        timer?.invalidate()
        timer = nil
        expecting = nil
        lastSeen = nil
        rowSince = nil
        downs = 0
        pressedAt = nil
        // At once, not faded: Mission Control's already on its way.
        hiding?.cancel()
        hiding = nil
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { for entry in panels.values { entry.model.shown = false } }
        for entry in panels.values { entry.panel.orderOut(nil) }
    }

    private func poll() {
        guard !reading, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        else { return }
        reading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let rows = MissionControlRow.read(dock: dock)
            let windows = MissionControl.dockWindowsUp()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.reading = false
                    guard self.timer != nil else { return }
                    let now = Date()
                    // Only once it's all the way open: the Dock says so as it finishes (a swipe up
                    // finds its row while it's still following the fingers). With no word from the
                    // Dock, its windows up a moment and a half.
                    if rows.isEmpty || !windows { self.rowSince = nil } else if self.rowSince == nil { self.rowSince = now }
                    let settled = self.rowSince.map { now.timeIntervalSince($0) > 1.5 } ?? false
                    // (A beat after the Dock's word, for the row to finish settling.)
                    let toldLongEnough = self.told && (self.toldAt.map { now.timeIntervalSince($0) > 0.2 } ?? true)
                    let up = !rows.isEmpty && (toldLongEnough || settled)
                    self.note(rows.isEmpty ? "no row" : up ? "row of \(rows.map(\.frames.count))" : "a row, but no windows and no word from the Dock")
                    self.downs = up ? 0 : self.downs + 1
                    guard up else {
                        // Not there (or only its row's left, as it closes) two reads running (one's
                        // a flicker, as the row opens out): the marks away; done looking a moment
                        // on, unless it's still awaited.
                        if self.downs >= 2 { self.hideMarks() }
                        if self.downs >= 3, (self.expecting.map { now > $0 } ?? true) || self.lastSeen != nil { self.stop() }
                        return
                    }
                    self.lastSeen = now
                    self.apply(rows)
                }
            }
        }
    }

    /// The marks out of sight, still looking.
    private func hideMarks() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { for entry in panels.values where entry.model.shown { entry.model.shown = false } }
    }

    private func apply(_ rows: [MissionControlRow.Row]) {
        guard !rows.isEmpty else { return }
        rowFrames = rows.flatMap(\.frames)
        let groups = Feature.missionControlGroups.isOn ? SpaceGroups().all : []
        let given = SpaceNames()
        let naming = Feature.missionControlNames.isOn
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            guard let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { continue }
            let row = rows.first { $0.display == number } ?? (rows.count == 1 && NSScreen.screens.count == 1 ? rows.first : nil)
            guard let row, let display = FullscreenSpace.display(for: screen) else { continue }
            let spaces = Spaces.all(in: display, boot: Spaces.bootTime) { NSRunningApplication(processIdentifier: $0)?.localizedName }.spaces
            // Mid-drag the row and the Spaces can disagree for a moment: the marks stay as they were.
            guard spaces.count == row.frames.count else {
                // Mid-drag, or as it settles: out of sight till they agree again, rather than
                // left where they no longer belong.
                note("the row has \(row.frames.count) desktops, the Spaces \(spaces.count): marks hidden till they agree")
                if let entry = panels[number], entry.model.shown { withAnimation(Self.ease(theme)) { entry.model.shown = false } }
                continue
            }
            let top = primaryHeight - screen.frame.maxY
            let frames = row.frames.map { $0.offsetBy(dx: -screen.frame.minX, dy: -top) }
            let marks = MissionMark.marks(frames: frames, groups: spaces.map { space in
                SpaceGroups.group(of: space, in: groups).map { (id: $0.id, name: $0.name) }
            })
            // Every desktop as Oyl's list calls it (given a name or not), so they're all alike: one
            // left with macOS's own name (a fullscreen app's, say) was in its darker type.
            let names = MissionName.names(frames: frames, named: spaces.map { (id: $0.key, name: naming ? given.name(of: $0) : nil) })
            for space in spaces { spacesByKey[space.key] = space }
            show(marks, names, on: screen, number: number)

        }
    }

    private func show(_ marks: [MissionMark], _ names: [MissionName], on screen: NSScreen, number: CGDirectDisplayID) {
        let entry = panels[number] ?? makePanel(number)
        entry.model.size = screen.frame.size
        if entry.panel.frame != screen.frame { entry.panel.setFrame(screen.frame, display: false) }
        if entry.model.marks != marks || entry.model.names != names {
            let change = {
                entry.model.marks = marks
                entry.model.names = names
            }
            if entry.model.shown {
                // Following the row as it moves.
                withAnimation(Self.ease(theme), change)
            } else {
                // Coming up: straight where they go, not from where they were last time.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still, change)
            }
        }
        if !entry.panel.isVisible {
            entry.panel.orderFrontRegardless()
            // On every Space, as it can have been left on just some, out of sight on the rest.
            EverySpace.rejoin(entry.panel, on: screen)
        } else if !entry.panel.isOnActiveSpace {
            EverySpace.rejoin(entry.panel, on: screen)
        }
        if !entry.model.shown { withAnimation(Self.ease(theme).delay(0.05)) { entry.model.shown = true } }
    }

    private func makePanel(_ number: CGDirectDisplayID) -> (panel: NSPanel, model: MissionMarksModel) {
        let panel = NotchPanel()
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let model = MissionMarksModel()
        model.theme = theme
        let host = NSHostingView(rootView: MissionMarksView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panels[number] = (panel, model)
        return (panel, model)
    }

    // MARK: Renaming, in Mission Control

    /// A desktop's name right-clicked in the row: typed over, as in the desktops' list. Mission
    /// Control keeps the keyboard, so the keys are taken as they come (see `MissionTyping`).
    private func startRenaming(_ name: MissionName, on display: CGDirectDisplayID) {
        guard renaming == nil, let space = spacesByKey[name.id], let entry = panels[display] else { return }
        let current = SpaceNames().name(of: space)
        let model = entry.model
        guard MissionTyping.shared.begin(current, changed: { text, fresh in
            model.draft = text
            model.fresh = fresh
        }, done: { [weak self] keeping in self?.finishRenaming(keeping: keeping) }) else {
            note("can't take the keys to rename a desktop (Accessibility)")
            return
        }
        renaming = (space, display)
        model.draft = current
        model.fresh = true
        model.editing = name.id
        note("renaming a desktop")
    }

    /// Done renaming: what's typed kept (Return, or a click away), or not (Escape).
    private func finishRenaming(keeping: Bool) {
        guard let renaming, let entry = panels[renaming.display] else {
            self.renaming = nil
            return
        }
        self.renaming = nil
        MissionTyping.shared.end()
        if keeping { SpaceNames().rename(renaming.space, to: entry.model.draft) }
        entry.model.editing = nil
        // Its new name at once, not at the next look at the row.
        let name = SpaceNames().name(of: renaming.space)
        entry.model.names = entry.model.names.map { $0.id == renaming.space.key ? MissionName(id: $0.id, name: name, frame: $0.frame) : $0 }
    }

    /// Oyl's plain ease; Midnight's drift (quick enough to keep up with the row).
    static func ease(_ theme: NotchTheme) -> Animation {
        theme == .midnight ? .timingCurve(0.45, 0, 0.25, 1, duration: 0.28) : .easeOut(duration: 0.12)
    }

    private static let log = Logger(subsystem: "local.nott", category: "mission-groups")

    /// Noted in the log as it changes (kept, unlike every read), to find out what went wrong.
    private func note(_ what: String) {
        guard what != lastNoted else { return }
        lastNoted = what
        Self.log.notice("\(what, privacy: .public)")
    }
}

/// The marks: in Oyl's look, a white bar under each group's run of desktops and its name on a
/// black pill under that, amber and dashed for a group that's split, its parts linked by a dashed
/// curve. In Midnight Oyl's, a fine silver line with a star under each desktop and the name in
/// italics on a breath of night, a split group's in pale amber, its parts joined by a dotted arc;
/// they drift in out of a blur. Only the names are words.
struct MissionMarksView: View {
    @ObservedObject var model: MissionMarksModel

    /// With names under the opened-out row, the groups' marks go under them.
    private var below: CGFloat { model.names.contains { !$0.isShut } ? MissionName.barGap + MissionName.barHeight + 1 : 0 }

    var body: some View {
        let midnight = model.theme == .midnight
        ZStack(alignment: .topLeading) {
            // One long bar of the row's grey under all its names, end to end and a little over,
            // so none of macOS's own shows round the edges or between them.
            if let strip = MissionName.strip(model.names) {
                Rectangle()
                    .fill(MissionNameView.ground)
                    .frame(width: strip.width, height: strip.height)
                    .offset(x: strip.minX, y: strip.minY)
            }
            ForEach(model.names) { name in
                MissionNameView(name: name, model: model)
                    .frame(width: name.bar.width, height: name.bar.height)
                    .position(x: name.bar.midX, y: name.bar.midY)
            }
            Group {
                links(midnight: midnight)
                ForEach(model.marks) { mark in
                    MissionMarkView(mark: mark, midnight: midnight)
                        .frame(width: max(mark.frame.width, 60))
                        .position(x: mark.frame.midX, y: mark.frame.maxY + 18 + below)
                }
            }
            .allowsHitTesting(false)
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .opacity(model.shown ? 1 : 0)
        .blur(radius: midnight && !model.shown ? 6 : 0)
        .offset(y: model.shown ? 0 : -10)
        .environment(\.notchTheme, model.theme)
    }

    /// A split group's parts, linked one to the next under the row.
    @ViewBuilder private func links(midnight: Bool) -> some View {
        let split = Dictionary(grouping: model.marks.filter(\.isSplit), by: \.group)
        ForEach(split.keys.sorted(), id: \.self) { group in
            let parts = (split[group] ?? []).sorted { $0.part < $1.part }
            Path { path in
                for (from, to) in zip(parts, parts.dropFirst()) {
                    let start = CGPoint(x: from.frame.midX, y: from.frame.maxY + 6 + below)
                    let end = CGPoint(x: to.frame.midX, y: to.frame.maxY + 6 + below)
                    let dip = max(start.y, end.y) + 34 + min(abs(end.x - start.x) * 0.06, 30)
                    path.move(to: start)
                    path.addCurve(to: end, control1: CGPoint(x: start.x, y: dip), control2: CGPoint(x: end.x, y: dip))
                }
            }
            .stroke(MissionMark.amber(model.theme).opacity(midnight ? 0.55 : 0.8),
                    style: StrokeStyle(lineWidth: midnight ? 0.9 : 1.5, lineCap: .round, dash: midnight ? [1, 5] : [5, 4]))
            .shadow(color: midnight ? Midnight.moonlight.opacity(0.3) : .clear, radius: 3)
        }
    }
}

/// A desktop's given name in Mission Control's row (right-click it to rename it), seamless with it: on the row's own grey, which
/// hides macOS's name under it, in white, set where its name's set (under the picture as the row
/// opens out). The same in both looks, being macOS's row.
private struct MissionNameView: View {
    let name: MissionName
    @ObservedObject var model: MissionMarksModel

    /// Mission Control's row's grey: 58 of 255 in a screenshot's own pixels, which is what to match
    /// (Oyl's color comes out in them as it's given; read through the screenshot's profile, the row
    /// seemed lighter, and the bar came out lighter than the row).
    /// shortcut: one reading, in light mode; if the row's grey is ever another (dark mode, another
    /// macOS), read it again.
    nonisolated static let ground = Color(red: 58 / 255, green: 58 / 255, blue: 58 / 255)
    static let ink = Color.white

    var body: some View {
        Group {
            if model.editing == name.id {
                typing
            } else {
                Text(name.name)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 6)
        // Opened out, macOS's name sits a little under the bar's middle: Oyl's on its line.
        .padding(.top, name.isShut ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.ground)
    }

    /// The name as it's typed, in the middle of its bar as the name is: all of it picked out till
    /// a key's pressed (the first replaces it), then a caret blinking after it.
    private var typing: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            HStack(spacing: 1) {
                Text(model.draft.isEmpty ? " " : model.draft)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, model.fresh ? 2 : 0)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(model.fresh && !model.draft.isEmpty ? 0.55 : 0)))
                if !model.fresh || model.draft.isEmpty {
                    Rectangle().fill(Self.ink.opacity(on ? 0.9 : 0)).frame(width: 1.5, height: 14)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct MissionMarkView: View {
    let mark: MissionMark
    let midnight: Bool
    @Environment(\.notchTheme) private var theme

    private var tint: Color { mark.isSplit ? MissionMark.amber(theme) : (midnight ? Midnight.silver : .white) }
    private var label: String { mark.name }

    var body: some View {
        VStack(spacing: midnight ? 5 : 4) {
            if midnight { starLine } else { bar }
            Text(label)
                .font(midnight ? Midnight.italic(13.5) : .system(size: 11, weight: .semibold))
                .foregroundStyle(midnight ? tint.opacity(0.95) : tint)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, midnight ? 10 : 7)
                .padding(.vertical, midnight ? 3 : 2)
                .background {
                    if midnight {
                        Capsule().fill(Midnight.ink.opacity(0.7)).blur(radius: 5)
                    } else {
                        Capsule().fill(Color.black.opacity(0.75))
                    }
                }
                .shadow(color: midnight ? Midnight.moonlight.opacity(0.35) : .clear, radius: 5)
        }
    }

    private var bar: some View {
        let width = max(mark.frame.width - 10, 10)
        return Path { path in
            path.move(to: CGPoint(x: 1.5, y: 1.5))
            path.addLine(to: CGPoint(x: width - 1.5, y: 1.5))
        }
        .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: mark.isSplit ? [6, 5] : []))
        .frame(width: width, height: 3)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }

    /// A fine line under the run, a star under each desktop on it.
    private var starLine: some View {
        let width = max(mark.frame.width - 10, 10)
        return ZStack {
            Rectangle()
                .fill(LinearGradient(colors: [.clear, tint.opacity(mark.isSplit ? 0.5 : 0.6), tint.opacity(mark.isSplit ? 0.5 : 0.6), .clear],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: width, height: 0.75)
            ForEach(Array(mark.centers.enumerated()), id: \.offset) { _, x in
                FourPointStar()
                    .fill(Midnight.starlight.opacity(mark.isSplit ? 0.7 : 0.95))
                    .frame(width: 7, height: 7)
                    .shadow(color: Midnight.moonlight.opacity(0.6), radius: 3)
                    .offset(x: x - mark.frame.midX)
            }
        }
        .frame(width: width, height: 8)
    }
}
