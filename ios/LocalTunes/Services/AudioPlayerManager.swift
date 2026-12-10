import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
public final class AudioPlayerManager: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public private(set) var currentTrack: TrackItem?
    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var playlist: [TrackItem] = []

    public override init() {
        super.init()
        configureSession()
        configureRemoteCommands()
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        }
    }

    public func play(track: TrackItem, in tracks: [TrackItem], store: LibraryStore) {
        self.playlist = tracks
        let url = store.mp3URL(for: track)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            self.player = p
            self.currentTrack = track
            self.duration = p.duration
            self.currentTime = 0
            self.isPlaying = true
            startTimer()
            updateNowPlaying(track: track, artwork: store.artworkImage(for: track))
        } catch {
            self.isPlaying = false
        }
    }

    public func togglePlayPause() {
        guard let p = player else { return }
        if p.isPlaying {
            pause()
        } else {
            resume()
        }
    }

    public func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingPlaybackState()
    }

    public func resume() {
        player?.play()
        isPlaying = true
        updateNowPlayingPlaybackState()
    }

    public func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        isPlaying = false
        currentTrack = nil
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    public func playNext() {
        guard let current = currentTrack,
              let idx = playlist.firstIndex(where: { $0.id == current.id }),
              playlist.indices.contains(idx + 1) else { return }
        playFromStoredList(at: idx + 1)
    }

    public func playPrevious() {
        guard let current = currentTrack,
              let idx = playlist.firstIndex(where: { $0.id == current.id }),
              playlist.indices.contains(idx - 1) else { return }
        playFromStoredList(at: idx - 1)
    }

    private func playFromStoredList(at index: Int) {
        let next = playlist[index]
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let mp3URL = docs.appendingPathComponent("iTunes_Staging").appendingPathComponent(next.fileName)
        if let p = try? AVAudioPlayer(contentsOf: mp3URL) {
            p.delegate = self
            p.play()
            player = p
            currentTrack = next
            duration = p.duration
            currentTime = 0
            isPlaying = true
        }
    }

    public func seek(to seconds: Double) {
        player?.currentTime = seconds
        currentTime = seconds
        updateNowPlayingPlaybackState()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.player else { return }
                self.currentTime = p.currentTime
                self.isPlaying = p.isPlaying
            }
        }
    }

    private func updateNowPlaying(track: TrackItem, artwork: UIImage?) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let img = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.currentTime = 0
        }
    }
}
