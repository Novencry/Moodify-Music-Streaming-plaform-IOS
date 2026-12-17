// Moodify iOS — app entry (mirrors Android MainActivity + App shell)
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI
import UIKit
import BackgroundTasks
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = ReleaseNotificationDelegate.shared
        // Background scheduled-backup task registration (Android WorkManager parity, 02:00 anchor approximated by BGProcessingTask)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.moodify.player.scheduled-backup", using: nil) { task in
            guard let task = task as? BGProcessingTask else { task.setTaskCompleted(success: false); return }
            task.expirationHandler = { } // BGProcessingTask has no cancelAllTaskRequests; work checks expiry via Task cancellation
            Task { @MainActor in
                let env = AppEnvironment.shared
                if env.backup.backupDue() {
                    let dir = env.backupScheduledDirectory()
                    _ = try? env.backup.runScheduledBackup(to: dir)
                }
                task.setTaskCompleted(success: true)
                Self.scheduleBackupTask()
            }
        }
        Self.scheduleBackupTask()
        return true
    }

    private static func scheduleBackupTask() {
        let request = BGProcessingTaskRequest(identifier: "com.moodify.player.scheduled-backup")
        request.earliestBeginDate = Date(timeIntervalSinceNow: 24 * 3600)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        DownloadDelegate.shared.backgroundEventsCompletion = completionHandler
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        Task { @MainActor in AppEnvironment.shared.handleOpenURL(url) }
        return true
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        if let url = userActivity.webpageURL {
            Task { @MainActor in AppEnvironment.shared.handleOpenURL(url) }
            return true
        }
        return false
    }
}

extension AppEnvironment {
    public func backupScheduledDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

@main
struct MoodifyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var env = AppEnvironment.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(env)
                .environmentObject(env.settings)
                .environmentObject(env.library)
                .environmentObject(env.audio)
                .environmentObject(env.themeState)
                .environmentObject(env.dj)
                .environmentObject(env.modules)
                .environmentObject(env.recognition)
                .environmentObject(env.together)
                .environmentObject(env.scrobbling)
                .tint(env.themeState.accent)
                .modelContainer(env.library.container)
                .onOpenURL { url in env.handleOpenURL(url) }
                .task {
                    env.themeState.update(settings: env.settings, artwork: nil)
                }
        }
    }
}

/// SwiftUI scene delegate is handled by the App protocol; this class exists
/// for the CarPlay scene configuration in Info.plist (UIApplicationSceneManifest).
@objc(MoodifyiOSSceneDelegate)
final class SceneDelegate: NSObject, UISceneDelegate {}
