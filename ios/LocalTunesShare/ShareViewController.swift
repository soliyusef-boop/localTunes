import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private var hostingController: UIHostingController<ShareSheetView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let sheet = ShareSheetView(
            extensionContext: extensionContext,
            onOpenMainApp: { [weak self] openURL in
                self?.openInHostApp(openURL)
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: NSError(domain: "cfd.soliman.localtunes.share", code: 0))
            }
        )
        let host = UIHostingController(rootView: sheet)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        hostingController = host
    }

    private func openInHostApp(_ url: URL) {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                break
            }
            responder = current.next
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }
}

private struct ShareSheetView: View {
    let extensionContext: NSExtensionContext?
    let onOpenMainApp: (URL) -> Void
    let onCancel: () -> Void

    @State private var statusTitle = "Inspecting Shared Item…"
    @State private var previewText = ""
    @State private var stagedJob: SharedIngestJob?
    @State private var isReady = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color(red: 0.788, green: 0.094, blue: 0.231))

                VStack(spacing: 6) {
                    Text(statusTitle)
                        .font(.headline)
                    if !previewText.isEmpty {
                        Text(previewText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal)
                    }
                }

                Button {
                    submitAndOpen()
                } label: {
                    Text("Send to localTunes")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.788, green: 0.094, blue: 0.231))
                .disabled(!isReady)
                .padding(.horizontal)

                Spacer()
            }
            .padding(.top, 28)
            .navigationTitle("localTunes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .task {
                await extractPayload()
            }
        }
    }

    private func extractPayload() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            statusTitle = "Nothing to Import"
            return
        }

        for item in items {
            for provider in (item.attachments ?? []) {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await loadURL(provider: provider), !url.isFileURL {
                    let s = url.absoluteString
                    stagedJob = SharedIngestJob(kind: .youtubeURL, payload: s, suggestedTitle: s)
                    statusTitle = "Ready for yt-dlp Mobile"
                    previewText = s
                    isReady = true
                    return
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier)
                    || provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    let typeID: String = {
                        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) { return UTType.movie.identifier }
                        if provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) { return UTType.audio.identifier }
                        return UTType.fileURL.identifier
                    }()

                    if let fileURL = await loadFileURL(provider: provider, typeIdentifier: typeID),
                       let data = try? Data(contentsOf: fileURL) {
                        let fname = fileURL.lastPathComponent
                        if let token = SharedQueue.stageFileData(data, originalName: fname) {
                            stagedJob = SharedIngestJob(kind: .stagedFile, payload: token, suggestedTitle: fname, fileName: fname)
                            statusTitle = "Convert & Tag in localTunes"
                            previewText = "\(fname) (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))"
                            isReady = true
                            return
                        } else {
                            // Large file fallback via general pasteboard
                            UIPasteboard.general.setData(data, forPasteboardType: typeID)
                            stagedJob = SharedIngestJob(kind: .pasteboardFile, payload: typeID, suggestedTitle: fname, fileName: fname)
                            statusTitle = "Large Media Ready for MP3 Conversion"
                            previewText = fname
                            isReady = true
                            return
                        }
                    }
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await loadText(provider: provider) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let isURL = trimmed.lowercased().contains("youtube.com") || trimmed.lowercased().contains("youtu.be")
                    stagedJob = SharedIngestJob(
                        kind: isURL ? .youtubeURL : .searchKeywords,
                        payload: trimmed,
                        suggestedTitle: trimmed
                    )
                    statusTitle = isURL ? "Ready for yt-dlp Mobile" : "Search YouTube as MP3"
                    previewText = trimmed
                    isReady = true
                    return
                }
            }
        }
        statusTitle = "Unsupported Share Item"
    }

    private func submitAndOpen() {
        guard let stagedJob else { return }
        SharedQueue.enqueue(stagedJob)

        var comps = URLComponents()
        comps.scheme = "localtunes"
        comps.host = "ingest"
        switch stagedJob.kind {
        case .youtubeURL:
            comps.queryItems = [URLQueryItem(name: "url", value: stagedJob.payload)]
        case .searchKeywords:
            comps.queryItems = [URLQueryItem(name: "q", value: stagedJob.payload)]
        case .stagedFile, .pasteboardFile:
            comps.queryItems = [URLQueryItem(name: "file", value: stagedJob.fileName ?? "media")]
        }
        onOpenMainApp(comps.url ?? URL(string: "localtunes://ingest")!)
    }

    private func loadURL(provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                cont.resume(returning: item as? URL)
            }
        }
    }

    private func loadText(provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                cont.resume(returning: item as? String)
            }
        }
    }

    private func loadFileURL(provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    cont.resume(returning: nil)
                    return
                }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "_" + url.lastPathComponent)
                try? FileManager.default.copyItem(at: url, to: copy)
                cont.resume(returning: copy)
            }
        }
    }
}
