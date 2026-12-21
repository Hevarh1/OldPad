import AppKit
import Foundation

struct ClipboardEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let text: String
    var copiedAt: Date

    init(id: UUID = UUID(), text: String, copiedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.copiedAt = copiedAt
    }
}

final class ClipboardHistoryService {
    static let shared = ClipboardHistoryService()

    private let pasteboard = NSPasteboard.general
    private let fileManager = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.oldpad.app.clipboardstore", qos: .utility)
    private let maxEntries = 100
    private let maxTextLength = 100_000

    private var timer: Timer?
    private var lastChangeCount: Int
    private(set) var entries: [ClipboardEntry] = []

    var onChange: (() -> Void)?

    private var storageURL: URL? {
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("OldPad", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("clipboard.json")
    }

    private init() {
        lastChangeCount = pasteboard.changeCount
        load()
    }

    func startMonitoring() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        let poll = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.checkPasteboard()
        }
        poll.tolerance = 1.0
        timer = poll
    }

    func refreshNow() {
        checkPasteboard()
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    func copy(entry: ClipboardEntry) {
        pasteboard.clearContents()
        pasteboard.setString(entry.text, forType: .string)
        lastChangeCount = pasteboard.changeCount

        // Move selected entry to top with updated timestamp
        entries.removeAll { $0.id == entry.id || $0.text == entry.text }
        var updated = entry
        updated.copiedAt = Date()
        entries.insert(updated, at: 0)
        trimIfNeeded()
        save()
        onChange?()
    }

    func remove(id: UUID) {
        let before = entries.count
        entries.removeAll { $0.id == id }
        if entries.count != before {
            save()
            onChange?()
        }
    }

    func clearAll() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        save()
        onChange?()
    }

    func clearSince(_ date: Date) {
        let before = entries.count
        entries.removeAll { $0.copiedAt >= date }
        if entries.count != before {
            save()
            onChange?()
        }
    }

    private func checkPasteboard() {
        let currentCount = pasteboard.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        guard let text = pasteboard.string(forType: .string),
              text.count <= maxTextLength,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        // Deduplicate: move existing copy to the top
        if let existingIdx = entries.firstIndex(where: { $0.text == text }) {
            var item = entries.remove(at: existingIdx)
            item.copiedAt = Date()
            entries.insert(item, at: 0)
        } else {
            entries.insert(ClipboardEntry(text: text), at: 0)
        }

        trimIfNeeded()
        save()
        onChange?()
    }

    private func trimIfNeeded() {
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
    }

    private func load() {
        let loaded: [ClipboardEntry]? = ioQueue.sync {
            guard let url = storageURL,
                  let data = try? Data(contentsOf: url) else {
                return nil
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode([ClipboardEntry].self, from: data)
        }
        if let loaded {
            entries = Array(loaded.prefix(maxEntries))
        }
    }

    private func save() {
        let snapshot = entries
        ioQueue.async { [weak self] in
            guard let url = self?.storageURL else { return }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    deinit {
        stopMonitoring()
    }
}
