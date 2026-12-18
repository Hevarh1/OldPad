import Foundation

struct PersistedItem: Codable, Equatable {
    enum Kind: String, Codable {
        case app
        case folder
    }

    let kind: Kind
    let appID: String?
    let folderID: UUID?
    let folderTitle: String?
    let folderAppIDs: [String]?

    static func app(_ id: String) -> PersistedItem {
        PersistedItem(kind: .app, appID: id, folderID: nil, folderTitle: nil, folderAppIDs: nil)
    }

    static func folder(id: UUID, title: String, appIDs: [String]) -> PersistedItem {
        PersistedItem(kind: .folder, appID: nil, folderID: id, folderTitle: title, folderAppIDs: appIDs)
    }
}

struct PersistedLayout: Codable, Equatable {
    var version: Int = 1
    var pages: [[PersistedItem]]
}

struct LayoutState {
    var pages: [[LaunchpadItem]] = []

    var pageCount: Int {
        max(pages.count, 1)
    }

    func allApps() -> [AppItem] {
        var result: [AppItem] = []
        for page in pages {
            for item in page {
                switch item {
                case .app(let app):
                    result.append(app)
                case .folder(let folder):
                    result.append(contentsOf: folder.apps)
                }
            }
        }
        return result
    }

    func folder(withID id: UUID) -> (location: GridLocation, folder: FolderItem)? {
        for (pageIndex, page) in pages.enumerated() {
            for (itemIndex, item) in page.enumerated() {
                if case .folder(let folder) = item, folder.id == id {
                    return (GridLocation(page: pageIndex, index: itemIndex), folder)
                }
            }
        }
        return nil
    }

    func location(ofItemID id: String) -> GridLocation? {
        for (pageIndex, page) in pages.enumerated() {
            if let itemIndex = page.firstIndex(where: { $0.id == id }) {
                return GridLocation(page: pageIndex, index: itemIndex)
            }
        }
        return nil
    }

    mutating func removeEmptyPages() {
        pages.removeAll { $0.isEmpty }
        if pages.isEmpty {
            pages = [[]]
        }
    }

    mutating func ensurePageExists(_ pageIndex: Int) {
        while pages.count <= pageIndex {
            pages.append([])
        }
    }

    func toPersisted() -> PersistedLayout {
        let serializedPages: [[PersistedItem]] = pages.map { page in
            page.map { item in
                switch item {
                case .app(let app):
                    return .app(app.id)
                case .folder(let folder):
                    return .folder(id: folder.id, title: folder.title, appIDs: folder.apps.map(\.id))
                }
            }
        }
        return PersistedLayout(version: 1, pages: serializedPages)
    }
}
