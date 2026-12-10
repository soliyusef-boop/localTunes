import SwiftUI
import UniformTypeIdentifiers

struct SyncView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var syncService: iTunesSyncService
    @Environment(\.openURL) private var openURL

    @State private var loopbackIP = "10.7.0.1"
    @State private var backendURL = "https://localtunes.soliman.cfd"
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
                    Button {
                        showPairingImporter = true
                    } label: {
                        Label(
                            syncService.pairingSummary == nil ? "Import Pairing File (.plist)" : "Replace Pairing File",
                            systemImage: "key.icloud"
                        )
                        .frame(minHeight: 40)
                    }

                    if let pair = syncService.pairingSummary {
                        LabeledContent("Pairing File", value: pair.fileName)
                        LabeledContent("Device UDID", value: pair.udid)
                        LabeledContent("Status", value: pair.hasCertificates ? "Valid Host & Root Keys" : "Invalid")
                    }
                } header: {
                    Text("1. One-Time Pairing File")
                } footer: {
                    Text("Same pairing .plist or .mobiledevicepairing file used by SideStore / JitterbugPair. Once imported, no computer is ever required.")
                }

                Section {
                    HStack {
                        Text("Loopback IP")
                        Spacer()
                        TextField("10.7.0.1", text: $loopbackIP)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                    }

                    Button {
                        saveSettings()
                        Task { await syncService.checkDeviceOverLoopback(loopbackIP: loopbackIP) }
                    } label: {
                        Label("Test LocalDevVPN & Check Music Library", systemImage: "antenna.radiowaves.left.and.right")
                            .frame(minHeight: 40)
                    }

                    Button {
                        if let url = URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044") {
                            openURL(url)
                        }
                    } label: {
                        Label("Get LocalDevVPN on App Store", systemImage: "arrow.up.forward.app")
                            .frame(minHeight: 36)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(syncService.loopbackStatusText)
                            .font(.footnote)
                            .foregroundStyle(syncService.loopbackReachable ? .green : .secondary)
                        if !syncService.deviceSummaryText.isEmpty {
                            Text(syncService.deviceSummaryText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("2. LocalDevVPN Loopback")
                } footer: {
                    Text("Toggle LocalDevVPN (or StosVPN) on before syncing so localTunes talks directly to lockdownd and com.apple.atc on 10.7.0.1.")
                }

                Section {
                    Toggle("Auto-Sync New Tracks to Apple Music", isOn: $autoSync)
                        .onChange(of: autoSync) { _ in saveSettings() }

                    Button {
                        saveSettings()
                        Task { await syncNow() }
                    } label: {
                        HStack {
                            Label(
                                unsyncedCount > 0
                                    ? "Sync \(unsyncedCount) Track(s) to Apple Music"
                                    : "Sync Library to Apple Music",
                                systemImage: "music.note.house.fill"
                            )
                            Spacer()
                            if syncService.isSyncing {
                                ProgressView()
                            }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(syncService.isSyncing || syncService.pairingSummary == nil || store.tracks.isEmpty)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

                    if !syncService.syncStatusDetail.isEmpty {
                        Text(syncService.syncStatusDetail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("3. Stock Apple Music Injection (com.apple.atc)")
                } footer: {
                    Text("Important: Turn off Settings → Apps → Music → Sync Library so iOS allows direct local com.apple.atc library sync without cloud locks.")
                }

                Section {
                    Picker("Default Bitrate", selection: $defaultQuality) {
                        ForEach(MP3QualityPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    HStack {
                        Text("yt-dlp Fallback")
                        Spacer()
                        TextField("https://localtunes.soliman.cfd", text: $backendURL)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                    Button("Save Preferences") {
                        saveSettings()
                        alertMessage = "Preferences saved."
                    }
                } header: {
                    Text("Encoding & Extractor")
                }

                Color.clear
                    .frame(height: player.currentTrack == nil ? 86 : 152)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Sync")
            .onAppear {
                loopbackIP = store.syncConfig.loopbackIP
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
                        alertMessage = "Pairing file imported. Turn on LocalDevVPN and tap Test LocalDevVPN."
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
                loopbackIP: loopbackIP.trimmingCharacters(in: .whitespacesAndNewlines),
                backendURL: backendURL.trimmingCharacters(in: .whitespacesAndNewlines),
                defaultQuality: defaultQuality,
                autoSyncOnImport: autoSync
            )
        )
    }

    private func syncNow() async {
        do {
            alertMessage = try await syncService.syncStagingToAppleMusic(store: store)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}
