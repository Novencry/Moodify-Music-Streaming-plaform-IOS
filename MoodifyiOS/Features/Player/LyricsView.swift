// Moodify iOS — synced lyrics overlay (mirrors Android ui/player/LyricsScreen.kt)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// ENHANCED (default): word-by-word karaoke fill + per-line glow, distant-line
// blur, auto-scroll, tap-to-seek. V2: Apple-Music stacked lines.
// Sync offset (per-song/global ±5000ms), translation (AI), romanization,
// share-as-image, transport auto-hides after 5s (AUTO mode).

import SwiftUI
import UIKit

public struct LyricsView: View {
    public var onClose: () -> Void
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    @State private var lyrics: LyricsResult?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var offsetMs: Int = 0
    @State private var showOffsetSheet = false
    @State private var translatedCache: [String] = []
    @State private var isTranslating = false
    @State private var showTransport = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing: Double?
    @State private var showMenu = false
    @State private var shareItem: ShareImageItem?

    public init(onClose: @escaping () -> Void = {}) { self.onClose = onClose }

    public var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                header
                content
                if showTransport { transport }
            }
        }
        .foregroundStyle(.white)
        .sheet(isPresented: $showOffsetSheet) { offsetSheet }
        .sheet(item: $shareItem) { item in
            ShareSheet(activityItems: [item.image])
        }
        .task(id: env.audio.currentSong?.id) { await load() }
        .onReceive(env.audio.$positionSec) { _ in
            // re-render handled by @Published positionSec reads in body
        }
    }

    struct ShareImageItem: Identifiable { var id = UUID(); var image: UIImage }

    @ViewBuilder
    private var background: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = env.audio.currentSong?.thumbnailURL {
                FillImage(url: url)
                    .blur(radius: 40).scaleEffect(1.2).opacity(0.55)
                    .ignoresSafeArea()
            }
            LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { onClose(); dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold)).frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(env.audio.currentSong?.title ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("Lyrics\(lyrics.map { " • \($0.provider)" } ?? "")")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            Spacer()
            Menu {
                Button(isLoading ? "Loading…" : "Refetch lyrics") { Task { await refetch() } }
                    .disabled(isLoading)
                Button(env.settings.translateLyrics ? "Hide translation" : "Translate (AI)") {
                    env.settings.translateLyrics.toggle()
                    if env.settings.translateLyrics { Task { await translate() } }
                }
                Button("Sync offset…") { showOffsetSheet = true }
                Button("Share lyrics image") { shareItem = renderShareImage().map { ShareImageItem(image: $0) } }
                Button("Search lyrics online…") { Task { await searchOnline() } }
                if let plain = lyrics?.plainText {
                    Button("Copy lyrics") { UIPasteboard.general.string = plain }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.18))
                        .frame(width: CGFloat.random(in: 160...280), height: 20)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            .redacted(reason: .placeholder)
            Spacer()
        } else if let lyrics, !lyrics.lines.isEmpty {
            syncedLines(lyrics)
        } else if let lyrics, let plain = lyrics.plainText, !plain.isEmpty {
            ScrollView {
                Text(plain)
                    .font(.system(size: 19, weight: .medium))
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "text.quote").font(.system(size: 44)).foregroundStyle(.white.opacity(0.5))
                Text("No lyrics found").font(.headline)
                if let loadError { Text(loadError).font(.subheadline).foregroundStyle(.white.opacity(0.7)) }
                Button("Search online") { Task { await searchOnline() } }
                    .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                Button("Refetch") { Task { await refetch() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func syncedLines(_ result: LyricsResult) -> some View {
        let pos = env.audio.positionSec - Double(effectiveOffsetMs) / 1000.0
        let activeIdx = activeIndex(lines: result.lines, position: pos)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: env.settings.lyricsMode == .v2 ? 26 : 20) {
                    ForEach(Array(result.lines.enumerated()), id: \.element.id) { idx, line in
                        lyricLine(line, index: idx, activeIndex: activeIdx, position: pos, lines: result.lines)
                            .id(idx)
                            .blur(radius: blurFor(idx: idx, active: activeIdx))
                            .opacity(opacityFor(idx: idx, active: activeIdx))
                    }
                    Spacer().frame(height: 160)
                }
                .padding(.horizontal, 26)
                .padding(.top, 18)
            }
            .onChange(of: activeIdx) { _, newIdx in
                if newIdx >= 0 {
                    withAnimation(env.settings.disableAnimations ? nil : .easeInOut(duration: 0.45)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
            .onTapGesture { revealTransport() }
        }
    }

    @ViewBuilder
    private func lyricLine(_ line: LyricLine, index: Int, activeIndex: Int, position: Double, lines: [LyricLine]) -> some View {
        let isActive = index == activeIndex
        let isBg = line.isBackgroundVocals
        VStack(alignment: .leading, spacing: 4) {
            if env.settings.lyricsMode == .enhanced && !line.words.isEmpty {
                karaokeText(line, position: position, isActive: isActive, isBg: isBg)
            } else {
                Text(line.text)
                    .font(.system(size: isBg ? 16 : 21, weight: isActive ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(isActive ? Color.white : Color.white.opacity(isBg ? 0.45 : 0.75))
                    .shadow(color: isActive ? env.themeState.accent.opacity(0.65) : .clear, radius: isActive ? 14 : 0)
            }
            if env.settings.translateLyrics, translatedCache.indices.contains(index), !translatedCache[index].isEmpty {
                Text(translatedCache[index])
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.6))
            }
            if shouldRomanize(line.text) {
                Text(romanized(line.text))
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if env.settings.lyricsTapToSeek {
                env.audio.seek(to: line.startSec + Double(effectiveOffsetMs) / 1000.0)
            }
            revealTransport()
        }
    }

    private func karaokeText(_ line: LyricLine, position: Double, isActive: Bool, isBg: Bool) -> some View {
        let sung = Color.white
        let waiting = Color.white.opacity(isBg ? 0.45 : 0.55)
        return Self.spacedWords(line).reduce(Text("")) { text, word in
            text + Text(word.text).foregroundColor(position >= word.startSec ? sung : waiting)
        }
        .font(.system(size: isBg ? 16 : 21, weight: isActive ? .bold : .semibold, design: .rounded))
        .shadow(color: isActive ? env.themeState.accent.opacity(0.65) : .clear, radius: isActive ? 14 : 0)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Re-derives the spaces between timed pieces from the line text, so syllables of one
    /// word stay joined and older cached lyrics without space markers still read correctly.
    static func spacedWords(_ line: LyricLine) -> [TimedWord] {
        var rest = Substring(line.text)
        return line.words.map { word in
            var piece = word
            let bare = word.text.trimmingCharacters(in: .whitespaces)
            if let range = rest.range(of: bare) {
                rest = rest[range.upperBound...]
                piece.text = bare + (rest.first?.isWhitespace == true ? " " : "")
            }
            return piece
        }
    }

    private func blurFor(idx: Int, active: Int) -> CGFloat {
        guard env.settings.lyricsLineBlur, active >= 0 else { return 0 }
        let d = abs(idx - active)
        return d <= 1 ? 0 : min(4.0, CGFloat(d - 1) * 1.2)
    }
    private func opacityFor(idx: Int, active: Int) -> Double {
        if active < 0 { return 0.85 }
        let d = abs(idx - active)
        return d == 0 ? 1.0 : d == 1 ? 0.75 : 0.5
    }

    private func activeIndex(lines: [LyricLine], position: Double) -> Int {
        var idx = -1
        for (i, l) in lines.enumerated() where l.startSec <= position { idx = i }
        return idx
    }

    private var effectiveOffsetMs: Int {
        if let song = env.audio.currentSong {
            let perSong = env.library.lyricsOffsetMs(songID: song.id)
            if perSong != 0 { return perSong }
        }
        return env.settings.globalLyricsOffsetMs
    }

    @ViewBuilder
    private var transport: some View {
        VStack(spacing: 8) {
            HStack(spacing: 26) {
                Button { Task { await env.audio.previous() } } label: { Image(systemName: "backward.fill").font(.system(size: 22)) }
                Button { env.audio.togglePlayPause() } label: {
                    Image(systemName: env.audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .frame(width: 60, height: 60)
                        .background(Color.white, in: Circle()).foregroundStyle(.black)
                }
                Button { Task { await env.audio.next() } } label: { Image(systemName: "forward.fill").font(.system(size: 22)) }
            }
            Slider(value: Binding(get: { scrubbing ?? env.audio.positionSec },
                                  set: { scrubbing = $0 }),
                   in: 0...(max(env.audio.durationSec, 1)),
                   onEditingChanged: { editing in
                       if !editing, let v = scrubbing { env.audio.seek(to: v); scrubbing = nil }
                   })
                .tint(.white)
            HStack {
                Text(formatClock(scrubbing ?? env.audio.positionSec))
                Spacer()
                Text(formatClock(env.audio.durationSec))
            }
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.1")
                Slider(value: Binding(get: { Double(env.audio.volume) }, set: { env.audio.volume = Float($0) }), in: 0...1)
                    .tint(.white)
                Image(systemName: "speaker.wave.3")
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 14)
    }

    private func revealTransport() {
        showTransport = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await MainActor.run { showTransport = false }
        }
    }

    // MARK: Data

    private func load() async {
        guard let song = env.audio.currentSong else { isLoading = false; return }
        isLoading = true; loadError = nil
        offsetMs = env.library.lyricsOffsetMs(songID: song.id)
        let result = await env.lyrics.lyrics(for: song)
        await MainActor.run {
            lyrics = result
            isLoading = false
            if result == nil { loadError = "Try refetching, or search lyrics online from the menu." }
        }
        if env.settings.translateLyrics { await translate() }
    }

    private func refetch() async {
        guard let song = env.audio.currentSong else { return }
        isLoading = true
        let result = await env.lyrics.refetch(song: song)
        await MainActor.run { lyrics = result; isLoading = false }
    }

    private func searchOnline() async {
        guard let song = env.audio.currentSong else { return }
        isLoading = true
        let query = "\(song.artistNamesJoined) \(song.title)"
        let results = await env.lyrics.searchLyrics(query: query, song: song)
        await MainActor.run {
            isLoading = false
            if let first = results.first {
                lyrics = first
                env.library.cacheLyrics(songID: song.id, result: first)
            } else {
                loadError = "No lyrics found for \"\(query)\""
            }
        }
    }

    private func translate() async {
        guard env.ai.isConfigured, let result = lyrics, !result.lines.isEmpty, !isTranslating else { return }
        isTranslating = true
        defer { isTranslating = false }
        let texts = result.lines.map(\.text)
        if let translated = try? await env.ai.translateLyrics(lines: texts, targetLanguage: Locale.current.language.languageCode?.identifier ?? "en") {
            await MainActor.run { translatedCache = translated }
        }
    }

    private func shouldRomanize(_ text: String) -> Bool {
        let hasJP = text.range(of: "[\u{3040}-\u{30FF}]", options: .regularExpression) != nil
        let hasKO = text.range(of: "[\u{AC00}-\u{D7A3}]", options: .regularExpression) != nil
        let hasZH = text.range(of: "[\u{4E00}-\u{9FFF}]", options: .regularExpression) != nil
        return (hasJP && env.settings.romanizeJapanese) || (hasKO && env.settings.romanizeKorean) || (hasZH && env.settings.romanizeChinese)
    }

    private func romanized(_ text: String) -> String {
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        return mutable as String
    }

    private func renderShareImage() -> UIImage? {
        guard let song = env.audio.currentSong, let lyrics else { return nil }
        let size = CGSize(width: 1080, height: 1350)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let accent = UIColor(env.themeState.accent)
            // background gradient
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [UIColor.black.cgColor, accent.withAlphaComponent(0.45).cgColor] as CFArray,
                                      locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: size.height), options: [])
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: UIColor.white,
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.75),
            ]
            let lineAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: UIColor.white,
            ]
            (song.title as NSString).draw(at: CGPoint(x: 70, y: 80), withAttributes: titleAttrs)
            (song.artistNamesJoined as NSString).draw(at: CGPoint(x: 70, y: 165), withAttributes: subAttrs)
            var y: CGFloat = 300
            let pos = env.audio.positionSec
            let activeIdx = activeIndex(lines: lyrics.lines, position: pos)
            for i in max(0, activeIdx - 2)...min(lyrics.lines.count - 1, activeIdx + 4) where lyrics.lines.indices.contains(i) {
                let active = i == activeIdx
                let attrs: [NSAttributedString.Key: Any] = active ? lineAttrs : [
                    .font: UIFont.systemFont(ofSize: 40, weight: .medium),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.55),
                ]
                (lyrics.lines[i].text as NSString).draw(at: CGPoint(x: 70, y: y), withAttributes: attrs)
                y += 78
            }
            ("Made with Moodify" as NSString).draw(at: CGPoint(x: 70, y: size.height - 110), withAttributes: subAttrs)
        }
    }

    @ViewBuilder
    private var offsetSheet: some View {
        NavigationStack {
            Form {
                Section("Per-song offset") {
                    Text("\(offsetMs) ms")
                        .font(.title3.weight(.semibold))
                    Slider(value: Binding(get: { Double(offsetMs) }, set: { offsetMs = Int($0) }), in: -5000...5000, step: 50)
                    HStack {
                        Button("0 ms") { offsetMs = 0 }
                        Spacer()
                        Button("Use global (\(env.settings.globalLyricsOffsetMs) ms)") { offsetMs = 0 }
                    }
                    .buttonStyle(.bordered)
                }
                Section {
                    Text("Positive delays lyrics. Global offset is set in Settings → Lyrics.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sync offset")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showOffsetSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let song = env.audio.currentSong {
                            env.library.setLyricsOffsetMs(songID: song.id, ms: offsetMs)
                        }
                        showOffsetSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

public struct ShareSheet: UIViewControllerRepresentable {
    public var activityItems: [Any]
    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
