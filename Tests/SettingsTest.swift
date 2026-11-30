import AppKit
import SwiftUI

/// The settings page's groups: how tall a section is (titles and rows, capped at what fits), and
/// pictures of a made-up section in both looks. Made-up settings only; nothing's switched.
@MainActor
enum SettingsTest {
    static func run(render folder: String?) {
        func items(_ prefix: String, _ count: Int) -> [SettingItem] {
            (0..<count).map { SettingItem(id: "\(prefix)\($0)", title: "\(prefix.capitalized) setting \($0 + 1)", hint: "", isOn: $0 % 2 == 0, action: {}) }
        }
        let one = [SettingGroup(title: "Gestures", items: items("hand", 9))]
        Harness.check(Layout.settingsList(one) == Layout.settingsRows(5), "one group: no title, its rows two to a row (9 is 5 rows)")
        let four = [SettingGroup(title: "Music", items: items("music", 5)), SettingGroup(title: "Pages", items: items("page", 6)),
                    SettingGroup(title: "Stats", items: items("stat", 9)), SettingGroup(title: "The notch", items: items("notch", 2))]
        Harness.check(Layout.settingsList(four) == 4 * Layout.settingsHeaderHeight + Layout.settingsRows(3 + 3 + 5 + 1),
                      "four groups: a title each, and each group's own rows (an odd one out isn't shared with the next)")
        Harness.check(Layout.settingsShown(list: Layout.settingsList(four), pairing: false) == Layout.settingsList(four),
                      "the Notch tab's size of section (22 settings in four groups) fits whole")
        Harness.check(Layout.settingsShown(list: Layout.settingsFit + 50, pairing: false) == Layout.settingsFit,
                      "past what fits, it's capped (and scrolls)")
        Harness.check(Layout.settingsShown(list: Layout.settingsRows(1), pairing: true) == Layout.settingsRows(Layout.pairingRows),
                      "a phone's pairing card still gets its room")
        Harness.check(Layout.settingsFit > Layout.settingsRows(7), "taller than it was (7 rows)")

        guard let folder else { return }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let groups = [SettingGroup(title: "Music", items: items("music", 5)), SettingGroup(title: "Pages", items: items("page", 4)),
                          SettingGroup(title: "The notch", items: items("notch", 2))]
            let view = SettingsLayout(section: .constant(.notch), groups: groups, card: nil)
                .frame(width: 640)
                .padding(.vertical, 12)
                .background(look == .midnight ? Midnight.ink : Color.black)
                .environment(\.notchTheme, look)
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage else { Harness.check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-settings.png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            Harness.check(FileManager.default.fileExists(atPath: url.path), "\(name) drawn")
        }
    }
}
