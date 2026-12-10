import Foundation

/// Pure-Swift bit-accurate ID3v2.3 tag writer compatible with Apple Music,
/// iTunes (Windows/macOS), CarPlay, and Finder sync.
public enum ID3TagWriter {
    public struct Metadata {
        public var title: String
        public var artist: String
        public var album: String
        public var year: String
        public var trackNumber: String
        public var coverJPEG: Data?

        public init(
            title: String,
            artist: String = "Unknown Artist",
            album: String = "localTunes Imports",
            year: String = "",
            trackNumber: String = "",
            coverJPEG: Data? = nil
        ) {
            self.title = title
            self.artist = artist
            self.album = album
            self.year = year
            self.trackNumber = trackNumber
            self.coverJPEG = coverJPEG
        }
    }

    /// Strips any existing ID3v2 tag at the start of `mp3Data` and prepends a fresh ID3v2.3 header.
    public static func apply(metadata: Metadata, to mp3Data: Data) -> Data {
        let audioPayload = stripExistingID3v2(from: mp3Data)
        let tag = buildID3v23Tag(metadata: metadata)
        var out = Data(capacity: tag.count + audioPayload.count)
        out.append(tag)
        out.append(audioPayload)
        return out
    }

    public static func write(metadata: Metadata, toFileAt url: URL) throws {
        let existing = try Data(contentsOf: url)
        let updated = apply(metadata: metadata, to: existing)
        try updated.write(to: url, options: .atomic)
    }

    public static func stripExistingID3v2(from data: Data) -> Data {
        guard data.count >= 10 else { return data }
        let bytes = [UInt8](data.prefix(10))
        // "ID3" magic
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else {
            return data
        }
        let tagSize =
            (Int(bytes[6] & 0x7F) << 21) |
            (Int(bytes[7] & 0x7F) << 14) |
            (Int(bytes[8] & 0x7F) << 7) |
            Int(bytes[9] & 0x7F)
        let hasFooter = (bytes[5] & 0x10) != 0
        let totalHeaderBytes = 10 + tagSize + (hasFooter ? 10 : 0)
        guard totalHeaderBytes < data.count else { return data }
        return data.subdata(in: totalHeaderBytes..<data.count)
    }

    private static func buildID3v23Tag(metadata: Metadata) -> Data {
        var frames = Data()
        if !metadata.title.isEmpty {
            frames.append(makeTextFrame(id: "TIT2", value: metadata.title))
        }
        if !metadata.artist.isEmpty {
            frames.append(makeTextFrame(id: "TPE1", value: metadata.artist))
        }
        if !metadata.album.isEmpty {
            frames.append(makeTextFrame(id: "TALB", value: metadata.album))
        }
        if !metadata.year.isEmpty {
            frames.append(makeTextFrame(id: "TYER", value: metadata.year))
        }
        if !metadata.trackNumber.isEmpty {
            frames.append(makeTextFrame(id: "TRCK", value: metadata.trackNumber))
        }
        if let jpeg = metadata.coverJPEG, !jpeg.isEmpty {
            frames.append(makeAPICFrame(jpegData: jpeg))
        }

        // ID3v2.3 outer header: "ID3", version 0x03 0x00, flags 0x00, 4-byte synchsafe size
        var header = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00])
        header.append(encodeSynchsafe(UInt32(frames.count)))
        header.append(frames)
        return header
    }

    private static func makeTextFrame(id: String, value: String) -> Data {
        var payload = Data([0x01]) // Encoding 0x01: UTF-16 with BOM
        payload.append(contentsOf: [0xFF, 0xFE]) // UTF-16LE BOM
        if let utf16 = value.data(using: .utf16LittleEndian) {
            payload.append(utf16)
        }
        return wrapFrame(id: id, payload: payload)
    }

    private static func makeAPICFrame(jpegData: Data) -> Data {
        var payload = Data([0x00]) // ISO-8859-1 MIME + description
        payload.append(contentsOf: Array("image/jpeg".utf8))
        payload.append(0x00) // MIME terminator
        payload.append(0x03) // Picture type: Cover (front)
        payload.append(0x00) // Empty description terminator
        payload.append(jpegData)
        return wrapFrame(id: "APIC", payload: payload)
    }

    private static func wrapFrame(id: String, payload: Data) -> Data {
        var frame = Data(id.utf8.prefix(4))
        // ID3v2.3 uses standard 32-bit big-endian integer for frame sizes
        frame.append(encodeUInt32BE(UInt32(payload.count)))
        frame.append(contentsOf: [0x00, 0x00]) // Flags
        frame.append(payload)
        return frame
    }

    private static func encodeSynchsafe(_ value: UInt32) -> Data {
        let b0 = UInt8((value >> 21) & 0x7F)
        let b1 = UInt8((value >> 14) & 0x7F)
        let b2 = UInt8((value >> 7) & 0x7F)
        let b3 = UInt8(value & 0x7F)
        return Data([b0, b1, b2, b3])
    }

    private static func encodeUInt32BE(_ value: UInt32) -> Data {
        let b0 = UInt8((value >> 24) & 0xFF)
        let b1 = UInt8((value >> 16) & 0xFF)
        let b2 = UInt8((value >> 8) & 0xFF)
        let b3 = UInt8(value & 0xFF)
        return Data([b0, b1, b2, b3])
    }
}
