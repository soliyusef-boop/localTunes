import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
struct LocalTunesApp: App {
    @StateObject private var store = LibraryStore()
    @StateObject private var player = AudioPlayerManager()
    @StateObject private var syncService = iTunesSyncService()
    @StateObject private var coordinator = IngestCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(syncService)
                .environmentObject(coordinator)
                .task {
                    await coordinator.processPendingShareJobs(store: store, syncService: syncService)
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task {
                            await coordinator.processPendingShareJobs(store: store, syncService: syncService)
                        }
                    }
                }
                .onOpenURL { url in
                    Task {
                        await coordinator.handleIncomingURL(url, store: store, syncService: syncService)
                    }
                }
        }
    }
}

@MainActor
final class IngestCoordinator: ObservableObject {
    @Published var selectedTab: Int = 0
    @Published var pendingSearchOrURL: String = ""
    @Published var pendingAutoDownloadURL: String?
    @Published var isProcessingShare = false
    @Published var shareNotice: String?

    func handleIncomingURL(_ url: URL, store: LibraryStore, syncService: iTunesSyncService) async {
        if url.scheme?.lowercased() == "localtunes" {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                if let yt = comps.queryItems?.first(where: { $0.name == "url" })?.value, !yt.isEmpty {
                    pendingSearchOrURL = yt
                    pendingAutoDownloadURL = yt
                    selectedTab = 2
                } else if let q = comps.queryItems?.first(where: { $0.name == "q" })?.value, !q.isEmpty {
                    pendingSearchOrURL = q
                    selectedTab = 2
                }
            }
            await processPendingShareJobs(store: store, syncService: syncService)
            return
        }

        if url.isFileURL {
            if url.pathExtension.lowercased() == "plist" || url.pathExtension.lowercased() == "mobiledevicepairing" {
                selectedTab = 3
                do {
                    try syncService.importPairingRecord(from: url)
                    shareNotice = "Imported device pairing record."
                } catch {
                    shareNotice = error.localizedDescription
                }
                return
            }
            selectedTab = 1
            await importLocalMediaFile(url: url, sourceKind: .shareSheet, store: store, syncService: syncService)
        }
    }

    func processPendingShareJobs(store: LibraryStore, syncService: iTunesSyncService) async {
        let jobs = SharedQueue.drainJobs()
        guard !jobs.isEmpty else { return }

        isProcessingShare = true
        defer { isProcessingShare = false }

        for job in jobs {
            switch job.kind {
            case .youtubeURL:
                pendingSearchOrURL = job.payload
                pendingAutoDownloadURL = job.payload
                selectedTab = 2
                shareNotice = "Loaded link in yt-dlp Mobile."
            case .searchKeywords:
                pendingSearchOrURL = job.payload
                selectedTab = 2
                shareNotice = "Loaded search keywords."
            case .stagedFile:
                let name = job.fileName ?? "SharedMedia.mov"
                if let localURL = SharedQueue.consumeStagedFile(token: job.payload, suggestedName: name) {
                    selectedTab = 0
                    await importLocalMediaFile(url: localURL, sourceKind: .shareSheet, store: store, syncService: syncService)
                    try? FileManager.default.removeItem(at: localURL)
                }
            case .pasteboardFile:
                if let data = UIPasteboard.general.data(forPasteboardType: UTType.movie.identifier)
                    ?? UIPasteboard.general.data(forPasteboardType: UTType.audio.identifier)
                    ?? UIPasteboard.general.data(forPasteboardType: UTType.data.identifier) {
                    let name = job.fileName ?? "SharedMedia.mp4"
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(SharedQueue.sanitizeFileName(name))
                    if (try? data.write(to: tmp, options: .atomic)) != nil {
                        selectedTab = 0
                        await importLocalMediaFile(url: tmp, sourceKind: .shareSheet, store: store, syncService: syncService)
                        try? FileManager.default.removeItem(at: tmp)
                    }
                }
            }
        }
    }

    func importLocalMediaFile(
        url: URL,
        sourceKind: TrackSourceKind,
        store: LibraryStore,
        syncService: iTunesSyncService
    ) async {
        let inspected = await MP3Converter.inspectMetadata(at: url)
        let trackID = UUID()
        let artFile = store.saveArtwork(inspected.artworkJPEG, trackID: trackID)
        let dest = store.uniqueMP3Destination(artist: inspected.artist, title: inspected.title)

        let meta = ID3TagWriter.Metadata(
            title: inspected.title,
            artist: inspected.artist,
            album: inspected.album,
            year: String(Calendar.current.component(.year, from: Date())),
            coverJPEG: inspected.artworkJPEG
        )

        do {
            let result = try await MP3Converter.convertToMP3(
                sourceURL: url,
                destinationURL: dest.url,
                metadata: meta,
                quality: store.syncConfig.defaultQuality
            ) { _ in }

            let track = TrackItem(
                id: trackID,
                title: inspected.title,
                artist: inspected.artist,
                album: inspected.album,
                year: meta.year,
                fileName: dest.fileName,
                artworkFileName: artFile,
                durationSeconds: result.durationSeconds > 0 ? result.durationSeconds : inspected.durationSeconds,
                fileSizeBytes: result.fileSizeBytes,
                qualityPreset: store.syncConfig.defaultQuality,
                sourceKind: sourceKind
            )
            store.addTrack(track)
            shareNotice = "Added \"\(track.title)\" as MP3."

            if store.syncConfig.autoSyncOnImport {
                _ = try? await syncService.syncStagingToAppleMusic(store: store)
            }
        } catch {
            shareNotice = error.localizedDescription
        }
    }
}
