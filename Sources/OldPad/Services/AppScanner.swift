import AppKit
import Foundation

final class AppScanner {
    static let shared = AppScanner()

    private let fileManager = FileManager.default

    private struct SearchRoot {
        let url: URL
        let isSystem: Bool
        let isUtility: Bool
        let maxDepth: Int
    }

    private func searchRoots() -> [SearchRoot] {
        let home = fileManager.homeDirectoryForCurrentUser
        return [
            SearchRoot(url: URL(fileURLWithPath: "/Applications", isDirectory: true), isSystem: false, isUtility: false, maxDepth: 2),
            SearchRoot(url: URL(fileURLWithPath: "/System/Applications", isDirectory: true), isSystem: true, isUtility: false, maxDepth: 1),
            SearchRoot(url: URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true), isSystem: true, isUtility: true, maxDepth: 1),
            SearchRoot(url: URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications", isDirectory: true), isSystem: true, isUtility: false, maxDepth: 1),
            SearchRoot(url: home.appendingPathComponent("Applications", isDirectory: true), isSystem: false, isUtility: false, maxDepth: 2)
        ]
    }

    func scanInstalledApps() -> [AppItem] {
        var discoveredByID: [String: AppItem] = [:]

        for root in searchRoots() {
            guard fileManager.fileExists(atPath: root.url.path) else { continue }
            scanDirectory(root.url, root: root, currentDepth: 0) { appURL in
                guard let item = self.makeAppItem(from: appURL, isSystemRoot: root.isSystem, isUtilityRoot: root.isUtility) else {
                    return
                }
                // Prefer user/non-system copy if duplicate bundle IDs exist
                if let existing = discoveredByID[item.id] {
                    if existing.isSystemApp && !item.isSystemApp {
                        discoveredByID[item.id] = item
                    }
                } else {
                    discoveredByID[item.id] = item
                }
            }
        }

        return discoveredByID.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func scanDirectory(_ directory: URL, root: SearchRoot, currentDepth: Int, onApp: (URL) -> Void) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for entry in entries {
            let ext = entry.pathExtension.lowercased()
            if ext == "app" {
                onApp(entry.resolvingSymlinksInPath())
                continue
            }

            if currentDepth < root.maxDepth {
                let values = try? entry.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true && values?.isPackage != true {
                    let folderName = entry.lastPathComponent
                    // Skip Utilities when scanning /System/Applications since it has its own root
                    if root.url.path == "/System/Applications" && folderName == "Utilities" {
                        continue
                    }
                    // Skip helper/uninstall folders
                    if folderName.hasPrefix(".") || folderName.lowercased().contains("uninstaller") {
                        continue
                    }
                    scanDirectory(entry, root: root, currentDepth: currentDepth + 1, onApp: onApp)
                }
            }
        }
    }

    private func makeAppItem(from url: URL, isSystemRoot: Bool, isUtilityRoot: Bool) -> AppItem? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }

        let bundle = Bundle(url: url)
        let bundleID = bundle?.bundleIdentifier ?? ""

        // Ignore background-only helper apps inside Applications if marked LSBackgroundOnly
        if let info = bundle?.infoDictionary, isPlistTruthy(info["LSBackgroundOnly"]) {
            return nil
        }

        let displayName = resolveDisplayName(for: url, bundle: bundle)
        guard !displayName.isEmpty else { return nil }

        let isSystem = isSystemRoot
            || url.path.hasPrefix("/System/")
            || url.path.hasPrefix("/usr/")

        let isUtility = isUtilityRoot
            || url.path.contains("/Utilities/")
            || Self.knownUtilityBundleIDs.contains(bundleID)

        let userAppsPrefix = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true).path + "/"
        let isRemovable = !isSystem
            && (url.path.hasPrefix("/Applications/") || url.path.hasPrefix(userAppsPrefix))
            && fileManager.isDeletableFile(atPath: url.path)

        return AppItem(
            bundleID: bundleID,
            name: displayName,
            path: url.path,
            isSystemApp: isSystem,
            isRemovable: isRemovable,
            isUtility: isUtility
        )
    }

    private func isPlistTruthy(_ value: Any?) -> Bool {
        if let boolVal = value as? Bool { return boolVal }
        if let numVal = value as? NSNumber { return numVal.boolValue }
        if let strVal = value as? String {
            return strVal == "1" || strVal.lowercased() == "true"
        }
        return false
    }

    private func resolveDisplayName(for url: URL, bundle: Bundle?) -> String {
        let localized = fileManager.displayName(atPath: url.path)
        if !localized.isEmpty {
            return localized.hasSuffix(".app") ? String(localized.dropLast(4)) : localized
        }
        if let info = bundle?.localizedInfoDictionary ?? bundle?.infoDictionary {
            if let name = info["CFBundleDisplayName"] as? String, !name.isEmpty {
                return name
            }
            if let name = info["CFBundleName"] as? String, !name.isEmpty {
                return name
            }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private static let knownUtilityBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.apple.ActivityMonitor",
        "com.apple.Console",
        "com.apple.DiskUtility",
        "com.apple.ScriptEditor2",
        "com.apple.SystemProfiler",
        "com.apple.audio.AudioMIDISetup",
        "com.apple.ColorSyncUtility",
        "com.apple.DigitalColorMeter",
        "com.apple.Grapher",
        "com.apple.KeychainAccess",
        "com.apple.MigrateAssistant",
        "com.apple.ScreenSharing",
        "com.apple.BluetoothFileExchange",
        "com.apple.AirPortUtility",
        "com.apple.BootCampAssistant",
        "com.apple.VoiceOverUtility",
        "com.apple.screenshot.launcher",
        "com.apple.print.PrintCenter"
    ]

    var watchedDirectories: [String] {
        searchRoots().map(\.url.path).filter { fileManager.fileExists(atPath: $0) }
    }
}
