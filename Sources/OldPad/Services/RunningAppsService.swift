import AppKit
import Foundation

final class RunningAppsService {
    static let shared = RunningAppsService()
    static let didChangeNotification = Notification.Name("OldPadRunningAppsDidChange")

    private(set) var runningBundleIDs: Set<String> = []

    private init() {
        refreshSnapshot()
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               let bundleID = app.bundleIdentifier {
                if self.runningBundleIDs.insert(bundleID).inserted {
                    NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
                }
            }
        }
        nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               let bundleID = app.bundleIdentifier {
                if self.runningBundleIDs.remove(bundleID) != nil {
                    NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
                }
            }
        }
    }

    func refreshSnapshot() {
        let ids = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard app.activationPolicy == .regular else { return nil }
            return app.bundleIdentifier
        }
        runningBundleIDs = Set(ids)
    }

    func isRunning(bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        return runningBundleIDs.contains(bundleID)
    }

    func runningApplication(for bundleID: String) -> NSRunningApplication? {
        guard !bundleID.isEmpty else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == bundleID && $0.activationPolicy == .regular
        }
    }
}
