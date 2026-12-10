import Foundation
import UIKit

@MainActor
public final class LibraryStore: ObservableObject {
    @Published public private(set) var tracks: [TrackItem] = []
    @Published public var syncConfig: SyncBridgeConfig = .default
    @Published public var statusBanner: String?

    public let stagingDirectory: URL
    private let artworkDirectory: URL
    private let metadataURL: URL
    private let configURL: URL

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.stagingDirectory = docs.appendingPathComponent("iTunes_Staging", isDirectory: true)
        self.artworkDirectory = docs.appendingPathComponent("Artwork", isDirectory: true)
        self.metadataURL = docs.appendingPathComponent("library_tracks.json")
        self.configURL = docs.appendingPathComponent("sync_config.json")

        try? FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        load()
    }

    public func load() {
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode([TrackItem].self, from: data) {
            tracks = decoded.filter { FileManager.default.fileExists(atPath: mp3URL(for: $0).path) }
        }
        if let cfgData = try? Data(contentsOf: configURL),
           let cfg = try? JSONDecoder().decode(SyncBridgeConfig.self, from: cfgData) {
            syncConfig = cfg
        }
    }

    public func save() {
        if let data = try? JSONEncoder().encode(tracks) {
            try? data.write(to: metadataURL, options: .atomic)
        }
        if let cfgData = try? JSONEncoder().encode(syncConfig) {
            try? cfgData.write(to: configURL, options: .atomic)
        }
    }

    public func saveConfig(_ newConfig: SyncBridgeConfig) {
        syncConfig = newConfig
        save()
    }

    public func mp3URL(for track: TrackItem) -> URL {
        stagingDirectory.appendingPathComponent(track.fileName)
    }

    public func artworkImage(for track: TrackItem) -> UIImage? {
        guard let name = track.artworkFileName else { return nil }
        let url = artworkDirectory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    public func uniqueMP3Destination(artist: String, title: String) -> (fileName: String, url: URL) {
        let base = SharedQueue.sanitizeFileName("\(artist) - \(title)")
        var candidate = "\(base).mp3"
        var index = 2
        while FileManager.default.fileExists(atPath: stagingDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(base) (\(index)).mp3"
            index += 1
        }
        return (candidate, stagingDirectory.appendingPathComponent(candidate))
    }

    public func saveArtwork(_ jpegData: Data?, trackID: UUID) -> String? {
        guard let jpegData, !jpegData.isEmpty else { return nil }
        let name = "\(trackID.uuidString).jpg"
        let url = artworkDirectory.appendingPathComponent(name)
        try? jpegData.write(to: url, options: .atomic)
        return name
    }

    public func addTrack(_ track: TrackItem) {
        tracks.insert(track, at: 0)
        save()
    }

    public func updateTrack(_ updated: TrackItem, newArtworkJPEG: Data? = nil) throws {
        var next = updated
        if let jpeg = newArtworkJPEG {
            next.artworkFileName = saveArtwork(jpeg, trackID: next.id)
        }
        let existingArt: Data? = {
            if let newArtworkJPEG { return newArtworkJPEG }
            if let name = next.artworkFileName {
                return try? Data(contentsOf: artworkDirectory.appendingPathComponent(name))
            }
            return nil
        }()

        let fileURL = mp3URL(for: next)
        let meta = ID3TagWriter.Metadata(
            title: next.title,
            artist: next.artist,
            album: next.album,
            year: next.year,
            trackNumber: next.trackNumber,
            coverJPEG: existingArt
        )
        try ID3TagWriter.write(metadata: meta, toFileAt: fileURL)

        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = (attrs[.size] as? NSNumber)?.int64Value {
            next.fileSizeBytes = size
        }

        if let idx = tracks.firstIndex(where: { $0.id == next.id }) {
            tracks[idx] = next
        }
        save()
    }

    public func markSynced(_ trackID: UUID) {
        if let idx = tracks.firstIndex(where: { $0.id == trackID }) {
            tracks[idx].syncedToMusic = true
            tracks[idx].syncedAt = Date()
            save()
        }
    }

    public func deleteTracks(at offsets: IndexSet, in filteredList: [TrackItem]) {
        for index in offsets {
            let item = filteredList[index]
            try? FileManager.default.removeItem(at: mp3URL(for: item))
            if let art = item.artworkFileName {
                try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(art))
            }
            tracks.removeAll { $0.id == item.id }
        }
        save()
    }

    public func deleteTrack(_ item: TrackItem) {
        try? FileManager.default.removeItem(at: mp3URL(for: item))
        if let art = item.artworkFileName {
            try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(art))
        }
        tracks.removeAll { $0.id == item.id }
        save()
    }
}
