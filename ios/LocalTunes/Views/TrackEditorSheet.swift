import SwiftUI
import PhotosUI

struct TrackEditorSheet: View {
    let track: TrackItem

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var year: String
    @State private var trackNumber: String
    @State private var selectedArtworkItem: PhotosPickerItem?
    @State private var pendingArtworkJPEG: Data?
    @State private var errorMessage: String?

    init(track: TrackItem) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
        _year = State(initialValue: track.year)
        _trackNumber = State(initialValue: track.trackNumber)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        ArtworkThumbView(
                            image: pendingArtworkJPEG.flatMap { UIImage(data: $0) } ?? store.artworkImage(for: track),
                            size: 68
                        )
                        PhotosPicker(selection: $selectedArtworkItem, matching: .images) {
                            Text("Choose Cover Art")
                                .frame(minHeight: 44)
                        }
                    }
                }

                Section("ID3v2.3 Tags") {
                    TextField("Title", text: $title)
                    TextField("Artist", text: $artist)
                    TextField("Album", text: $album)
                    TextField("Year", text: $year)
                        .keyboardType(.numberPad)
                    TextField("Track Number", text: $trackNumber)
                        .keyboardType(.numberPad)
                }

                Section("File Info") {
                    LabeledContent("Filename", value: track.fileName)
                    LabeledContent("Quality", value: track.qualityPreset.label)
                    LabeledContent("Source", value: track.sourceKind.rawValue)
                }
            }
            .navigationTitle("Edit Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveChanges() }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: selectedArtworkItem) { item in
                guard let item else { return }
                Task {
                    if let raw = try? await item.loadTransferable(type: Data.self),
                       let ui = UIImage(data: raw),
                       let jpeg = ui.jpegData(compressionQuality: 0.88) {
                        pendingArtworkJPEG = jpeg
                    }
                }
            }
            .alert("Tag Write Failed", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func saveChanges() {
        var updated = track
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.year = year.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.trackNumber = trackNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try store.updateTrack(updated, newArtworkJPEG: pendingArtworkJPEG)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
