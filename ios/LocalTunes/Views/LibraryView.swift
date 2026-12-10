import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var syncService: iTunesSyncService
    @EnvironmentObject private var coordinator: IngestCoordinator

    @State private var searchText = ""
    @State private var editingTrack: TrackItem?
    @State private var feedbackMessage: String?

    private var filteredTracks: [TrackItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return store.tracks }
        return store.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.artist.localizedCaseInsensitiveContains(q) ||
            $0.album.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.tracks.isEmpty {
                    EmptyLibraryView(
                        onImport: { coordinator.selectedTab = 1 },
                        onSearch: { coordinator.selectedTab = 2 }
                    )
                } else {
                    List {
                        Section {
                            ForEach(filteredTracks) { track in
                                TrackRow(
                                    track: track,
                                    artwork: store.artworkImage(for: track),
                                    isCurrent: player.currentTrack?.id == track.id,
                                    isPlaying: player.currentTrack?.id == track.id && player.isPlaying
                                ) {
                                    if player.currentTrack?.id == track.id {
                                        player.togglePlayPause()
                                    } else {
                                        player.play(track: track, in: filteredTracks, store: store)
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        Task { await syncLibraryToAppleMusic() }
                                    } label: {
                                        Label("Sync to Music", systemImage: "arrow.triangle.2.circlepath")
                                    }
                                    .tint(.accentColor)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        if player.currentTrack?.id == track.id { player.stop() }
                                        store.deleteTrack(track)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    Button {
                                        editingTrack = track
                                    } label: {
                                        Label("Edit Tags", systemImage: "tag")
                                    }
                                    .tint(.orange)
                                }
                                .contextMenu {
                                    Button {
                                        editingTrack = track
                                    } label: {
                                        Label("Edit ID3 Tags", systemImage: "tag")
                                    }
                                    Button {
                                        Task { await syncLibraryToAppleMusic() }
                                    } label: {
                                        Label("Sync to Apple Music (LocalDevVPN)", systemImage: "music.note")
                                    }
                                    ShareLink(item: store.mp3URL(for: track)) {
                                        Label("Export MP3 File", systemImage: "square.and.arrow.up")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        if player.currentTrack?.id == track.id { player.stop() }
                                        store.deleteTrack(track)
                                    } label: {
                                        Label("Delete Track", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            Text("\(filteredTracks.count) MP3 Tracks")
                        } footer: {
                            Text("Tap Sync to inject tracks directly into your iPhone's Music app via LocalDevVPN and your pairing .plist.")
                        }

                        Color.clear
                            .frame(height: player.currentTrack == nil ? 86 : 152)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Library")
            .searchable(text: $searchText, prompt: "Filter tracks, artists, albums")
            .toolbar {
                if !store.tracks.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await syncLibraryToAppleMusic() }
                        } label: {
                            if syncService.isSyncing {
                                ProgressView()
                            } else {
                                Label("Sync to Apple Music", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(syncService.isSyncing)
                    }
                }
            }
            .sheet(item: $editingTrack) { track in
                TrackEditorSheet(track: track)
            }
            .alert("Apple Music Sync", isPresented: Binding(
                get: { feedbackMessage != nil },
                set: { if !$0 { feedbackMessage = nil } }
            )) {
                Button("OK", role: .cancel) { feedbackMessage = nil }
            } message: {
                Text(feedbackMessage ?? "")
            }
        }
    }

    private func syncLibraryToAppleMusic() async {
        do {
            feedbackMessage = try await syncService.syncStagingToAppleMusic(store: store)
        } catch {
            feedbackMessage = error.localizedDescription
        }
    }
}

private struct TrackRow: View {
    let track: TrackItem
    let artwork: UIImage?
    let isCurrent: Bool
    let isPlaying: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    ArtworkThumbView(image: artwork, size: 48)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.black.opacity(0.45))
                            .frame(width: 48, height: 48)
                        Image(systemName: isPlaying ? "waveform" : "pause.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.body.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        .lineLimit(1)
                    Text("\(track.artist) · \(track.qualityPreset.label) · \(formatTime(track.durationSeconds))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if track.syncedToMusic {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("In Apple Music")
                } else {
                    Text(ByteCountFormatter.string(fromByteCount: track.fileSizeBytes, countStyle: .file))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct EmptyLibraryView: View {
    let onImport: () -> Void
    let onSearch: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 58, weight: .light))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("No Tracks Yet")
                    .font(.title2.weight(.semibold))
                Text("Convert MP3, WAV, MP4, or MOV files on-device, or grab tracks from YouTube via yt-dlp Mobile.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            HStack(spacing: 12) {
                Button(action: onImport) {
                    Label("Convert Media", systemImage: "square.and.arrow.down")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)

                Button(action: onSearch) {
                    Label("YouTube", systemImage: "magnifyingglass")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            Color.clear.frame(height: 82)
        }
        .padding()
    }
}
