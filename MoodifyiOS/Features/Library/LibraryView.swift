// Moodify iOS: Library
// GPL-3.0, see LICENSE / NOTICE.md

import SwiftUI
import UniformTypeIdentifiers

public enum LibraryFilter: String, CaseIterable, Sendable {
    case playlists, albums, artists
    public var title: String {
        switch self {
        case .playlists: return "Playlists"
        case .albums: return "Albums"
        case .artists: return "Artists"
        }
    }
}

public struct LibraryTabView: View {
    @EnvironmentObject private var env: AppEnvironment
    @AppStorage("libraryFilter") private var filterRaw = ""
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var importPrompt: PlaylistImportPrompt?
    @State private var importLinkText = ""
    @State private var showImportFilePicker = false

    public init() {}

    private var filter: LibraryFilter? { LibraryFilter(rawValue: filterRaw) }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                filterBar
                if filter == nil { pinnedRows }
                itemRows
            }
            .padding(.bottom, 130)
        }
        .padding(.top, 54)
        .alert("New playlist", isPresented: $showCreatePlaylist) {
            TextField("Name", text: $newPlaylistTitle)
            Button("Cancel", role: .cancel) { newPlaylistTitle = "" }
            Button("Create") {
                let title = newPlaylistTitle.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { _ = env.library.createPlaylist(title: title) }
                newPlaylistTitle = ""
            }
        }
        .alert(importPrompt?.title ?? "", isPresented: Binding(
            get: { importPrompt != nil },
            set: { if !$0 { importPrompt = nil } }
        ), presenting: importPrompt) { prompt in
            TextField(prompt.placeholder, text: $importLinkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Import") { runImport(prompt) }
            Button("Cancel", role: .cancel) { importLinkText = "" }
        } message: { prompt in
            Text(prompt.message)
        }
        .fileImporter(isPresented: $showImportFilePicker, allowedContentTypes: Self.importFileTypes) { result in
            env.playlistImport.importFile(result)
        }
        .playlistImportSheet(env.playlistImport)
    }

    private static let importFileTypes: [UTType] = [
        UTType(filenameExtension: "m3u"), UTType(filenameExtension: "m3u8"), .m3uPlaylist, .json, .plainText,
    ].compactMap { $0 }

    private func runImport(_ prompt: PlaylistImportPrompt) {
        let text = importLinkText.trimmingCharacters(in: .whitespacesAndNewlines)
        importLinkText = ""
        guard !text.isEmpty else { return }
        switch prompt {
        case .spotify: env.playlistImport.importSpotify(link: text)
        case .link: env.playlistImport.importLink(text)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(LibraryFilter.allCases, id: \.self) { f in
                Button { filterRaw = (filter == f ? "" : f.rawValue) } label: {
                    Text(f.title)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(filter == f ? env.themeState.accent : Color.secondary.opacity(0.14), in: Capsule())
                        .foregroundStyle(filter == f ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            Menu {
                Button { showCreatePlaylist = true } label: { Label("New playlist", systemImage: "plus") }
                Button { importPrompt = .spotify } label: { Label("Import from Spotify", systemImage: "music.note.list") }
                Button { importPrompt = .link } label: { Label("Import from link", systemImage: "link") }
                Button { showImportFilePicker = true } label: { Label("Import file", systemImage: "doc") }
            } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .regular))
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Add playlist")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var pinnedRows: some View {
        let liked = env.library.likedSongs().count
        let downloaded = env.library.downloadedSongs().count
        let local = env.library.localSongsInLibrary().count
        NavigationLink(value: AppRoute.autoPlaylist("liked")) {
            pinnedRow(icon: "heart.fill", title: "Liked Songs", subtitle: songCount(liked))
        }
        .buttonStyle(.plain)
        NavigationLink(value: AppRoute.downloads) {
            pinnedRow(icon: "arrow.down", title: "Downloaded", subtitle: songCount(downloaded))
        }
        .buttonStyle(.plain)
        NavigationLink(value: AppRoute.localSongs) {
            pinnedRow(icon: "folder", title: "Local files", subtitle: songCount(local))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var itemRows: some View {
        let playlists = (filter == nil || filter == .playlists) ? env.library.allPlaylists().sorted { $0.lastModifiedDate > $1.lastModifiedDate } : []
        let albums = (filter == nil || filter == .albums) ? env.library.savedAlbums() : []
        let artists = (filter == nil || filter == .artists) ? env.library.savedArtists() : []

        ForEach(playlists, id: \.id) { pl in
            NavigationLink(value: AppRoute.localPlaylist(pl.id)) {
                itemRow(url: pl.thumbnailURLString ?? env.library.playlistSongs(playlistID: pl.id).first?.thumbnailURL?.absoluteString, round: false, title: pl.title,
                        subtitle: songCount(env.library.playlistSongs(playlistID: pl.id).count))
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { pl.hidden.toggle(); env.library.save() } label: { Label("Hide", systemImage: "eye.slash") }
                Button(role: .destructive) { env.library.deletePlaylist(id: pl.id) } label: { Label("Delete", systemImage: "trash") }
            }
        }
        ForEach(albums, id: \.id) { album in
            NavigationLink(value: AppRoute.album(album.id)) {
                itemRow(url: album.thumbnailURLString, round: false, title: album.title,
                        subtitle: album.artistNames.isEmpty ? "Album" : album.artistNames.joined(separator: ", "))
            }
            .buttonStyle(.plain)
        }
        ForEach(artists, id: \.id) { artist in
            NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                itemRow(url: artist.thumbnailURLString, round: true, title: artist.name, subtitle: "Artist")
            }
            .buttonStyle(.plain)
        }

        if filter != nil && playlists.isEmpty && albums.isEmpty && artists.isEmpty {
            Text(emptyText)
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.top, 24)
        }
    }

    private var emptyText: String {
        switch filter {
        case .playlists: return "No playlists yet. Tap + to make one."
        case .albums: return "Albums of songs you like show up here."
        case .artists: return "Artists you follow or like songs by show up here."
        case nil: return ""
        }
    }

    private func pinnedRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .frame(width: 52, height: 52)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            rowText(title: title, subtitle: subtitle)
        }
        .rowPadding()
    }

    private func itemRow(url: String?, round: Bool, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: url.flatMap(URL.init(string:)), size: 52, cornerRadius: round ? 26 : 6)
            rowText(title: title, subtitle: subtitle)
        }
        .rowPadding()
    }

    private func rowText(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16)).lineLimit(1)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func songCount(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }
}

private extension View {
    func rowPadding() -> some View {
        padding(.horizontal, 16).padding(.vertical, 6).contentShape(Rectangle())
    }
}
