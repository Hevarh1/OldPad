import Foundation

final class AppDirectoryWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounceWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.oldpad.app.dirwatcher", qos: .utility)

    var onChange: (() -> Void)?

    func startWatching(paths: [String]) {
        stopWatching()

        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend],
                queue: queue
            )

            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedChange()
            }

            source.setCancelHandler {
                close(fd)
            }

            source.resume()
            sources.append(source)
        }
    }

    func stopWatching() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil

        for source in sources {
            source.cancel()
        }
        sources.removeAll()
    }

    private func scheduleDebouncedChange() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                self?.onChange?()
            }
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    deinit {
        stopWatching()
    }
}
