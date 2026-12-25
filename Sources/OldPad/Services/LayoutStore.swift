import Foundation

final class LayoutStore {
    static let shared = LayoutStore()

    private let fileManager = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.oldpad.app.layoutstore", qos: .utility)

    private var storageURL: URL? {
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("OldPad", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("layout.json")
    }

    func loadAndReconcile(with installedApps: [AppItem], itemsPerPage: Int) -> LayoutState {
        let appMap = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.id, $0) })

        let loadedPersisted: PersistedLayout? = ioQueue.sync {
            guard let url = storageURL,
                  fileManager.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url) else {
                return nil
            }
            if let persisted = try? JSONDecoder().decode(PersistedLayout.self, from: data) {
                return persisted
            }
            let timestamp = Int(Date().timeIntervalSince1970)
            let backupURL = url.deletingLastPathComponent()
                .appendingPathComponent("layout.corrupted.\(timestamp).json")
            try? fileManager.copyItem(at: url, to: backupURL)
            NSLog("[OldPad] Backed up unreadable layout.json to %@", backupURL.lastPathComponent)
            return nil
        }

        if let persisted = loadedPersisted {
            let state = reconcile(persisted: persisted, with: appMap, allApps: installedApps, itemsPerPage: itemsPerPage)
            if state.toPersisted() != persisted {
                save(state)
            }
            return state
        }

        let initial = buildDefaultLayout(from: installedApps, itemsPerPage: itemsPerPage)
        save(initial)
        return initial
    }

    func save(_ state: LayoutState) {
        let persisted = state.toPersisted()
        ioQueue.async { [weak self] in
            guard let url = self?.storageURL else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(persisted) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    func resetLayout(with installedApps: [AppItem], itemsPerPage: Int) -> LayoutState {
        let fresh = buildDefaultLayout(from: installedApps, itemsPerPage: itemsPerPage)
        let persisted = fresh.toPersisted()
        ioQueue.async { [weak self] in
            guard let self, let url = self.storageURL else { return }
            try? self.fileManager.removeItem(at: url)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(persisted) else { return }
            try? data.write(to: url, options: .atomic)
        }
        return fresh
    }

    func exportLayout(_ state: LayoutState, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state.toPersisted())
        try data.write(to: url, options: .atomic)
    }

    func decodeAndReconcile(from url: URL, with installedApps: [AppItem], itemsPerPage: Int) throws -> LayoutState {
        let data = try Data(contentsOf: url)
        let persisted = try JSONDecoder().decode(PersistedLayout.self, from: data)
        let appMap = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.id, $0) })
        return reconcile(persisted: persisted, with: appMap, allApps: installedApps, itemsPerPage: itemsPerPage)
    }

    func importLayout(from url: URL, with installedApps: [AppItem], itemsPerPage: Int) throws -> LayoutState {
        let reconciled = try decodeAndReconcile(from: url, with: installedApps, itemsPerPage: itemsPerPage)
        save(reconciled)
        return reconciled
    }

    func reflow(state: LayoutState, itemsPerPage: Int) -> LayoutState {
        let perPage = max(1, itemsPerPage)
        let allItems = state.pages.flatMap { $0 }
        var newPages: [[LaunchpadItem]] = []
        var idx = 0
        while idx < allItems.count {
            let end = min(idx + perPage, allItems.count)
            newPages.append(Array(allItems[idx..<end]))
            idx = end
        }
        if newPages.isEmpty {
            newPages = [[]]
        }
        return LayoutState(pages: newPages)
    }

    private func reconcile(
        persisted: PersistedLayout,
        with appMap: [String: AppItem],
        allApps: [AppItem],
        itemsPerPage: Int
    ) -> LayoutState {
        var usedAppIDs = Set<String>()
        var pages: [[LaunchpadItem]] = []

        for rawPage in persisted.pages {
            var pageItems: [LaunchpadItem] = []
            for rawItem in rawPage {
                switch rawItem.kind {
                case .app:
                    if let id = rawItem.appID, let app = appMap[id], !usedAppIDs.contains(id) {
                        pageItems.append(.app(app))
                        usedAppIDs.insert(id)
                    }
                case .folder:
                    guard let ids = rawItem.folderAppIDs else { continue }
                    let validApps: [AppItem] = ids.compactMap { id in
                        guard let app = appMap[id], !usedAppIDs.contains(id) else { return nil }
                        usedAppIDs.insert(id)
                        return app
                    }
                    if validApps.count == 1 {
                        pageItems.append(.app(validApps[0]))
                    } else if validApps.count > 1 {
                        let folder = FolderItem(
                            id: rawItem.folderID ?? UUID(),
                            title: rawItem.folderTitle ?? "Folder",
                            apps: validApps
                        )
                        pageItems.append(.folder(folder))
                    }
                }
            }
            if !pageItems.isEmpty {
                pages.append(pageItems)
            }
        }

        // Append newly installed apps
        let newApps = allApps
            .filter { !usedAppIDs.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        if !newApps.isEmpty {
            if pages.isEmpty { pages.append([]) }
            for app in newApps {
                if let lastCount = pages.last?.count, lastCount >= itemsPerPage {
                    pages.append([.app(app)])
                } else {
                    pages[pages.count - 1].append(.app(app))
                }
            }
        }

        var state = LayoutState(pages: pages)
        state.removeEmptyPages()
        return state
    }

    private func buildDefaultLayout(from apps: [AppItem], itemsPerPage: Int) -> LayoutState {
        // Classic macOS Launchpad order: priority Apple apps -> remaining Apple apps -> "Other" Utilities folder -> user apps
        let priorityIDs: [String] = [
            "com.apple.AppStore",
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.AddressBook",
            "com.apple.iCal",
            "com.apple.reminders",
            "com.apple.Notes",
            "com.apple.FaceTime",
            "com.apple.MobileSMS",
            "com.apple.Maps",
            "com.apple.Photos",
            "com.apple.Music",
            "com.apple.TV",
            "com.apple.podcasts",
            "com.apple.news",
            "com.apple.iBooksX",
            "com.apple.systempreferences",
            "com.apple.Preview",
            "com.apple.TextEdit",
            "com.apple.QuickTimePlayerX",
            "com.apple.calculator",
            "com.apple.Dictionary",
            "com.apple.clock",
            "com.apple.weather",
            "com.apple.finder"
        ]

        let utilities = apps
            .filter { $0.isUtility && $0.isSystemApp }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let utilityIDs = Set(utilities.map(\.id))

        let nonUtilityApps = apps.filter { !utilityIDs.contains($0.id) }
        var orderedItems: [LaunchpadItem] = []
        var placed = Set<String>()

        let map = Dictionary(uniqueKeysWithValues: nonUtilityApps.map { ($0.id, $0) })
        for id in priorityIDs {
            if let app = map[id] {
                orderedItems.append(.app(app))
                placed.insert(app.id)
            }
        }

        let remainingSystem = nonUtilityApps
            .filter { $0.isSystemApp && !placed.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        for app in remainingSystem {
            orderedItems.append(.app(app))
            placed.insert(app.id)
        }

        if utilities.count >= 2 {
            orderedItems.append(.folder(FolderItem(title: "Other", apps: utilities)))
        } else if let single = utilities.first {
            orderedItems.append(.app(single))
        }

        let userApps = nonUtilityApps
            .filter { !$0.isSystemApp && !placed.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        for app in userApps {
            orderedItems.append(.app(app))
        }

        var pages: [[LaunchpadItem]] = []
        var index = 0
        while index < orderedItems.count {
            let end = min(index + itemsPerPage, orderedItems.count)
            pages.append(Array(orderedItems[index..<end]))
            index = end
        }

        if pages.isEmpty {
            pages = [[]]
        }

        return LayoutState(pages: pages)
    }
}
