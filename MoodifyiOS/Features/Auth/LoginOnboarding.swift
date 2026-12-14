// Moodify iOS — login + onboarding (mirrors Android LoginScreen + OnboardingScreen)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Login: WKWebView to accounts.google.com (continue=music.youtube.com);
// extract SAPISID-family cookies → stored as innerTubeCookie; visitorData +
// dataSyncId mined from account menu / page. Onboarding pager:
// Welcome → Permissions → Login → Community.

import SwiftUI
import WebKit
import UserNotifications
import AVFoundation

// MARK: - Login

public struct LoginView: View {
    public var onLoggedIn: (() -> Void)?
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var webView: WKWebView?
    @State private var statusText = "Sign in with your Google account, then tap Done."
    @State private var isChecking = false

    public init(onLoggedIn: (() -> Void)? = nil) { self.onLoggedIn = onLoggedIn }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(statusText)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button {
                    Task { await finishLogin() }
                } label: {
                    Group {
                        if isChecking { ProgressView().controlSize(.small) } else { Text("Done").font(.system(size: 15, weight: .semibold)) }
                    }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isChecking)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            WebViewRepresentable(url: loginURL, webView: $webView)
        }
        .navigationTitle("Sign in")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var loginURL: URL {
        URL(string: "https://accounts.google.com/ServiceLogin?continue=https://music.youtube.com/&service=youtube")!
    }

    private func finishLogin() async {
        isChecking = true
        defer { isChecking = false }
        guard let webView else {
            statusText = "Web view not ready yet."
            return
        }
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let wanted = ["SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID", "SID", "HSID", "SSID", "APISID"]
        let picked = cookies.filter { wanted.contains($0.name) || $0.domain.contains("youtube.com") || $0.domain.contains("google.com") }
        guard picked.contains(where: { $0.name == "SAPISID" || $0.name == "__Secure-3PAPISID" }) else {
            statusText = "Not signed in yet. Finish signing in above, then tap Done."
            return
        }
        let cookieHeader = picked.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        env.settings.youtubeCookie = cookieHeader
        // Also persist to WKWebsiteDataStore default so InnerTubeClient sends it (URLSession is separate; we send manually).
        if let account = try? await env.innerTube.accountMenu() {
            if let name = account.name { env.settings.accountName = name }
            if let email = account.email { env.settings.accountEmail = email }
        }
        statusText = "Signed in ✓"
        onLoggedIn?()
        dismiss()
    }
}

public struct WebViewRepresentable: UIViewRepresentable {
    public var url: URL
    @Binding public var webView: WKWebView?

    public func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        wv.load(URLRequest(url: url))
        DispatchQueue.main.async { webView = wv }
        return wv
    }
    public func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url == nil { uiView.load(URLRequest(url: url)) }
    }
}

// MARK: - Onboarding

public struct OnboardingView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var page = 0
    @State private var micGranted = false
    @State private var notifGranted = false
    @State private var showLogin = false

    private let pageCount = 4
    private let pageTopPadding: CGFloat = 72

    private var pageAnimation: Animation? {
        env.settings.disableAnimations ? nil : .snappy(duration: 0.32)
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                welcomePage.tag(0)
                permissionsPage.tag(1)
                loginPage.tag(2)
                communityPage.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 6) {
                ForEach(0..<pageCount, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? env.themeState.accent : Color.secondary.opacity(0.3))
                        .frame(width: i == page ? 22 : 8, height: 8)
                }
            }
            .animation(pageAnimation, value: page)
            .padding(.bottom, 6)

            HStack {
                if page > 0 {
                    Button("Back") { withAnimation(pageAnimation) { page -= 1 } }
                        .buttonStyle(.bordered)
                }
                Spacer()
                if page < pageCount - 1 {
                    Button("Next") { withAnimation(pageAnimation) { page += 1 } }
                        .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                } else {
                    Button("Start listening") {
                        env.settings.onboardingCompleted = true
                    }
                    .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 26)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .sheet(isPresented: $showLogin) {
            NavigationStack { LoginView { showLogin = false }.environmentObject(env) }
        }
        .task { await refreshPermissions() }
    }

    @ViewBuilder
    private var welcomePage: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(env.themeState.accent.opacity(0.18)).frame(width: 150, height: 150)
                Image(systemName: "waveform").font(.system(size: 64, weight: .bold)).foregroundStyle(env.themeState.accent)
            }
            Text("Welcome to Moodify").font(.system(size: 30, weight: .bold))
            Text("A local-first music player for YouTube Music, with downloads, lyrics and mixes. Everything stays on your device.")
                .font(.system(size: 16)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .padding(.top, pageTopPadding)
    }

    @ViewBuilder
    private var permissionsPage: some View {
        VStack(spacing: 14) {
            Text("Permissions").font(.system(size: 26, weight: .bold)).padding(.top, pageTopPadding)
            Text("Moodify works without them, but playback and recognition are better with:")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
            VStack(spacing: 10) {
                permissionRow(icon: "bell.fill", title: "Notifications", detail: notifStatusText, granted: notifGranted) {
                    Task { await requestNotifications() }
                }
                permissionRow(icon: "mic.fill", title: "Microphone", detail: micGranted ? "Granted, used only for music recognition" : "For music recognition (Shazam)", granted: micGranted) {
                    Task { await requestMic() }
                }
                permissionRow(icon: "network", title: "Network", detail: "Always on (streaming and lyrics)", granted: true, action: nil)
                permissionRow(icon: "speaker.wave.3.fill", title: "Audio playback", detail: "Always on (plays in the background)", granted: true, action: nil)
            }
            .padding(.horizontal, 20)
            Spacer()
        }
    }

    private var notifStatusText: String {
        notifGranted ? "Granted, for Together invites & download alerts" : "For Together invites & download alerts"
    }
    private var statusTextNotifs: String { notifStatusText }

    private func permissionRow(icon: String, title: String, detail: String, granted: Bool, action: (() -> Void)?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 19))
                .frame(width: 44, height: 44)
                .background(env.themeState.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(env.themeState.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let action {
                Button("Allow", action: action).font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var loginPage: some View {
        VStack(spacing: 16) {
            Text("Optional: sign in").font(.system(size: 26, weight: .bold)).padding(.top, pageTopPadding)
            Text("Signing in syncs your YouTube Music library, liked songs and playlists.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
            VStack(alignment: .leading, spacing: 12) {
                benefitRow(icon: "heart.fill", text: "Liked songs & playlists from YouTube Music")
                benefitRow(icon: "tray.full.fill", text: "Library, albums & subscriptions sync")
                benefitRow(icon: "clock.fill", text: "History & listening stats everywhere")
            }
            .padding(.horizontal, 24)
            if env.settings.isLoggedIn {
                Label("Signed in as \(env.settings.accountName.isEmpty ? "YouTube account" : env.settings.accountName)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Sign in with Google") { showLogin = true }
                    .buttonStyle(.borderedProminent).tint(env.themeState.accent)
            }
            Button("Skip for now") { withAnimation(pageAnimation) { page = 3 } }
                .font(.subheadline)
            Spacer()
        }
    }

    private func benefitRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(env.themeState.accent).frame(width: 30)
            Text(text).font(.system(size: 15))
            Spacer()
        }
    }

    @ViewBuilder
    private var communityPage: some View {
        VStack(spacing: 16) {
            Text("Join the community").font(.system(size: 26, weight: .bold)).padding(.top, pageTopPadding)
            Text("Moodify is open source (GPL-3.0). Report bugs, request features, or just say hello.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
            VStack(spacing: 10) {
                communityLink(title: "Moodify for iOS on GitHub", url: "https://github.com/Novencry/Moodify-Music-Streaming-plaform-IOS")
                communityLink(title: "Moodify for desktop on GitHub", url: "https://github.com/Novencry/Moodify-Music-Streaming-plaform")
                communityLink(title: "Moodify for Android on GitHub", url: "https://github.com/Novencry/Moodify-Music-Streaming-plaform-Android")
                communityLink(title: "Support artists", url: "https://music.youtube.com")
            }
            .padding(.horizontal, 20)
            Spacer()
        }
    }

    private func communityLink(title: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer()
                Image(systemName: "arrow.up.right.square")
            }
            .padding(14)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func refreshPermissions() async {
        let notif = await UNUserNotificationCenter.current().notificationSettings()
        notifGranted = notif.authorizationStatus == .authorized
        micGranted = AVAudioSession.sharedInstance().recordPermission == .granted
    }
    private func requestNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshPermissions()
    }
    private func requestMic() async {
        let granted = await env.recognition.requestPermission()
        micGranted = granted
    }
}
