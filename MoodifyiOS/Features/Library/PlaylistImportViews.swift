// Moodify iOS: playlist import progress and result sheet
// GPL-3.0, see LICENSE / NOTICE.md

import SwiftUI

/// Sheet shown for the whole life of an import: progress with Cancel, then the result.
struct PlaylistImportSheet: View {
    @ObservedObject var importer: PlaylistImporter

    var body: some View {
        VStack(spacing: 18) {
            switch importer.phase {
            case .idle:
                EmptyView()
            case .working(let progress):
                working(progress)
            case .finished(let summary):
                finished(summary)
            case .failed(let message):
                failed(message)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(importer.isWorking)
    }

    private func working(_ p: PlaylistImportProgress) -> some View {
        VStack(spacing: 16) {
            Text("Importing \(p.title)")
                .font(.system(size: 18, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if p.total > 0 {
                ProgressView(value: Double(min(p.done, p.total)), total: Double(p.total))
                    .accessibilityLabel("Import progress")
                    .accessibilityValue("\(p.done) of \(p.total) songs")
                Text("\(p.step)")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                Text("\(p.done) of \(p.total) songs checked, \(p.matched) matched")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                ProgressView().controlSize(.large)
                Text(p.step).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            Button("Cancel", role: .cancel) { importer.cancel() }
                .buttonStyle(.bordered)
        }
    }

    private func finished(_ s: PlaylistImportSummary) -> some View {
        VStack(spacing: 14) {
            Text(s.headline)
                .font(.system(size: 20, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(s.title)
                .font(.system(size: 15)).foregroundStyle(.secondary)
                .lineLimit(2).multilineTextAlignment(.center)
            ForEach(s.notes, id: \.self) { note in
                Text(note)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Done") { importer.dismiss() }
                .buttonStyle(.borderedProminent)
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 14) {
            Text("Could not import")
                .font(.system(size: 20, weight: .semibold))
            Text(message)
                .font(.system(size: 15)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close") { importer.dismiss() }
                .buttonStyle(.borderedProminent)
        }
    }
}

private struct PlaylistImportPresenter: ViewModifier {
    @ObservedObject var importer: PlaylistImporter

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { importer.phase != .idle },
            set: { if !$0 { importer.dismiss() } }
        )) {
            PlaylistImportSheet(importer: importer)
        }
    }
}

extension View {
    /// Presents the import progress and result sheet while `importer` is not idle.
    func playlistImportSheet(_ importer: PlaylistImporter) -> some View {
        modifier(PlaylistImportPresenter(importer: importer))
    }
}

/// What the Library "+" menu asks the user to paste.
enum PlaylistImportPrompt: Identifiable {
    case spotify, link
    var id: Self { self }
    var title: String {
        switch self {
        case .spotify: return "Import from Spotify"
        case .link: return "Import from link"
        }
    }
    var message: String {
        switch self {
        case .spotify: return "Paste a Spotify playlist link."
        case .link: return "Paste a moodify:// playlist link."
        }
    }
    var placeholder: String {
        switch self {
        case .spotify: return "https://open.spotify.com/playlist/..."
        case .link: return "moodify://playlist/..."
        }
    }
}
