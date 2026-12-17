// Moodify iOS — shared components (mirrors Android ui/component/)
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI
import UIKit

/// An image that fills whatever frame it gets and never widens it. A bare scaledToFill
/// AsyncImage reports the picture's own width, which pushes wide covers off screen.
public struct FillImage: View {
    public var url: URL?
    public init(url: URL?) { self.url = url }
    public var body: some View {
        Color.black
            .overlay { AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.black } }
            .clipped()
    }
}

public struct ArtworkImage: View {
    public var url: URL?
    public var size: CGFloat = 56
    public var cornerRadius: CGFloat = 10
    public var isCircle: Bool = false

    public init(url: URL?, size: CGFloat = 56, cornerRadius: CGFloat = 10, isCircle: Bool = false) {
        self.url = url; self.size = size; self.cornerRadius = cornerRadius; self.isCircle = isCircle
    }

    public var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .contentShape(Rectangle())
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#3A3A42"), Color(hex: "#17171C")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

public struct AnyShape: Shape {
    private let pathProvider: (CGRect) -> Path
    public init(_ shape: some Shape) { pathProvider = { rect in shape.path(in: rect) } }
    public func path(in rect: CGRect) -> Path { pathProvider(rect) }
}

public struct SongRow: View {
    public var song: MediaSong
    public var isCurrent: Bool = false
    public var isPlaying: Bool = false
    public var showDuration: Bool = true
    public var onTap: () -> Void
    public var onMenu: (() -> Void)?

    @EnvironmentObject private var env: AppEnvironment

    public init(song: MediaSong, isCurrent: Bool = false, isPlaying: Bool = false,
                showDuration: Bool = true, onTap: @escaping () -> Void, onMenu: (() -> Void)? = nil) {
        self.song = song; self.isCurrent = isCurrent; self.isPlaying = isPlaying
        self.showDuration = showDuration; self.onTap = onTap; self.onMenu = onMenu
    }

    public var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ArtworkImage(url: song.thumbnailURL, size: 56, cornerRadius: 10)
                if isCurrent {
                    if isPlaying {
                        PlayingBarsView()
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if song.explicit {
                        Text("E")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 3).padding(.vertical, 1)
                            .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.black)
                    }
                    Text(song.title)
                        .font(.system(size: 16, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? env.themeState.accent : Color.primary)
                        .lineLimit(1)
                }
                Text(song.artistNamesJoined.isEmpty ? (song.album?.title ?? "") : song.artistNamesJoined)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if song.isDownloaded || env.library.downloadedFileName(songID: song.id) != nil {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(env.themeState.accent)
            }
            if showDuration, let d = song.durationSec {
                Text(formatClock(Double(d)))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            if let onMenu {
                Button(action: onMenu) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityLabel(Text("\(song.title), \(song.artistNamesJoined)"))
    }
}

public struct PlayingBarsView: View {
    @State private var phase = false
    public var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: phase ? CGFloat(8 + i * 3) : CGFloat(14 - i * 2))
            }
        }
        .padding(6)
        .background(Color.black.opacity(0.45), in: Circle())
        .onAppear { withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { phase = true } }
    }
}

public struct SectionHeader: View {
    public var title: String
    public var actionTitle: String?
    public var action: (() -> Void)?

    public init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title; self.actionTitle = actionTitle; self.action = action
    }

    public var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

public struct EmptyStateView: View {
    public var title: String
    public var message: String?
    public var retryTitle: String?
    public var onRetry: (() -> Void)?

    public init(title: String, message: String? = nil,
                retryTitle: String? = nil, onRetry: (() -> Void)? = nil) {
        self.title = title; self.message = message
        self.retryTitle = retryTitle; self.onRetry = onRetry
    }

    public var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 17, weight: .semibold))
                .multilineTextAlignment(.center)
            if let message {
                Text(message).font(.system(size: 14)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            if let retryTitle, let onRetry {
                Button(retryTitle, action: onRetry)
                    .buttonStyle(.bordered)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 72)
        .frame(maxWidth: .infinity)
    }
}

public struct LoadingPane: View {
    public var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text("Loading…").font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ShimmerRow: View {
    public var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.2)).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.2)).frame(width: 160, height: 14)
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)).frame(width: 110, height: 12)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .redacted(reason: .placeholder)
    }
}

/// Horizontal marquee for long titles (Android marquee).
public struct MarqueeText: View {
    public var text: String
    public var font: Font = .body

    @State private var offset: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0

    public init(_ text: String, font: Font = .body) { self.text = text; self.font = font }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .background(GeometryReader { tp in
                        Color.clear.onAppear { textWidth = tp.size.width }
                    })
                    .offset(x: offsetX)
            }
            .frame(width: geo.size.width, alignment: .leading)
            .clipped()
            .onAppear { containerWidth = geo.size.width }
            .onChange(of: geo.size.width) { _, v in containerWidth = v }
        }
        .frame(height: 22)
        .task(id: text) { await animate() }
    }

    private var needsScroll: Bool { textWidth > containerWidth && containerWidth > 0 }
    private var offsetX: CGFloat { needsScroll ? offset : 0 }

    private func animate() async {
        guard needsScroll else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, needsScroll else { continue }
            let distance = textWidth - containerWidth + 24
            await MainActor.run {
                withAnimation(.easeInOut(duration: max(2.0, distance / 40))) { offset = -distance }
            }
            try? await Task.sleep(nanoseconds: UInt64(max(2.0, distance / 40) * 1_000_000_000) + 1_200_000_000)
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.4)) { offset = 0 }
            }
        }
    }
}

// MARK: - Sheets (song menu, playlist picker, sleep timer, tempo, EQ)

public struct SongMenuSheet: View {
    public var song: MediaSong
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var showAddToPlaylist = false
    @State private var showSleepTimer = false
    @State private var showTempo = false
    @State private var showShareInfo = false

    public init(song: MediaSong) { self.song = song }

    private var liked: Bool { env.library.isLiked(songID: song.id) }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        ArtworkImage(url: song.thumbnailURL, size: 64, cornerRadius: 12)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.headline).lineLimit(2)
                            Text(song.artistNamesJoined).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            if let a = song.album?.title {
                                Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Button { Task { await playRadio() } } label: { menuRow("Start radio", icon: "radio") }
                    Button { env.audio.insertNext(song); dismiss() } label: { menuRow("Play next", icon: "text.line.first.and.arrowtriangle.forward") }
                    Button { env.audio.appendToQueue([song]); dismiss() } label: { menuRow("Add to queue", icon: "plus")
                    }
                    Button { showAddToPlaylist = true } label: { menuRow("Add to playlist", icon: "list.bullet.rectangle") }
                    Button { toggleLike() } label: { menuRow(liked ? "Remove from Liked" : "Add to Liked", icon: liked ? "heart.fill" : "heart") }
                    Button { downloadToggle() } label: { menuRow(isDownloaded ? "Remove download" : "Download", icon: isDownloaded ? "trash" : "arrow.down.circle") }
                    if env.audio.currentSong?.id == song.id {
                        Button { showSleepTimer = true } label: { menuRow("Sleep timer", icon: "moon.zzz") }
                        Button { showTempo = true } label: { menuRow("Playback speed", icon: "metronome") }
                    }
                }
                Section {
                    if let artist = song.artists.first {
                        NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                            menuRow("Go to artist", icon: "person")
                        }
                    }
                    if let album = song.album {
                        NavigationLink(value: AppRoute.album(album.id)) {
                            menuRow("Go to album", icon: "square.stack")
                        }
                    }
                    ShareLink(item: shareText) {
                        menuRow("Share", icon: "square.and.arrow.up")
                    }
                    Button { UIPasteboard.general.string = youtubeLink } label: { menuRow("Copy link", icon: "link") }
                    if song.source == .youtube {
                        NavigationLink(value: AppRoute.youTubeBrowse(id: "VL\(song.id)", title: "Song details")) {
                            menuRow("Media details", icon: "info.circle")
                        }
                    }
                }
            }
            .navigationTitle("Song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showAddToPlaylist) { AddToPlaylistSheet(song: song).environmentObject(env) }
            .sheet(isPresented: $showSleepTimer) { SleepTimerSheet().environmentObject(env) }
            .sheet(isPresented: $showTempo) { TempoPitchSheet().environmentObject(env) }
            .navigationDestination(for: AppRoute.self) { route in
                RootDestinationView(route: route)
            }
        }
    }

    private var isDownloaded: Bool {
        song.isDownloaded || env.library.downloadedFileName(songID: song.id) != nil
    }
    private var youtubeLink: String {
        song.source == .youtube ? "https://music.youtube.com/watch?v=\(song.id)" : song.directStreamURL?.absoluteString ?? song.id
    }
    private var shareText: String { "\(song.title) by \(song.artistNamesJoined)\n\(youtubeLink)" }

    private func menuRow(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
    }
    private func toggleLike() {
        let newVal = !liked
        env.library.setLiked(songID: song.id, liked: newVal, media: song)
        if newVal, env.settings.autoDownloadOnLike { env.downloads.enqueue(song) }
    }
    private func downloadToggle() {
        if isDownloaded {
            env.downloads.deleteDownload(song: song)
        } else {
            env.downloads.enqueue(song)
        }
    }
    private func playRadio() async {
        dismiss()
        guard song.source == .youtube else {
            await env.audio.playQueue(songs: [song], title: "Radio")
            return
        }
        if let page = try? await env.innerTube.radio(videoId: song.id), !page.songs.isEmpty {
            await env.audio.playQueue(songs: page.songs, title: "Radio", isRadio: true)
        }
    }
}

public struct AddToPlaylistSheet: View {
    public var song: MediaSong?
    public var songs: [MediaSong] = []
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var showCreate = false

    public init(song: MediaSong) { self.song = song; self.songs = [song] }
    public init(songs: [MediaSong]) { self.songs = songs }

    public var body: some View {
        NavigationStack {
            List {
                if env.library.allPlaylists().isEmpty {
                    EmptyStateView(title: "No playlists yet", message: "Create your first playlist to organize music.")
                }
                ForEach(env.library.allPlaylists(), id: \.id) { pl in
                    Button {
                        for s in songs { env.library.addToPlaylist(playlistID: pl.id, song: s) }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistThumbView(playlistID: pl.id)
                            VStack(alignment: .leading) {
                                Text(pl.title).font(.body)
                                Text("\(env.library.playlistSongs(playlistID: pl.id).count) songs")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button { showCreate = true } label: { Label("New playlist", systemImage: "plus") }
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $showCreate) {
                NavigationStack {
                    Form {
                        TextField("Playlist name", text: $newTitle)
                    }
                    .navigationTitle("New playlist")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showCreate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Create") {
                                let pl = env.library.createPlaylist(title: newTitle.isEmpty ? "Untitled" : newTitle, songs: songs)
                                _ = pl
                                showCreate = false
                                dismiss()
                            }
                            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }
}

public struct PlaylistThumbView: View {
    public var playlistID: String
    @EnvironmentObject private var env: AppEnvironment
    public var body: some View {
        let songs = env.library.playlistSongs(playlistID: playlistID).prefix(1).first
        ArtworkImage(url: songs?.thumbnailURL, size: 52, cornerRadius: 10)
    }
}

public struct SleepTimerSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var minutes: Double = 30
    @State private var finishSong = false
    @State private var fadeOut = true

    public var body: some View {
        NavigationStack {
            Form {
                Section("Timer") {
                    Text("\(Int(minutes)) minutes")
                        .font(.system(size: 28, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .center)
                    Slider(value: $minutes, in: 1...120, step: 1)
                    HStack(spacing: 8) {
                        ForEach([5, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                            Button("\(m)") { minutes = Double(m) }
                                .buttonStyle(.bordered)
                                .tint(Int(minutes) == m ? env.themeState.accent : .secondary)
                        }
                    }
                }
                Section {
                    Toggle("Finish current song", isOn: $finishSong)
                    Toggle("Fade out", isOn: $fadeOut)
                }
                Section {
                    if env.audio.sleepTimerEndsAt != nil {
                        Button(role: .destructive) {
                            env.audio.stopSleepTimer(); dismiss()
                        } label: { Text("Cancel timer (\(formatClock(env.audio.sleepTimerRemainingSec)) left)") }
                    }
                }
            }
            .navigationTitle("Sleep timer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        env.audio.sleepTimerFinishSong = finishSong
                        env.audio.setSleepTimer(minutes: Int(minutes), finishSong: finishSong, fadeOut: fadeOut)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

public struct TempoPitchSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var rate: Float = 1.0

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Speed \(String(format: "%.2fx", rate))")
                    Slider(value: $rate, in: 0.25...2.0, step: 0.01) { editing in
                        if !editing { env.audio.playbackRate = rate }
                    }
                    HStack {
                        Button("0.5x") { rate = 0.5; env.audio.playbackRate = rate }
                        Button("1.0x") { rate = 1.0; env.audio.playbackRate = rate }
                        Button("1.5x") { rate = 1.5; env.audio.playbackRate = rate }
                        Button("2.0x") { rate = 2.0; env.audio.playbackRate = rate }
                    }
                    .buttonStyle(.bordered)
                }
                Section {
                    Text("Pitch stays the same at any speed.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Playback speed")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { rate = env.audio.playbackRate }
        }
        .presentationDetents([.medium])
    }
}

