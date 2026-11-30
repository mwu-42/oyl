import AppKit
import SwiftUI

/// The notifications that pop the notch open (a timer gone off, a task's time come), each as it
/// is and as it's pointed at (saying it can be clicked, to open what it's about), in both looks.
/// A scratch timers' store, quiet; nothing of the user's.
@MainActor
enum AlertsTest {
    static func run(render folder: String?) {
        let check = Harness.check
        let suite = "oyl-test-alerts-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return check(false, "a scratch store") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let timers = TimerStore(defaults: defaults, chime: {}, tap: {})
        let timer = ReminderTimer(id: UUID(), label: "tea", duration: 300, endDate: nil, pausedRemaining: nil)
        var opened = 0
        _ = AlertPage(timer: timer, timers: timers, opened: { opened += 1 }).opened()
        check(opened == 1, "a timer's alert, clicked: opened")
        _ = ReminderAlert(title: "problem set", detail: "cs 106b · 5 PM", snooze: {}, dismiss: {}, finish: {}, opened: { opened += 1 }).opened()
        check(opened == 2, "a reminder, clicked: opened")
        check(AlertPage(timer: timer, timers: timers).pointed == false, "drawn plain unless pointed at")

        guard let folder else { return }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            for pointed in [false, true] {
                let alerts = VStack(spacing: 18) {
                    AlertPage(timer: timer, timers: timers, pointed: pointed)
                    ReminderAlert(title: "problem set", detail: "cs 106b · 5 PM", snooze: {}, dismiss: {}, finish: {}, pointed: pointed)
                }
                .frame(width: 620)
                .padding(.vertical, 18)
                .background(look == .midnight ? Midnight.ink : .black)
                .environment(\.notchTheme, look)
                .foregroundStyle(look == .midnight ? Midnight.white : .white)
                let renderer = ImageRenderer(content: alerts.transaction { $0.animation = nil; $0.disablesAnimations = true })
                renderer.scale = 2
                guard let picture = renderer.cgImage else { check(false, "\(name): no picture"); continue }
                let url = URL(fileURLWithPath: folder).appendingPathComponent("alerts-\(name)\(pointed ? "-pointed" : "").png")
                try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: url)
                check(FileManager.default.fileExists(atPath: url.path), "alerts-\(name)\(pointed ? " pointed" : "") drawn")
            }
        }
    }
}
