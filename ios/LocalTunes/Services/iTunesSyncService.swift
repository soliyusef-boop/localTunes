import Foundation
import Network

public struct PairingRecordSummary: Codable, Equatable {
    public var udid: String
    public var wifiMACAddress: String
    public var hasCertificates: Bool
    public var importedAt: Date
}

public enum SyncError: LocalizedError {
    case invalidBridgeURL
    case bridgeError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBridgeURL:
            return "Enter a valid Wi-Fi Bridge URL (e.g. http://192.168.1.50:8765)."
        case .bridgeError(let msg):
            return msg
        }
    }
}

@MainActor
public final class iTunesSyncService: ObservableObject {
    @Published public var isBridgeReachable = false
    @Published public var bridgeStatusText = "Not tested"
    @Published public var isSyncing = false
    @Published public var syncProgress: Double = 0
    @Published public var loopbackStatusText = "Not probed"
    @Published public var loopbackReachable = false
    @Published public var pairingSummary: PairingRecordSummary?

    private let pairingMetaURL: URL

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.pairingMetaURL = docs.appendingPathComponent("pairing_summary.json")
        if let data = try? Data(contentsOf: pairingMetaURL),
           let decoded = try? JSONDecoder().decode(PairingRecordSummary.self, from: data) {
            self.pairingSummary = decoded
        }
    }

    // MARK: - 1. Wi-Fi Push to Apple Music / iTunes Hot-Folder Bridge

    public func testBridgeConnection(baseURL: String) async {
        let clean = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(clean)/health") else {
            isBridgeReachable = false
            bridgeStatusText = "Invalid URL"
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let target = obj["autoAddFolder"] as? String {
                isBridgeReachable = true
                bridgeStatusText = "Connected · \(target)"
            } else {
                isBridgeReachable = false
                bridgeStatusText = "Bridge responded with unexpected status"
            }
        } catch {
            isBridgeReachable = false
            bridgeStatusText = "Unreachable (\(error.localizedDescription))"
        }
    }

    public func pushTrackToBridge(track: TrackItem, store: LibraryStore) async throws {
        let clean = store.syncConfig.bridgeURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(clean)/ingest") else {
            throw SyncError.invalidBridgeURL
        }
        let fileURL = store.mp3URL(for: track)
        let mp3Data = try Data(contentsOf: fileURL)

        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(track.fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: audio/mpeg\r\n\r\n".utf8))
        body.append(mp3Data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        req.httpBody = body

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Bridge rejected upload"
            throw SyncError.bridgeError(msg)
        }
        store.markSynced(track.id)
    }

    public func pushAllUnsynced(store: LibraryStore) async throws -> Int {
        let pending = store.tracks.filter { !$0.syncedToMusic }
        guard !pending.isEmpty else { return 0 }
        isSyncing = true
        syncProgress = 0
        defer { isSyncing = false }

        var pushed = 0
        for (idx, track) in pending.enumerated() {
            try await pushTrackToBridge(track: track, store: store)
            pushed += 1
            syncProgress = Double(idx + 1) / Double(pending.count)
        }
        return pushed
    }

    // MARK: - 2. On-Device Loopback Pairing & lockdownd Probe

    public func importPairingRecord(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw SyncError.bridgeError("Invalid pairing .plist/.mobiledevicepairing file.")
        }

        let udid = (plist["UDID"] as? String) ?? (plist["UniqueDeviceID"] as? String) ?? "Imported Device"
        let wifi = (plist["WiFiMACAddress"] as? String) ?? "Unknown"
        let hasCerts = plist["HostCertificate"] != nil && plist["HostPrivateKey"] != nil && plist["RootCertificate"] != nil

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try data.write(to: docs.appendingPathComponent("device_pairing.plist"), options: .atomic)

        let summary = PairingRecordSummary(
            udid: udid,
            wifiMACAddress: wifi,
            hasCertificates: hasCerts,
            importedAt: Date()
        )
        self.pairingSummary = summary
        if let encoded = try? JSONEncoder().encode(summary) {
            try? encoded.write(to: pairingMetaURL, options: .atomic)
        }
    }

    public func probeLoopbackLockdownd() async {
        loopbackStatusText = "Probing 10.7.0.1:62078 & 127.0.0.1:62078…"
        let hosts = ["10.7.0.1", "127.0.0.1"]
        for host in hosts {
            let ok = await probeLockdowndPort(host: host, port: 62078)
            if ok {
                loopbackReachable = true
                loopbackStatusText = "lockdownd reachable on \(host):62078 (Loopback tunnel active)"
                return
            }
        }
        loopbackReachable = false
        loopbackStatusText = "No loopback tunnel on 10.7.0.1:62078. Enable StosVPN / LocalDevVPN, or use Wi-Fi Bridge."
    }

    private func probeLockdowndPort(host: String, port: UInt16) async -> Bool {
        await withCheckedContinuation { continuation in
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
            let conn = NWConnection(to: endpoint, using: .tcp)
            final class OnceFlag: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if done { return false }
                    done = true
                    return true
                }
            }
            let once = OnceFlag()
            let queue = DispatchQueue(label: "cfd.soliman.localtunes.lockdownprobe")

            queue.asyncAfter(deadline: .now() + 2.0) {
                if once.claim() {
                    conn.cancel()
                    continuation.resume(returning: false)
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Send lockdownd QueryType plist packet: 4-byte BE length + XML plist
                    let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict><key>Label</key><string>localTunes</string><key>Request</key><string>QueryType</string></dict></plist>"
                    let payload = Data(xml.utf8)
                    var len = UInt32(payload.count).bigEndian
                    var packet = Data(bytes: &len, count: 4)
                    packet.append(payload)
                    conn.send(content: packet, completion: .contentProcessed { _ in
                        conn.receive(minimumIncompleteLength: 4, maximumLength: 4096) { data, _, _, _ in
                            let valid = (data?.count ?? 0) > 4
                            conn.cancel()
                            if once.claim() {
                                continuation.resume(returning: valid)
                            }
                        }
                    })
                case .failed, .cancelled:
                    if once.claim() {
                        continuation.resume(returning: false)
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }
}
