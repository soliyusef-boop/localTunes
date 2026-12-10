import Foundation
import UIKit

public enum YTDLPError: LocalizedError {
    case invalidInput
    case searchFailed(String)
    case extractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput:
            return "Enter a YouTube link or search keywords."
        case .searchFailed(let msg):
            return "YouTube search failed: \(msg)"
        case .extractionFailed(let msg):
            return "Could not download audio: \(msg)"
        }
    }
}

/// Hybrid yt-dlp Mobile engine:
/// 1) Queries YouTube InnerTube directly from the iPhone's residential IP for fast search & direct audio streams,
///    then encodes cleanly to MP3 on-device using LAME 3.100.3.
/// 2) Falls back seamlessly to the user's Cloud Run yt-dlp backend (https://localtunes.soliman.cfd)
///    whenever a video requires signature deciphering or full yt-dlp extraction.
public enum YTDLPMobileEngine {
    public static func isYouTubeURL(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return s.hasPrefix("http://") || s.hasPrefix("https://") || s.contains("youtu.be/") || s.contains("youtube.com/")
    }

    public static func extractVideoID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let host = url.host?.lowercased() else { return nil }
        if host.contains("youtu.be") {
            let id = url.pathComponents.dropFirst().first
            return id?.isEmpty == false ? id : nil
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }
        let parts = url.pathComponents
        if let idx = parts.firstIndex(where: { $0 == "shorts" || $0 == "live" || $0 == "embed" }),
           parts.indices.contains(idx + 1) {
            return parts[idx + 1]
        }
        return nil
    }

    // MARK: - Search (InnerTube primary + Cloud Run yt-dlp fallback)

    public static func search(query: String, backendBaseURL: String) async throws -> [YTSearchResult] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw YTDLPError.invalidInput }

        if let direct = try? await searchInnerTube(query: clean), !direct.isEmpty {
            return direct
        }
        return try await searchViaBackend(query: clean, backendBaseURL: backendBaseURL)
    }

    private static func searchInnerTube(query: String) async throws -> [YTSearchResult] {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20241120.01.00",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "query": query
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        var results: [YTSearchResult] = []
        collectVideoRenderers(in: json, into: &results)
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }.prefix(12).map { $0 }
    }

    private static func collectVideoRenderers(in node: Any, into results: inout [YTSearchResult]) {
        if results.count >= 16 { return }
        if let dict = node as? [String: Any] {
            if let vr = dict["videoRenderer"] as? [String: Any],
               let videoId = vr["videoId"] as? String {
                let title = extractText(vr["title"]) ?? "YouTube Audio"
                let channel = extractText(vr["ownerText"]) ?? extractText(vr["longBylineText"]) ?? "YouTube"
                let duration = extractText(vr["lengthText"]) ?? "Track"
                let thumb = "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
                results.append(
                    YTSearchResult(
                        id: videoId,
                        url: "https://www.youtube.com/watch?v=\(videoId)",
                        title: title,
                        channel: channel,
                        durationText: duration,
                        thumbnailURL: thumb
                    )
                )
            }
            for value in dict.values {
                collectVideoRenderers(in: value, into: &results)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectVideoRenderers(in: item, into: &results)
            }
        }
    }

    private static func extractText(_ obj: Any?) -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    private static func searchViaBackend(query: String, backendBaseURL: String) async throws -> [YTSearchResult] {
        let base = backendBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard var comps = URLComponents(string: "\(base)/api/yt/search") else {
            throw YTDLPError.searchFailed("Invalid backend URL.")
        }
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { throw YTDLPError.searchFailed("Invalid query.") }

        let (data, resp) = try await URLSession.shared.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw YTDLPError.searchFailed("Backend returned HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        struct Response: Decodable {
            struct Item: Decodable {
                let id: String
                let url: String
                let title: String
                let channel: String?
                let duration: String?
                let thumbnail: String?
            }
            let items: [Item]
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.items.map {
            YTSearchResult(
                id: $0.id,
                url: $0.url,
                title: $0.title,
                channel: $0.channel ?? "YouTube",
                durationText: $0.duration ?? "",
                thumbnailURL: $0.thumbnail ?? "https://i.ytimg.com/vi/\($0.id)/hqdefault.jpg"
            )
        }
    }

    // MARK: - Download as MP3

    public static func downloadMP3(
        queryOrURL: String,
        preferredTitle: String?,
        preferredArtist: String?,
        preferredThumbnailURL: String?,
        quality: MP3QualityPreset,
        backendBaseURL: String,
        destinationURL: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (metadata: ID3TagWriter.Metadata, durationSeconds: Double, fileSizeBytes: Int64) {
        let trimmed = queryOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw YTDLPError.invalidInput }

        var targetURL = trimmed
        var fallbackTitle = preferredTitle ?? trimmed
        var fallbackArtist = preferredArtist ?? "YouTube"
        var thumbURLString = preferredThumbnailURL

        if !isYouTubeURL(trimmed) {
            progress(0.08, "Searching YouTube…")
            let hits = try await search(query: trimmed, backendBaseURL: backendBaseURL)
            guard let first = hits.first else {
                throw YTDLPError.searchFailed("No matching videos found.")
            }
            targetURL = first.url
            fallbackTitle = preferredTitle ?? first.title
            fallbackArtist = preferredArtist ?? first.channel
            thumbURLString = preferredThumbnailURL ?? first.thumbnailURL
        }

        // 1) Try direct on-device residential extraction via InnerTube + local LAME encoding
        if let videoID = extractVideoID(from: targetURL) {
            if let localResult = try? await tryDirectOnDeviceDownload(
                videoID: videoID,
                fallbackTitle: fallbackTitle,
                fallbackArtist: fallbackArtist,
                thumbURLString: thumbURLString ?? "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg",
                quality: quality,
                destinationURL: destinationURL,
                progress: progress
            ) {
                return localResult
            }
        }

        // 2) Seamless fallback to Cloud Run yt-dlp + FFmpeg backend
        return try await downloadViaBackend(
            queryOrURL: targetURL,
            title: fallbackTitle,
            artist: fallbackArtist,
            quality: quality,
            backendBaseURL: backendBaseURL,
            destinationURL: destinationURL,
            progress: progress
        )
    }

    private static func tryDirectOnDeviceDownload(
        videoID: String,
        fallbackTitle: String,
        fallbackArtist: String,
        thumbURLString: String,
        quality: MP3QualityPreset,
        destinationURL: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (metadata: ID3TagWriter.Metadata, durationSeconds: Double, fileSizeBytes: Int64) {
        progress(0.18, "Resolving audio stream on-device…")
        guard let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            throw YTDLPError.extractionFailed("Bad player URL.")
        }

        let clientProfiles: [(name: String, version: String, ua: String, extra: [String: Any])] = [
            ("ANDROID_VR", "1.65.10", "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip", ["deviceMake": "Oculus", "deviceModel": "Quest 3", "osName": "Android", "osVersion": "12L", "androidSdkVersion": 32]),
            ("IOS", "20.10.4", "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)", ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iOS", "osVersion": "18.3.2"]),
            ("ANDROID", "20.10.38", "com.google.android.youtube/20.10.38 (Linux; U; Android 15) gzip", ["deviceMake": "Google", "deviceModel": "Pixel 9", "osName": "Android", "osVersion": "15", "androidSdkVersion": 35])
        ]

        var streamURL: URL?
        var streamUA = clientProfiles[0].ua
        var resolvedTitle = fallbackTitle
        var resolvedArtist = fallbackArtist

        for profile in clientProfiles {
            var req = URLRequest(url: playerURL)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(profile.ua, forHTTPHeaderField: "User-Agent")
            var clientObj: [String: Any] = [
                "clientName": profile.name,
                "clientVersion": profile.version,
                "hl": "en",
                "gl": "US"
            ]
            for (k, v) in profile.extra { clientObj[k] = v }
            let body: [String: Any] = [
                "context": ["client": clientObj],
                "videoId": videoID,
                "contentCheckOk": true,
                "racyCheckOk": true
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let details = json["videoDetails"] as? [String: Any] {
                if let t = details["title"] as? String, !t.isEmpty { resolvedTitle = t }
                if let a = details["author"] as? String, !a.isEmpty { resolvedArtist = a }
            }

            if let streaming = json["streamingData"] as? [String: Any],
               let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] {
                let mp4Audio = adaptive.filter {
                    ($0["mimeType"] as? String)?.contains("audio/mp4") == true && ($0["url"] as? String) != nil
                }
                let candidates = mp4Audio.isEmpty
                    ? adaptive.filter { ($0["mimeType"] as? String)?.contains("audio/") == true && ($0["url"] as? String) != nil }
                    : mp4Audio
                let best = candidates.sorted {
                    let b0 = $0["bitrate"] as? Int ?? 0
                    let b1 = $1["bitrate"] as? Int ?? 0
                    return b0 > b1
                }.first
                if let rawUrl = best?["url"] as? String, let u = URL(string: rawUrl) {
                    streamURL = u
                    streamUA = profile.ua
                    break
                }
            }
        }

        guard let directAudioURL = streamURL else {
            throw YTDLPError.extractionFailed("Ciphered stream; switching to yt-dlp backend.")
        }

        progress(0.38, "Downloading audio stream…")
        let tempAudio = FileManager.default.temporaryDirectory.appendingPathComponent("yt_\(videoID).m4a")
        defer { try? FileManager.default.removeItem(at: tempAudio) }

        var dlReq = URLRequest(url: directAudioURL)
        dlReq.timeoutInterval = 30
        dlReq.setValue(streamUA, forHTTPHeaderField: "User-Agent")
        let (downloadedTmp, dlResp) = try await URLSession.shared.download(for: dlReq)
        guard let http = dlResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw YTDLPError.extractionFailed("Stream download blocked.")
        }
        try? FileManager.default.removeItem(at: tempAudio)
        try FileManager.default.moveItem(at: downloadedTmp, to: tempAudio)

        var coverJPEG: Data?
        if let thumbURL = URL(string: thumbURLString),
           let (thumbData, _) = try? await URLSession.shared.data(from: thumbURL),
           let ui = UIImage(data: thumbData) {
            coverJPEG = ui.jpegData(compressionQuality: 0.88)
        }

        let meta = ID3TagWriter.Metadata(
            title: resolvedTitle,
            artist: resolvedArtist,
            album: "YouTube · localTunes",
            year: String(Calendar.current.component(.year, from: Date())),
            coverJPEG: coverJPEG
        )

        progress(0.62, "Encoding MP3 with LAME…")
        let result = try await MP3Converter.convertToMP3(
            sourceURL: tempAudio,
            destinationURL: destinationURL,
            metadata: meta,
            quality: quality,
            forceReencode: true
        ) { pct in
            progress(0.62 + pct * 0.38, "Encoding MP3 with LAME…")
        }

        return (meta, result.durationSeconds, result.fileSizeBytes)
    }

    private static func downloadViaBackend(
        queryOrURL: String,
        title: String,
        artist: String,
        quality: MP3QualityPreset,
        backendBaseURL: String,
        destinationURL: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (metadata: ID3TagWriter.Metadata, durationSeconds: Double, fileSizeBytes: Int64) {
        let base = backendBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(base)/api/yt/mp3") else {
            throw YTDLPError.extractionFailed("Invalid backend URL.")
        }

        progress(0.30, "Extracting MP3 via yt-dlp Cloud Engine…")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: String] = [
            "queryOrUrl": queryOrURL,
            "title": title,
            "artist": artist,
            "quality": quality.rawValue
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw YTDLPError.extractionFailed("No response from backend.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw YTDLPError.extractionFailed(msg)
        }

        progress(0.88, "Saving tagged MP3…")
        try data.write(to: destinationURL, options: .atomic)

        let headerTitle = http.value(forHTTPHeaderField: "X-Track-Title") ?? title
        let headerArtist = http.value(forHTTPHeaderField: "X-Track-Artist") ?? artist
        let headerDuration = Double(http.value(forHTTPHeaderField: "X-Track-Duration") ?? "") ?? 0

        let meta = ID3TagWriter.Metadata(
            title: headerTitle,
            artist: headerArtist,
            album: "YouTube · localTunes",
            year: String(Calendar.current.component(.year, from: Date())),
            coverJPEG: nil
        )
        progress(1.0, "Ready")
        return (meta, headerDuration, Int64(data.count))
    }
}
