import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var coordinator: IngestCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabIndicatorNS

    private let tabs: [(id: Int, title: String, icon: String)] = [
        (0, "Library", "music.note.list"),
        (1, "Convert", "waveform.badge.plus"),
        (2, "YouTube", "magnifyingglass"),
        (3, "Sync", "antenna.radiowaves.left.and.right")
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            StudioBackdrop()

            Group {
                switch coordinator.selectedTab {
                case 0: LibraryView()
                case 1: ImportView()
                case 2: SearchView()
                default: SyncView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Liquid Glass functional chrome
            VStack(spacing: 10) {
                if let track = player.currentTrack {
                    MiniPlayerBar(track: track)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                LiquidGlassTabDock(
                    tabs: tabs,
                    selection: $coordinator.selectedTab,
                    namespace: tabIndicatorNS
                )
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .animation(
            reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86),
            value: player.currentTrack?.id
        )
        .alert("localTunes", isPresented: Binding(
            get: { coordinator.shareNotice != nil },
            set: { if !$0 { coordinator.shareNotice = nil } }
        )) {
            Button("OK", role: .cancel) { coordinator.shareNotice = nil }
        } message: {
            Text(coordinator.shareNotice ?? "")
        }
    }
}

private struct LiquidGlassTabDock: View {
    let tabs: [(id: Int, title: String, icon: String)]
    @Binding var selection: Int
    var namespace: Namespace.ID
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.id) { tab in
                let isSelected = selection == tab.id
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selection = tab.id
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(scheme == .dark ? 0.22 : 0.13))
                                .matchedGeometryEffect(id: "ActiveTabPill", in: namespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
            }
        }
        .padding(5)
        .liquidGlassSurface(cornerRadius: 30)
    }
}

private struct MiniPlayerBar: View {
    let track: TrackItem
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View {
        HStack(spacing: 12) {
            ArtworkThumbView(image: store.artworkImage(for: track), size: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(track.artist) · \(formatTime(player.currentTime)) / \(formatTime(player.duration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause \(track.title)" : "Play \(track.title)")

            Button {
                player.playNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.body)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next track")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .liquidGlassSurface(cornerRadius: 22)
    }
}

struct ArtworkThumbView: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(.tertiarySystemFill)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(8, size * 0.2), style: .continuous))
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}
