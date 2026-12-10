import Foundation

public enum MP3QualityPreset: String, Codable, CaseIterable, Identifiable {
    case vbrV0 = "v0"
    case cbr320 = "320k"
    case cbr192 = "192k"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .vbrV0: return "V0 VBR"
        case .cbr320: return "320 kbps"
        case .cbr192: return "192 kbps"
        }
    }

    public var detail: String {
        switch self {
        case .vbrV0: return "Transparent ~245 kbps VBR"
        case .cbr320: return "Maximum constant bitrate"
        case .cbr192: return "Compact mobile size"
        }
    }
}

public enum TrackSourceKind: String, Codable {
    case importedAudio = "Imported Audio"
    case convertedVideo = "Converted Video"
    case youtubeMobile = "yt-dlp Mobile"
    case shareSheet = "Share Sheet"
}

public struct TrackItem: Identifiable, Codable, Equatable {
    public var id: UUID
    public var title: String
    public var artist: String
    public var album: String
    public var year: String
    public var trackNumber: String
    public var fileName: String
    public var artworkFileName: String?
    public var durationSeconds: Double
    public var fileSizeBytes: Int64
    public var qualityPreset: MP3QualityPreset
    public var sourceKind: TrackSourceKind
    public var sourceURL: String?
    public var createdAt: Date
    public var syncedToMusic: Bool
    public var syncedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        artist: String = "Unknown Artist",
        album: String = "localTunes Imports",
        year: String = "",
        trackNumber: String = "",
        fileName: String,
        artworkFileName: String? = nil,
        durationSeconds: Double = 0,
        fileSizeBytes: Int64 = 0,
        qualityPreset: MP3QualityPreset = .vbrV0,
        sourceKind: TrackSourceKind = .importedAudio,
        sourceURL: String? = nil,
        createdAt: Date = Date(),
        syncedToMusic: Bool = false,
        syncedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.fileName = fileName
        self.artworkFileName = artworkFileName
        self.durationSeconds = durationSeconds
        self.fileSizeBytes = fileSizeBytes
        self.qualityPreset = qualityPreset
        self.sourceKind = sourceKind
        self.sourceURL = sourceURL
        self.createdAt = createdAt
        self.syncedToMusic = syncedToMusic
        self.syncedAt = syncedAt
    }
}

public struct YTSearchResult: Identifiable, Codable, Equatable {
    public let id: String
    public let url: String
    public let title: String
    public let channel: String
    public let durationText: String
    public let thumbnailURL: String

    public init(
        id: String,
        url: String,
        title: String,
        channel: String,
        durationText: String,
        thumbnailURL: String
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.channel = channel
        self.durationText = durationText
        self.thumbnailURL = thumbnailURL
    }
}

public struct SharedIngestJob: Identifiable, Codable, Equatable {
    public enum Kind: String, Codable {
        case youtubeURL
        case searchKeywords
        case stagedFile
        case pasteboardFile
    }

    public var id: UUID
    public var kind: Kind
    public var payload: String
    public var suggestedTitle: String
    public var fileName: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: Kind,
        payload: String,
        suggestedTitle: String = "",
        fileName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.payload = payload
        self.suggestedTitle = suggestedTitle
        self.fileName = fileName
        self.createdAt = createdAt
    }
}

public struct SyncBridgeConfig: Codable, Equatable {
    public var bridgeURL: String
    public var backendURL: String
    public var defaultQuality: MP3QualityPreset
    public var autoSyncOnImport: Bool

    public static let `default` = SyncBridgeConfig(
        bridgeURL: "http://192.168.1.100:8765",
        backendURL: "https://localtunes.soliman.cfd",
        defaultQuality: .vbrV0,
        autoSyncOnImport: false
    )
}
