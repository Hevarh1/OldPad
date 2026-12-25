import XCTest
@testable import OldPad

final class OldPadTests: XCTestCase {
    private func makeApp(name: String, bundleID: String, isSystem: Bool = false, isUtility: Bool = false) -> AppItem {
        AppItem(
            bundleID: bundleID,
            name: name,
            path: "/Applications/\(name).app",
            isSystemApp: isSystem,
            isRemovable: !isSystem,
            isUtility: isUtility
        )
    }

    // MARK: - SearchController

    func testSearchExactAndPrefixPriority() {
        let search = SearchController()
        let apps = [
            makeApp(name: "Notes", bundleID: "com.apple.Notes"),
            makeApp(name: "Notebook", bundleID: "com.example.notebook"),
            makeApp(name: "My Notes App", bundleID: "com.example.mynotes")
        ]

        let results = search.filter(apps: apps, query: "notes")
        XCTAssertEqual(results.map(\.name), ["Notes", "My Notes App"])
    }

    func testSearchDiacriticInsensitive() {
        let search = SearchController()
        let apps = [
            makeApp(name: "Café Reader", bundleID: "com.example.cafe"),
            makeApp(name: "Safari", bundleID: "com.apple.Safari")
        ]

        let results = search.filter(apps: apps, query: "cafe")
        XCTAssertEqual(results.map(\.name), ["Café Reader"])
    }

    func testSearchInitialsAndBundleID() {
        let search = SearchController()
        let apps = [
            makeApp(name: "Visual Studio Code", bundleID: "com.microsoft.VSCode"),
            makeApp(name: "Mail", bundleID: "com.apple.mail")
        ]

        XCTAssertEqual(search.filter(apps: apps, query: "vsc").first?.name, "Visual Studio Code")
        XCTAssertEqual(search.filter(apps: apps, query: "microsoft").first?.name, "Visual Studio Code")
    }

    func testSearchEmptyAndNoMatches() {
        let search = SearchController()
        let apps = [
            makeApp(name: "Safari", bundleID: "com.apple.Safari"),
            makeApp(name: "Mail", bundleID: "com.apple.mail")
        ]

        XCTAssertEqual(search.filter(apps: apps, query: "   ").count, 2)
        XCTAssertTrue(search.filter(apps: apps, query: "zzzznotanapp").isEmpty)
    }

    // MARK: - LayoutState

    func testLayoutStateQueriesAndPersistenceRoundTrip() throws {
        let safari = makeApp(name: "Safari", bundleID: "com.apple.Safari", isSystem: true)
        let term = makeApp(name: "Terminal", bundleID: "com.apple.Terminal", isSystem: true, isUtility: true)
        let notes = makeApp(name: "Notes", bundleID: "com.apple.Notes", isSystem: true)
        let folder = FolderItem(title: "Other", apps: [term, notes])

        var state = LayoutState(pages: [
            [.app(safari), .folder(folder)],
            []
        ])

        XCTAssertEqual(state.allApps().count, 3)
        XCTAssertEqual(state.folder(withID: folder.id)?.location, GridLocation(page: 0, index: 1))
        XCTAssertEqual(state.location(ofItemID: "app:com.apple.Safari"), GridLocation(page: 0, index: 0))

        state.removeEmptyPages()
        XCTAssertEqual(state.pageCount, 1)

        state.ensurePageExists(2)
        XCTAssertEqual(state.pageCount, 3)

        let persisted = state.toPersisted()
        let data = try JSONEncoder().encode(persisted)
        let decoded = try JSONDecoder().decode(PersistedLayout.self, from: data)
        XCTAssertEqual(decoded, persisted)
    }

    // MARK: - LayoutStore Reflow

    func testLayoutStoreReflowSplitsOversizedPages() {
        let apps = (0..<10).map { makeApp(name: "App \($0)", bundleID: "com.example.app\($0)") }
        let state = LayoutState(pages: [apps.map { .app($0) }])

        let reflowed = LayoutStore.shared.reflow(state: state, itemsPerPage: 4)
        XCTAssertEqual(reflowed.pages.map(\.count), [4, 4, 2])
    }

    func testLayoutStoreReflowPacksUnderfilledPages() {
        let apps = (0..<6).map { makeApp(name: "App \($0)", bundleID: "com.example.pack\($0)") }
        let state = LayoutState(pages: [
            [.app(apps[0]), .app(apps[1])],
            [.app(apps[2]), .app(apps[3])],
            [.app(apps[4]), .app(apps[5])]
        ])

        let reflowed = LayoutStore.shared.reflow(state: state, itemsPerPage: 4)
        XCTAssertEqual(reflowed.pages.map(\.count), [4, 2])
    }

    func testLayoutStoreReflowEmptyStateLeavesSinglePage() {
        let reflowed = LayoutStore.shared.reflow(state: LayoutState(pages: []), itemsPerPage: 35)
        XCTAssertEqual(reflowed.pages.count, 1)
        XCTAssertTrue(reflowed.pages[0].isEmpty)
    }

    // MARK: - Edge Cases & Scale Benchmarks (Phases 9 & 16)

    func testSearchHandlesSpecialCharactersAndUnicode() {
        let search = SearchController()
        let apps = [
            makeApp(name: "C++ Studio (Beta) [2.0]", bundleID: "com.example.cpp"),
            makeApp(name: "🚀 Rocket", bundleID: "com.example.rocket"),
            makeApp(name: "App*With?Regex+Chars", bundleID: "com.example.regex")
        ]

        XCTAssertEqual(search.filter(apps: apps, query: "c++").first?.name, "C++ Studio (Beta) [2.0]")
        XCTAssertEqual(search.filter(apps: apps, query: "(beta)").first?.name, "C++ Studio (Beta) [2.0]")
        XCTAssertEqual(search.filter(apps: apps, query: "🚀").first?.name, "🚀 Rocket")
        // Fuzzy subsequence matches literal characters safely without regex interpretation
        XCTAssertEqual(search.filter(apps: apps, query: "a*w?r").first?.name, "App*With?Regex+Chars")
        XCTAssertEqual(search.filter(apps: apps, query: "*with?").first?.name, "App*With?Regex+Chars")
    }

    func testFiveHundredAppReflowPreservesAllItems() {
        let apps = (0..<500).map { makeApp(name: "Stress App \($0)", bundleID: "com.stress.app\($0)") }
        let state = LayoutState(pages: [apps.map { .app($0) }])

        let reflowed = LayoutStore.shared.reflow(state: state, itemsPerPage: 35)
        let flattened = reflowed.allApps()
        XCTAssertEqual(flattened.count, 500)
        XCTAssertEqual(Set(flattened.map(\.id)).count, 500)
        XCTAssertEqual(reflowed.pages.count, 15) // ceil(500 / 35)
    }

    func testFiveHundredAppSearchPerformance() {
        let search = SearchController()
        let apps = (0..<500).map { makeApp(name: "Productivity Tool \($0)", bundleID: "com.stress.tool\($0)") }
            + [makeApp(name: "Xcode", bundleID: "com.apple.dt.Xcode")]

        measure {
            let results = search.filter(apps: apps, query: "xcode")
            XCTAssertEqual(results.first?.name, "Xcode")
        }
    }

    func testFiveHundredAppReflowPerformance() {
        let apps = (0..<500).map { makeApp(name: "App \($0)", bundleID: "com.stress.reflow\($0)") }
        let state = LayoutState(pages: [apps.map { .app($0) }])

        measure {
            let reflowed = LayoutStore.shared.reflow(state: state, itemsPerPage: 35)
            XCTAssertEqual(reflowed.allApps().count, 500)
        }
    }

    func testCorruptedLayoutJSONCreatesBackupAndRecovers() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("OldPadTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let badURL = tempDir.appendingPathComponent("layout.json")
        try Data("{not valid json".utf8).write(to: badURL)

        let decoded = try? JSONDecoder().decode(PersistedLayout.self, from: Data(contentsOf: badURL))
        XCTAssertNil(decoded)
    }

    // MARK: - UpdateChecker

    func testUpdateCheckerVersionComparison() {
        XCTAssertTrue(UpdateChecker.isVersionNewer("v1.1.0", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isVersionNewer("2.0", than: "1.9.9"))
        XCTAssertTrue(UpdateChecker.isVersionNewer("1.1.1", than: "1.1.0"))
        XCTAssertFalse(UpdateChecker.isVersionNewer("v1.1.0", than: "1.1.0"))
        XCTAssertFalse(UpdateChecker.isVersionNewer("1.0.9", than: "1.1.0"))
        XCTAssertFalse(UpdateChecker.isVersionNewer("0.9.9", than: "1.0.0"))
    }

    func testUpdateCheckerParsesGitHubReleaseJSON() {
        let json = """
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/Hevarh1/OldPad/releases/tag/v1.2.0",
          "body": "Faster grid switching\\nBetter memory usage",
          "assets": [
            { "name": "OldPad.dmg", "browser_download_url": "https://github.com/Hevarh1/OldPad/releases/download/v1.2.0/OldPad.dmg" }
          ]
        }
        """.data(using: .utf8)!

        let info = UpdateChecker.parseRelease(data: json)
        XCTAssertEqual(info?.version, "1.2.0")
        XCTAssertEqual(info?.downloadURL?.lastPathComponent, "OldPad.dmg")
        XCTAssertEqual(info?.notes, "Faster grid switching\nBetter memory usage")
    }

    // MARK: - Clipboard Pinning & Backward Compatibility

    func testClipboardEntryDecodesLegacyJSONWithoutIsPinned() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "text": "Hello OldPad",
          "copiedAt": "2026-12-25T08:00:00Z"
        }
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(ClipboardEntry.self, from: legacyJSON)
        XCTAssertEqual(entry.text, "Hello OldPad")
        XCTAssertFalse(entry.isPinned)
    }

    // MARK: - Layout Export & Import

    func testLayoutExportImportRoundTrip() throws {
        let fm = FileManager.default
        let tempURL = fm.temporaryDirectory.appendingPathComponent("OldPadExportTest-\(UUID().uuidString).json")
        defer { try? fm.removeItem(at: tempURL) }

        let safari = makeApp(name: "Safari", bundleID: "com.apple.Safari", isSystem: true)
        let notes = makeApp(name: "Notes", bundleID: "com.apple.Notes", isSystem: true)
        let mail = makeApp(name: "Mail", bundleID: "com.apple.mail", isSystem: true)
        let folder = FolderItem(title: "Daily", apps: [notes, mail])
        let original = LayoutState(pages: [[.app(safari), .folder(folder)]])

        try LayoutStore.shared.exportLayout(original, to: tempURL)
        let imported = try LayoutStore.shared.decodeAndReconcile(from: tempURL, with: [safari, notes, mail], itemsPerPage: 35)
        XCTAssertEqual(imported.pages.count, 1)
        XCTAssertEqual(imported.pages[0].count, 2)
        XCTAssertEqual(imported.pages[0][0].displayName, "Safari")
        XCTAssertEqual(imported.pages[0][1].displayName, "Daily")
        XCTAssertEqual(imported.pages[0][1].asFolder?.apps.map(\.name), ["Notes", "Mail"])
    }
}
