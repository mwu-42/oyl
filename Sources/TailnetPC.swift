import AppKit
import Combine
import os

/// Your PC, as Tailscale has it on your tailnet: whether it's up (online, or when it was last
/// seen), for the Computer page; files sent to it with Taildrop (from the shelf); and it opened in
/// RustDesk, which reaches it by its tailnet address. Tailscale's own status, read off the main
/// thread every few minutes, and every 30 seconds while something's showing it. Its address is
/// never logged or shown. With other computers on (see `RemoteUsage`).
@MainActor
final class TailnetPC: ObservableObject {
    static let shared = TailnetPC()

    /// The PC: whether it's online, when it was last seen if it isn't, and where it is.
    struct Peer: Equatable {
        let online: Bool
        let lastSeen: Date?
        let address: String
    }

    @Published private(set) var peer: Peer? {
        didSet {
            let known = peer != nil
            Self.counted.withLock { $0 = known }
        }
    }
    /// Whether it's on the tailnet, for the Computer page's height (see `Layout`).
    nonisolated static var known: Bool { counted.withLock { $0 } }
    private nonisolated static let counted = OSAllocatedUnfairLock(initialState: false)
    /// Each file sent, or being sent, as it's going: by its path.
    @Published private(set) var sending: [String: Sending] = [:]
    enum Sending: Equatable {
        case going, sent
        case failed(String)
    }

    private var watching = 0
    private var timer: Timer?
    private var asking = false
    private static let log = Logger(subsystem: "local.nott", category: "tailnet-pc")

    private init() {}

    func start() {
        schedule()
        ask()
    }

    /// Something that shows it is up (or away): looked at more often meanwhile.
    func watch(_ on: Bool) {
        watching = max(watching + (on ? 1 : -1), 0)
        schedule()
        if on { ask() }
    }

    private func schedule() {
        timer?.invalidate()
        let every: TimeInterval = watching > 0 ? 30 : 300
        let timer = Timer(timeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.ask() }
        }
        timer.tolerance = every / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func ask() {
        guard Feature.remoteUsage.isOn, !asking else { return }
        asking = true
        DispatchQueue.global(qos: .utility).async {
            let peer = PhoneNetwork.tailscaleStatus().flatMap(Self.peer(fromStatus:))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.asking = false
                    if peer != self.peer { self.peer = peer }
                }
            }
        }
    }

    /// The PC in Tailscale's status (`tailscale status --json`): its Windows device.
    /// shortcut: with more than one Windows device on the tailnet, the one online (else the first);
    /// pick by name if there are ever two.
    nonisolated static func peer(fromStatus data: Data) -> Peer? {
        guard let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let peers = status["Peer"] as? [String: [String: Any]] else { return nil }
        let windows = peers.values.filter { ($0["OS"] as? String)?.lowercased() == "windows" }
            .sorted { ($0["Online"] as? Bool ?? false) && !($1["Online"] as? Bool ?? false) }
        guard let pc = windows.first, let address = (pc["TailscaleIPs"] as? [String])?.first(where: { !$0.contains(":") }) else { return nil }
        let online = pc["Online"] as? Bool ?? false
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = pc["LastSeen"] as? String
        let seen = stamp.flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        // (Tailscale says the year 1 for one that's online now.)
        return Peer(online: online, lastSeen: seen.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }, address: address)
    }

    /// "online", "asleep or away, last seen 2 h ago", for the Computer page.
    nonisolated static func said(_ peer: Peer?, now: Date) -> String {
        guard let peer else { return "not on your tailnet" }
        if peer.online { return "online" }
        guard let seen = peer.lastSeen else { return "away" }
        let minutes = Int(now.timeIntervalSince(seen) / 60)
        let ago = minutes < 1 ? "just now" : minutes < 120 ? "\(minutes) min ago" : minutes < 48 * 60 ? "\(minutes / 60) h ago" : "\(minutes / 1440) days ago"
        return "away, last seen " + ago
    }

    // MARK: Taildrop

    /// What sends a file to the PC: Tailscale's own `file cp`, the file on its standard input (the
    /// Mac app's command line can't open files itself), named as it is.
    nonisolated static func taildropArguments(name: String, address: String) -> [String] {
        ["file", "cp", "--name=" + name, "-", address + ":"]
    }

    /// `urls` (files: folders are left) sent to the PC, one after another.
    func send(_ urls: [URL]) {
        guard let peer, let tool = PhoneNetwork.tailscaleTool else { return }
        let files = urls.filter { url in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && !folder.boolValue
        }
        guard !files.isEmpty else { return }
        for url in files { sending[url.path] = .going }
        let address = peer.address
        DispatchQueue.global(qos: .userInitiated).async {
            for url in files {
                let result = Self.taildrop(url, to: address, tool: tool)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.sending[url.path] = result
                        if case .failed(let why) = result {
                            Self.log.notice("Couldn't send a file to the PC: \(why, privacy: .public)")
                        } else {
                            Self.log.notice("A file sent to the PC")
                        }
                        // Said a moment, then let go of.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                            if self.sending[url.path] == result { self.sending[url.path] = nil }
                        }
                    }
                }
            }
        }
    }

    private nonisolated static func taildrop(_ url: URL, to address: String, tool: URL) -> Sending {
        guard let input = FileHandle(forReadingAtPath: url.path) else { return .failed("couldn't read it") }
        defer { try? input.close() }
        let process = Process()
        process.executableURL = tool
        process.arguments = taildropArguments(name: url.lastPathComponent, address: address)
        process.standardInput = input
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return .failed("Tailscale couldn't be run") }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            // Its address kept out of what's said.
            let first = said.split(separator: "\n").first.map(String.init) ?? "it didn't go"
            return .failed(first.replacingOccurrences(of: address, with: "the PC"))
        }
        return .sent
    }

    // MARK: RustDesk

    /// RustDesk's link to a session with the PC, by its tailnet address (as it's set to reach it).
    nonisolated static func rustdesk(_ address: String) -> URL? { URL(string: "rustdesk://connection/new/" + address) }

    /// The PC opened in RustDesk: by its link, or, if nothing takes that, RustDesk told to connect.
    func openRemote() {
        guard let peer else { return }
        if let link = Self.rustdesk(peer.address), NSWorkspace.shared.urlForApplication(toOpen: link) != nil {
            NSWorkspace.shared.open(link)
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.carriez.rustdesk") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = ["--connect", peer.address]
            NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
        Self.log.notice("The PC opened in RustDesk")
    }

    /// Whether RustDesk's on this Mac to open it in.
    var hasRemote: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.carriez.rustdesk") != nil }
}
