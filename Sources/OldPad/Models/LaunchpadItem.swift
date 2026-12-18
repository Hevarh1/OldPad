import Foundation

struct AppItem: Identifiable, Hashable, Codable {
    let id: String              // Bundle identifier (or fallback standardized path)
    let bundleID: String
    var name: String
    var path: String
    var isSystemApp: Bool
    var isRemovable: Bool
    var isUtility: Bool

    var url: URL {
        URL(fileURLWithPath: path)
    }

    init(
        bundleID: String,
        name: String,
        path: String,
        isSystemApp: Bool,
        isRemovable: Bool,
        isUtility: Bool
    ) {
        self.id = bundleID.isEmpty ? path : bundleID
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.isSystemApp = isSystemApp
        self.isRemovable = isRemovable
        self.isUtility = isUtility
    }
}

struct FolderItem: Identifiable, Hashable {
    let id: UUID
    var title: String
    var apps: [AppItem]

    init(id: UUID = UUID(), title: String, apps: [AppItem]) {
        self.id = id
        self.title = title
        self.apps = apps
    }
}

enum LaunchpadItem: Identifiable, Hashable {
    case app(AppItem)
    case folder(FolderItem)

    var id: String {
        switch self {
        case .app(let app):
            return "app:\(app.id)"
        case .folder(let folder):
            return "folder:\(folder.id.uuidString)"
        }
    }

    var displayName: String {
        switch self {
        case .app(let app):
            return app.name
        case .folder(let folder):
            return folder.title
        }
    }

    var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }

    var asApp: AppItem? {
        if case .app(let app) = self { return app }
        return nil
    }

    var asFolder: FolderItem? {
        if case .folder(let folder) = self { return folder }
        return nil
    }
}

struct GridLocation: Equatable {
    var page: Int
    var index: Int
}
