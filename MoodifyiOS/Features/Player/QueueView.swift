// Moodify iOS — queue sheet (mirrors Android ui/player/Queue.kt)
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI

public struct QueueView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var selection: Set<String> = []
    @State private var showSleep = false
    @State private var showAddToPlaylist = false
    @State private var radioSongs: [MediaSong] = []
    @State private var isLoadingRadio = false
    @State private var queueLocked = false

    public init() {}

    private var totalDuration: Double {
        env.audio.queue.reduce(0) { $0 + Double($1.durationSec ?? 0) }
    }

    public var body: some View {
        NavigationStack {
            Group {
                if env.audio.queue.isEmpty {
                    EmptyStateView(title: "Queue is empty",
                                   message: "Play something and it will appear here.")
                } else {
                    VStack(spacing: 0) {
                        queueHeader
                        List {
                            if !radioSongs.isEmpty {
                                Section("Radio stations") {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(radioChips, id: \.self) { chip in
                                                Button(chip.title) { Task { await playRadio(chip.song) } }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.small)
                                                    .disabled(isLoadingRadio)
                                            }
                                        }
                                    }
                                    .listRowInsets(EdgeInsets())
                                }
                            }
                            Section {
                                ForEach(Array(env.audio.queue.enumerated()), id: \.element.id) { index, song in
                                    queueRow(song: song, index: index)
                                }
                                .onMove { offsets, dest in
                                    env.audio.moveQueueItem(fromOffsets: offsets, toOffset: dest)
                                }
                                .onDelete { offsets in
                                    env.audio.removeQueueItems(at: offsets)
                                }
                            } header: {
                                Text(queueHeaderText)
                            }
                        }
                        .listStyle(.plain)
                        .environment(\.editMode, .constant(isEditing && !queueLocked ? .active : .inactive))
                        if !selection.isEmpty {
                            selectionToolbar
                        }
                    }
                }
            }
            .navigationTitle(env.audio.queueTitle ?? "Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button(queueLocked ? "Unlock editing" : "Lock editing") { queueLocked.toggle() }
                        Button("Sleep timer") { showSleep = true }
                        Button("Clear queue", role: .destructive) { env.audio.clearQueue() }
                    } label: { Image(systemName: "ellipsis") }
                    if !queueLocked {
                        Button(isEditing ? "Done" : "Edit") { isEditing.toggle() }
                    }
                }
            }
            .sheet(isPresented: $showSleep) { SleepTimerSheet().environmentObject(env) }
            .sheet(isPresented: $showAddToPlaylist) {
                AddToPlaylistSheet(songs: env.audio.queue.filter { selection.contains($0.id) }).environmentObject(env)
            }
            .task { await loadRadioChips() }
        }
    }

    private var queueHeaderText: String {
        "\(env.audio.queue.count) songs · \(formatClock(totalDuration))"
    }

    @ViewBuilder
    private var queueHeader: some View {
        HStack(spacing: 16) {
            Button { env.audio.setShuffle(!env.audio.shuffleEnabled) } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(env.audio.shuffleEnabled ? env.themeState.accent : .secondary)
            }
            Button { env.audio.cycleRepeat() } label: {
                Label("Repeat \(env.audio.repeatMode.rawValue)", systemImage: env.audio.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(env.audio.repeatMode != .off ? env.themeState.accent : .secondary)
            }
            Spacer()
            Text(env.together.isInRoom ? "Together session" : (env.audio.isRadioQueue ? "Radio · autoplay on" : "Queue"))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .buttonStyle(.plain)
    }

    private struct RadioChip: Hashable {
        var title: String
        var song: MediaSong
    }
    private var radioChips: [RadioChip] {
        guard let cur = env.audio.currentSong else { return [] }
        var chips = [RadioChip(title: "Start radio", song: cur)]
        for s in radioSongs.prefix(3) where s.id != cur.id {
            chips.append(RadioChip(title: s.artistNamesJoined.isEmpty ? s.title : s.artistNamesJoined, song: s))
        }
        return chips
    }

    private func loadRadioChips() async {
        guard let cur = env.audio.currentSong, cur.source == .youtube else { return }
        if let page = try? await env.innerTube.radio(videoId: cur.id) {
            radioSongs = page.songs
        }
    }

    private func playRadio(_ seed: MediaSong) async {
        isLoadingRadio = true
        defer { isLoadingRadio = false }
        if let page = try? await env.innerTube.radio(videoId: seed.id), !page.songs.isEmpty {
            await env.audio.playQueue(songs: page.songs, title: "Radio · \(seed.title)", isRadio: true)
        }
    }

    @ViewBuilder
    private func queueRow(song: MediaSong, index: Int) -> some View {
        let isCurrent = index == env.audio.currentIndex
        HStack(spacing: 12) {
            if isEditing {
                Button { toggleSelection(song.id) } label: {
                    Image(systemName: selection.contains(song.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selection.contains(song.id) ? env.themeState.accent : .secondary)
                }
                .buttonStyle(.plain)
            }
            ZStack {
                ArtworkImage(url: song.thumbnailURL, size: 48, cornerRadius: 8)
                if isCurrent && env.audio.isPlaying {
                    PlayingBarsView()
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? env.themeState.accent : .primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if isCurrent {
                        Text(env.audio.isPlaying ? "Playing" : "Paused")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(song.artistNamesJoined)
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let d = song.durationSec {
                Text(formatClock(Double(d))).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Menu {
                Button("Play next") { env.audio.insertNext(song) }
                if let artist = song.artists.first {
                    Button("Go to artist") {
                        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.artist(artist.id, artist.name))
                    }
                }
                Button("Song menu") { env.songMenuRequest = song }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15)).frame(width: 32, height: 32)
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: isEditing ? 8 : 16, bottom: 6, trailing: 12))
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditing { toggleSelection(song.id) }
            else { Task { await env.audio.playAt(index: index) } }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                env.audio.removeQueueItems(at: IndexSet(integer: index))
            } label: { Label("Remove", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            Button { env.audio.insertNext(song) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tint(.blue)
        }
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    @ViewBuilder
    private var selectionToolbar: some View {
        HStack(spacing: 16) {
            Button("All") { selection = Set(env.audio.queue.map(\.id)) }
            Button("Add to playlist") { showAddToPlaylist = true }
            Button(role: .destructive) {
                let indices = env.audio.queue.enumerated().filter { selection.contains($0.element.id) }.map(\.offset)
                env.audio.removeQueueItems(at: IndexSet(indices))
                selection.removeAll()
            } label: { Text("Remove") }
            Spacer()
            Text("\(selection.count) selected").font(.caption).foregroundStyle(.secondary)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemBackground))
    }
}
