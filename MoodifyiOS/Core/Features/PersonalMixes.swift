// Moodify iOS - Made for You: Discover Weekly, Daily Mix, Daylist
// GPL-3.0 - see LICENSE / NOTICE.md
//
// Port of desktop services/PersonalMixes.cpp. Scoring, artist-diversity
// picking and refresh cadence follow the desktop builders. Differences:
//   * no locally analysed audio features on iOS, so the audio-feature part of
//     the taste profile is dropped (history co-occurrence and text tokens stay);
//   * desktop's "catalog" candidates are YouTube Music results here (radio of
//     the listener's recent tracks, artist search, Quick Picks on a new install);
//   * there is no genre field, so Daylist keyword matches use title/album, and a
//     hit from the keyword search itself counts as one keyword match.

import Foundation

public enum PersonalMixKind: String, Codable, CaseIterable, Sendable {
    case discoverWeekly = "discover-weekly"
    case dailyMix = "daily-mix"
    case daylist = "daylist"
}

public struct PersonalMix: Codable, Identifiable, Hashable, Sendable {
    public var id: String { kind.rawValue }
    public var kind: PersonalMixKind
    public var name: String
    /// Calendar bucket the list was generated for (week, day, or time block).
    public var periodKey: String
    public var generatedAt: Date
    public var songs: [MediaSong]
}

public enum DaylistBlock: String, Sendable {
    case morning, day, evening, night

    public init(hour: Int) {
        switch hour {
        case 5..<11: self = .morning
        case 11..<17: self = .day
        case 17..<22: self = .evening
        default: self = .night
        }
    }

    public var name: String {
        switch self {
        case .morning: return "Daylist: Morning Acoustic"
        case .day: return "Daylist: Daylight Drive"
        case .evening: return "Daylist: Evening Unwind"
        case .night: return "Daylist: Night Frequencies"
        }
    }

    var keywords: [String] {
        switch self {
        case .morning: return ["acoustic", "folk", "soft", "morning", "chill"]
        case .day: return ["upbeat", "pop", "drive", "energy", "happy"]
        case .evening: return ["chill", "evening", "soul", "unwind", "smooth"]
        case .night: return ["night", "ambient", "chill", "sleep", "lofi"]
        }
    }
}

public enum PersonalMixPeriod {
    /// Desktop `personalMixIsStale`: weekly mix per week, daily mix per day,
    /// daylist per time block (a night block that crosses midnight is one block).
    public static func key(_ kind: PersonalMixKind, at date: Date, calendar: Calendar = .current) -> String {
        switch kind {
        case .discoverWeekly:
            let iso = Calendar(identifier: .iso8601)
            let c = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return "\(c.yearForWeekOfYear ?? 0)-W\(c.weekOfYear ?? 0)"
        case .dailyMix:
            return dayKey(date, calendar)
        case .daylist:
            let hour = calendar.component(.hour, from: date)
            let block = DaylistBlock(hour: hour)
            let anchor = (block == .night && hour < 5) ? (calendar.date(byAdding: .day, value: -1, to: date) ?? date) : date
            return "\(dayKey(anchor, calendar))-\(block.rawValue)"
        }
    }

    public static func isStale(_ mix: PersonalMix?, kind: PersonalMixKind, at date: Date) -> Bool {
        guard let mix, !mix.songs.isEmpty else { return true }
        return mix.periodKey != key(kind, at: date)
    }

    private static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Generated lists persisted in Application Support so Home does not
/// regenerate them on every appear.
@MainActor
public enum PersonalMixCache {
    private static var memory: [String: PersonalMix]?

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Moodify", isDirectory: true).appendingPathComponent("PersonalMixes.json")
    }

    public static func load() -> [String: PersonalMix] {
        if let memory { return memory }
        var decoded: [String: PersonalMix] = [:]
        if let data = try? Data(contentsOf: fileURL),
           let value = try? JSONDecoder().decode([String: PersonalMix].self, from: data) {
            decoded = value
        }
        memory = decoded
        return decoded
    }

    public static func mix(id: String) -> PersonalMix? { load()[id] }

    public static func save(_ mixes: [String: PersonalMix]) {
        memory = mixes
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(mixes) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Pure builders (desktop PersonalizationInputs + build*)

struct MixInputs {
    var history: [MediaSong] = []                       // newest first
    var topAllTime: [(song: MediaSong, plays: Int)] = []
    var top30d: [(song: MediaSong, plays: Int)] = []
    var topArtists30d: [String] = []
    var library: [MediaSong] = []                        // liked + playlist songs
    var likedKeys: Set<String> = []
    var remote: [MediaSong] = []                         // YouTube Music candidates
    var now: Date = Date()
}

struct DailyFocus {
    var artist: String
    var seed: MediaSong?
}

enum PersonalMixBuilder {
    private struct Scored {
        var song: MediaSong
        var score: Int
    }

    static func norm(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    static func key(_ song: MediaSong) -> String {
        norm(song.title) + "|" + primaryArtist(song)
    }

    static func primaryArtist(_ song: MediaSong) -> String {
        norm(song.artists.first?.name ?? "")
    }

    private static func eligible(_ song: MediaSong) -> Bool {
        if song.title.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if song.source == .rssPodcast || song.source == .radio { return false }
        if let d = song.durationSec, d > 0, d < 45 || d > 900 { return false }
        return true
    }

    /// Deduped candidates in a stable order: history, all-time top, library, remote.
    private static func candidatePool(_ i: MixInputs) -> [MediaSong] {
        var pool: [MediaSong] = []
        var seen = Set<String>()
        func add(_ songs: [MediaSong]) {
            for s in songs where seen.insert(key(s)).inserted { pool.append(s) }
        }
        add(i.history)
        add(i.topAllTime.map(\.song))
        add(i.library)
        add(i.remote)
        return pool
    }

    /// Greedy artist-diverse pick (penalty for repeating the previous artist and
    /// for a third song by the same artist).
    private static func pickGreedy(_ pool: [Scored], into result: inout [MediaSong], limit: Int, previous: String = "") {
        var pool = pool
        var counts: [String: Int] = [:]
        var previous = previous
        while !pool.isEmpty && result.count < limit {
            var bestIndex = -1
            var bestScore = -1_000_000
            for (idx, item) in pool.enumerated() {
                var adjusted = item.score
                let artist = primaryArtist(item.song)
                if !artist.isEmpty && artist == previous { adjusted -= 30 }
                if counts[artist, default: 0] >= 2 { adjusted -= 20 }
                if adjusted > bestScore { bestScore = adjusted; bestIndex = idx }
            }
            if bestIndex < 0 { break }
            let chosen = pool.remove(at: bestIndex).song
            previous = primaryArtist(chosen)
            counts[previous, default: 0] += 1
            result.append(chosen)
        }
    }

    private static func artistNames(_ song: MediaSong) -> [String] {
        song.artists.map { norm($0.name) }.filter { !$0.isEmpty }
    }

    // MARK: Taste profile (co-occurrence + text tokens)

    private struct TasteProfile {
        var coOccurrence: [String: Int] = [:]
        var textTokens: [String: Int] = [:]
        var textTokenTracks = 0
    }

    private static let stopWords: Set<String> = ["the", "and", "feat", "ft", "with", "for"]

    private static func tokens(_ song: MediaSong) -> Set<String> {
        let text = norm(song.artistNamesJoined + " " + (song.album?.title ?? "") + " " + song.title)
        var out = Set<String>()
        var current = ""
        func flush() {
            if current.count >= 3 && !stopWords.contains(current) { out.insert(current) }
            current = ""
        }
        for ch in text {
            if ch.isLetter || ch.isNumber { current.append(ch) } else { flush() }
        }
        flush()
        return out
    }

    private static func tasteProfile(_ i: MixInputs) -> TasteProfile {
        var profile = TasteProfile()
        var anchors = i.likedKeys
        for entry in i.top30d { anchors.insert(key(entry.song)) }

        // Adjacent plays in history (newest first): a neighbour of an anchor earns credit.
        if i.history.count > 1 {
            for idx in 0..<(i.history.count - 1) {
                let a = key(i.history[idx])
                let b = key(i.history[idx + 1])
                if a == b { continue }
                if anchors.contains(a) && !anchors.contains(b) { profile.coOccurrence[b, default: 0] += 1 }
                else if anchors.contains(b) && !anchors.contains(a) { profile.coOccurrence[a, default: 0] += 1 }
            }
        }
        func addTokens(_ song: MediaSong) {
            for t in tokens(song) { profile.textTokens[t, default: 0] += 1 }
            profile.textTokenTracks += 1
        }
        for entry in i.top30d { addTokens(entry.song) }
        for song in i.library where i.likedKeys.contains(key(song)) { addTokens(song) }
        return profile
    }

    private static func profileBonus(_ song: MediaSong, _ profile: TasteProfile) -> Int {
        var bonus = min(25, profile.coOccurrence[key(song), default: 0] * 9)
        if profile.textTokenTracks > 0 {
            let overlap = tokens(song).filter { profile.textTokens[$0, default: 0] > 0 }.count
            bonus += min(24, overlap * 6)
        }
        return min(bonus, 70)
    }

    // MARK: Discover Weekly

    static func discoverWeekly(_ i: MixInputs, limit: Int = 30) -> [MediaSong] {
        var heard = Set<String>()
        for s in i.history { heard.insert(key(s)) }
        for e in i.topAllTime { heard.insert(key(e.song)) }
        let topArtists = Set(i.topArtists30d.map(norm))
        let libraryKeys = Set(i.library.map(key))
        let profile = tasteProfile(i)

        var scored: [Scored] = []
        for (rank, candidate) in candidatePool(i).enumerated() {
            let k = key(candidate)
            if heard.contains(k) || !eligible(candidate) { continue }
            var score = max(0, 15 - rank)
            if artistNames(candidate).contains(where: topArtists.contains) { score += 40 }
            if i.likedKeys.contains(k) { score += 10 }
            if libraryKeys.contains(k) { score += 25 }
            if let d = candidate.durationSec, (150...300).contains(d) { score += 12 }
            score += profileBonus(candidate, profile)
            scored.append(Scored(song: candidate, score: score))
        }
        var result: [MediaSong] = []
        pickGreedy(scored, into: &result, limit: limit)

        // Familiar favourites backfill for new users and exhausted pools.
        if result.count < limit {
            var included = Set(result.map(key))
            var backfill: [Scored] = []
            for entry in i.top30d {
                let k = key(entry.song)
                if !eligible(entry.song) || included.contains(k) { continue }
                included.insert(k)
                backfill.append(Scored(song: entry.song, score: entry.plays))
            }
            pickGreedy(backfill, into: &result, limit: limit)
        }
        return result
    }

    // MARK: Daily Mix

    /// One focus artist per day, rotating through the recent top artists.
    static func dailyFocus(_ i: MixInputs, calendar: Calendar = .current) -> DailyFocus? {
        var artist = ""
        if !i.topArtists30d.isEmpty {
            let dayOfYear = calendar.ordinality(of: .day, in: .year, for: i.now) ?? 1
            artist = i.topArtists30d[dayOfYear % min(i.topArtists30d.count, 5)]
        }
        if artist.isEmpty, let first = i.history.first { artist = first.artists.first?.name ?? "" }
        if artist.isEmpty, let first = candidatePool(i).first { artist = first.artists.first?.name ?? "" }
        if artist.isEmpty { return nil }
        let seed = i.topAllTime.first(where: { primaryArtist($0.song) == norm(artist) })?.song
            ?? candidatePool(i).first(where: { primaryArtist($0) == norm(artist) })
        return DailyFocus(artist: artist, seed: seed)
    }

    /// Track radio around the focus artist's seed (desktop buildTrackRadio).
    static func dailyMix(_ i: MixInputs, focus: DailyFocus, limit: Int = 30) -> [MediaSong] {
        let seedArtist = norm(focus.artist)
        let seedAlbum = norm(focus.seed?.album?.title ?? "")
        let seedKey = focus.seed.map(key)
        var scored: [Scored] = []
        var seen = Set<String>()
        for (rank, candidate) in candidatePool(i).enumerated() {
            let k = key(candidate)
            if k == seedKey || !seen.insert(k).inserted || !eligible(candidate) { continue }
            var score = max(0, 15 - rank)
            let artist = primaryArtist(candidate)
            if !seedArtist.isEmpty && !artist.isEmpty {
                if artist == seedArtist { score += 40 }
                else if artist.contains(seedArtist) || seedArtist.contains(artist) { score += 25 }
            }
            if !seedAlbum.isEmpty && norm(candidate.album?.title ?? "") == seedAlbum { score += 30 }
            if i.likedKeys.contains(k) { score += 10 }
            if let d = candidate.durationSec {
                if (150...300).contains(d) { score += 12 }
                else if (120...420).contains(d) { score += 6 }
            }
            scored.append(Scored(song: candidate, score: score))
        }
        var result: [MediaSong] = []
        pickGreedy(scored, into: &result, limit: limit, previous: seedArtist)
        return result
    }

    // MARK: Daylist

    static func daylist(_ i: MixInputs, block: DaylistBlock, limit: Int = 30) -> [MediaSong] {
        let keywords = block.keywords
        let topArtists = Set(i.topArtists30d.map(norm))
        let libraryKeys = Set(i.library.map(key))
        let historyKeys = Set(i.history.map(key))
        let remoteKeys = Set(i.remote.map(key))
        let profile = tasteProfile(i)

        var scored: [Scored] = []
        for (rank, candidate) in candidatePool(i).enumerated() {
            if !eligible(candidate) { continue }
            let k = key(candidate)
            var score = max(0, 15 - rank)
            let haystack = norm((candidate.album?.title ?? "") + " " + candidate.title)
            for kw in keywords where haystack.contains(kw) { score += 25 }
            if artistNames(candidate).contains(where: topArtists.contains) { score += 20 }
            var source = 0
            if historyKeys.contains(k) { source += 20 }
            if libraryKeys.contains(k) { source += 30 }
            score += min(source, 35)
            if source == 0 && remoteKeys.contains(k) { score += 25 }
            if i.likedKeys.contains(k) { score += 10 }
            score += profileBonus(candidate, profile)
            scored.append(Scored(song: candidate, score: score))
        }
        var result: [MediaSong] = []
        pickGreedy(scored, into: &result, limit: limit)
        return result
    }
}

// MARK: - Service

@MainActor
public final class PersonalMixService: ObservableObject {
    @Published public private(set) var mixes: [PersonalMix] = []
    @Published public private(set) var isGenerating = false

    private var lastEmptyAttempt: [PersonalMixKind: Date] = [:]
    private let retryAfterEmpty: TimeInterval = 15 * 60

    public init() {
        mixes = Self.ordered(PersonalMixCache.load())
    }

    private static func ordered(_ cache: [String: PersonalMix]) -> [PersonalMix] {
        PersonalMixKind.allCases.compactMap { cache[$0.rawValue] }.filter { !$0.songs.isEmpty }
    }

    /// Regenerates only the mixes whose period rolled over (or that never
    /// produced songs); everything else is served from the cache.
    public func refresh(library: LibraryStore, innerTube: InnerTubeClient) async {
        guard !isGenerating else { return }
        let now = Date()
        var cache = PersonalMixCache.load()
        mixes = Self.ordered(cache)
        let due = PersonalMixKind.allCases.filter { kind in
            guard PersonalMixPeriod.isStale(cache[kind.rawValue], kind: kind, at: now) else { return false }
            if let last = lastEmptyAttempt[kind], now.timeIntervalSince(last) < retryAfterEmpty { return false }
            return true
        }
        guard !due.isEmpty else { return }

        isGenerating = true
        defer { isGenerating = false }
        let inputs = Self.gatherInputs(library: library, now: now)
        var quickPicksCache: [MediaSong]?
        let quickPicks: () async -> [MediaSong] = { [weak self] in
            if let quickPicksCache { return quickPicksCache }
            let songs = await self?.fetchQuickPicks(innerTube) ?? []
            quickPicksCache = songs
            return songs
        }

        for kind in due {
            let songs: [MediaSong]
            var name = ""
            switch kind {
            case .discoverWeekly:
                name = "Discover Weekly"
                songs = await buildDiscover(inputs, innerTube, quickPicks)
            case .dailyMix:
                name = "Daily Mix"
                songs = await buildDaily(inputs, innerTube, quickPicks)
            case .daylist:
                let block = DaylistBlock(hour: Calendar.current.component(.hour, from: now))
                name = block.name
                songs = await buildDaylist(inputs, block, innerTube)
            }
            if songs.isEmpty {
                lastEmptyAttempt[kind] = now
                continue
            }
            lastEmptyAttempt[kind] = nil
            cache[kind.rawValue] = PersonalMix(kind: kind, name: name,
                                               periodKey: PersonalMixPeriod.key(kind, at: now),
                                               generatedAt: now, songs: songs)
            PersonalMixCache.save(cache)
            mixes = Self.ordered(cache)
        }
    }

    // MARK: Inputs

    private static func gatherInputs(library: LibraryStore, now: Date) -> MixInputs {
        var inputs = MixInputs()
        inputs.now = now
        inputs.history = library.historyEvents(limit: 300).map(\.song)
        inputs.topAllTime = library.mostPlayedSongs(limit: 100).map { ($0.toMediaSong(), $0.playCount) }
        let snap = library.stats(from: Calendar.current.date(byAdding: .day, value: -30, to: now))
        inputs.top30d = snap.topSongs.map { ($0.song, $0.plays) }
        inputs.topArtists30d = snap.topArtists.map(\.name)

        let liked = library.likedSongs().map { $0.toMediaSong() }
        inputs.likedKeys = Set(liked.map(PersonalMixBuilder.key))
        var libraryTracks = liked
        for playlist in library.allPlaylists() { libraryTracks += library.playlistSongs(playlistID: playlist.id) }
        inputs.library = libraryTracks
        return inputs
    }

    // MARK: Remote candidates (YouTube Music)

    private func fetchQuickPicks(_ innerTube: InnerTubeClient) async -> [MediaSong] {
        guard let sections = try? await innerTube.home() else { return [] }
        return sections.first(where: { !$0.songs.isEmpty })?.songs ?? []
    }

    private func radio(_ seed: MediaSong, _ innerTube: InnerTubeClient) async -> [MediaSong] {
        guard seed.source == .youtube else { return [] }
        return (try? await innerTube.radio(videoId: seed.id).songs) ?? []
    }

    private func radios(_ seeds: [MediaSong], _ innerTube: InnerTubeClient) async -> [MediaSong] {
        await withTaskGroup(of: (Int, [MediaSong]).self) { group in
            for (idx, seed) in seeds.enumerated() {
                group.addTask { @MainActor in (idx, await self.radio(seed, innerTube)) }
            }
            var byIndex: [Int: [MediaSong]] = [:]
            for await (idx, songs) in group { byIndex[idx] = songs }
            return seeds.indices.flatMap { byIndex[$0] ?? [] }
        }
    }

    private func search(_ query: String, _ innerTube: InnerTubeClient) async -> [MediaSong] {
        (try? await innerTube.search(query: query, filter: .song).songs) ?? []
    }

    /// First songs of distinct artists, used as radio seeds.
    private static func seeds(from songs: [MediaSong], count: Int) -> [MediaSong] {
        var seen = Set<String>()
        var out: [MediaSong] = []
        for s in songs where s.source == .youtube {
            if seen.insert(PersonalMixBuilder.primaryArtist(s)).inserted { out.append(s) }
            if out.count == count { break }
        }
        return out
    }

    private func dedupe(_ songs: [MediaSong]) -> [MediaSong] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }

    // MARK: Per-kind builds

    private func buildDiscover(_ base: MixInputs, _ innerTube: InnerTubeClient,
                               _ quickPicks: () async -> [MediaSong]) async -> [MediaSong] {
        var inputs = base
        var remote: [MediaSong] = []
        var seeds = Self.seeds(from: base.top30d.map(\.song), count: 3)
        if seeds.isEmpty { seeds = Self.seeds(from: base.history, count: 3) }
        if seeds.isEmpty {
            // New install: Quick Picks and its radios stand in for the desktop catalog.
            let qp = await quickPicks()
            remote += qp
            seeds = Self.seeds(from: qp, count: 3)
        }
        remote += await radios(seeds, innerTube)
        inputs.remote = dedupe(remote)
        return PersonalMixBuilder.discoverWeekly(inputs)
    }

    private func buildDaily(_ base: MixInputs, _ innerTube: InnerTubeClient,
                            _ quickPicks: () async -> [MediaSong]) async -> [MediaSong] {
        var inputs = base
        var focus = PersonalMixBuilder.dailyFocus(inputs)
        if focus == nil {
            inputs.remote = await quickPicks()
            focus = PersonalMixBuilder.dailyFocus(inputs)
        }
        guard let focus else { return [] }

        var remote = inputs.remote
        let artistHits = await search(focus.artist, innerTube)
        remote += artistHits
        let seed = focus.seed
            ?? artistHits.first(where: { PersonalMixBuilder.primaryArtist($0) == PersonalMixBuilder.norm(focus.artist) })
        if let seed { remote += await radio(seed, innerTube) }
        inputs.remote = dedupe(remote)
        return PersonalMixBuilder.dailyMix(inputs, focus: focus)
    }

    private func buildDaylist(_ base: MixInputs, _ block: DaylistBlock, _ innerTube: InnerTubeClient) async -> [MediaSong] {
        var inputs = base
        let kw = block.keywords
        var queries = ["\(kw[0]) \(kw[1]) songs"]
        if let top = base.topArtists30d.first { queries.append("\(top) \(kw[0])") }
        else { queries.append("\(kw[2]) \(kw[3]) songs") }
        var remote: [MediaSong] = []
        for q in queries { remote += await search(q, innerTube) }
        inputs.remote = dedupe(remote)
        return PersonalMixBuilder.daylist(inputs, block: block)
    }
}
