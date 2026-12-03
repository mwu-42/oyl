import AppKit
import CryptoKit
import Network
import os
import Security

/// What Spotify's playing, and the next two in its queue, for the up-next panel (see `UpNext`):
/// Spotify's own scripting has no queue, so it's read from Spotify's Web API (`/me/player/queue`),
/// with your sign-in. That's a Spotify developer app of your own (its client ID pasted into Oyl;
/// Spotify requires its owner have Premium) and a sign-in once in the browser, by PKCE (no secret):
/// Spotify sends the browser back to Oyl on this Mac alone, 127.0.0.1, where Oyl listens only for
/// those few minutes. The refresh token's kept in a file only you can read (each new one as it comes), the
/// access token only in memory; none of them is ever logged. Read once a song changes (so it's
/// there as the panel comes out), and again as the panel comes out if that was a while ago.
@MainActor
final class SpotifyQueue: ObservableObject {
    static let shared = SpotifyQueue()

    /// A song (or an episode): its Spotify URI, title, who it's by, and its cover.
    struct Item: Equatable, Identifiable, Sendable {
        let uri: String
        let title: String
        let by: String
        let cover: URL?
        var id: String { uri }
    }

    enum Status: Equatable {
        case notConnected, connecting, connected
        case failed(String)
    }

    @Published private(set) var current: Item?
    @Published private(set) var next: [Item] = []
    @Published private(set) var covers: [URL: NSImage] = [:]
    @Published private(set) var status: Status = .notConnected

    /// Where Spotify sends the browser back to, which the app's settings on Spotify's dashboard
    /// must list exactly. (Clear of the phone remote's 47640, toyl's 47650 and the PC's 47681.)
    nonisolated static let port: UInt16 = 47690
    nonisolated static let redirect = "http://127.0.0.1:47690/spotify"
    nonisolated static let scopes = "user-read-currently-playing user-read-playback-state"
    nonisolated static let clientIDKey = "spotify.clientID"
    /// Read again as the panel comes out if what's read is older than this.
    static let stale: TimeInterval = 30

    var clientID: String? { UserDefaults.standard.string(forKey: Self.clientIDKey).flatMap { $0.isEmpty ? nil : $0 } }

    private var accessToken: String?
    private var expires = Date.distantPast
    private var server: PhoneServer?
    private var waiting: (verifier: String, state: String)?
    private var giveUp: DispatchWorkItem?
    private(set) var readAt: Date?
    private var reading = false
    private var holdOff: Date?
    private static let log = Logger(subsystem: "local.nott", category: "spotify")

    private init() {}

    /// Connected already, if a sign-in's kept (looked at only as Oyl starts, never in a test).
    func start() {
        if status == .notConnected, clientID != nil, SpotifyToken.read() != nil { status = .connected }
    }

    // MARK: Signing in

    /// The browser to Spotify's sign-in for `clientID`'s app; back on this Mac, signed in.
    func connect(clientID: String) {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        UserDefaults.standard.set(id, forKey: Self.clientIDKey)
        let verifier = Self.randomString(64), state = Self.randomString(24)
        waiting = (verifier, state)
        status = .connecting
        server?.stop()
        let server = PhoneServer(only: .ipv4(.loopback), respond: { [weak self] request in
            self?.called(request) ?? .text(404, "not found")
        }, status: { [weak self] status in
            if case .failed(let why) = status { self?.status = .failed("couldn't listen for Spotify's sign-in: \(why)") }
        })
        server.start(port: Self.port, exactly: true)
        self.server = server
        // Only for a few minutes.
        giveUp?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.status == .connecting else { return }
                self.stopListening()
                self.status = .failed("Spotify's sign-in wasn't finished")
            }
        }
        giveUp = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: work)
        if let url = Self.authorizeURL(clientID: id, challenge: Self.challenge(for: verifier), state: state) {
            NSWorkspace.shared.open(url)
        }
    }

    func disconnect() {
        SpotifyToken.write(nil)
        accessToken = nil
        current = nil
        next = []
        covers = [:]
        status = .notConnected
    }

    private func stopListening() {
        server?.stop()
        server = nil
        waiting = nil
        giveUp?.cancel()
        giveUp = nil
    }

    /// Spotify sending the browser back: its code, if it's for the sign-in begun here.
    private func called(_ request: PhoneRequest) -> PhoneResponse {
        guard request.path.hasPrefix("/spotify") else { return .text(404, "not found") }
        guard let waiting, request.query["state"] == waiting.state else {
            return .text(400, "this isn't the sign-in Oyl began; try connecting again from Oyl's settings")
        }
        defer { stopListening() }
        guard let code = request.query["code"] else {
            status = .failed("Spotify said no: \(request.query["error"] ?? "no code")")
            return .text(200, "Spotify didn't let Oyl in (\(request.query["error"] ?? "no code")). You can close this tab.")
        }
        let verifier = waiting.verifier
        Task { await self.exchange(code: code, verifier: verifier) }
        return .text(200, "Oyl's connected to Spotify. You can close this tab.")
    }

    private func exchange(code: String, verifier: String) async {
        guard let clientID else { return }
        let form = ["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                    "client_id": clientID, "code_verifier": verifier]
        if await token(form) {
            status = .connected
            Self.log.notice("Connected to Spotify")
            refresh(force: true)
        } else if status != .connected {
            status = .failed("couldn't finish signing in to Spotify")
        }
    }

    /// A new access token for the refresh token kept.
    private func renew() async -> Bool {
        guard let clientID, let refresh = SpotifyToken.read() else { return false }
        return await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
    }

    /// A token asked for with `form`; the access token kept, and a new refresh token if one came.
    private func token(_ form: [String: String]) async -> Bool {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncoded(form).utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { return false }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard http.statusCode == 200, let access = json["access_token"] as? String else {
            if json["error"] as? String == "invalid_grant" {
                // Revoked or run out (they last six months): to be connected again.
                SpotifyToken.write(nil)
                status = .failed("Spotify's sign-in ran out: connect again")
            }
            Self.log.notice("Spotify's token: \(http.statusCode, privacy: .public)")
            return false
        }
        accessToken = access
        expires = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        if let refresh = json["refresh_token"] as? String { SpotifyToken.write(refresh) }
        return true
    }

    // MARK: Reading the queue

    /// Read the queue (again, if `force` or it's gone stale), while connected.
    func refresh(force: Bool = false) {
        guard status == .connected, !reading else { return }
        if !force, let readAt, Date().timeIntervalSince(readAt) < Self.stale { return }
        if let holdOff, holdOff > Date() { return }
        reading = true
        Task {
            await read()
            reading = false
        }
    }

    private func read(again: Bool = true) async {
        if accessToken == nil || expires < Date() {
            guard await renew() else { return }
        }
        guard let token = accessToken, let url = URL(string: "https://api.spotify.com/v1/me/player/queue") else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200:
            readAt = Date()
            guard let read = Self.parse(data) else { return }
            if read.current != current { current = read.current }
            let upcoming = Array(read.next.prefix(2))
            if upcoming != next { next = upcoming }
            loadCovers()
        case 401 where again:
            accessToken = nil
            await self.read(again: false)
        case 204:
            // Nothing playing anywhere.
            readAt = Date()
            current = nil
            next = []
        case 429:
            let wait = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            holdOff = Date().addingTimeInterval(wait)
        case 403:
            status = .failed("Spotify said no (the app's owner needs Premium, and you need to be on its users list)")
        default:
            Self.log.notice("Spotify's queue: \(http.statusCode, privacy: .public)")
        }
    }

    private func loadCovers() {
        // Only those still showing (it'd otherwise grow by a few covers a song for good).
        let wanted = Set(([current] + next).compactMap { $0?.cover })
        if covers.keys.contains(where: { !wanted.contains($0) }) { covers = covers.filter { wanted.contains($0.key) } }
        for url in wanted where covers[url] == nil {
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return }
                covers[url] = image
            }
        }
    }

    // MARK: Pieces (each its own, to be tried)

    /// What's playing and what's queued after it, from the queue's answer.
    nonisolated static func parse(_ data: Data) -> (current: Item?, next: [Item])? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let current = (json["currently_playing"] as? [String: Any]).flatMap(item)
        let queue = (json["queue"] as? [[String: Any]] ?? []).compactMap(item)
        return (current, queue)
    }

    /// A track's or an episode's title, who it's by (its artists, or its show), and its cover:
    /// the smallest at least `coverSize` across (they come widest first), else the biggest.
    nonisolated static func item(_ json: [String: Any]) -> Item? {
        guard let uri = json["uri"] as? String, let title = json["name"] as? String else { return nil }
        let artists = (json["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let by = artists.isEmpty ? ((json["show"] as? [String: Any])?["name"] as? String ?? "") : artists.joined(separator: ", ")
        let images = ((json["album"] as? [String: Any])?["images"] as? [[String: Any]]) ?? (json["images"] as? [[String: Any]]) ?? []
        let fitting = images.last { ($0["width"] as? Double ?? 0) >= coverSize } ?? images.first
        return Item(uri: uri, title: title, by: by, cover: (fitting?["url"] as? String).flatMap(URL.init(string:)))
    }

    /// The cover's width wanted, in pixels (the biggest row's, on a Retina screen).
    nonisolated static let coverSize: Double = 120

    nonisolated static func authorizeURL(clientID: String, challenge: String, state: String) -> URL? {
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")
        parts?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
        ]
        return parts?.url
    }

    /// PKCE's S256: the verifier hashed with SHA-256, in base64url without padding.
    nonisolated static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    nonisolated static func formEncoded(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    /// Random letters, digits and PKCE's other unreserved characters.
    nonisolated static func randomString(_ count: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return String(bytes.map { letters[Int($0) % letters.count] })
    }
}

/// Spotify's refresh token, in a file of Oyl's own that only you can read (Application Support,
/// 0600). Not the Keychain: Oyl's signed with a certificate of its own, so the Keychain took each
/// new build for another app and asked for it every time.
enum SpotifyToken {
    nonisolated static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("nott", isDirectory: true).appendingPathComponent("spotify-token")
    }

    static func read(from file: URL = file) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    /// Kept (in place of what was), or taken away (nil).
    static func write(_ token: String?, to file: URL = file) {
        let files = FileManager.default
        guard let token else {
            try? files.removeItem(at: file)
            return
        }
        try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Made only you can read before anything's in it.
        if !files.fileExists(atPath: file.path) { files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: Data(token.utf8))
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
