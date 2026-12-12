// Moodify iOS — Stats + Year in Music / Wrapped (mirrors Android StatsScreen + YearInMusic + recap/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Periods Continuous/Weeks/Months/Years, totals, favourite artist/song,
// listening-by-hour + by-weekday charts, top lists. Year page: hero minutes,
// shelves, months grid, habits, share poster (1080×1920 renderer) and a
// fullscreen Story (12s chapters auto-advance).

import SwiftUI
import UIKit

public enum StatsPeriodMode: String, CaseIterable, Sendable {
    case continuous, weeks, months, years
    public var label: String {
        switch self {
        case .continuous: return "Continuous"
        case .weeks: return "Weeks"
        case .months: return "Months"
        case .years: return "Years"
        }
    }
}

public struct StatsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var mode: StatsPeriodMode = .continuous
    @State private var periodIndex = 0
    @State private var expandedSongs = false

    public init() {}

    private var range: (Date?, Date?) {
        let cal = Calendar.current
        let now = Date()
        func shift(_ component: Calendar.Component, _ n: Int) -> Date {
            cal.date(byAdding: component, value: -n, to: now) ?? now
        }
        switch mode {
        case .continuous:
            return (nil, nil)
        case .weeks:
            let weeks = [1, 4, 12, 26, 52]
            let w = weeks.indices.contains(periodIndex) ? weeks[periodIndex] : 4
            return (shift(.weekOfYear, w), now)
        case .months:
            let months = [1, 3, 6, 12]
            let m = months.indices.contains(periodIndex) ? months[periodIndex] : 3
            return (shift(.month, m), now)
        case .years:
            let startYear = Calendar.current.component(.year, from: now) - periodIndex
            var comps = DateComponents()
            comps.year = startYear; comps.month = 1; comps.day = 1
            let start = cal.date(from: comps)
            var compsEnd = DateComponents(); compsEnd.year = startYear + 1; compsEnd.month = 1; compsEnd.day = 1
            return (start, cal.date(from: compsEnd))
        }
    }

    private var snapshot: LibraryStore.StatsSnapshot {
        env.library.stats(from: range.0, to: range.1)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                headerSection
                periodControls
                if snapshot.totalPlays == 0 {
                    EmptyStateView(icon: "chart.bar", title: "No listening yet in this period",
                                   message: "Play some music and your stats will build up here.")
                } else {
                    totalsCards(snapshot)
                    favouriteCards(snapshot)
                    hourChart(snapshot)
                    weekdayChart(snapshot)
                    topArtists(snapshot)
                    topAlbums(snapshot)
                    topSongs(snapshot)
                }
                NavigationLink(value: AppRoute.yearInMusic(nil)) {
                    HStack {
                        Image(systemName: "sparkles")
                        Text("Open Year in Music")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .padding(14)
                    .background(env.themeState.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Statistics")
        .refreshable { }
    }

    @ViewBuilder
    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.bar.fill").font(.system(size: 24))
                .frame(width: 52, height: 52)
                .background(env.themeState.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(env.themeState.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your listening").font(.system(size: 20, weight: .bold))
                Text("Counted after \(env.settings.historyDurationSeconds)s of playback")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 66)
    }

    @ViewBuilder
    private var periodControls: some View {
        VStack(spacing: 10) {
            Picker("", selection: $mode) {
                ForEach(StatsPeriodMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            if mode != .continuous {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { i, label in
                            Button(label) { periodIndex = i }
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(periodIndex == i ? env.themeState.accent : Color.secondary.opacity(0.14), in: Capsule())
                                .foregroundStyle(periodIndex == i ? .white : .primary)
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var chips: [String] {
        switch mode {
        case .weeks: return ["1 week", "1 month", "3 months", "6 months", "1 year"]
        case .months: return ["1 month", "3 months", "6 months", "1 year"]
        case .years:
            let y = Calendar.current.component(.year, from: Date())
            return (0..<5).map { "\(y - $0)" }
        case .continuous: return []
        }
    }

    @ViewBuilder
    private func totalsCards(_ s: LibraryStore.StatsSnapshot) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statCard(icon: "clock.fill", value: "\(Int(s.totalMinutes)) min", label: "Time listened")
            statCard(icon: "play.circle.fill", value: "\(s.totalPlays)", label: "Plays")
            statCard(icon: "music.note.list", value: "\(s.uniqueSongs)", label: "Unique songs")
            statCard(icon: "person.2.fill", value: "\(s.uniqueArtists) · \(s.uniqueAlbums)", label: "Artists · Albums")
        }
        .padding(.horizontal, 16)
    }

    private func statCard(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(env.themeState.accent)
            Text(value).font(.system(size: 20, weight: .bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func favouriteCards(_ s: LibraryStore.StatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let fav = s.favouriteArtist {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 34)).foregroundStyle(env.themeState.accent)
                    VStack(alignment: .leading) {
                        Text("Favourite Artist").font(.caption).foregroundStyle(.secondary)
                        Text(fav).font(.system(size: 18, weight: .bold))
                    }
                }
                .padding(.horizontal, 16)
            }
            if let fav = s.favouriteSong {
                HStack(spacing: 12) {
                    ArtworkImage(url: fav.thumbnailURL, size: 56, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Favourite Song").font(.caption).foregroundStyle(.secondary)
                        Text(fav.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(fav.artistNamesJoined).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if env.audio.currentSong?.id == fav.id {
                            env.audio.togglePlayPause()
                        } else {
                            Task { await env.audio.playQueue(songs: [fav], title: "Favourite") }
                        }
                    } label: {
                        Image(systemName: env.audio.currentSong?.id == fav.id && env.audio.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44)
                            .background(env.themeState.accent, in: Circle()).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func hourChart(_ s: LibraryStore.StatsSnapshot) -> some View {
        let maxV = max(1, s.listeningByHour.max() ?? 1)
        let peak = s.listeningByHour.firstIndex(of: maxV) ?? 0
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Listening by hour")
            Text("Peak at \(peak):00").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { h in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(h == peak ? env.themeState.accent : env.themeState.accent.opacity(0.45))
                            .frame(height: CGFloat(90 * Double(s.listeningByHour[h]) / Double(maxV)) )
                            .frame(maxHeight: 90)
                        Text("\(h)").font(.system(size: 8)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 120)
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func weekdayChart(_ s: LibraryStore.StatsSnapshot) -> some View {
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let maxV = max(1, s.listeningByWeekday.max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Listening by day")
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(0..<7, id: \.self) { d in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(env.themeState.accent.opacity(0.5 + 0.5 * Double(s.listeningByWeekday[d]) / Double(maxV)))
                            .frame(height: CGFloat(80 * Double(s.listeningByWeekday[d]) / Double(maxV)))
                            .frame(maxHeight: 80)
                        Text(days[d]).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 115)
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func topArtists(_ s: LibraryStore.StatsSnapshot) -> some View {
        if !s.topArtists.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader("Top Artists")
                ForEach(Array(s.topArtists.enumerated()), id: \.offset) { idx, a in
                    HStack(spacing: 12) {
                        Text("\(idx + 1)").font(.system(size: 15, weight: .bold)).frame(width: 26)
                            .foregroundStyle(env.themeState.accent)
                        Text(a.name).font(.system(size: 16, weight: .medium))
                        Spacer()
                        Text("\(a.plays) plays").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder
    private func topAlbums(_ s: LibraryStore.StatsSnapshot) -> some View {
        if !s.topAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader("Top Albums")
                ForEach(Array(s.topAlbums.enumerated()), id: \.offset) { idx, a in
                    NavigationLink(value: AppRoute.album(a.album.id)) {
                        HStack(spacing: 12) {
                            Text("\(idx + 1)").font(.system(size: 15, weight: .bold)).frame(width: 26)
                                .foregroundStyle(env.themeState.accent)
                            ArtworkImage(url: a.album.thumbnailURL, size: 48, cornerRadius: 10)
                            VStack(alignment: .leading) {
                                Text(a.album.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                Text("\(a.plays) plays").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func topSongs(_ s: LibraryStore.StatsSnapshot) -> some View {
        if !s.topSongs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Top Songs").font(.system(size: 20, weight: .bold))
                    Spacer()
                    Button("Play all") {
                        Task { await env.audio.playQueue(songs: s.topSongs.map(\.song), title: "Top Songs") }
                    }
                    Button("Shuffle") {
                        Task { await env.audio.playQueue(songs: s.topSongs.map(\.song).shuffled(), title: "Top Songs") }
                    }
                }
                .padding(.horizontal, 16)
                ForEach(Array((expandedSongs ? s.topSongs : Array(s.topSongs.prefix(10))).enumerated()), id: \.offset) { idx, pair in
                    HStack(spacing: 12) {
                        Text("\(idx + 1)").font(.system(size: 15, weight: .bold)).frame(width: 26)
                            .foregroundStyle(env.themeState.accent)
                        SongRow(song: pair.song, isCurrent: env.audio.currentSong?.id == pair.song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: s.topSongs.map(\.song), startIndex: idx, title: "Top Songs") }
                        } onMenu: { env.songMenuRequest = pair.song }
                    }
                    .padding(.horizontal, 16)
                }
                if s.topSongs.count > 10 {
                    Button(expandedSongs ? "Show less" : "Show all \(s.topSongs.count)") { expandedSongs.toggle() }
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: - Year in Music

public struct YearInMusicView: View {
    public var filterYear: Int?
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedYear: Int
    @State private var showStory = false
    @State private var shareImage: UIImage?
    @State private var monthFilter: Int?

    public init(filterYear: Int? = nil) {
        self.filterYear = filterYear
        _selectedYear = State(initialValue: filterYear ?? Calendar.current.component(.year, from: Date()))
    }

    private var snapshot: LibraryStore.StatsSnapshot {
        let cal = Calendar.current
        var c = DateComponents(); c.year = selectedYear; c.month = 1; c.day = 1
        let start = cal.date(from: c)
        var c2 = DateComponents(); c2.year = selectedYear + 1; c2.month = 1; c2.day = 1
        let end = cal.date(from: c2)
        if let monthFilter {
            var cm = DateComponents(); cm.year = selectedYear; cm.month = monthFilter + 1; cm.day = 1
            let ms = cal.date(from: cm)
            var cm2 = DateComponents(); cm2.year = selectedYear; cm2.month = monthFilter + 2; cm2.day = 1
            let me = cal.date(from: cm2)
            return env.library.stats(from: ms, to: me)
        }
        return env.library.stats(from: start, to: end)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                yearHeader
                if snapshot.totalPlays == 0 {
                    EmptyStateView(icon: "chart.bar", title: "No listening in \(selectedYear)",
                                   message: "Your highlights for this year will appear here.")
                } else {
                    heroCard(snapshot)
                    if !snapshot.topArtists.isEmpty {
                        SectionHeader("Top Artists")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(Array(snapshot.topArtists.enumerated()), id: \.offset) { idx, a in
                                    VStack(spacing: 6) {
                                        ZStack {
                                            Circle().fill(env.themeState.accent.opacity(0.18)).frame(width: 92, height: 92)
                                            Text("\(idx + 1)").font(.system(size: 30, weight: .bold)).foregroundStyle(env.themeState.accent)
                                        }
                                        Text(a.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                        Text("\(a.plays) plays").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 92)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    if !snapshot.topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Top Songs").font(.system(size: 20, weight: .bold))
                                Spacer()
                                Button("Play all") { Task { await env.audio.playQueue(songs: snapshot.topSongs.map(\.song), title: "Top Songs \(selectedYear)") } }
                            }
                            .padding(.horizontal, 16)
                            ForEach(Array(snapshot.topSongs.prefix(5).enumerated()), id: \.offset) { idx, pair in
                                SongRow(song: pair.song, isCurrent: env.audio.currentSong?.id == pair.song.id, isPlaying: env.audio.isPlaying) {
                                    Task { await env.audio.playQueue(songs: snapshot.topSongs.map(\.song), startIndex: idx, title: "Top Songs \(selectedYear)") }
                                } onMenu: { env.songMenuRequest = pair.song }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    if !snapshot.topAlbums.isEmpty {
                        SectionHeader("Top Albums")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(Array(snapshot.topAlbums.prefix(8).enumerated()), id: \.offset) { _, pair in
                                    NavigationLink(value: AppRoute.album(pair.album.id)) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkImage(url: pair.album.thumbnailURL, size: 130, cornerRadius: 14)
                                            Text(pair.album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                            Text("\(pair.plays) plays").font(.caption).foregroundStyle(.secondary)
                                        }
                                        .frame(width: 130)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    monthsGrid
                    habitsSection(snapshot)
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Year in Music")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    ForEach(Array((2019...Calendar.current.component(.year, from: Date())).reversed()), id: \.self) { y in
                        Button("\(y)") { selectedYear = y; monthFilter = nil }
                    }
                } label: { Text("\(selectedYear) ▾").font(.system(size: 15, weight: .semibold)) }
                Button {
                    shareImage = renderPoster()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(snapshot.totalPlays == 0)
            }
        }
        .fullScreenCover(isPresented: $showStory) {
            YearStoryView(year: selectedYear, snapshot: snapshot)
                .environmentObject(env)
        }
        .sheet(item: Binding<ShareImageItem2?>(get: { shareImage.map { ShareImageItem2(image: $0) } }, set: { _ in shareImage = nil })) { item in
            ShareSheet(activityItems: [item.image])
        }
    }

    struct ShareImageItem2: Identifiable { var id = UUID(); var image: UIImage }

    @ViewBuilder
    private var yearHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(selectedYear)").font(.system(size: 34, weight: .black))
                Text(monthFilter.map { monthName($0) + " recap" } ?? "Your year in music")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if monthFilter != nil {
                Button("Full year") { monthFilter = nil }
                    .buttonStyle(.bordered)
            }
            Button("▶ Story") { showStory = true }
                .font(.system(size: 15, weight: .bold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
                .disabled(snapshot.totalPlays == 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func heroCard(_ s: LibraryStore.StatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(Int(s.totalMinutes)) minutes").font(.system(size: 30, weight: .black))
            Text("\(s.totalPlays) plays · \(s.uniqueSongs) songs · \(s.uniqueArtists) artists")
                .font(.subheadline).foregroundStyle(.white.opacity(0.8))
            if let fav = s.favouriteSong {
                HStack(spacing: 10) {
                    ArtworkImage(url: fav.thumbnailURL, size: 52, cornerRadius: 10)
                    VStack(alignment: .leading) {
                        Text("Top track").font(.caption).foregroundStyle(.white.opacity(0.7))
                        Text(fav.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [env.themeState.accent, env.themeState.accent.opacity(0.55), Color(hex: "#1B1035")],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var monthsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Months")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                ForEach(0..<12, id: \.self) { m in
                    Button {
                        monthFilter = (monthFilter == m ? nil : m)
                    } label: {
                        VStack(spacing: 4) {
                            Text(monthName(m)).font(.system(size: 14, weight: .semibold))
                            Text(monthPlays(m)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(monthFilter == m ? env.themeState.accent.opacity(0.3) : Color.secondary.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func monthName(_ m: Int) -> String {
        DateFormatter().monthSymbols[m]
    }
    private func monthPlays(_ m: Int) -> String {
        let cal = Calendar.current
        var c = DateComponents(); c.year = selectedYear; c.month = m + 1; c.day = 1
        guard let start = cal.date(from: c) else { return "0 plays" }
        var c2 = DateComponents(); c2.year = selectedYear; c2.month = m + 2; c2.day = 1
        guard let end = cal.date(from: c2) else { return "0 plays" }
        let s = env.library.stats(from: start, to: end)
        return "\(s.totalPlays) plays"
    }

    @ViewBuilder
    private func habitsSection(_ s: LibraryStore.StatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Listening habits")
            let peakHour = s.listeningByHour.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            let days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
            let peakDay = s.listeningByWeekday.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
            habitRow(icon: "clock.fill", text: "You're most active around \(peakHour):00")
            habitRow(icon: "calendar", text: "Your listening day is \(days[peakDay])")
            habitRow(icon: "flame.fill", text: "\(s.totalPlays) plays across \(s.uniqueSongs) songs this year")
        }
    }

    private func habitRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 38, height: 38)
                .background(env.themeState.accent.opacity(0.15), in: Circle())
                .foregroundStyle(env.themeState.accent)
            Text(text).font(.system(size: 15))
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private func renderPoster() -> UIImage? {
        guard snapshot.totalPlays > 0 else { return nil }
        let s = snapshot
        let size = CGSize(width: 1080, height: 1920)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let accent = UIColor(env.themeState.accent)
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [UIColor.black.cgColor, accent.withAlphaComponent(0.55).cgColor, accent.cgColor] as CFArray,
                                  locations: [0, 0.6, 1])!
            ctx.cgContext.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: size.height), options: [])
            func draw(_ text: String, at p: CGPoint, size fontSize: CGFloat, weight: UIFont.Weight = .bold, alpha: CGFloat = 1) {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: weight),
                    .foregroundColor: UIColor.white.withAlphaComponent(alpha),
                ]
                (text as NSString).draw(at: p, withAttributes: attrs)
            }
            draw("MOODIFY", at: CGPoint(x: 80, y: 110), size: 44, weight: .heavy, alpha: 0.8)
            draw("\(selectedYear)", at: CGPoint(x: 80, y: 180), size: 130, weight: .black)
            draw("Year in Music", at: CGPoint(x: 80, y: 340), size: 52, weight: .semibold, alpha: 0.85)
            draw("\(Int(s.totalMinutes))", at: CGPoint(x: 80, y: 560), size: 170, weight: .black)
            draw("minutes listened", at: CGPoint(x: 80, y: 740), size: 54, weight: .medium, alpha: 0.85)
            draw("\(s.totalPlays) plays · \(s.uniqueSongs) songs", at: CGPoint(x: 80, y: 900), size: 58, weight: .semibold)
            if let fav = s.favouriteSong {
                draw("Top track", at: CGPoint(x: 80, y: 1080), size: 44, weight: .medium, alpha: 0.8)
                draw(fav.title, at: CGPoint(x: 80, y: 1140), size: 72, weight: .bold)
                draw(fav.artistNamesJoined, at: CGPoint(x: 80, y: 1240), size: 52, weight: .medium, alpha: 0.85)
            }
            if let artist = s.favouriteArtist {
                draw("Favourite artist", at: CGPoint(x: 80, y: 1440), size: 44, weight: .medium, alpha: 0.8)
                draw(artist, at: CGPoint(x: 80, y: 1500), size: 66, weight: .bold)
            }
            draw("Made with Moodify for iOS", at: CGPoint(x: 80, y: size.height - 150), size: 42, weight: .medium, alpha: 0.7)
        }
    }
}

// MARK: - Story mode

public struct YearStoryView: View {
    public var year: Int
    public var snapshot: LibraryStore.StatsSnapshot
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var chapter = 0
    @State private var progress: CGFloat = 0
    @State private var isPaused = false

    private var chapters: [(title: String, value: String, subtitle: String)] {
        var list: [(String, String, String)] = [
            ("Your \(year)", "in music", "Let's rewind your year"),
            ("Time", "\(Int(snapshot.totalMinutes)) minutes", "of listening"),
        ]
        if let fav = snapshot.favouriteSong {
            list.append(("Top track", fav.title, fav.artistNamesJoined))
        }
        list.append(("Plays", "\(snapshot.totalPlays)", "across \(snapshot.uniqueSongs) songs"))
        if let a = snapshot.favouriteArtist {
            list.append(("Favourite artist", a, "on repeat all year"))
        }
        list.append(("Thanks", "for listening", "Made with Moodify"))
        return list
    }

    public var body: some View {
        ZStack {
            LinearGradient(colors: [env.themeState.accent, Color(hex: "#120A24")], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                // segmented progress
                HStack(spacing: 5) {
                    ForEach(0..<chapters.count, id: \.self) { i in
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.3))
                                Capsule().fill(Color.white)
                                    .frame(width: geo.size.width * chapterProgress(i))
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14)
                HStack {
                    Text("\(year) Story").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.white) }
                }
                .padding(.horizontal, 16).padding(.top, 10)
                Spacer()
                if chapters.indices.contains(chapter) {
                    let ch = chapters[chapter]
                    VStack(spacing: 14) {
                        Text(ch.title.uppercased()).font(.system(size: 14, weight: .bold)).tracking(2)
                            .foregroundStyle(.white.opacity(0.75))
                        Text(ch.value).font(.system(size: 42, weight: .black))
                            .multilineTextAlignment(.center)
                        Text(ch.subtitle).font(.system(size: 19)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 28)
                    .transition(.opacity)
                }
                Spacer()
                Text("Press and hold to pause")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
        }
        .statusBarHidden(true)
        .onLongPressGesture(minimumDuration: 0.1, pressing: { pressing in
            isPaused = pressing
        }, perform: {})
        .task(id: chapter) { await runChapter() }
        .onTapGesture {
            if chapter < chapters.count - 1 { chapter += 1 }
            else { dismiss() }
        }
    }

    private func chapterProgress(_ i: Int) -> CGFloat {
        if i < chapter { return 1 }
        if i > chapter { return 0 }
        return progress
    }

    private func runChapter() async {
        progress = 0
        let duration = chapter == chapters.count - 1 ? 1.6 : 12.0
        let steps = 100
        for step in 0...steps {
            if Task.isCancelled { return }
            while isPaused {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled { return }
            }
            progress = CGFloat(step) / CGFloat(steps)
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000 / Double(steps)))
        }
        if chapter < chapters.count - 1 {
            chapter += 1
        } else {
            dismiss()
        }
    }
}
