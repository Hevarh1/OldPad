import AppKit
import ApplicationServices
import Foundation

/// Reads live notification badge labels with full Dock parity:
/// 1. Dock Accessibility (`AXStatusLabel` on Dock items) when Accessibility permission is granted.
/// 2. `lsappinfo` (`StatusLabel`) merged in for running apps that aren't in the Dock.
final class BadgeService {
    static let shared = BadgeService()
    static let didUpdateNotification = Notification.Name("OldPadBadgesDidUpdate")

    private let queue = DispatchQueue(label: "com.oldpad.app.badges", qos: .utility)
    private var timer: Timer?
    private var isActive = false
    private(set) var badgesByBundleID: [String: String] = [:]
    private(set) var hasPromptedForAccessibility: Bool {
        get { UserDefaults.standard.bool(forKey: "accessibility.hasPrompted") }
        set { UserDefaults.standard.set(newValue, forKey: "accessibility.hasPrompted") }
    }

    private init() {}

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    func requestAccessibilityPermissionIfNeeded() {
        guard !hasPromptedForAccessibility, !Self.isAccessibilityTrusted else { return }
        hasPromptedForAccessibility = true
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func badge(for bundleID: String) -> String? {
        guard !bundleID.isEmpty, AppSettings.shared.showNotificationBadges else { return nil }
        return badgesByBundleID[bundleID]
    }

    func totalBadgeCount(for apps: [AppItem]) -> Int {
        guard AppSettings.shared.showNotificationBadges else { return 0 }
        var total = 0
        for app in apps {
            if let label = badgesByBundleID[app.bundleID], let count = Int(label), count > 0 {
                total += count
            }
        }
        return total
    }

    func startPolling() {
        guard !isActive else { return }
        isActive = true
        refreshNow()
        let poll = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        RunLoop.main.add(poll, forMode: .common)
        timer = poll
    }

    func stopPolling() {
        isActive = false
        timer?.invalidate()
        timer = nil
    }

    func refreshNow() {
        guard AppSettings.shared.showNotificationBadges else {
            if !badgesByBundleID.isEmpty {
                badgesByBundleID = [:]
                NotificationCenter.default.post(name: Self.didUpdateNotification, object: self)
            }
            return
        }

        queue.async { [weak self] in
            var merged = Self.fetchBadgesFromLSAppInfo()
            if Self.isAccessibilityTrusted {
                let dockBadges = Self.fetchBadgesFromDockAX()
                for (bundleID, label) in dockBadges {
                    merged[bundleID] = label
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.badgesByBundleID != merged {
                    self.badgesByBundleID = merged
                    NotificationCenter.default.post(name: Self.didUpdateNotification, object: self)
                }
            }
        }
    }

    /// Reads `AXStatusLabel` from every item in the macOS Dock process.
    private static func fetchBadgesFromDockAX() -> [String: String] {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }

        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockElement, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let dockChildren = childrenValue as? [AXUIElement] else {
            return [:]
        }

        var result: [String: String] = [:]

        for child in dockChildren {
            var roleValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleValue) == .success,
                  (roleValue as? String) == "AXList" else {
                continue
            }

            var listItemsValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &listItemsValue) == .success,
                  let items = listItemsValue as? [AXUIElement] else {
                continue
            }

            for item in items {
                var statusValue: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &statusValue) == .success,
                      let rawLabel = statusValue as? String else {
                    continue
                }
                let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, label != "0" else { continue }

                var urlValue: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlValue) == .success,
                   let url = urlValue as? URL,
                   let bundleID = Bundle(url: url)?.bundleIdentifier,
                   !bundleID.isEmpty {
                    result[bundleID] = label
                }
            }
        }

        return result
    }

    /// Parses `lsappinfo list` for `bundleID="..."` and `StatusLabel={ "label"=... }`.
    private static func fetchBadgesFromLSAppInfo() -> [String: String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        process.arguments = ["list"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return [:]
        }

        let timeoutWork = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0, execute: timeoutWork)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutWork.cancel()

        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return [:]
        }

        var result: [String: String] = [:]
        var currentBundleID: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            // New app entry starts with a numbered line like `1) "Finder" ASN:...`
            if let parenIdx = line.firstIndex(of: ")"),
               line[..<parenIdx].allSatisfy(\.isNumber) {
                currentBundleID = nil
                continue
            }

            if line.hasPrefix("bundleID=") {
                if let extracted = extractQuotedValue(after: "bundleID=", in: line) {
                    currentBundleID = extracted
                } else {
                    currentBundleID = nil
                }
                continue
            }

            if line.hasPrefix("StatusLabel="), let bundleID = currentBundleID {
                if let label = extractStatusLabel(from: line), !label.isEmpty, label != "0" {
                    result[bundleID] = label
                }
            }
        }

        return result
    }

    private static func extractQuotedValue(after prefix: String, in line: String) -> String? {
        guard let start = line.range(of: prefix)?.upperBound else { return nil }
        let remainder = line[start...].trimmingCharacters(in: .whitespaces)
        guard remainder.hasPrefix("\"") else { return nil }
        let inner = remainder.dropFirst()
        guard let endQuote = inner.firstIndex(of: "\"") else { return nil }
        let value = String(inner[..<endQuote])
        return value.isEmpty ? nil : value
    }

    private static func extractStatusLabel(from line: String) -> String? {
        // Matches: StatusLabel={ "label"="3" } or StatusLabel={ "label"=3 }
        guard let range = line.range(of: "\"label\"=") else { return nil }
        var value = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if let braceIdx = value.firstIndex(of: "}") {
            value = value[..<braceIdx].trimmingCharacters(in: .whitespaces)
        }
        if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
            return String(value.dropFirst().dropLast())
        }
        if value == "NULL" || value.isEmpty {
            return nil
        }
        return value
    }
}
