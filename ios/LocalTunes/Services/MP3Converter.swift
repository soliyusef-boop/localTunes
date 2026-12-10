import Foundation
import AVFoundation
import UIKit
import LAME

public enum MP3ConversionError: LocalizedError {
    case noAudioTrack
    case readerInitFailed(String)
    case lameInitFailed
    case encodingFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "The selected file does not contain an audio track."
        case .readerInitFailed(let reason):
            return "Could not decode media file: \(reason)"
        case .lameInitFailed:
            return "Failed to initialize LAME MP3 encoder."
        case .encodingFailed(let code):
            return "LAME MP3 encoding failed (code \(code))."
        }
    }
}

public struct ExtractedMediaMetadata {
    public var title: String
    public var artist: String
    public var album: String
    public var artworkJPEG: Data?
    public var durationSeconds: Double
}

/// Decodes MP3, WAV, AIFF, M4A, FLAC, MP4, or MOV via AVFoundation and encodes
/// tagged MP3 files via static LAME 3.100.3 + ID3TagWriter.
public enum MP3Converter {
    public static func inspectMetadata(at url: URL) async -> ExtractedMediaMetadata {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let asset = AVURLAsset(url: url)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        var title = fallbackTitle
        var artist = "Unknown Artist"
        var album = "localTunes Imports"
        var artworkJPEG: Data?

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { title = s }
                case .commonKeyArtist:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { artist = s }
                case .commonKeyAlbumName:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { album = s }
                case .commonKeyArtwork:
                    if let raw = try? await item.load(.dataValue),
                       let ui = UIImage(data: raw),
                       let jpeg = ui.jpegData(compressionQuality: 0.88) {
                        artworkJPEG = jpeg
                    }
                default:
                    break
                }
            }
        }

        // If the input is a video with no embedded artwork, grab a square thumbnail frame
        if artworkJPEG == nil {
            let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            if !videoTracks.isEmpty {
                artworkJPEG = generateVideoThumbnailJPEG(asset: asset)
            }
        }

        let duration = (try? await asset.load(.duration).seconds) ?? 0
        return ExtractedMediaMetadata(
            title: title,
            artist: artist,
            album: album,
            artworkJPEG: artworkJPEG,
            durationSeconds: duration.isFinite ? duration : 0
        )
    }

    public static func convertToMP3(
        sourceURL: URL,
        destinationURL: URL,
        metadata: ID3TagWriter.Metadata,
        quality: MP3QualityPreset,
        forceReencode: Bool = false,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (durationSeconds: Double, fileSizeBytes: Int64) {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        let asset = AVURLAsset(url: sourceURL)
        let durationSec = max(0.0, (try? await asset.load(.duration).seconds) ?? 0.0)

        // Fast lossless path for files that are already MP3 unless re-encode is requested
        if ext == "mp3" && !forceReencode {
            progress(0.45)
            let raw = try Data(contentsOf: sourceURL)
            let tagged = ID3TagWriter.apply(metadata: metadata, to: raw)
            try tagged.write(to: destinationURL, options: .atomic)
            progress(1.0)
            let attrs = try FileManager.default.attributesOfItem(atPath: destinationURL.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? Int64(tagged.count)
            return (durationSec.isFinite ? durationSec : 0, size)
        }

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw MP3ConversionError.noAudioTrack
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw MP3ConversionError.readerInitFailed(error.localizedDescription)
        }

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else {
            throw MP3ConversionError.readerInitFailed("Cannot attach PCM audio output.")
        }
        reader.add(trackOutput)

        guard reader.startReading() else {
            throw MP3ConversionError.readerInitFailed(reader.error?.localizedDescription ?? "Unknown reader error")
        }

        guard let lame = lame_init() else {
            throw MP3ConversionError.lameInitFailed
        }
        defer { lame_close(gfp: lame) }

        lame_set_in_samplerate(lame, 44100)
        lame_set_num_channels(lame, 2)
        lame_set_quality(lame, 2)
        lame_set_write_id3tag_automatic(lame, 0)

        switch quality {
        case .vbrV0:
            lame_set_VBR(lame, vbr_default)
            lame_set_VBR_quality(lame, 0.0)
        case .cbr320:
            lame_set_VBR(lame, vbr_off)
            lame_set_brate(lame, 320)
        case .cbr192:
            lame_set_VBR(lame, vbr_off)
            lame_set_brate(lame, 192)
        }

        if lame_init_params(lame) < 0 {
            throw MP3ConversionError.lameInitFailed
        }

        var encodedMP3 = Data()
        let mp3BufferCapacity = 65536
        var mp3Buffer = [UInt8](repeating: 0, count: mp3BufferCapacity)
        var processedSamples: Double = 0
        let totalExpectedSamples = max(1.0, durationSec * 44100.0)

        while reader.status == .reading {
            guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }

            var lengthAtOffset = 0
            var totalLength = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: &lengthAtOffset,
                totalLengthOut: &totalLength,
                dataPointerOut: &dataPointer
            )
            guard status == kCMBlockBufferNoErr, let rawPtr = dataPointer, totalLength > 0 else {
                continue
            }

            let numSamplesPerChannel = totalLength / (2 * MemoryLayout<Int16>.size)
            guard numSamplesPerChannel > 0 else { continue }

            let neededOut = Int(1.25 * Double(numSamplesPerChannel)) + 7200
            if neededOut > mp3Buffer.count {
                mp3Buffer = [UInt8](repeating: 0, count: neededOut)
            }

            let written = rawPtr.withMemoryRebound(to: Int16.self, capacity: numSamplesPerChannel * 2) { pcmPtr in
                lame_encode_buffer_interleaved(
                    lame,
                    pcmPtr,
                    Int32(numSamplesPerChannel),
                    &mp3Buffer,
                    Int32(mp3Buffer.count)
                )
            }

            if written < 0 {
                throw MP3ConversionError.encodingFailed(written)
            }
            if written > 0 {
                encodedMP3.append(mp3Buffer, count: Int(written))
            }

            processedSamples += Double(numSamplesPerChannel)
            if durationSec > 0.1 {
                progress(min(0.92, processedSamples / totalExpectedSamples * 0.92))
            }
        }

        let flushed = lame_encode_flush(lame, &mp3Buffer, Int32(mp3Buffer.count))
        if flushed > 0 {
            encodedMP3.append(mp3Buffer, count: Int(flushed))
        }

        let taggedMP3 = ID3TagWriter.apply(metadata: metadata, to: encodedMP3)
        try taggedMP3.write(to: destinationURL, options: .atomic)
        progress(1.0)

        let attrs = try FileManager.default.attributesOfItem(atPath: destinationURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? Int64(taggedMP3.count)
        return (durationSec.isFinite ? durationSec : processedSamples / 44100.0, size)
    }

    private static func generateVideoThumbnailJPEG(asset: AVAsset) -> Data? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else {
            return nil
        }
        let ui = UIImage(cgImage: cgImage)
        return ui.jpegData(compressionQuality: 0.85)
    }
}

private func lame_close(gfp: OpaquePointer?) {
    LAME.lame_close(gfp)
}
