import SwiftUI
import UniformTypeIdentifiers

struct SyncView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var syncService: iTunesSyncService

    @State private var bridgeURL = ""
    @State private var backendURL = ""
    @State private var autoSync = false
    @State private var defaultQuality: MP3QualityPreset = .vbrV0

    @State private var showPairingImporter = false
    @State private var alertMessage: String?

    private var unsyncedCount: Int {
        store.tracks.filter { !$0.syncedToMusic }.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Bridge URL")
                        TextField("http://192.168.1.100:8765", text: $bridgeURL)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                    Toggle("Auto-Push New Tracks", isOn: $autoSync)

                    Button {
                        saveSettings()
                        Task { await syncService.testBridgeConnection(baseURL: bridgeURL) }
                    } label: {
                        Label("Test Wi-Fi Bridge", systemImage: "antenna.radiowaves.left.and.right")
                            .frame(minHeight: 36)
                    }

                    Button {
                        saveSettings()
                        Task { await pushPending() }
                    } label: {
                        HStack {
                            Label("Push \(unsyncedCount) Unsynced Track(s) to Apple Music", systemImage: "arrow.up.circle.fill")
                            Spacer()
                            if syncService.isSyncing {
                                ProgressView(value: syncService.syncProgress)
                                    .frame(width: 60)
                            }
                        }
                        .frame(minHeight: 36)
                    }
                    .disabled(unsyncedCount == 0 || syncService.isSyncing)

                    Text(syncService.bridgeStatusText)
                        .font(.footnote)
                        .foregroundStyle(syncService.isBridgeReachable ? .green : .secondary)
                } header: {
                    Text("Apple Music Wi-Fi Auto-Import (Sync Library Safe)")
                } footer: {
                    Text("Run `curl -fsSL https://localtunes.soliman.cfd/bridge.py | python3 -` on your Mac or Windows PC. Tracks land directly in Apple Music / iTunes's \"Automatically Add to Music\" folder and sync via iCloud Music Library without overwriting existing songs.")
                }

                Section {
                    Button {
                        showPairingImporter = true
                    } label: {
                        Label(
                            syncService.pairingSummary == nil ? "Import Pairing Record (.plist)" : "Replace Pairing Record",
                            systemImage: "key.icloud"
                        )
                        .frame(minHeight: 36)
                    }

                    if let pair = syncService.pairingSummary {
                        LabeledContent("Paired UDID", value: pair.udid)
                        LabeledContent("Certificates", value: pair.hasCertificates ? "Valid Host + Root" : "Incomplete")
                    }

                    Button {
                        Task { await syncService.probeLoopbackLockdownd() }
                    } label: {
                        Label("Probe Loopback lockdownd (62078)", systemImage: "network")
                            .frame(minHeight: 36)
                    }

                    Text(syncService.loopbackStatusText)
                        .font(.footnote)
                        .foregroundStyle(syncService.loopbackReachable ? .green : .secondary)
                } header: {
                    Text("On-Device Loopback Sync (Experimental)")
                } footer: {
                    Text("iOS blocks local USB/Wi-Fi atc library injection while iCloud Sync Library is enabled in Settings → Music. Keep Sync Library off when using direct lockdownd pairing, or use the Wi-Fi Bridge above when Sync Library is on.")
                }

                Section {
                    HStack {
                        Text("yt-dlp Engine")
                        Spacer()
                        TextField("https://localtunes.soliman.cfd", text: $backendURL)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                    Picker("Default Quality", selection: $defaultQuality) {
                        ForEach(MP3QualityPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }

                    Button("Save Preferences") {
                        saveSettings()
                        alertMessage = "Preferences saved."
                    }
                } header: {
                    Text("Conversion & Cloud Fallback")
                }

                Section("Files & USB Staging") {
                    LabeledContent("Staging Folder", value: "On My iPhone / localTunes / iTunes_Staging")
                    LabeledContent("Stored Tracks", value: "\(store.tracks.count)")
                }
            }
            .navigationTitle("Sync")
            .onAppear {
                bridgeURL = store.syncConfig.bridgeURL
                backendURL = store.syncConfig.backendURL
                autoSync = store.syncConfig.autoSyncOnImport
                defaultQuality = store.syncConfig.defaultQuality
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [UTType.propertyList, UTType.xml, UTType.data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    do {
                        try syncService.importPairingRecord(from: url)
                        alertMessage = "Pairing record imported for lockdownd probing."
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
            }
            .alert("localTunes Sync", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private func saveSettings() {
        store.saveConfig(
            SyncBridgeConfig(
                bridgeURL: bridgeURL.trimmingCharacters(in: .whitespacesAndNewlines),
                backendURL: backendURL.trimmingCharacters(in: .whitespacesAndNewlines),
                defaultQuality: defaultQuality,
                autoSyncOnImport: autoSync
            )
        )
    }

    private func pushPending() async {
        do {
            let count = try await syncService.pushAllUnsynced(store: store)
            alertMessage = "Pushed \(count) MP3(s) to Apple Music Auto-Add folder."
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}
