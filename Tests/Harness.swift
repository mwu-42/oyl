import AppKit
import SwiftUI

/// The tests' harness: `Tests/run.sh <mode> [pictures folder]` builds it and runs a mode.
@main
@MainActor
enum Harness {
    static var passes = 0, failures = 0

    static func check(_ condition: Bool, _ message: @autoclosure () -> String) {
        if condition { passes += 1 } else { failures += 1; print("  FAIL: \(message())") }
    }

    static func main() {
        let only = CommandLine.arguments.dropFirst().first ?? ""
        if only == "pip" { PiPTest.run() }
        if only == "piprender" { PiPTest.render(to: CommandLine.arguments[2]) }
        if only == "github" { GitHubTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "toyl" { ToylTest.run() }
        if only == "toylrender" { ToylTest.render(to: CommandLine.arguments[2]) }
        if only == "desktops" { DesktopsTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "alerts" { AlertsTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "mission" { MissionGroupsTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "tokentime" { TokenTimeTest.run() }
        if only == "tokengrid" { TokenGridTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "tabs" { TabsTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "morning" { MorningStaggerTest.run() }
        if only == "pc" { PCLinkTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "snap" { WindowSnapTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "agents" { AgentStateTest.run() }
        if only == "upnext" { UpNextTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "typing" { MissionTypingTest.run() }
        if only == "edges" { TrackpadEdgesTest.run() }
        if only == "heldshot" { HeldShotTest.run(render: CommandLine.arguments[2]) }
        if only == "settings" { SettingsTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "shelfsearch" { ShelfSearchTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "limit" { ClaudeLimitTest.run(render: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil) }
        if only == "lyricslive" {
            Task { @MainActor in
                print("\n\(passes) passed, \(failures) failed")
                exit(failures == 0 ? 0 : 1)
            }
            RunLoop.main.run()
        }
        print("\n\(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
