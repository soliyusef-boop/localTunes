import Foundation
import Network

public struct PairingRecordSummary: Codable, Equatable {
    public var udid: String
    public var wifiMACAddress: String
    public var hasCertificates: Bool
    public var fileName: String
    public var importedAt: Date
}

public enum SyncError: LocalizedError {
    case missingPairingRecord
    case tunnelInactive
    case syncFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingPairingRecord:
            return "Import your device pairing .plist file in the Sync tab first."
        case .tunnelInactive:
            return "LocalDevVPN is not active on 10.7.0.1:62078. Turn on LocalDevVPN (or StosVPN) and try again."
        case .syncFailed(let msg):
            return msg
        }
    }
}

@MainActor
public final class iTunesSyncService: ObservableObject {
    @Published public var isSyncing = false
    @Published public var syncStatusDetail = ""
    @Published public var loopbackReachable = false
    @Published public var loopbackStatusText = "Tap Test Connection after enabling LocalDevVPN"
    @Published public var deviceSummaryText = ""
    @Published public var pairingSummary: PairingRecordSummary?

    private let pairingDir: URL
    private let stateDir: URL
    private let pairingMetaURL: URL

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.pairingDir = docs.appendingPathComponent("PairingRecords", isDirectory: true)
        self.stateDir = docs.appendingPathComponent("RustunesState", isDirectory: true)
        self.pairingMetaURL = docs.appendingPathComponent("pairing_summary.json")

        ensurePrivateDirectories()

        if let data = try? Data(contentsOf: pairingMetaURL),
           let decoded = try? JSONDecoder().decode(PairingRecordSummary.self, from: data) {
            self.pairingSummary = decoded
        }
    }

    private func ensurePrivateDirectories() {
        for dir in [pairingDir, stateDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    // MARK: - 1. Pairing File Import (.plist / .mobiledevicepairing)

    public func importPairingRecord(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw SyncError.syncFailed("The selected file is not a valid Apple pairing .plist.")
        }

        let hasCerts = plist["HostCertificate"] != nil && plist["HostPrivateKey"] != nil && plist["RootCertificate"] != nil
        guard hasCerts else {
            throw SyncError.syncFailed("Pairing file is missing HostCertificate, HostPrivateKey, or RootCertificate.")
        }

        let rawNameStem = url.deletingPathExtension().lastPathComponent
        let udid = (plist["UDID"] as? String)
            ?? (plist["UniqueDeviceID"] as? String)
            ?? (rawNameStem.isEmpty ? "device" : rawNameStem)
        let wifi = (plist["WiFiMACAddress"] as? String) ?? "Unknown"

        ensurePrivateDirectories()
        // Remove older pairing plists so rustunes always uses the user's imported record cleanly
        if let existing = try? FileManager.default.contentsOfDirectory(at: pairingDir, includingPropertiesForKeys: nil) {
            for old in existing where old.pathExtension.lowercased() == "plist" {
                try? FileManager.default.removeItem(at: old)
            }
        }

        let destName = "\(udid).plist"
        let destURL = pairingDir.appendingPathComponent(destName)
        try data.write(to: destURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destURL.path)

        let summary = PairingRecordSummary(
            udid: udid,
            wifiMACAddress: wifi,
            hasCertificates: true,
            fileName: destName,
            importedAt: Date()
        )
        self.pairingSummary = summary
        if let encoded = try? JSONEncoder().encode(summary) {
            try? encoded.write(to: pairingMetaURL, options: .atomic)
        }
    }

    // MARK: - 2. LocalDevVPN Loopback Probe + rustunes Device Check

    public func checkDeviceOverLoopback(loopbackIP: String) async {
        let host = loopbackIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "10.7.0.1" : loopbackIP.trimmingCharacters(in: .whitespacesAndNewlines)
        loopbackStatusText = "Checking LocalDevVPN on \(host):62078…"

        let socketOK = await probeLockdowndPort(host: host, port: 62078)
        guard socketOK else {
            loopbackReachable = false
            loopbackStatusText = "LocalDevVPN not reachable at \(host):62078. Turn on LocalDevVPN first."
            return
        }

        guard let pair = pairingSummary else {
            loopbackReachable = true
            loopbackStatusText = "LocalDevVPN active on \(host):62078. Import your pairing .plist to finish."
            return
        }

        loopbackStatusText = "Verifying paired Apple Music library over lockdownd…"
        let pDir = pairingDir.path
        let sDir = stateDir.path
        let udidArg = (pair.udid == "device" || pair.udid == "Imported Device") ? "" : pair.udid

        let rawJSON: String = await Task.detached(priority: .userInitiated) {
            guard let ptr = lt_rustunes_check(pDir, sDir, udidArg, host) else {
                return "{\"ok\":false,\"error\":\"Bridge returned null\"}"
            }
            defer { lt_rustunes_free_string(ptr) }
            return String(cString: ptr)
        }.value

        if let data = rawJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if (obj["ok"] as? Bool) == true, let report = obj["report"] as? [String: Any] {
                loopbackReachable = true
                let dev = report["device"] as? [String: Any]
                let name = (dev?["name"] as? String) ?? "iPhone"
                let ver = (dev?["product_version"] as? String) ?? ""
                let ready = (report["readiness"] as? [String: Any])?["state"] as? String ?? "ready"
                let dbItems = ((report["database"] as? [String: Any])?["items"] as? Int) ?? 0
                loopbackStatusText = "Connected to \(name) (iOS \(ver))"
                deviceSummaryText = "Library state: \(ready) · \(dbItems) tracks in Apple Music"
            } else {
                loopbackReachable = false
                let errMsg = (obj["error"] as? String) ?? "Pairing check failed"
                loopbackStatusText = errMsg
            }
        }
    }

    // MARK: - 3. On-Device Stock Apple Music Sync (init / pull / atc sync)

    public func syncStagingToAppleMusic(store: LibraryStore) async throws -> String {
        guard let pair = pairingSummary else {
            throw SyncError.missingPairingRecord
        }
        guard !isSyncing else {
            throw SyncError.syncFailed("A sync is already running.")
        }

        let host = store.syncConfig.loopbackIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetIP = host.isEmpty ? "10.7.0.1" : host

        let socketOK = await probeLockdowndPort(host: targetIP, port: 62078)
        guard socketOK else {
            loopbackReachable = false
            throw SyncError.tunnelInactive
        }

        isSyncing = true
        syncStatusDetail = "Connecting to com.apple.atc via LocalDevVPN…"
        defer { isSyncing = false }

        ensurePrivateDirectories()
        let pDir = pairingDir.path
        let srcDir = store.stagingDirectory.path
        let sDir = stateDir.path
        let udidArg = (pair.udid == "device" || pair.udid == "Imported Device") ? "" : pair.udid

        let rawJSON: String = await Task.detached(priority: .userInitiated) {
            guard let ptr = lt_rustunes_sync_push(pDir, srcDir, sDir, udidArg, targetIP) else {
                return "{\"ok\":false,\"error\":\"Sync returned null\"}"
            }
            defer { lt_rustunes_free_string(ptr) }
            return String(cString: ptr)
        }.value

        guard let data = rawJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncError.syncFailed("Unexpected sync response.")
        }

        guard (obj["ok"] as? Bool) == true else {
            let err = (obj["error"] as? String) ?? "Sync was blocked by iOS."
            syncStatusDetail = err
            throw SyncError.syncFailed(err)
        }

        for track in store.tracks where !track.syncedToMusic {
            store.markSynced(track.id)
        }

        let didInit = (obj["initialized"] as? Bool) == true
        let msg = didInit
            ? "Initialized iPhone Music identity and synced tracks into Apple Music."
            : "Synced tracks directly into the stock Apple Music library."
        syncStatusDetail = msg
        loopbackReachable = true
        return msg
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
