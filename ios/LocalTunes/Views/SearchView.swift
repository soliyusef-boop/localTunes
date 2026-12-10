import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var syncService: iTunesSyncService
    @EnvironmentObject private var coordinator: IngestCoordinator

    @State private var query = ""
    @State private var results: [YTSearchResult] = []
    @State private var quality: MP3QualityPreset = .vbrV0

    @State private var isSearching = false
    @State private var downloadingID: String?
    @State private var downloadProgress: Double = 0
    @State private var downloadStatusText = ""
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField("YouTube URL or search keywords", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { Task { await handlePrimaryAction() } }

                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 32, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear query")
                        }
                    }

                    Picker("Quality", selection: $quality) {
                        ForEach(MP3QualityPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        Task { await handlePrimaryAction() }
                    } label: {
                        HStack {
                            if isSearching || downloadingID == "__direct__" {
                                ProgressView()
                                    .padding(.trailing, 4)
                            }
                            Text(YTDLPMobileEngine.isYouTubeURL(query) ? "Download Link as MP3" : "Search YouTube")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching || downloadingID != nil)
                } header: {
                    Text("yt-dlp Mobile")
                } footer: {
                    Text("Resolves streams directly on your iPhone first and encodes tagged MP3s on-device via LAME 3.100.3.")
                }

                if downloadingID != nil {
                    Section("Active Download") {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: downloadProgress)
                            Text(downloadStatusText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let successMessage {
                    Section {
                        Label(successMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }

                if !results.isEmpty {
                    Section("Results") {
                        ForEach(results) { item in
                            HStack(spacing: 12) {
                                AsyncImage(url: URL(string: item.thumbnailURL)) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                    default:
                                        Color(.tertiarySystemFill)
                                    }
                                }
                                .frame(width: 68, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    Text("\(item.channel)\(item.durationText.isEmpty ? "" : " · \(item.durationText)")")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 6)

                                Button {
                                    Task {
                                        await downloadResult(
                                            id: item.id,
                                            url: item.url,
                                            title: item.title,
                                            artist: item.channel,
                                            thumb: item.thumbnailURL
                                        )
                                    }
                                } label: {
                                    if downloadingID == item.id {
                                        ProgressView()
                                            .frame(minWidth: 52, minHeight: 36)
                                    } else {
                                        Text("MP3")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(minWidth: 52, minHeight: 36)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(downloadingID != nil)
                                .accessibilityLabel("Download \(item.title) as MP3")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Color.clear
                    .frame(height: player.currentTrack == nil ? 86 : 152)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("yt-dlp Mobile")
            .onAppear {
                quality = store.syncConfig.defaultQuality
                consumeCoordinatorInput()
            }
            .onChange(of: coordinator.pendingSearchOrURL) { _ in
                consumeCoordinatorInput()
            }
            .alert("Download Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func consumeCoordinatorInput() {
        if !coordinator.pendingSearchOrURL.isEmpty {
            query = coordinator.pendingSearchOrURL
            coordinator.pendingSearchOrURL = ""
            if let directURL = coordinator.pendingAutoDownloadURL {
                coordinator.pendingAutoDownloadURL = nil
                Task {
                    await downloadResult(id: "__direct__", url: directURL, title: nil, artist: nil, thumb: nil)
                }
            } else {
                Task { await handlePrimaryAction() }
            }
        }
    }

    private func handlePrimaryAction() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if YTDLPMobileEngine.isYouTubeURL(trimmed) {
            await downloadResult(id: "__direct__", url: trimmed, title: nil, artist: nil, thumb: nil)
        } else {
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        isSearching = true
        successMessage = nil
        defer { isSearching = false }
        do {
            results = try await YTDLPMobileEngine.search(
                query: text,
                backendBaseURL: store.syncConfig.backendURL
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func downloadResult(
        id: String,
        url: String,
        title: String?,
        artist: String?,
        thumb: String?
    ) async {
        downloadingID = id
        downloadProgress = 0.05
        downloadStatusText = "Starting yt-dlp Mobile…"
        successMessage = nil
        defer { downloadingID = nil }

        let fallbackTitle = title ?? "YouTube Track"
        let fallbackArtist = artist ?? "YouTube"
        let trackID = UUID()
        let dest = store.uniqueMP3Destination(artist: fallbackArtist, title: fallbackTitle)

        do {
            let outcome = try await YTDLPMobileEngine.downloadMP3(
                queryOrURL: url,
                preferredTitle: title,
                preferredArtist: artist,
                preferredThumbnailURL: thumb,
                quality: quality,
                backendBaseURL: store.syncConfig.backendURL,
                destinationURL: dest.url
            ) { pct, label in
                Task { @MainActor in
                    self.downloadProgress = pct
                    self.downloadStatusText = label
                }
            }

            let finalDest = store.uniqueMP3Destination(artist: outcome.metadata.artist, title: outcome.metadata.title)
            if finalDest.url != dest.url {
                try? FileManager.default.moveItem(at: dest.url, to: finalDest.url)
            }
            let artFile = store.saveArtwork(outcome.metadata.coverJPEG, trackID: trackID)
            let track = TrackItem(
                id: trackID,
                title: outcome.metadata.title,
                artist: outcome.metadata.artist,
                album: outcome.metadata.album,
                year: outcome.metadata.year,
                fileName: finalDest.fileName,
                artworkFileName: artFile,
                durationSeconds: outcome.durationSeconds,
                fileSizeBytes: outcome.fileSizeBytes,
                qualityPreset: quality,
                sourceKind: .youtubeMobile,
                sourceURL: url
            )
            store.addTrack(track)
            if store.syncConfig.autoSyncOnImport {
                _ = try? await syncService.syncStagingToAppleMusic(store: store)
            }
            successMessage = "Saved \"\(track.title)\" to Library."
        } catch {
            try? FileManager.default.removeItem(at: dest.url)
            errorMessage = error.localizedDescription
        }
    }
}
