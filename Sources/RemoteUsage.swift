import AppKit
import Combine
import Network
import os

/// Claude Code's usage on your other computers (a Windows PC, say), for the usage page's graph:
/// a small script there (`pc/oyl-usage.ps1`, in the repository: Windows PowerShell's) reads
/// Claude Code's chats every few minutes and sends Oyl just the numbers of each reply in the last
/// 30 days (when, which model, how many tokens of each kind: never a word of what was said), over
/// your tailnet. Oyl listens for it on its tailnet address alone, so nothing on the Wi-Fi or the
/// internet can reach it, and takes it only with the code it made (in the script). Each sending
/// stands in for the last, so a Mac that slept just catches up; what's been sent is kept, for
/// after a relaunch. Priced as this Mac's are (see `ClaudePrice`), each computer's goes on its
/// account's bars, striped (see `ClaudeGraph`). Off to begin with: Other computers, in the Notch
/// section.
@MainActor
final class RemoteUsage: ObservableObject {
    static let shared = RemoteUsage()

    /// The port it listens on (the script's told it): clear of toyl's and the phone remote's.
    nonisolated static let port: UInt16 = 47681
    /// The most a sending can be (a busy month of replies is a few hundred kilobytes).
    nonisolated static let largest = 16 << 20

    /// One reply's numbers, as they're kept.
    struct Reply: Codable, Equatable, Sendable {
        let time: Date
        let model: String
        let input: Int
        let output: Int
        /// Cache writes in all, and those kept an hour.
        let writes: Int
        let hourWrites: Int
        let reads: Int
        let fast: Bool
        let searches: Int
    }

    /// One computer's: what it's called, whose account it is (by its name: "personal"), when it
    /// last sent, and its replies.
    struct Device: Codable, Equatable, Sendable {
        var name: String
        var account: String
        var heard: Date
        var replies: [Reply]
    }

    /// Each computer's, by its name.
    @Published private(set) var devices: [String: Device] = [:]
    /// Listening, and where; or why not.
    @Published private(set) var status = "Off"

    private var server: PhoneServer?
    private var bound: String?
    private var timer: Timer?
    private var observers: [Any] = []
    private var following: AnyCancellable?
    private static let log = Logger(subsystem: "local.nott", category: "remote-usage")

    private init() {}

    /// The code a sending has to carry: made the first time it's wanted, then kept.
    var code: String {
        let key = "remoteUsage.code"
        if let kept = UserDefaults.standard.string(forKey: key), kept.count >= 32 { return kept }
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let made = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(made, forKey: key)
        return made
    }

    func start() {
        load()
        following = Features.shared.follow(.remoteUsage) { [weak self] _ in self?.check() }
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            },
        ]
        // Tailscale can come up after Oyl does, or its address change: looked at again each minute.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    /// Listening on the tailnet's address while it's on and there is one; on it again if it's changed.
    private func check() {
        guard Feature.remoteUsage.isOn else {
            stopListening()
            status = "Off"
            return
        }
        let address = PhoneNetwork.tailnetAddresses().first { !$0.ipv6 }?.text
        guard address != bound || server == nil else { return }
        stopListening()
        guard let address, let host = IPv4Address(address) else {
            status = "Waiting for Tailscale"
            return
        }
        bound = address
        let code = self.code
        let server = PhoneServer(only: .ipv4(host), bodyLimit: Self.largest, timeout: 30, respond: { [weak self] request in
            self?.respond(to: request, code: code) ?? .text(503, "Not now")
        }, status: { [weak self] status in
            guard let self else { return }
            switch status {
            case .starting: self.status = "Starting"
            case .listening: self.status = "Listening on the tailnet"
            case .failed(let why):
                self.status = "Couldn't listen: " + why
                Self.log.notice("Couldn't listen for other computers' usage: \(why, privacy: .public)")
            }
        })
        server.start(port: Self.port, exactly: true)
        self.server = server
    }

    private func stopListening() {
        server?.stop()
        server = nil
        bound = nil
    }

    /// A sending: `POST /usage`, with the code; anything else turned away.
    private func respond(to request: PhoneRequest, code: String) -> PhoneResponse {
        guard request.method == "POST", request.path == "/usage" else { return .text(404, "Not found") }
        guard Self.matches(request.headers["x-oyl-code"] ?? "", code) else {
            Self.log.notice("A sending of usage with the wrong code: turned away")
            return .text(401, "Wrong code")
        }
        guard let device = Self.decode(request.body, now: Date()) else { return .text(400, "Couldn't read it") }
        devices[device.name] = device
        save()
        Self.log.notice("\(device.name, privacy: .public) sent its usage: \(device.replies.count) replies")
        return .text(200, "ok")
    }

    /// `given` against `code`, every character looked at whatever the first wrong one.
    nonisolated static func matches(_ given: String, _ code: String) -> Bool {
        let a = Array(given.utf8), b = Array(code.utf8)
        guard a.count == b.count, !b.isEmpty else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// What's sent: `{"device": "PC", "account": "personal", "models": [...], "rows": [[seconds since
    /// 1970, model's place in models, input, output, cache writes, of them kept an hour, cache reads,
    /// fast (1 or 0), web searches], ...]}`. Nil if it isn't that, or names no computer.
    nonisolated static func decode(_ data: Data, now: Date) -> Device? {
        struct Sending: Decodable {
            let device: String
            let account: String
            let models: [String]
            let rows: [[Int]]
        }
        guard let sending = try? JSONDecoder().decode(Sending.self, from: data) else { return nil }
        let name = sending.device.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40 else { return nil }
        let replies = sending.rows.compactMap { row -> Reply? in
            guard row.count >= 9, sending.models.indices.contains(row[1]), row[2...8].allSatisfy({ $0 >= 0 }) else { return nil }
            return Reply(time: Date(timeIntervalSince1970: TimeInterval(row[0])), model: sending.models[row[1]], input: row[2], output: row[3],
                         writes: row[4], hourWrites: min(row[5], row[4]), reads: row[6], fast: row[7] != 0, searches: row[8])
        }
        return Device(name: name, account: sending.account.lowercased(), heard: now, replies: replies)
    }

    /// Each computer's, as its account's share of the graph.
    func shares(now: Date = Date(), calendar: Calendar = .current) -> [TokenUsage.RemoteShare] {
        devices.values.sorted { $0.name < $1.name }.map { device in
            TokenUsage.RemoteShare(device: device.name, account: device.account,
                                   series: Self.series(device.replies, now: now, calendar: calendar))
        }
    }

    /// `replies`, priced and put by hour and day as this Mac's are.
    nonisolated static func series(_ replies: [Reply], now: Date, calendar: Calendar = .current) -> TokenUsage.Series {
        var series = TokenUsage.Series()
        for reply in replies {
            let cost = ClaudePrice.of(model: reply.model).map {
                $0.cost(input: reply.input, output: reply.output, fiveMinuteWrites: reply.writes - reply.hourWrites,
                        hourWrites: reply.hourWrites, reads: reply.reads, fast: reply.fast) + Double(reply.searches) * ClaudePrice.perSearch
            }
            TokenUsage.add(tokens: reply.input + reply.output + reply.writes, output: reply.output, cost: cost ?? 0, at: reply.time,
                           to: &series, now: now, calendar: calendar)
        }
        return series
    }

    /// "PC, 3 min ago": each computer heard from, for the settings.
    func said(now: Date = Date()) -> String {
        guard Feature.remoteUsage.isOn else { return "" }
        let heard = devices.values.sorted { $0.name < $1.name }.map { device -> String in
            let minutes = Int(now.timeIntervalSince(device.heard) / 60)
            return device.name + ", " + (minutes < 1 ? "just now" : minutes < 120 ? "\(minutes) min ago" : "\(minutes / 60) h ago")
        }
        return status + (heard.isEmpty ? ". Nothing sent yet" : ". Last heard: " + heard.joined(separator: "; "))
    }

    // MARK: Kept

    private nonisolated static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("nott/remote-usage.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.file),
              let kept = try? JSONDecoder().decode([String: Device].self, from: data) else { return }
        devices = kept
    }

    private func save() {
        let devices = self.devices
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(devices) else { return }
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.file, options: .atomic)
        }
    }
}
