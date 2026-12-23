import AppKit
import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    let releaseURL: URL
    let downloadURL: URL?
    let notes: String
}

/// Zero-dependency, opt-in GitHub Releases update checker.
/// Never runs automatically or in the background — preserves 100% offline-first operation.
final class UpdateChecker {
    static let shared = UpdateChecker()

    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Hevarh1/OldPad/releases/latest")!
    private static let releasesPageURL = URL(string: "https://github.com/Hevarh1/OldPad/releases/latest")!

    private var isChecking = false

    private init() {}

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
    }

    /// Returns true if `candidate` is strictly newer than `current` using numeric dot-separated comparison.
    static func isVersionNewer(_ candidate: String, than current: String) -> Bool {
        let cParts = normalizedVersion(candidate).split(separator: ".").map { Int($0) ?? 0 }
        let curParts = normalizedVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let maxLen = max(cParts.count, curParts.count)
        for i in 0..<maxLen {
            let lhs = i < cParts.count ? cParts[i] : 0
            let rhs = i < curParts.count ? curParts[i] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        return false
    }

    func checkForUpdates(presentAbove window: NSWindow? = nil) {
        guard !isChecking else { return }
        isChecking = true

        var request = URLRequest(url: Self.latestReleaseAPI)
        request.timeoutInterval = 8.0
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("OldPad/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false

                if let error {
                    self.presentAlert(
                        title: "Couldn’t Check for Updates",
                        message: "Make sure you’re connected to the internet and try again.\n\n(\(error.localizedDescription))",
                        primaryButton: "OK",
                        presentAbove: window
                    )
                    return
                }

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    self.presentAlert(
                        title: "Couldn’t Check for Updates",
                        message: "GitHub returned status \(http.statusCode). Please try again later.",
                        primaryButton: "OK",
                        presentAbove: window
                    )
                    return
                }

                guard let data, let info = Self.parseRelease(data: data) else {
                    self.presentAlert(
                        title: "Couldn’t Check for Updates",
                        message: "The latest release information could not be read.",
                        primaryButton: "OK",
                        presentAbove: window
                    )
                    return
                }

                let current = Self.currentVersion
                if Self.isVersionNewer(info.version, than: current) {
                    let notesPreview = Self.formatNotesPreview(info.notes)
                    let message = "You’re currently on OldPad v\(current).\n\n\(notesPreview)"
                    self.presentAlert(
                        title: "OldPad v\(info.version) is Available",
                        message: message,
                        primaryButton: "Download Update",
                        secondaryButton: "Later",
                        presentAbove: window
                    ) { response in
                        if response == .alertFirstButtonReturn {
                            NSWorkspace.shared.open(info.downloadURL ?? info.releaseURL)
                        }
                    }
                } else {
                    self.presentAlert(
                        title: "You’re Up to Date!",
                        message: "OldPad v\(current) is the latest version available.",
                        primaryButton: "OK",
                        presentAbove: window
                    )
                }
            }
        }.resume()
    }

    static func parseRelease(data: Data) -> ReleaseInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            return nil
        }
        let version = normalizedVersion(tag)
        let htmlURLString = (json["html_url"] as? String) ?? releasesPageURL.absoluteString
        let releaseURL = URL(string: htmlURLString) ?? releasesPageURL
        let notes = (json["body"] as? String) ?? ""

        var dmgURL: URL?
        if let assets = json["assets"] as? [[String: Any]] {
            for asset in assets {
                if let name = asset["name"] as? String,
                   name.lowercased().hasSuffix(".dmg"),
                   let dl = asset["browser_download_url"] as? String,
                   let url = URL(string: dl) {
                    dmgURL = url
                    break
                }
            }
        }

        return ReleaseInfo(version: version, releaseURL: releaseURL, downloadURL: dmgURL, notes: notes)
    }

    private static func formatNotesPreview(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return "A new version of OldPad is ready to download from GitHub Releases."
        }
        let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: true).prefix(6)
        let preview = lines.joined(separator: "\n")
        return preview.count > 360 ? String(preview.prefix(357)) + "…" : preview
    }

    private func presentAlert(
        title: String,
        message: String,
        primaryButton: String,
        secondaryButton: String? = nil,
        presentAbove window: NSWindow?,
        completion: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.icon = NSApp.applicationIconImage
        alert.addButton(withTitle: primaryButton)
        if let secondaryButton {
            alert.addButton(withTitle: secondaryButton)
        }
        NSApp.activate()
        if let parent = window, parent.isVisible {
            // Sheets are guaranteed by WindowServer to stay attached above floating/fullscreen parents.
            alert.beginSheetModal(for: parent) { response in
                completion?(response)
            }
        } else {
            let response = alert.runModal()
            completion?(response)
        }
    }
}
