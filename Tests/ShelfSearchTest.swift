import SwiftUI

/// The shelf's search (see `Shelf.search`): what's matched by name or label, how far into the
/// folders it looks, and what Spotlight's found let in only where the shelf would have it. Made in
/// a folder of its own; then, only read, a search of the real folders.
@MainActor
enum ShelfSearchTest {
    static func run(render folder: String? = nil) {
        let check = Harness.check
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-shelfsearch-\(UUID().uuidString)")
        let downloads = root.appendingPathComponent("Downloads"), shots = root.appendingPathComponent("Shots")
        let files = ["Café Receipt.pdf", "a/b/deep.txt", "a/b/c/too deep.txt", "a/notes.txt", "Foo.app/Contents/inside.txt"]
        for path in files {
            let url = downloads.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        }
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let notShot = shots.appendingPathComponent("plain.png")
        FileManager.default.createFile(atPath: notShot.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: root) }

        let folders = [Shelf.Watched(folder: downloads, saved: true, depth: 2), Shelf.Watched(folder: shots, captures: true)]
        let names = { (items: [Shelf.Item]) in Set(items.map(\.url.lastPathComponent)) }

        let all = Shelf.everything(in: folders[0]).map(\.lastPathComponent)
        check(all.contains("deep.txt") && !all.contains("too deep.txt"), "looks two deep, no further: \(all)")
        check(!all.contains("inside.txt"), "not inside packages: \(all)")

        check(names(Shelf.search(["cafe", "RECEIPT"], spotlight: [], in: folders, labels: [:], shown: [])) == ["Café Receipt.pdf"],
              "every word, whatever the case or accents")
        check(Shelf.search(["receipt", "nope"], spotlight: [], in: folders, labels: [:], shown: []).isEmpty, "not with a word missing")
        let notes = downloads.appendingPathComponent("a/notes.txt")
        check(names(Shelf.search(["grocery"], spotlight: [], in: folders, labels: [notes.path: "grocery list"], shown: [])) == ["notes.txt"],
              "by its label")
        let found = Shelf.search(["zzz"], spotlight: [notes, notShot, downloads.appendingPathComponent("a/b/c/too deep.txt"),
                                                    URL(fileURLWithPath: "/etc/hosts")], in: folders, labels: [:], shown: [])
        check(names(found) == ["notes.txt"], "Spotlight's only where the shelf looks, and no plain picture as a screenshot: \(names(found))")
        let claude = Shelf.Item(url: URL(fileURLWithPath: "/elsewhere/receipt-draft.md"), kind: .claude, date: Date())
        let withShown = Shelf.search(["receipt"], spotlight: [], in: folders, labels: [:], shown: [claude])
        check(withShown.first?.kind == .claude && withShown.count == 2, "what's on it too, as it is: \(withShown.map(\.url.lastPathComponent))")
        check(Shelf.spotlight("anything", in: []).isEmpty, "Spotlight never asked everywhere")
        // / as the key tap reads it (US layout's / key; no event's posted).
        let slash = CGEvent(keyboardEventSource: nil, virtualKey: 44, keyDown: true)
        check(slash.flatMap { NSEvent(cgEvent: $0)?.charactersIgnoringModifiers } == "/" && slash.map { $0.flags.intersection(KeyTap.modifiers).isEmpty } == true,
              "/ read as itself, with nothing held")
        check(Shelf.Item.Origin.claude.name == "claude", "claude in lower case on the legend")

        // The card's top: the search closed, and open with something typed, in both looks.
        if let folder {
            let shelf = Shelf()
            for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
                for query in ["", "receipt"] {
                    shelf.search(query)
                    let card = ShelfCard(shelf: shelf, width: 560, hold: { _ in }, keyboard: { _ in })
                        .environment(\.notchTheme, look).padding(30).background(Color(white: 0.25))
                    let renderer = ImageRenderer(content: card.transaction { $0.animation = nil; $0.disablesAnimations = true })
                    renderer.scale = 2
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("shelf-\(name)-\(query.isEmpty ? "closed" : "open").png")
                    if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url) }
                    check(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) drawn")
                }
            }
            shelf.search("")
        }

        // Only read: the real folders.
        let real = Shelf.folders(screenshots: Shelf.screenshotFolder(), saved: true, home: FileManager.default.homeDirectoryForCurrentUser)
        for query in ["stanford", "the"] {
            let start = Date()
            let lit = Shelf.spotlight(query, in: real.map(\.folder))
            let hits = Shelf.search(Shelf.words(query), spotlight: lit, in: real, labels: [:], shown: [])
            print(String(format: "“%@”: %d from Spotlight, %d found (%d screenshots) in %.2f s", query, lit.count, hits.count,
                         hits.filter(\.isCapture).count, Date().timeIntervalSince(start)))
        }
    }
}
