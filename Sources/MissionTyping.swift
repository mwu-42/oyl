import AppKit

/// Typing a desktop's name over Mission Control. Mission Control keeps the keyboard while it's up
/// (no window of Oyl's gets a key), so while a name's being typed the keys are taken as they come,
/// by an event tap of their own, and made into the name here: letters add on (the first replaces
/// it all, as it's picked out to begin with), Delete takes one back (⌥ a word, ⌘ all of it),
/// Return keeps it, Escape doesn't. Anything with ⌘ or ⌃ held, but Delete, goes on as ever. On
/// only while a name's being typed. Needs Accessibility, as Oyl's keys do.
@MainActor
final class MissionTyping {
    static let shared = MissionTyping()

    /// What's typed, and whether it's still all picked out (nothing typed yet).
    private(set) var text = ""
    private(set) var fresh = true
    private var changed: (String, Bool) -> Void = { _, _ in }
    private var done: (Bool) -> Void = { _ in }
    private var tap: CFMachPort?
    private(set) var isTyping = false

    /// Typing over `text`; told of each change (and whether it's still all picked out), and once
    /// it's done (kept or not). Whether the keys can be taken.
    func begin(_ text: String, changed: @escaping (String, Bool) -> Void, done: @escaping (Bool) -> Void) -> Bool {
        guard install() else { return false }
        self.text = text
        fresh = true
        self.changed = changed
        self.done = done
        isTyping = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        return true
    }

    /// Done with it, the keys let go (whoever ends it).
    func end() {
        isTyping = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        changed = { _, _ in }
        done = { _ in }
    }

    private func install() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let heard: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let typing = Unmanaged<MissionTyping>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { typing.heard(type, event) }
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                                           callback: heard, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: false)
        tap = port
        return true
    }

    /// What a key does to the name, or nil to let it go on (a shortcut).
    enum Edit: Equatable {
        case keep, cancel, deleteBack, deleteWord, deleteAll, type(String)
    }

    nonisolated static func edit(keyCode: Int, characters: String?, flags: CGEventFlags) -> Edit? {
        let command = flags.contains(.maskCommand), option = flags.contains(.maskAlternate)
        switch keyCode {
        case 36, 76: return .keep              // Return, Enter
        case 53: return .cancel                // Escape
        case 51: return command ? .deleteAll : option ? .deleteWord : .deleteBack
        default:
            guard !command, !flags.contains(.maskControl), let characters, !characters.isEmpty,
                  characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) else { return nil }
            return .type(characters)
        }
    }

    /// `text` with `edit` done to it (`fresh`: all of it picked out, so typing replaces it).
    nonisolated static func apply(_ edit: Edit, to text: String, fresh: Bool) -> String {
        switch edit {
        case .keep, .cancel: return text
        case .deleteAll: return ""
        case .deleteBack: return fresh ? "" : String(text.dropLast())
        case .deleteWord:
            if fresh { return "" }
            let trimmed = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            guard let space = trimmed.lastIndex(where: { $0 == " " }) else { return "" }
            return String(trimmed[...space])
        case .type(let typed):
            return String(((fresh ? "" : text) + typed).prefix(SpaceNames.longest))
        }
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Off by macOS (it's slow, or a password's typed): on again only if still typing.
            if isTyping, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let characters = NSEvent(cgEvent: event)?.characters
        guard let edit = Self.edit(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)), characters: characters,
                                   flags: event.flags) else { return Unmanaged.passUnretained(event) }
        switch edit {
        case .keep, .cancel:
            let done = self.done
            end()
            done(edit == .keep)
        default:
            text = Self.apply(edit, to: text, fresh: fresh)
            fresh = false
            changed(text, fresh)
        }
        return nil
    }
}
