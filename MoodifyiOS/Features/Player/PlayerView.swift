// Moodify iOS — full player + mini-player (mirrors Android ui/player/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Default design V4; backgrounds: BLUR_GRADIENT default (blurred artwork +
// gradient), DEFAULT/BLUR/GRADIENT/COLORING/GLOW/GLOW_ANIMATED/CUSTOM.
// Designs: V5 Little, V7 Immersive, V8, V9, V10, V11 get dedicated bodies;
// V1–V3/V6 map onto V1-style chrome (classic buttons) — see PORTING_MAP.
// Mini-player: 70pt glass bar, swipe-to-skip (sensitivity pref), progress ring.

import SwiftUI
import UIKit

// MARK: - Mini player

public struct MiniPlayerView: View {
    public var onTapPlayer: () -> Void
    @EnvironmentObject private var env: AppEnvironment
    @State private var dragX: CGFloat = 0
    @State private var appeared = false

    public init(onTapPlayer: @escaping () -> Void = {}) { self.onTapPlayer = onTapPlayer }

    public var body: some View {
        Group {
            if let song = env.audio.currentSong {
                HStack(spacing: 12) {
                    ZStack {
                        ArtworkImage(url: song.thumbnailURL, size: 52, cornerRadius: 12)
                        // circular buffering progress ring
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(env.themeState.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .frame(width: 58, height: 58)
                            .rotationEffect(.degrees(-90))
                            .opacity(env.audio.isBuffering ? 1 : 0)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        MarqueeText(song.title, font: .system(size: 15, weight: .semibold))
                        Text(song.artistNamesJoined)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if env.together.isInRoom {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(env.themeState.accent)
                    }
                    Button { env.audio.togglePlayPause() } label: {
                        Image(systemName: env.audio.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(env.themeState.accent, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    Button { Task { await env.audio.next() } } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .moodifyMiniGlass(style: env.settings.miniPlayerBackgroundStyle, accent: env.themeState.accent, artworkURL: song.thumbnailURL)
                .offset(x: dragX)
                .gesture(dragGesture)
                .onTapGesture { onTapPlayer() }
            }
        }
        .onAppear { appeared = true }
    }

    private var progress: CGFloat {
        guard env.audio.durationSec > 0 else { return 0 }
        return CGFloat(min(1, env.audio.positionSec / env.audio.durationSec))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                if env.settings.swipeToSong {
                    dragX = value.translation.width * 0.35
                }
            }
            .onEnded { value in
                let threshold = 70 * env.settings.swipeSensitivity + 30
                let velocity = value.velocity.width
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragX = 0 }
                guard env.settings.swipeToSong else { return }
                if value.translation.width < -threshold || velocity < -900 {
                    Task { await env.audio.next() }
                } else if value.translation.width > threshold || velocity > 900 {
                    Task { await env.audio.previous() }
                }
            }
    }
}

public struct MiniGlassModifier: ViewModifier {
    public var style: MiniPlayerBackgroundStyle
    public var accent: Color
    public var artworkURL: URL?
    @Environment(\.colorScheme) private var scheme

    public func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(backgroundFill)
                    if style == .glow || style == .gradient {
                        LinearGradient(colors: [accent.opacity(0.35), accent.opacity(0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                    if style == .glass || style == .blur || style == .acrylic {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(Color.white.opacity(scheme == .dark ? 0.16 : 0.35), lineWidth: 0.75)
                    }
                }
                .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            }
    }
    private var backgroundFill: Material {
        switch style {
        case .theme: return .ultraThickMaterial
        case .blur: return .ultraThinMaterial
        case .acrylic: return .regularMaterial
        case .glass: return .ultraThinMaterial
        case .gradient: return .ultraThinMaterial
        case .glow: return .ultraThinMaterial
        }
    }
}

public extension View {
    func moodifyMiniGlass(style: MiniPlayerBackgroundStyle, accent: Color, artworkURL: URL? = nil) -> some View {
        modifier(MiniGlassModifier(style: style, accent: accent, artworkURL: artworkURL))
    }
}

// MARK: - Full player

public struct PlayerView: View {
    public var onDismiss: () -> Void
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showMenu = false
    @State private var showSleep = false
    @State private var scrubbing: Double?
    @State private var dragSeekX: CGFloat = 0
    @State private var artworkColors: [Color] = []

    public init(onDismiss: @escaping () -> Void = {}) { self.onDismiss = onDismiss }

    public var body: some View {
        Group {
            if env.audio.currentSong != nil {
                switch env.settings.playerDesignStyle {
                case .v5: playerV5Little
                case .v7: playerV7Immersive
                case .v8: playerV8
                case .v11: playerV11
                default: playerV4ish
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "music.note.slash")
                        .font(.system(size: 52)).foregroundStyle(.secondary)
                    Text("Nothing playing").font(.headline)
                    Text(queueEmptyHint).font(.subheadline).foregroundStyle(.secondary)
                    Button("Browse home") { onDismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
            }
        }
        .sheet(isPresented: $showQueue) { QueueView().environmentObject(env).presentationDetents([.large]) }
        .sheet(isPresented: $showLyrics) { LyricsView(onClose: { showLyrics = false }).environmentObject(env) }
        .sheet(isPresented: $showMenu) {
            if let song = env.audio.currentSong {
                SongMenuSheet(song: song).environmentObject(env).presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showSleep) { SleepTimerSheet().environmentObject(env) }
        .task(id: env.audio.currentSong?.id) { await loadArtworkColors() }
    }

    private var queueEmptyHint: String {
        "Play a song from Home, Search or Library and it will show up here."
    }

    // MARK: Backgrounds

    @ViewBuilder
    private func playerBackground(song: MediaSong) -> some View {
        ZStack {
            Color.black
            switch env.settings.playerBackgroundStyle {
            case .default:
                Color(uiColor: .systemBackground)
                    .overlay(LinearGradient(colors: [env.themeState.accent.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
            case .blur, .blurGradient:
                AsyncImage(url: song.thumbnailURL) { img in
                    img.resizable().scaledToFill()
                } placeholder: { Color.black }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .blur(radius: env.settings.disableBlur ? 0 : env.settings.blurRadius)
                .scaleEffect(1.15)
                .overlay(LinearGradient(colors: [Color.black.opacity(0.45), Color.black.opacity(0.75)],
                                        startPoint: .top, endPoint: .bottom))
            case .gradient:
                LinearGradient(colors: artworkColors.isEmpty ? [Color(hex: "#595959"), Color(hex: "#202028")] : artworkColors + [Color.black],
                               startPoint: .top, endPoint: .bottom)
            case .coloring:
                let c = artworkColors.first ?? env.themeState.accent
                LinearGradient(colors: [c.opacity(0.85), Color.black], startPoint: .top, endPoint: .bottom)
            case .glow, .glowAnimated:
                glowBackground
            case .custom:
                // Custom image stored in UserDefaults path (Settings → Appearance → Customize background)
                customBackground(song: song)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.0), value: song.id)
    }

    @ViewBuilder
    private var glowBackground: some View {
        ZStack {
            Color.black
            ForEach(0..<3, id: \.self) { i in
                RadialGradient(colors: [(artworkColors.indices.contains(i) ? artworkColors[i] : env.themeState.accent).opacity(0.55), .clear],
                               center: i == 0 ? .topLeading : (i == 1 ? .center : .bottomTrailing),
                               startRadius: 10, endRadius: 420)
                .ignoresSafeArea()
            }
            LinearGradient(colors: [.clear, Color.black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private func customBackground(song: MediaSong) -> some View {
        if let path = UserDefaults.standard.string(forKey: "playerCustomBackgroundPath"),
           let img = UIImage(contentsOfFile: path) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .blur(radius: 24)
                .overlay(Color.black.opacity(0.5))
        } else {
            AsyncImage(url: song.thumbnailURL) { img in img.resizable().scaledToFill() } placeholder: { Color.black }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .blur(radius: 36).scaleEffect(1.15)
                .overlay(Color.black.opacity(0.55))
        }
    }

    private func loadArtworkColors() async {
        guard let url = env.audio.currentSong?.thumbnailURL,
              let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        let colors = ArtworkPalette.gradientColors(from: data)
        await MainActor.run { artworkColors = colors }
    }

    // MARK: Shared controls

    @ViewBuilder
    private func transportRow(big: Bool = true, tint: Color = .white) -> some View {
        HStack(spacing: big ? 28 : 20) {
            Button { env.audio.setShuffle(!env.audio.shuffleEnabled) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(env.audio.shuffleEnabled ? env.themeState.accent : tint.opacity(0.55))
            }
            Button { Task { await env.audio.previous() } } label: {
                Image(systemName: "backward.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(tint)
            }
            Button { env.audio.togglePlayPause() } label: {
                Group {
                    if atEnd {
                        Image(systemName: "arrow.counterclockwise")
                    } else {
                        Image(systemName: env.audio.isPlaying ? "pause.fill" : "play.fill")
                    }
                }
                .font(.system(size: big ? 30 : 24, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: big ? 68 : 56, height: big ? 68 : 56)
                .background(tint, in: RoundedRectangle(cornerRadius: env.audio.isPlaying ? 36 : 24, style: .continuous))
            }
            Button { Task { await env.audio.next() } } label: {
                Image(systemName: "forward.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(tint)
            }
            Button { env.audio.cycleRepeat() } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: env.audio.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(env.audio.repeatMode != .off ? env.themeState.accent : tint.opacity(0.55))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var atEnd: Bool {
        env.audio.durationSec > 0 && env.audio.positionSec >= env.audio.durationSec - 0.5 && !env.audio.isPlaying
    }

    @ViewBuilder
    private func seekBar(tint: Color = .white) -> some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { scrubbing ?? env.audio.positionSec },
                set: { scrubbing = $0 }
            ), in: 0...(max(env.audio.durationSec, 1)), onEditingChanged: { editing in
                if !editing, let v = scrubbing {
                    env.audio.seek(to: v)
                    scrubbing = nil
                }
            })
            .tint(tint)
            HStack {
                Text(formatClock(scrubbing ?? env.audio.positionSec))
                Spacer()
                Text(formatClock(env.audio.durationSec))
            }
            .font(.system(size: 12))
            .foregroundStyle(tint.opacity(0.75))
        }
    }

    @ViewBuilder
    private func titleRow(song: MediaSong, foreground: Color = .white, showActions: Bool = true) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if song.explicit {
                        Text("E").font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.black)
                    }
                    MarqueeText(song.title, font: .system(size: 22, weight: .bold))
                        .foregroundStyle(foreground)
                }
                .frame(height: 28)
                Text(song.artistNamesJoined)
                    .font(.system(size: 16))
                    .foregroundStyle(foreground.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()
            if showActions {
                Button { toggleLike(song) } label: {
                    Image(systemName: isLiked(song) ? "heart.fill" : "heart")
                        .font(.system(size: 20))
                        .foregroundStyle(isLiked(song) ? env.themeState.accent : foreground)
                        .frame(width: 40, height: 40)
                }
                Button { shareSong(song) } label: {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 18)).foregroundStyle(foreground).frame(width: 40, height: 40)
                }
                Button { showMenu = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).foregroundStyle(foreground).frame(width: 40, height: 40)
                }
            }
        }
    }

    private func isLiked(_ song: MediaSong) -> Bool { env.library.isLiked(songID: song.id) }
    private func toggleLike(_ song: MediaSong) {
        env.library.setLiked(songID: song.id, liked: !isLiked(song), media: song)
    }
    private func shareSong(_ song: MediaSong) {
        let text = "\(song.title) — \(song.artistNamesJoined)\nhttps://music.youtube.com/watch?v=\(song.id)"
        let av = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            top.present(av, animated: true)
        }
    }

    @ViewBuilder
    private func queuePeekStrip(song: MediaSong) -> some View {
        let next = nextSong
        HStack(spacing: 12) {
            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                .foregroundStyle(.white.opacity(0.8))
            VStack(alignment: .leading, spacing: 1) {
                Text(next == nil ? "Queue" : "Up next")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                Text(next.map { "\($0.title) — \($0.artistNamesJoined)" } ?? env.audio.queueTitle ?? "End of queue")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer()
            Button { showLyrics = true } label: {
                Image(systemName: "quote.bubble").font(.system(size: 17)).foregroundStyle(.white).frame(width: 40, height: 40)
            }
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet").font(.system(size: 18)).foregroundStyle(.white).frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
        .onTapGesture { showQueue = true }
    }

    private var nextSong: MediaSong? {
        guard let idx = env.audio.nextIndex(), env.audio.queue.indices.contains(idx) else { return nil }
        return env.audio.queue[idx]
    }

    private func topBar(foreground: Color = .white) -> some View {
        HStack {
            Button { onDismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            Spacer()
            VStack(spacing: 1) {
                Text(env.audio.isRadioQueue ? "RADIO" : "PLAYING FROM")
                    .font(.system(size: 10, weight: .semibold)).tracking(1.2)
                    .foregroundStyle(foreground.opacity(0.65))
                Text(env.audio.queueTitle ?? "Moodify").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(foreground).lineLimit(1)
            }
            Spacer()
            Button { showMenu = true } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).frame(width: 40, height: 40)
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 12)
    }

    // MARK: V4 (default) + V1-V3/V6/V9/V10 chrome

    private var playerV4ish: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height && geo.size.width > 600
            ScrollView {
                VStack(spacing: 0) {
                    topBar()
                    if landscape {
                        HStack(alignment: .center, spacing: 24) {
                            artworkPager(song: env.audio.currentSong!)
                                .frame(width: geo.size.width * 0.38)
                            VStack(spacing: 16) {
                                titleRow(song: env.audio.currentSong!)
                                seekBar()
                                transportRow()
                                if env.settings.showPlayerVolumeBar { volumeRow() }
                            }
                        }
                        .padding(.horizontal, 20)
                    } else {
                        artworkPager(song: env.audio.currentSong!)
                            .padding(.horizontal, 28)
                            .padding(.top, 8)
                        VStack(spacing: 14) {
                            if let playingFrom = env.audio.queueTitle, !playingFrom.isEmpty {
                                Text("Playing from \(playingFrom)")
                                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                            }
                            titleRow(song: env.audio.currentSong!)
                            seekBar()
                            transportRow()
                            if env.settings.showPlayerVolumeBar { volumeRow() }
                            if env.audio.sleepTimerEndsAt != nil {
                                sleepChip
                            }
                            queuePeekStrip(song: env.audio.currentSong!)
                        }
                        .padding(.horizontal, 28)
                        .padding(.top, 14)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .background(playerBackground(song: env.audio.currentSong!))
        .foregroundStyle(.white)
        .statusBarHidden(false)
    }

    @ViewBuilder
    private func artworkPager(song: MediaSong) -> some View {
        let corner = CGFloat(env.settings.thumbnailCornerRadius)
        VStack(spacing: 8) {
            ZStack {
                if !env.settings.hidePlayerThumbnail {
                    ArtworkImage(url: song.thumbnailURL, size: min(UIScreen.main.bounds.width - 56, 420), cornerRadius: corner)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                } else {
                    RoundedRectangle(cornerRadius: corner).fill(Color.white.opacity(0.08))
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(Image(systemName: "music.note").font(.system(size: 64)).foregroundStyle(.white.opacity(0.4)))
                }
            }
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { v in
                        if env.settings.swipeToSong {
                            if v.translation.width < -60 { Task { await env.audio.next() } }
                            else if v.translation.width > 60 { Task { await env.audio.previous() } }
                        }
                    }
            )
            if env.settings.canvasEnabled {
                CanvasArtworkView(song: song)
            }
        }
    }

    @ViewBuilder
    private func volumeRow() -> some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.1").foregroundStyle(.white.opacity(0.7))
            Slider(value: Binding(get: { Double(env.audio.volume) }, set: { env.audio.volume = Float($0) }), in: 0...1)
                .tint(.white)
            Image(systemName: "speaker.wave.3").foregroundStyle(.white.opacity(0.7))
        }
    }

    @ViewBuilder
    private var sleepChip: some View {
        Button { env.audio.stopSleepTimer() } label: {
            HStack(spacing: 6) {
                Image(systemName: "moon.zzz.fill")
                Text("\(formatClock(env.audio.sleepTimerRemainingSec)) — tap to cancel")
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(env.themeState.accent.opacity(0.25), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: V5 Little

    private var playerV5Little: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground).ignoresSafeArea()
            // progress fill behind content (Android V5 height-fill)
            GeometryReader { geo in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(env.themeState.accent.opacity(0.25))
                        .frame(height: geo.size.height * CGFloat(progressFraction))
                    Spacer()
                }
            }
            .ignoresSafeArea()
            VStack(spacing: 22) {
                topBar(foreground: .primary)
                Spacer()
                Text(env.audio.currentSong?.title ?? "")
                    .font(.system(size: 34, weight: .bold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Text(env.audio.currentSong?.artistNamesJoined ?? "")
                    .font(.system(size: 19)).foregroundStyle(.secondary)
                Text("\(formatClock(env.audio.positionSec)) / \(formatClock(env.audio.durationSec))")
                    .font(.system(size: 16, design: .monospaced)).foregroundStyle(.secondary)
                transportRow(big: true, tint: .primary)
                HStack(spacing: 28) {
                    Button { toggleLike(env.audio.currentSong!) } label: {
                        Image(systemName: isLiked(env.audio.currentSong!) ? "heart.fill" : "heart").font(.system(size: 22))
                            .foregroundStyle(isLiked(env.audio.currentSong!) ? env.themeState.accent : Color.primary)
                    }
                    Button { showQueue = true } label: { Image(systemName: "list.bullet").font(.system(size: 22)) }
                    Button { showLyrics = true } label: { Image(systemName: "quote.bubble").font(.system(size: 22)) }
                    Button { showMenu = true } label: { Image(systemName: "ellipsis").font(.system(size: 22, weight: .bold)) }
                }
                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { v in dragSeekX = v.translation.width }
                .onEnded { v in
                    // whole-surface drag = seek (Android V5)
                    env.audio.seekBy(v.translation.width / 8)
                    dragSeekX = 0
                }
        )
    }

    private var progressFraction: Double {
        guard env.audio.durationSec > 0 else { return 0 }
        return min(1, env.audio.positionSec / env.audio.durationSec)
    }

    // MARK: V7 Immersive

    @ViewBuilder
    private var playerV7Immersive: some View {
        let song = env.audio.currentSong!
        ZStack {
            Color.black.ignoresSafeArea()
            AsyncImage(url: song.thumbnailURL) { img in img.resizable().scaledToFill() } placeholder: { Color.black }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .blur(radius: 60).scaleEffect(1.3).opacity(0.8)
                .rotationEffect(.degrees(-4))
            VStack(spacing: 0) {
                topBar()
                // artwork stage ~64%
                GeometryReader { geo in
                    ArtworkImage(url: song.thumbnailURL, size: geo.size.width, cornerRadius: 0)
                        .frame(width: geo.size.width, height: geo.size.height * 0.64)
                        .clipped()
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom))
                }
                .frame(height: UIScreen.main.bounds.height * 0.55)
                VStack(spacing: 14) {
                    titleRow(song: song)
                    seekBar()
                    // codec badge in time row (Android V7)
                    if let stream = env.audio.currentStream {
                        Text(codecBadge(stream)).font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.white.opacity(0.15), in: Capsule())
                    }
                    transportRow()
                    if env.settings.showPlayerVolumeBar { volumeRow() }
                    queuePeekStrip(song: song)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
    }

    private func codecBadge(_ s: ResolvedStream) -> String {
        let mime = s.mimeType ?? ""
        if mime.contains("opus") { return "Opus" }
        if mime.contains("mp4") { return "AAC" }
        if mime.contains("flac") { return "Lossless" }
        if let kb = s.bitrateKbps { return "\(kb) kbps" }
        return "Audio"
    }

    // MARK: V8

    @ViewBuilder
    private var playerV8: some View {
        let song = env.audio.currentSong!
        ZStack {
            Color.black.ignoresSafeArea()
            AsyncImage(url: song.thumbnailURL) { img in img.resizable().scaledToFill() } placeholder: { Color.black }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .blur(radius: 48).scaleEffect(1.16).opacity(0.66)
                .overlay(Color.black.opacity(0.52))
            ScrollView {
                VStack(spacing: 18) {
                    topBar()
                    artworkPager(song: song)
                        .padding(.horizontal, 32)
                    VStack(spacing: 14) {
                        titleRow(song: song)
                        seekBar()
                        transportRow()
                        volumeRow()
                        if let stream = env.audio.currentStream {
                            Text(codecBadge(stream)).font(.caption).foregroundStyle(.white.opacity(0.7))
                        }
                        queuePeekStrip(song: song)
                    }
                    .padding(20)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.horizontal, 16)
                    Spacer(minLength: 20)
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: V11

    @ViewBuilder
    private var playerV11: some View {
        let song = env.audio.currentSong!
        let field = artworkColors.first ?? env.themeState.accent
        ZStack {
            LinearGradient(colors: [field.opacity(0.55), Color.black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    topBar()
                    artworkPager(song: song)
                        .padding(.horizontal, 32)
                    VStack(spacing: 14) {
                        titleRow(song: song)
                        seekBar()
                        transportRow()
                        if env.audio.sleepTimerEndsAt != nil { sleepChip }
                        queuePeekStrip(song: song)
                    }
                    .padding(.horizontal, 28)
                    Spacer(minLength: 16)
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
    }
}

/// Looping artwork "Canvas" video (Android canvas/): shows a small chip when
/// a canvas is available; full providers (MoodifyCanvas/Apple/Spotify/Tidal)
/// are behind CanvasService — disabled by default here.
public struct CanvasArtworkView: View {
    public var song: MediaSong
    @EnvironmentObject private var env: AppEnvironment
    @State private var canvasURL: URL?

    public var body: some View {
        Group {
            if let canvasURL {
                Text("Canvas artwork available — tap to preview")
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.black.opacity(0.4), in: Capsule())
                    .onTapGesture { /* preview handled in player menu refetch */ }
            }
        }
        .task(id: song.id) { canvasURL = nil }
        .opacity(env.settings.canvasEnabled ? 1 : 0)
    }
}
