import AppKit

/// Typing a desktop's name over Mission Control: what each key does to it. (No key's posted.)
@MainActor
enum MissionTypingTest {
    static func run() {
        let check = Harness.check
        check(MissionTyping.edit(keyCode: 36, characters: "\r", flags: []) == .keep && MissionTyping.edit(keyCode: 53, characters: nil, flags: []) == .cancel,
              "Return keeps it, Escape doesn't")
        check(MissionTyping.edit(keyCode: 0, characters: "a", flags: []) == .type("a") && MissionTyping.edit(keyCode: 0, characters: "A", flags: .maskShift) == .type("A"),
              "letters type, capitals too")
        check(MissionTyping.edit(keyCode: 0, characters: "a", flags: .maskCommand) == nil && MissionTyping.edit(keyCode: 0, characters: "a", flags: .maskControl) == nil,
              "a shortcut goes on as ever")
        check(MissionTyping.edit(keyCode: 123, characters: "\u{F702}", flags: []) == nil, "an arrow isn't typed")
        check(MissionTyping.edit(keyCode: 51, characters: nil, flags: []) == .deleteBack && MissionTyping.edit(keyCode: 51, characters: nil, flags: .maskAlternate) == .deleteWord
              && MissionTyping.edit(keyCode: 51, characters: nil, flags: .maskCommand) == .deleteAll, "delete: a letter, ⌥ a word, ⌘ all")
        check(MissionTyping.apply(.type("s"), to: "home", fresh: true) == "s", "the first key replaces it all (it's picked out)")
        check(MissionTyping.apply(.type("s"), to: "home", fresh: false) == "homes", "then each adds on")
        check(MissionTyping.apply(.deleteBack, to: "home", fresh: false) == "hom" && MissionTyping.apply(.deleteBack, to: "home", fresh: true) == "",
              "delete takes one back (or, picked out, all of it)")
        check(MissionTyping.apply(.deleteWord, to: "oyl + leitmotif", fresh: false) == "oyl + ", "⌥ delete, a word")
        check(MissionTyping.apply(.type("x"), to: String(repeating: "a", count: SpaceNames.longest), fresh: false).count == SpaceNames.longest,
              "no longer than a name can be")
    }
}
