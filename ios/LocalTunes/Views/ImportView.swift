import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ImportView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var syncService: iTunesSyncService
    @EnvironmentObject private var coordinator: IngestCoordinator

    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var quality: MP3QualityPreset = .vbrV0

    @State private var pendingSourceURL: URL?
    @State private var title = ""
    @State private var artist = ""
    @State private var album = "localTunes Imports"
    @State private var year = String(Calendar.current.component(.year, from: Date()))
    @State private var artworkJPEG: Data?
    @State private var sourceKind: TrackSourceKind = .importedAudio

    @State private var isConverting = false
    @State private var progressValue: Double = 0
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private let allowedTypes: [UTType] = [
        .audio, .mp3, .wav, .aiff, .mpeg4Audio,
        .movie, .mpeg4Movie, .quickTimeMovie
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Choose Audio or Video File", systemImage: "folder")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44)
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                        Label("Extract Audio from Photos Video (MOV/MP4)", systemImage: "film")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44)
                    }
                } header: {
                    Text("Source Media")
                } footer: {
                    Text("Supports MP3, WAV, AIFF, M4A, FLAC, MP4, and MOV. You can also share files directly from Photos or Files via the iOS Share Sheet.")
                }

                Section("Encoding Preset") {
                    Picker("MP3 Bitrate", selection: $quality) {
                        ForEach(MP3QualityPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(quality.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if pendingSourceURL != nil {
                    Section("ID3v2.3 Metadata") {
                        HStack(spacing: 12) {
                            ArtworkThumbView(
                                image: artworkJPEG.flatMap { UIImage(data: $0) },
                                size: 56
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                TextField("Track Title", text: $title)
                                    .font(.headline)
                                TextField("Artist", text: $artist)
                                    .font(.subheadline)
                            }
                        }
                        TextField("Album", text: $album)
                        TextField("Year", text: $year)
                            .keyboardType(.numberPad)
                    }

                    Section {
                        if isConverting {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(value: progressValue)
                                Text("Encoding MP3 with LAME 3.100.3… \(Int(progressValue * 100))%")
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        } else {
                            Button {
                                Task { await convertSelectedFile() }
                            } label: {
                                Label("Convert & Add to Library", systemImage: "waveform.badge.plus")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    }
                }

                if let statusMessage {
                    Section("Last Import") {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }

                Color.clear
                    .frame(height: player.currentTrack == nil ? 86 : 152)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Convert")
            .onAppear { quality = store.syncConfig.defaultQuality }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        Task { await loadPickedFile(url: first) }
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem else { return }
                Task { await loadPhotoVideo(item: newItem) }
            }
            .alert("Import Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func loadPickedFile(url: URL) async {
        let inspected = await MP3Converter.inspectMetadata(at: url)
        let ext = url.pathExtension.lowercased()
        sourceKind = (ext == "mp4" || ext == "mov" || ext == "m4v") ? .convertedVideo : .importedAudio
        pendingSourceURL = url
        title = inspected.title
        artist = inspected.artist
        album = inspected.album
        artworkJPEG = inspected.artworkJPEG
        statusMessage = nil
    }

    private func loadPhotoVideo(item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                errorMessage = "Could not load selected video from Photos."
                return
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("photos_\(UUID().uuidString).mov")
            try data.write(to: tmp, options: .atomic)
            await loadPickedFile(url: tmp)
            sourceKind = .convertedVideo
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func convertSelectedFile() async {
        guard let url = pendingSourceURL else { return }
        isConverting = true
        progressValue = 0.05
        defer { isConverting = false }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Track" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown Artist" : artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "localTunes Imports" : album.trimmingCharacters(in: .whitespacesAndNewlines)

        let trackID = UUID()
        let artName = store.saveArtwork(artworkJPEG, trackID: trackID)
        let dest = store.uniqueMP3Destination(artist: cleanArtist, title: cleanTitle)

        let meta = ID3TagWriter.Metadata(
            title: cleanTitle,
            artist: cleanArtist,
            album: cleanAlbum,
            year: year,
            coverJPEG: artworkJPEG
        )

        do {
            let result = try await MP3Converter.convertToMP3(
                sourceURL: url,
                destinationURL: dest.url,
                metadata: meta,
                quality: quality
            ) { pct in
                Task { @MainActor in self.progressValue = pct }
            }

            let track = TrackItem(
                id: trackID,
                title: cleanTitle,
                artist: cleanArtist,
                album: cleanAlbum,
                year: year,
                fileName: dest.fileName,
                artworkFileName: artName,
                durationSeconds: result.durationSeconds,
                fileSizeBytes: result.fileSizeBytes,
                qualityPreset: quality,
                sourceKind: sourceKind
            )
            store.addTrack(track)
            if store.syncConfig.autoSyncOnImport {
                _ = try? await syncService.syncStagingToAppleMusic(store: store)
            }
            statusMessage = "Converted \"\(cleanTitle)\" to MP3."
            pendingSourceURL = nil
            coordinator.selectedTab = 0
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
