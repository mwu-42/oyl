import AppKit
import Photos
import os

/// What's been saved into the Photos library from other apps, for the Recently Saved shelf: from
/// Messages (Add to Photos Library, Save Photo), Safari and the like, here or on an iPhone, but not
/// what a camera took or a screenshot. Each is copied out of the library into Oyl's own folder,
/// so it's a file like everything else on the shelf, to drag into another app.
///
/// One saved from Messages (one of Shared with You's, saved to the library) is copied into
/// Downloads as well, once, if that's on (`Feature.messagesToDownloads`): only what's saved from
/// when it's on, and then it's on the shelf from Downloads, not twice.
///
/// Photos says who brought each in, though not publicly: as forensic research on its database has
/// it, 1 and 2 are the iPhone's cameras, the rest apps. Where it doesn't say, something's taken to
/// have been saved if it was added well after it was made, as nothing a camera takes is.
@MainActor
final class SavedPhotos: NSObject, PHPhotoLibraryChangeObserver {
    /// The newest saved, as files, newest first, once they've been copied out.
    var changed: ([Shelf.Item]) -> Void = { _ in }

    /// As many as the shelf shows.
    nonisolated static let most = 12
    /// How long ago it can have been saved to count.
    nonisolated static let within: TimeInterval = 30 * 24 * 3600
    nonisolated static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Oyl/Saved Photos", isDirectory: true)

    /// Looked at one at a time, so nothing's copied into Downloads twice.
    nonisolated private static let queue = DispatchQueue(label: "oyl.SavedPhotos", qos: .utility)
    nonisolated private static let sinceKey = "messagesToDownloads.since"
    nonisolated private static let copiedKey = "messagesToDownloads.copied"
    /// Asked for once, from before it was on too: the newest this many photos saved from Messages
    /// (`defaults write local.nott messagesToDownloads.newest -int 6`, then Oyl opened again).
    nonisolated private static let newestKey = "messagesToDownloads.newest"
    nonisolated private static let log = Logger(subsystem: "local.nott", category: "photos")

    private var observing = false
    private var looking: DispatchWorkItem?

    /// Looks at the library, and from then on whenever it changes: if Oyl's been allowed to,
    /// or (`asking`) once it has, asking if it hasn't been yet.
    func start(asking: Bool) {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            begin()
        case .notDetermined where asking:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                guard status == .authorized || status == .limited else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.begin() } }
            }
        default:
            break
        }
    }

    /// Stops looking at the library.
    func stop() {
        looking?.cancel()
        guard observing else { return }
        observing = false
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    private func begin() {
        if !observing {
            observing = true
            PHPhotoLibrary.shared().register(self)
        }
        look()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.lookSoon() } }
    }

    /// A sync brings changes in bursts: once they've settled.
    private func lookSoon() {
        looking?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.look() }
        }
        looking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func look() {
        Self.queue.async {
            let all = Self.newestSaved()
            Self.copyToDownloads(Self.newFromMessages(all))
            // What's in Downloads is on the shelf from there.
            let copied = Set(UserDefaults.standard.stringArray(forKey: Self.copiedKey) ?? [])
            let saved = Array(all.filter { !copied.contains($0.asset.localIdentifier) }.prefix(Self.most))
            Self.clearOut(keeping: Set(saved.map { Self.place(for: $0.asset).lastPathComponent }))
            Self.copyOut(saved.map { (asset: $0.asset, added: $0.added) }) { items in
                DispatchQueue.main.async { MainActor.assumeIsolated { self.changed(items) } }
            }
        }
    }

    // MARK: Which

    /// What's been saved to the library lately, newest first: when each was, and whether from Messages.
    nonisolated private static func newestSaved() -> [(asset: PHAsset, added: Date, fromMessages: Bool)] {
        // What's been added lately, if Photos keeps that; otherwise the library, the newest last.
        let recent = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumRecentlyAdded, options: nil).firstObject
        let assets = recent.map { PHAsset.fetchAssets(in: $0, options: nil) } ?? PHAsset.fetchAssets(with: nil)
        let since = Date().addingTimeInterval(-within)
        var found: [(asset: PHAsset, added: Date, fromMessages: Bool)] = []
        var kinds: [String: Int] = [:]
        for index in stride(from: assets.count - 1, through: max(0, assets.count - 1500), by: -1) {
            let asset = assets.object(at: index)
            guard asset.mediaType == .image || asset.mediaType == .video, let added = addedDate(of: asset), added > since else { continue }
            let by = importedBy(asset), messages = isFromMessages(savedFromSharedWithYou: savedFromSharedWithYou(asset))
            guard messages || wasSaved(importedBy: by, screenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                                       created: asset.creationDate, added: added) else { continue }
            found.append((asset, added, messages))
            kinds["imported by \(by.map(String.init) ?? "?") · from messages \(messages) · app \(syndicatedApp(asset) ?? "-")", default: 0] += 1
        }
        logKinds(kinds)
        return found.sorted { $0.added > $1.added }
    }

    /// Saved from Messages: one Shared with You had (what Messages was sent), saved to the library.
    nonisolated static func isFromMessages(savedFromSharedWithYou: Bool?) -> Bool { savedFromSharedWithYou == true }

    /// Whether it's one of Shared with You's, saved to the library (Photos doesn't say publicly).
    nonisolated private static func savedFromSharedWithYou(_ asset: PHAsset) -> Bool? {
        let key = "isSyndicatedAssetSavedToUserLibrary"
        guard asset.responds(to: NSSelectorFromString(key)) else { return nil }
        return (asset.value(forKey: key) as? NSNumber)?.boolValue
    }

    /// The app Shared with You says it came from, for the log.
    nonisolated private static func syndicatedApp(_ asset: PHAsset) -> String? {
        let key = "syndicatedAppDisplayName"
        guard asset.responds(to: NSSelectorFromString(key)) else { return nil }
        return asset.value(forKey: key) as? String
    }

    /// What kinds of saved there are (who brought them in, never what they are), logged when that
    /// changes, so it can be seen what Photos says of one saved from Messages
    /// (`log show --predicate 'subsystem == "local.nott" && category == "photos"'`).
    nonisolated(unsafe) private static var loggedKinds: [String: Int] = [:]
    nonisolated private static func logKinds(_ kinds: [String: Int]) {
        guard kinds != loggedKinds else { return }
        loggedKinds = kinds
        log.notice("saved photos: \(kinds.sorted { $0.key < $1.key }.map { "\($0.value)× \($0.key)" }.joined(separator: "; "), privacy: .public)")
    }

    // MARK: Into Downloads

    /// Those saved from Messages since it was turned on, not yet copied. (Not since the newest
    /// copied: one saved on an iPhone comes in later, as added when it was saved there.)
    nonisolated private static func newFromMessages(_ saved: [(asset: PHAsset, added: Date, fromMessages: Bool)]) -> [PHAsset] {
        let defaults = UserDefaults.standard
        guard Feature.messagesToDownloads.isOn else {
            defaults.removeObject(forKey: sinceKey)
            return []
        }
        guard let since = defaults.object(forKey: sinceKey) as? Date else {
            defaults.set(Date(), forKey: sinceKey)
            return []
        }
        let copied = Set(defaults.stringArray(forKey: copiedKey) ?? [])
        let asked = defaults.integer(forKey: newestKey)
        defaults.removeObject(forKey: newestKey)
        let newest = Set(saved.filter { $0.fromMessages && $0.asset.mediaType == .image }.prefix(asked).map(\.asset.localIdentifier))
        let fresh = saved.filter { saved in
            let id = saved.asset.localIdentifier
            return saved.fromMessages && (saved.added > since || newest.contains(id)) && !copied.contains(id)
        }
        guard !fresh.isEmpty else { return [] }
        // Remembered so the shelf shows Downloads' copy, not its own; the last few hundred.
        defaults.set(Array(((defaults.stringArray(forKey: copiedKey) ?? []) + fresh.map(\.asset.localIdentifier)).suffix(300)), forKey: copiedKey)
        return fresh.map(\.asset)
    }

    /// Each written into Downloads, under its own name (or "Name 2", and so on, if that's taken);
    /// from iCloud, if it's only there. One at a time (on `queue`), so two of a name don't meet.
    nonisolated private static func copyToDownloads(_ assets: [PHAsset]) {
        guard !assets.isEmpty, let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        for asset in assets {
            guard let resource = original(of: asset) else { continue }
            let url = Converter.unused(resource.originalFilename.replacingOccurrences(of: "/", with: "-"), in: downloads)
            let written = DispatchSemaphore(value: 0)
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error {
                    try? FileManager.default.removeItem(at: url)
                    log.error("a photo saved from Messages couldn't be copied into Downloads: \(error.localizedDescription, privacy: .public)")
                }
                written.signal()
            }
            _ = written.wait(timeout: .now() + 120)
        }
    }

    /// Brought in from an app, rather than taken there and then: by who Photos says brought it in
    /// (not a camera), or failing that, or for a screenshot, by its having been added well after it
    /// was made (one sent you, rather than one of your own).
    nonisolated static func wasSaved(importedBy: Int?, screenshot: Bool, created: Date?, added: Date) -> Bool {
        if importedBy == 1 || importedBy == 2 { return false }
        if let importedBy, importedBy != 0, !screenshot { return true }
        guard let created else { return false }
        return added.timeIntervalSince(created) > 60
    }

    nonisolated private static func addedDate(of asset: PHAsset) -> Date? {
        if #available(macOS 26, *) { return asset.addedDate }
        return nil
    }

    /// Who Photos says brought it in, if it says (it doesn't publicly, so only if it still can).
    nonisolated private static func importedBy(_ asset: PHAsset) -> Int? {
        guard asset.responds(to: NSSelectorFromString("importProperties")),
              let properties = asset.value(forKey: "importProperties") as? NSObject,
              properties.responds(to: NSSelectorFromString("importedBy")) else { return nil }
        return (properties.value(forKey: "importedBy") as? NSNumber)?.intValue
    }

    // MARK: As files

    /// Its own folder in Oyl's, by its identifier (anything a converted copy's put beside it
    /// stays with it).
    nonisolated private static func place(for asset: PHAsset) -> URL {
        let name = asset.localIdentifier.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return folder.appendingPathComponent(String(name), isDirectory: true)
    }

    /// The original, which is what was saved (a Live Photo's still).
    nonisolated private static func original(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
        return resources.first { $0.type == wanted } ?? resources.first
    }

    /// Each copied out, if it isn't already (from iCloud, if it's only there), then all of them told.
    nonisolated private static func copyOut(_ saved: [(asset: PHAsset, added: Date)], done: @escaping @Sendable ([Shelf.Item]) -> Void) {
        let files = FileManager.default
        let group = DispatchGroup()
        let lock = NSLock()
        var made: [(url: URL, added: Date)] = []
        for (asset, added) in saved {
            guard let resource = original(of: asset) else { continue }
            let place = place(for: asset)
            let url = place.appendingPathComponent(resource.originalFilename.replacingOccurrences(of: "/", with: "-"))
            if files.fileExists(atPath: url.path) {
                made.append((url, added))
                continue
            }
            try? files.createDirectory(at: place, withIntermediateDirectories: true)
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            group.enter()
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if error == nil {
                    lock.withLock { made.append((url, added)) }
                } else {
                    try? FileManager.default.removeItem(at: url)
                }
                group.leave()
            }
        }
        group.notify(queue: .global(qos: .utility)) {
            let items = lock.withLock { made }.sorted { $0.added > $1.added }.map { Shelf.Item(url: $0.url, kind: .photo, date: $0.added) }
            done(items)
        }
    }

    /// The copies of what's no longer among the newest, gone (and their folders, if nothing else
    /// is in them).
    nonisolated private static func clearOut(keeping: Set<String>) {
        let files = FileManager.default
        guard let places = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for place in places where !keeping.contains(place.lastPathComponent) {
            let inside = (try? files.contentsOfDirectory(atPath: place.path)) ?? []
            if inside.count <= 1 { try? files.removeItem(at: place) }
        }
    }
}
