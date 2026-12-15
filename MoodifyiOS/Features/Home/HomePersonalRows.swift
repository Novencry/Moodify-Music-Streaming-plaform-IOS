// Moodify iOS - Home rows: Made for You and Release Radar (+ mix list view)
// GPL-3.0 - see LICENSE / NOTICE.md
//
// Self-contained: each row owns its service and loads itself, so HomeView only
// has to place `MadeForYouRow()` and `ReleaseRadarRow()`.

import SwiftUI

public struct MadeForYouRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var service = PersonalMixService()

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
                .task { await service.refresh(library: env.library, innerTube: env.innerTube) }
            if !service.mixes.isEmpty || service.isGenerating {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeader("Made for You")
                    if service.mixes.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(service.mixes) { mix in
                                    NavigationLink(value: AppRoute.personalMix(mix.id)) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkImage(url: mix.songs.first?.thumbnailURL, size: 150, cornerRadius: 16)
                                            Text(mix.name).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text("\(mix.songs.count) songs").font(.caption).foregroundStyle(.secondary)
                                        }
                                        .frame(width: 150, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }
}

public struct ReleaseRadarRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var service = ReleaseRadarService()

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
                .task { await service.refreshIfDue(library: env.library, innerTube: env.innerTube) }
            if !service.items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeader("Release Radar")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(service.items) { item in
                                NavigationLink(value: AppRoute.album(item.id)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(url: item.thumbnailURL, size: 140, cornerRadius: 14)
                                        Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(width: 140, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }
}

public struct PersonalMixDetailView: View {
    public var mixID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var mix: PersonalMix?
    @State private var isLoaded = false

    public init(mixID: String) { self.mixID = mixID }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let mix {
                    ImmersiveHeader(artworkURL: mix.songs.first?.thumbnailURL, title: mix.name,
                                    subtitle: "\(mix.songs.count) songs")
                    PlaybackActionRow(songs: mix.songs, title: mix.name) { env.downloads.enqueueAll(mix.songs) }
                    ForEach(Array(mix.songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: mix.songs, startIndex: idx, title: mix.name) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                } else if isLoaded {
                    EmptyStateView(title: "Nothing here yet",
                                   message: "This list is built from your listening and will appear on Home.")
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(mix?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            mix = PersonalMixCache.mix(id: mixID)
            isLoaded = true
        }
    }
}
