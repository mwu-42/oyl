import AppKit
import Combine
import os

// MARK: - Players

/// The native players Oyl can read and control (same set NotchBox supports).
enum Player: String, CaseIterable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var bundleID: String { rawValue }

    var name: String {
        switch self {
        case .music: return "Music"
        case .spotify: return "Spotify"
        }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Distributed notifications each player posts when the track or play state changes.
    var notificationNames: [String] {
        switch self {
        case .music: return ["com.apple.Music.playerInfo", "com.apple.iTunes.playerInfo"]
        case .spotify: return ["com.spotify.client.PlaybackStateChanged"]
        }
    }

    /// Returns {state, title, artist, album, duration (s), position (s), track id, artwork url}.
    /// Every script checks `is running` first so polling never relaunches a player that just quit.
    var statusScript: String {
        switch self {
        case .music:
            return """
            if application id "com.apple.Music" is running then
                tell application id "com.apple.Music"
                    with timeout of 3 seconds
                        set s to player state as text
                        if s is "stopped" then return {s}
                        try
                            set t to current track
                            return {s, name of t, artist of t, album of t, duration of t, player position, persistent ID of t, ""}
                        end try
                        return {s}
                    end timeout
                end tell
            end if
            return {"stopped"}
            """
        case .spotify:
            return """
            if application id "com.spotify.client" is running then
                tell application id "com.spotify.client"
                    with timeout of 3 seconds
                        set s to player state as text
                        if s is "stopped" then return {s}
                        try
                            set t to current track
                            return {s, name of t, artist of t, album of t, (duration of t) / 1000, player position, id of t, artwork url of t}
                        end try
                        return {s}
                    end timeout
                end tell
            end if
            return {"stopped"}
            """
        }
    }

    static let musicArtworkScript = """
    if application id "com.apple.Music" is running then
        tell application id "com.apple.Music"
            with timeout of 5 seconds
                try
                    return raw data of artwork 1 of current track
                end try
            end timeout
        end tell
    end if
    return ""
    """

    func script(_ command: String) -> String {
        """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)" to \(command)
        end if
        """
    }
}

struct Track: Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double

    /// An audiobook rather than a song, by the look of it: one that says so (on Spotify, often a
    /// show's episode, like "Frankenstein | Audiobook by Mary Shelley" from "Classic Audiobooks
    /// Collection"), or a Spotify chapter, or an episode titled as one.
    var isAudiobook: Bool {
        if id.hasPrefix("spotify:audiobook:") || id.hasPrefix("spotify:chapter:") { return true }
        let words = "\(title) \(album)".lowercased()
        if ["audiobook", "audio book", "abridged", "narrated by"].contains(where: words.contains) { return true }
        return id.hasPrefix("spotify:episode:") && title.range(of: #"\bchapter\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Whether Spotify's really playing on this Mac, by what it says and what's heard of it. It can go
/// on saying a song's playing here while it's playing on another device (Spotify Connect: from the
/// phone, say), the song it says long gone; so it's taken at its word only while its sound's been
/// heard in the last few seconds, or for those few seconds after it says it's started (or a new
/// song has) or it's told to do something, while its sound starts.
struct Earshot {
    /// How long it can say it's playing without being heard.
    static let silence: TimeInterval = 5

    private(set) var heard = Date.distantPast
    /// What it last said: playing or not, and which song.
    private(set) var saysPlaying = false
    private var track: String?

    /// It says it's `playing` `track`, `sounding` (or not) at `now`: is it playing here?
    mutating func says(_ playing: Bool, track: String?, sounding: Bool, at now: Date = Date()) -> Bool {
        if playing, !saysPlaying || track != self.track { heard = now }
        saysPlaying = playing
        self.track = track
        return playing && hears(sounding, at: now)
    }

    /// It's `sounding` (or not) at `now`, between askings: is it still heard?
    mutating func hears(_ sounding: Bool, at now: Date = Date()) -> Bool {
        if sounding { heard = now }
        return now.timeIntervalSince(heard) < Self.silence
    }

    /// It's been told to do something: a moment for its sound to start.
    mutating func told(at now: Date = Date()) { heard = now }

    /// It's quit.
    mutating func forget() {
        saysPlaying = false
        track = nil
    }
}

/// What Spotify says of its playing in the notification it posts as that changes (a song starting,
/// a pause, a skip, a seek): the song, whether it's playing, and where it was, as it was told. It
/// says so of a song playing on another device too (the phone, over Spotify Connect), which its
/// scripting doesn't always.
struct SpotifyNotice: Sendable {
    static let name = "com.spotify.client.PlaybackStateChanged"

    var track: Track
    var playing: Bool
    var position: Double
    var at: Date

    init(track: Track, playing: Bool, position: Double, at: Date) {
        self.track = track
        self.playing = playing
        self.position = position
        self.at = at
    }

    /// From the notification's `info`, told at `at`; nil without a song in it.
    init?(_ info: [AnyHashable: Any]?, at: Date = Date()) {
        guard let info, let title = info["Name"] as? String, !title.isEmpty else { return nil }
        let artist = info["Artist"] as? String ?? "", album = info["Album"] as? String ?? ""
        let id = info["Track ID"] as? String ?? ""
        let duration = ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000
        track = Track(id: id.isEmpty ? "\(title)|\(artist)|\(album)" : id, title: title, artist: artist, album: album, duration: duration)
        playing = (info["Player State"] as? String) == "Playing"
        position = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0
        self.at = at
    }

    /// The song as it is at `now`: playing on from where it was told, or still paused there. Nil
    /// once it would be well past its end with no word since (it's stopped somewhere, unsaid).
    func status(at now: Date) -> PlayerStatus? {
        let position = playing ? self.position + now.timeIntervalSince(at) : self.position
        guard track.duration <= 0 || position <= track.duration + 3 else { return nil }
        return PlayerStatus(isPlaying: playing, track: track, position: track.duration > 0 ? min(position, track.duration) : position,
                            artworkURL: nil)
    }
}

struct PlayerStatus: Sendable {
    var isPlaying: Bool
    var track: Track?
    var position: Double
    var artworkURL: URL?

    static func parse(_ list: NSAppleEventDescriptor) -> PlayerStatus? {
        guard list.numberOfItems >= 1 else { return nil }
        func text(_ index: Int) -> String {
            guard let item = list.atIndex(index), !item.isMissingValue else { return "" }
            return item.stringValue ?? ""
        }
        func number(_ index: Int) -> Double {
            guard let item = list.atIndex(index), !item.isMissingValue else { return 0 }
            return item.doubleValue
        }

        var status = PlayerStatus(isPlaying: text(1) == "playing", track: nil, position: 0, artworkURL: nil)
        let title = text(2)
        guard list.numberOfItems >= 8, !title.isEmpty else { return status }

        let artist = text(3), album = text(4), id = text(7)
        status.track = Track(id: id.isEmpty ? "\(title)|\(artist)|\(album)" : id,
                             title: title, artist: artist, album: album, duration: number(5))
        status.position = number(6)
        status.artworkURL = URL(string: text(8))
        return status
    }
}

private extension NSAppleEventDescriptor {
    /// AppleScript's `missing value` arrives as typeType 'type' holding 'msng'.
    var isMissingValue: Bool { descriptorType == 0x7479_7065 && typeCodeValue == 0x6D73_6E67 }
}

// MARK: - AppleScript

/// Runs AppleScript off the main thread. Scripts run one at a time, in submission order, so a
/// status query sent after a command always sees that command's result.
final class ScriptRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oyl.AppleScript", qos: .userInitiated)
    private var compiled: [String: NSAppleScript] = [:]

    func run<T: Sendable>(_ source: String, cache: Bool = true,
                          _ transform: @escaping @Sendable (NSAppleEventDescriptor) -> T?) async -> T? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.execute(source, cache: cache).flatMap(transform))
            }
        }
    }

    func send(_ source: String, cache: Bool) {
        queue.async { _ = self.execute(source, cache: cache) }
    }

    private func execute(_ source: String, cache: Bool) -> NSAppleEventDescriptor? {
        guard let script = compiled[source] ?? NSAppleScript(source: source) else { return nil }
        if cache { compiled[source] = script }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}

// MARK: - Now playing

@MainActor
final class NowPlaying: ObservableObject {
    @Published private(set) var player: Player?
    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false
    /// The song's playing (or paused) on another device, as Spotify tells: the phone, say, over
    /// Spotify Connect. Nothing's heard of it here, so there's no sound to analyze.
    @Published private(set) var isElsewhere = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: NSColor = .white
    /// A few of the artwork's colors, the most of it first (Midnight Oyl's galaxy under the wave).
    @Published private(set) var palette: [NSColor] = []
    /// The song's synced lyrics; nil while they're being looked up, or when there are none.
    @Published private(set) var lyrics: Lyrics?
    /// Everyone a song on Spotify is by ("A, B"), once looked up (`SpotifyCredits`): the player
    /// says only the first. The track keeps that one, which its lyrics are looked up by.
    @Published private(set) var credit: Credit?
    // Playback position is reported once a second; views interpolate from this anchor.
    @Published private(set) var anchorPosition: Double = 0
    @Published private(set) var anchorDate = Date()

    let spectrum = AudioSpectrum()
    /// The Mac's volume, which the notch's volume controls turn (rather than the player's own).
    let output = SystemVolume()

    private static let restartsAfter = 10.0  // seconds in, after which ⏮ restarts the song

    private let runner = ScriptRunner()
    private var notificationObserver: DistributedObserver?
    private var timer: Timer?
    private var ticks = 0
    private var refreshing = false
    private var refreshQueued = false
    private var lastCommand = Date.distantPast
    private var emptyPolls = 0
    private var lastActive: Player?
    private var artworkKey: String?
    private var artworkTask: Task<Void, Never>?
    private var artworkCache: [String: Artwork] = [:]

    /// A song's cover, made small (it's never shown more than 94 points across, so 256 pixels is
    /// sharp anywhere), and its colors: worked out off the main thread, the once a song.
    struct Artwork: @unchecked Sendable {
        let image: NSImage
        let accent: NSColor
        let palette: [NSColor]

        /// Shown at most this many pixels across.
        nonisolated static let largest = 256

        nonisolated init?(data: Data) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: Self.largest,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
            self.image = image
            accent = ArtworkPalette.accent(of: image) ?? .white
            palette = ArtworkPalette.palette(of: image)
        }
    }
    private var lyricsTask: Task<Void, Never>?
    /// Each song looked up, and when: none found is asked after again an hour on (lyrics are
    /// added to LRCLIB all the time, a new song's soon after it's out); no answer, next it plays.
    private var lyricsCache: [String: (lyrics: Lyrics?, at: Date)] = [:]
    private var creditTask: Task<Void, Never>?
    private var creditCache: [String: String] = [:]

    /// Everyone a song's by, as `credit` says.
    struct Credit: Equatable {
        let trackID: String
        let artists: String
    }

    /// Who `track` is by: all its artists once they're known, till then (and for anything they
    /// aren't looked up for) whoever the player says.
    func artist(of track: Track) -> String {
        if let credit, credit.trackID == track.id { return credit.artists }
        return track.artist
    }
    private var analyzing: AnyCancellable?
    /// Whether Spotify's playing here, or only says so (playing on another device).
    private var spotify = Earshot()
    /// What Spotify last told of its playing, and when its sound was last heard here: told since,
    /// with nothing heard, it's playing elsewhere, as told.
    private var spotifyNotice: SpotifyNotice?
    private var spotifySounded = Date.distantPast

    init() {
        // The visualizer turned on or off: its sound's analyzed, or not, straight away.
        analyzing = Features.shared.changed
            .filter { $0.0 == .visualizer }
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.spectrum.follow(self.heard)
                }
            }
        notificationObserver = DistributedObserver { [weak self] name, userInfo in
            let playing = (userInfo?["Player State"] as? String) == "Playing"
            let notice = name == SpotifyNotice.name ? SpotifyNotice(userInfo) : nil
            MainActor.assumeIsolated {
                guard let self else { return }
                if let notice { self.spotifyNotice = notice }
                if playing, let player = Player.allCases.first(where: { $0.notificationNames.contains(name) }) {
                    self.lastActive = player
                }
                self.refresh()
            }
        }
        notificationObserver?.observe(Player.allCases.flatMap(\.notificationNames))

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.2
        refresh()
    }

    func position(at date: Date) -> Double {
        guard let track else { return 0 }
        var position = anchorPosition
        if isPlaying { position += date.timeIntervalSince(anchorDate) }
        if track.duration > 0 { position = min(position, track.duration) }
        return max(position, 0)
    }

    // MARK: Controls

    /// The player to listen to for the spectrum: the one playing, here (not on another device,
    /// where there's nothing to hear), with the visualizer on.
    private var heard: Player? { isPlaying && !isElsewhere && Feature.visualizer.isOn ? player : nil }

    func togglePlayPause() {
        guard let player else { return }
        setAnchor(position(at: Date()))
        isPlaying.toggle()
        spectrum.follow(heard)
        // What the button shows, not a toggle: Spotify can say it's playing a song that's really
        // playing on another device, which toggling would pause there.
        perform(isPlaying ? "play" : "pause", on: player)
    }

    func next() {
        guard let player else { return }
        spectrum.easeNextChange()
        perform("next track", on: player)
    }

    /// Spotify's own volume, 0 to 100, apart from the Mac's (which the notch's turns).
    func spotifyVolume() async -> Int? {
        await runner.run(Player.spotify.script("get sound volume")) { Int($0.int32Value) }
    }

    func setSpotifyVolume(_ volume: Int) {
        runner.send(Player.spotify.script("set sound volume to \(min(max(volume, 0), 100))"), cache: false)
    }

    /// Back to the start of the song, or to the song before if this one's only just begun.
    func previous() {
        guard let player else { return }
        guard position(at: Date()) <= Self.restartsAfter else {
            seek(to: 0)
            return
        }
        spectrum.easeNextChange()
        // Spotify's `previous track` restarts a song that's a few seconds in, so start it from 0.
        if player == .spotify { perform("set player position to 0", on: player) }
        perform("previous track", on: player)
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        setAnchor(seconds)
        spectrum.easeNextChange()
        perform(String(format: "set player position to %.2f", seconds), on: player, cache: false)
    }

    /// The player that's playing, brought to the front.
    func showPlayer() {
        guard let player, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    private func perform(_ command: String, on player: Player, cache: Bool = true) {
        lastCommand = Date()
        if player == .spotify { spotify.told() }
        runner.send(player.script(command), cache: cache)
        refresh()
    }

    // MARK: Polling

    /// The song is on screen, where its progress bar and lyrics follow the position closely.
    var onScreen = false {
        didSet { if onScreen, !oldValue { refresh() } }
    }

    /// Nothing that shows the song can be seen (the lid's shut): the player's asked about it only
    /// now and then, and its sound isn't analyzed.
    var resting = false {
        didSet {
            spectrum.resting = resting
            if !resting, oldValue { refresh() }
        }
    }

    private func tick() {
        ticks += 1
        // Notifications cover track and play-state changes; polling keeps the position honest.
        // Asking the player costs more than anything else here, so it's once a second only while
        // the song's on screen, every few seconds otherwise, less often still with nothing playing,
        // and only twice a minute with nothing to be seen at all.
        let every = resting ? 30 : isPlaying ? (onScreen ? 1 : 5) : 8
        if ticks % every == 0 { refresh(tick: true) }
        // Spotify saying it's playing, or playing elsewhere, listened for between askings: gone
        // quiet here (its playing moved to another device), or heard (moved back).
        if player == .spotify, spotify.saysPlaying || isElsewhere, !resting {
            let sounding = AudioProcess.isMakingSound(Player.spotify.bundleID)
            if sounding { spotifySounded = Date() }
            if isElsewhere ? sounding : spotify.hears(sounding) != isPlaying { refresh() }
        }
    }

    /// What's playing, asked of the players. On the clock's ticks while one's playing, only that
    /// one's asked (an idle Music, say, isn't woken every few seconds for nothing): a player that
    /// starts, or one that stops, says so itself (its notification), and every player's asked then.
    func refresh(tick: Bool = false) {
        guard !refreshing else {
            refreshQueued = true
            return
        }
        let running = tick && isPlaying && player?.isRunning == true ? [player].compactMap { $0 } : Player.allCases.filter(\.isRunning)
        guard !running.isEmpty else {
            apply([:])
            return
        }

        refreshing = true
        let startedAt = Date()
        Task {
            var statuses: [Player: PlayerStatus] = [:]
            for player in running {
                statuses[player] = await runner.run(player.statusScript) { PlayerStatus.parse($0) }
            }
            refreshing = false
            // A poll that started before a command would undo its optimistic update.
            if startedAt >= lastCommand {
                apply(statuses)
            } else {
                refreshQueued = true
            }
            if refreshQueued {
                refreshQueued = false
                refresh()
            }
        }
    }

    private func apply(_ statuses: [Player: PlayerStatus]) {
        var statuses = statuses
        // Spotify's playing here only if it's heard here; told since it last was, of a song
        // playing (or paused) with nothing heard, that's on another device, as it told.
        var elsewhere = false
        if var status = statuses[.spotify] {
            let now = Date(), sounding = AudioProcess.isMakingSound(Player.spotify.bundleID)
            if sounding { spotifySounded = now }
            if !sounding, let notice = spotifyNotice, notice.at > spotifySounded, let told = notice.status(at: now) {
                status = told
                elsewhere = true
            } else {
                status.isPlaying = spotify.says(status.isPlaying, track: status.track?.id, sounding: status.isPlaying && sounding)
            }
            statuses[.spotify] = status
        } else if !Player.spotify.isRunning {
            spotify.forget()
            spotifyNotice = nil
        }
        let order = [player, lastActive].compactMap { $0 } + Player.allCases
        let chosen = order.first { statuses[$0]?.track != nil && statuses[$0]?.isPlaying == true }
            ?? order.first { statuses[$0]?.track != nil }

        guard let chosen, let status = statuses[chosen], let newTrack = status.track else {
            // Players can report "no track" for a moment between songs.
            emptyPolls += 1
            if statuses.isEmpty || emptyPolls >= 2 { clear() }
            return
        }
        emptyPolls = 0
        if status.isPlaying { lastActive = chosen }
        let away = elsewhere && chosen == .spotify
        if away != isElsewhere { isElsewhere = away }

        let predicted = position(at: Date())
        let trackChanged = chosen != player || newTrack.id != track?.id
        let stateChanged = status.isPlaying != isPlaying

        if chosen != player { player = chosen }
        if newTrack != track { track = newTrack }
        if stateChanged { isPlaying = status.isPlaying }
        if trackChanged || stateChanged || abs(predicted - status.position) > (status.isPlaying ? 1.5 : 0.25) {
            setAnchor(status.position)
        }
        if trackChanged {
            loadArtwork(for: chosen, track: newTrack, url: status.artworkURL)
            loadLyrics(for: newTrack)
            loadCredit(for: chosen, track: newTrack)
            // Covers skips made in the player itself, and one song running into the next.
            spectrum.easeNextChange()
        }
        spectrum.follow(heard)
    }

    private func clear() {
        spectrum.follow(nil)
        if isElsewhere { isElsewhere = false }
        guard player != nil || track != nil else { return }
        artworkTask?.cancel()
        artworkKey = nil
        lyricsTask?.cancel()
        lyrics = nil
        creditTask?.cancel()
        credit = nil
        player = nil
        track = nil
        isPlaying = false
        artwork = nil
        accent = .white
        palette = []
    }

    private func setAnchor(_ position: Double) {
        anchorPosition = position
        anchorDate = Date()
    }

    // MARK: Lyrics

    /// Looked up once per song, as it starts, so it's known up front whether there are any.
    private func loadLyrics(for track: Track) {
        guard lyrics?.trackID != track.id else { return }
        lyricsTask?.cancel()
        lyrics = nil
        if let cached = lyricsCache[track.id], cached.lyrics != nil || Date().timeIntervalSince(cached.at) < 3600 {
            lyrics = cached.lyrics
            return
        }
        lyricsTask = Task {
            let lookup = await Lyrics.fetch(track)
            guard !Task.isCancelled, self.track?.id == track.id else { return }
            if lyricsCache.count > 200 { lyricsCache.removeAll() }
            switch lookup {
            case .found(let found):
                lyricsCache[track.id] = (found, Date())
                lyrics = found
            case .none:
                lyricsCache[track.id] = (nil, Date())
            case .failed:
                break
            }
        }
    }

    // MARK: Artists

    /// A song on Spotify's artists, looked up once each as it starts (Music already says them
    /// all). One not found is asked after again next time it plays.
    private func loadCredit(for player: Player, track: Track) {
        guard credit?.trackID != track.id else { return }
        creditTask?.cancel()
        if credit != nil { credit = nil }
        guard player == .spotify, SpotifyCredits.song(track.id) != nil else { return }
        if let cached = creditCache[track.id] {
            credit = Credit(trackID: track.id, artists: cached)
            return
        }
        creditTask = Task {
            guard let names = await SpotifyCredits.artists(of: track.id),
                  !Task.isCancelled, self.track?.id == track.id else { return }
            let artists = SpotifyCredits.credit(names)
            if creditCache.count > 200 { creditCache.removeAll() }
            creditCache[track.id] = artists
            credit = Credit(trackID: track.id, artists: artists)
        }
    }

    // MARK: Artwork

    private func loadArtwork(for player: Player, track: Track, url: URL?) {
        let key = player.rawValue + "|" + track.id
        guard key != artworkKey else { return }
        artworkKey = key
        artworkTask?.cancel()
        if let cached = artworkCache[key] {
            setArtwork(cached)
            return
        }


        artworkTask = Task {
            var data: Data?
            switch player {
            case .spotify:
                if let url { data = try? await URLSession.shared.data(from: url).0 }
                // A song switched to its music video is shown with a still from the video: its own
                // cover's put in the notch instead (the video plays on in Spotify).
                let shown = SpotifyCover.Look(url: url, data: data, of: track.id)
                if !shown.isCover {
                    let cover = await SpotifyCover.cover(of: track.id)
                    guard !Task.isCancelled, artworkKey == key else { return }
                    data = cover ?? (shown.isSquare ? data : nil)
                    SpotifyCover.log.notice("""
                        \(SpotifyCover.kind(of: track.id), privacy: .public) shown with \(shown, privacy: .public): \
                        \(cover == nil ? "no cover found" : "its cover instead", privacy: .public)
                        """)
                }
            case .music:
                data = await runner.run(Player.musicArtworkScript) { $0.data.count > 64 ? $0.data : nil }
            }
            guard !Task.isCancelled, artworkKey == key else { return }
            // Made small, and its colors read, off the main thread.
            let made = await Task.detached(priority: .userInitiated) { data.flatMap(Artwork.init(data:)) }.value
            guard !Task.isCancelled, artworkKey == key else { return }
            if let made {
                if artworkCache.count > 40 { artworkCache.removeAll() }
                artworkCache[key] = made
            }
            setArtwork(made)
        }
    }

    private func setArtwork(_ art: Artwork?) {
        artwork = art?.image
        accent = art?.accent ?? .white
        palette = art?.palette ?? []
    }
}

/// Distributed notifications must be delivered immediately: AppKit suspends them while the app
/// is inactive, and an accessory app like this one is never active.
private final class DistributedObserver: NSObject {
    private let handler: (String, [AnyHashable: Any]?) -> Void

    init(handler: @escaping (String, [AnyHashable: Any]?) -> Void) {
        self.handler = handler
    }

    func observe(_ names: [String]) {
        for name in names {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(receive(_:)), name: Notification.Name(name),
                object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    @objc private func receive(_ notification: Notification) {
        handler(notification.name.rawValue, notification.userInfo)
    }
}

// MARK: - Spotify's covers

/// A song's own cover on Spotify. Its scripting gives the artwork it's showing, which for a song
/// switched to its music video is a still from the video, not the cover; so then the cover's
/// asked of Spotify by the song's ID (its oEmbed, which needs no signing in). What it was shown
/// with, and what's put in its place, is logged (`log show --predicate 'subsystem == "local.nott"'`),
/// though never which song.
enum SpotifyCover {
    static let log = Logger(subsystem: "local.nott", category: "covers")

    /// An album's cover on Spotify's image CDN is named starting with this, then its size.
    static let named = "ab67616d"
    /// The sizes in a cover's name: 300 points square (oEmbed's), and 640.
    static let small = "00001e02", large = "0000b273"

    /// What it's showing: a picture by its name and size, if any.
    struct Look: CustomStringConvertible {
        var name: String?
        var size: CGSize?
        /// Of a song (not an episode, say).
        var isTrack: Bool

        init(url: URL?, data: Data?, of id: String) {
            name = url?.lastPathComponent
            if let data, let image = NSBitmapImageRep(data: data) {
                size = CGSize(width: image.pixelsWide, height: image.pixelsHigh)
            }
            isTrack = id.hasPrefix("spotify:track:")
        }

        var isSquare: Bool {
            guard let size, size.width > 0, size.height > 0 else { return false }
            return abs(size.width / size.height - 1) < 0.02
        }

        /// The cover, as it should be: square, and a song's named as an album's (an episode's,
        /// say, is its show's).
        var isCover: Bool { isSquare && (!isTrack || name?.hasPrefix(SpotifyCover.named) == true) }

        /// Just enough to tell a cover from a video's still: the start of its name, and its size.
        var description: String {
            guard let size else { return "nothing" }
            return "\(name.map { String($0.prefix(16)) } ?? "?") \(Int(size.width))×\(Int(size.height))"
        }
    }

    /// The ID's kind ("spotify:track"), without the song.
    static func kind(of id: String) -> String { id.split(separator: ":").prefix(2).joined(separator: ":") }

    /// The cover's address in Spotify's `oEmbed` answer, at 640 points.
    static func address(in oEmbed: Data) -> URL? {
        guard let answer = try? JSONSerialization.jsonObject(with: oEmbed) as? [String: Any],
              var address = answer["thumbnail_url"] as? String else { return nil }
        if let name = address.split(separator: "/").last, name.hasPrefix(named + small) {
            address = address.replacingOccurrences(of: named + small, with: named + large)
        }
        return URL(string: address)
    }

    /// The cover of the song (or whatever it is) with Spotify ID `id`, or nil.
    static func cover(of id: String) async -> Data? {
        guard id.hasPrefix("spotify:"), !id.hasPrefix("spotify:local:"),
              var lookup = URLComponents(string: "https://open.spotify.com/oembed") else { return nil }
        lookup.queryItems = [URLQueryItem(name: "url", value: id)]
        guard let url = lookup.url, let (answer, _) = try? await URLSession.shared.data(from: url),
              let address = address(in: answer), let (cover, _) = try? await URLSession.shared.data(from: address),
              Look(url: address, data: cover, of: "").isSquare else { return nil }
        return cover
    }
}

/// Everyone a song on Spotify is by. Its scripting, and the notice it posts, give only the first
/// of them, so they're read off the song's embed page on open.spotify.com (the player a site puts
/// a song in), which says them all, in Spotify's order, in the data it's drawn from. Only for a
/// song (not an episode, an audiobook's chapter or a local file); the song's ID is all that's sent,
/// to Spotify, which knows what's playing already.
enum SpotifyCredits {
    /// The bare ID of the song with Spotify ID `id` ("spotify:track:…"), if it's one that can be
    /// looked up: Spotify's 22 letters and digits.
    static func song(_ id: String) -> String? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "spotify", parts[1] == "track", parts[2].count == 22,
              parts[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return String(parts[2])
    }

    /// The artists on the embed page `page` of the song `id`, in its order, each once; nil if it
    /// isn't that song's page, or says none.
    static func artists(inEmbed page: Data, of id: String) -> [String]? {
        guard let html = String(data: page, encoding: .utf8),
              let open = html.range(of: #"<script[^>]*\bid="__NEXT_DATA__"[^>]*>"#, options: .regularExpression),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let data = try? JSONSerialization.jsonObject(with: Data(html[open.upperBound..<close.lowerBound].utf8)),
              let entity = dig(data, "props", "pageProps", "state", "data", "entity") as? [String: Any],
              entity["uri"] as? String == id,
              let artists = entity["artists"] as? [[String: Any]] else { return nil }
        var names: [String] = []
        for artist in artists {
            guard let name = (artist["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, !names.contains(name) else { continue }
            names.append(name)
        }
        return names.isEmpty ? nil : names
    }

    /// As Spotify lists them: "A, B".
    static func credit(_ names: [String]) -> String { names.joined(separator: ", ") }

    /// Everyone the song with Spotify ID `id` is by, or nil (not a song, or not found).
    static func artists(of id: String) async -> [String]? {
        guard let song = song(id), let url = URL(string: "https://open.spotify.com/embed/track/\(song)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (page, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return artists(inEmbed: page, of: id)
    }

    private static func dig(_ value: Any, _ keys: String...) -> Any? {
        keys.reduce(value as Any?) { ($0 as? [String: Any])?[$1] }
    }
}

// MARK: - Artwork color

enum ArtworkPalette {
    /// A bright color pulled from the artwork, used to tint the spectrum and glow.
    static func accent(of image: NSImage) -> NSColor? {
        guard let pixels = pixels(of: image, side: 12) else { return nil }

        // Weight vivid pixels heavily so a colorful detail wins over a dull background.
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let maxComponent = max(r, g, b), minComponent = min(r, g, b)
            let saturation = maxComponent > 0 ? (maxComponent - minComponent) / maxComponent : 0
            let weight = pow(saturation * maxComponent, 2) + 0.01
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }

        return brightened(NSColor(srgbRed: red / total, green: green / total, blue: blue / total, alpha: 1))
    }

    /// A few of the artwork's colors, up to `count`, the most of it first: its vivid pixels
    /// gathered by hue (twelve round the wheel, weighed as `accent` weighs them), each gathering's
    /// average, brightened as the accent is. Hues next to one taken, or too slight to see, are
    /// passed over; a gray cover gives just its accent.
    static func palette(of image: NSImage, count: Int = 4) -> [NSColor] {
        guard let pixels = pixels(of: image, side: 16) else { return [] }
        var hues = [(red: Double, green: Double, blue: Double, weight: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            guard saturation > 0.15, brightness > 0.15 else { continue }
            let weight = pow(Double(saturation * brightness), 2), slot = Int(hue * 12) % 12
            hues[slot].red += r * weight
            hues[slot].green += g * weight
            hues[slot].blue += b * weight
            hues[slot].weight += weight
        }
        let total = hues.map(\.weight).reduce(0, +)
        var taken: [Int] = []
        for slot in hues.indices.sorted(by: { hues[$0].weight > hues[$1].weight }) where hues[slot].weight > total * 0.05 {
            guard !taken.contains(where: { min(abs($0 - slot), 12 - abs($0 - slot)) <= 1 }) else { continue }
            taken.append(slot)
            if taken.count == count { break }
        }
        let colors = taken.map { slot in
            let hue = hues[slot]
            return brightened(NSColor(srgbRed: hue.red / hue.weight, green: hue.green / hue.weight, blue: hue.blue / hue.weight, alpha: 1))
        }
        if colors.isEmpty, let accent = accent(of: image) { return [accent] }
        return colors
    }

    /// Bright enough to show on the black, and not quite at full saturation.
    private static func brightened(_ color: NSColor) -> NSColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return NSColor(hue: hue, saturation: min(saturation, 0.8), brightness: max(brightness, 0.85), alpha: 1)
    }

    /// The artwork shrunk to `side` pixels square, as RGBA bytes.
    private static func pixels(of image: NSImage, side: Int) -> [UInt8]? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}
