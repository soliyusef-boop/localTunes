import Foundation
import Security

/// Shares pending Share Extension ingest jobs between LocalTunesShare (.appex)
/// and LocalTunes (.app) using the team-scoped Keychain (works on free Apple IDs
/// without needing paid App Group provisioning entitlements), with optional App Group
/// container handoff when provisioned.
public enum SharedQueue {
    private static let service = "cfd.soliman.localtunes.sharedqueue"
    private static let queueAccount = "pending_jobs_v1"
    private static let filePrefix = "staged_blob_"
    public static let appGroupID = "group.cfd.soliman.localtunes"

    public static func enqueue(_ job: SharedIngestJob) {
        var current = readJobs()
        current.append(job)
        writeJobs(current)
    }

    public static func drainJobs() -> [SharedIngestJob] {
        let jobs = readJobs()
        if !jobs.isEmpty {
            writeJobs([])
        }
        return jobs
    }

    public static func stageFileData(_ data: Data, originalName: String) -> String? {
        let safeName = sanitizeFileName(originalName)
        let key = UUID().uuidString + "_" + safeName

        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            let inbox = groupURL.appendingPathComponent("ShareInbox", isDirectory: true)
            try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let dest = inbox.appendingPathComponent(key)
            if (try? data.write(to: dest, options: .atomic)) != nil {
                return "appgroup:" + key
            }
        }

        // Keychain fallback works across main app & extension with zero extra entitlements.
        // Keep payload bounded to ~12 MB to avoid Keychain SQLite pressure.
        if data.count <= 12 * 1024 * 1024 {
            let account = filePrefix + key
            saveKeychainBlob(data, account: account)
            return "keychain:" + account
        }
        return nil
    }

    public static func consumeStagedFile(token: String, suggestedName: String) -> URL? {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LocalTunesShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let outURL = tempDir.appendingPathComponent(sanitizeFileName(suggestedName))

        if token.hasPrefix("appgroup:"),
           let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            let key = String(token.dropFirst("appgroup:".count))
            let src = groupURL.appendingPathComponent("ShareInbox", isDirectory: true).appendingPathComponent(key)
            if FileManager.default.fileExists(atPath: src.path) {
                try? FileManager.default.removeItem(at: outURL)
                try? FileManager.default.moveItem(at: src, to: outURL)
                return outURL
            }
        }

        if token.hasPrefix("keychain:") {
            let account = String(token.dropFirst("keychain:".count))
            if let data = readKeychainBlob(account: account) {
                deleteKeychainBlob(account: account)
                try? data.write(to: outURL, options: .atomic)
                return outURL
            }
        }
        return nil
    }

    private static func readJobs() -> [SharedIngestJob] {
        guard let data = readKeychainBlob(account: queueAccount) else { return [] }
        return (try? JSONDecoder().decode([SharedIngestJob].self, from: data)) ?? []
    }

    private static func writeJobs(_ jobs: [SharedIngestJob]) {
        if jobs.isEmpty {
            deleteKeychainBlob(account: queueAccount)
            return
        }
        if let data = try? JSONEncoder().encode(jobs) {
            saveKeychainBlob(data, account: queueAccount)
        }
    }

    private static func saveKeychainBlob(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private static func readKeychainBlob(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func deleteKeychainBlob(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let parts = raw.components(separatedBy: invalid)
        let joined = parts.joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "track.mp3" : joined
    }
}
