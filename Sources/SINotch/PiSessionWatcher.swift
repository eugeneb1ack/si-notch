import CoreServices
import Foundation

/// Coalesce appends by path. A directory can be moved in with a whole
/// project already inside; file events alone cannot reconstruct that change.
struct PiSessionChanges {
    private(set) var paths: Set<URL>? = []
    private(set) var rootChanged = false
    var isEmpty: Bool { paths?.isEmpty == true }

    mutating func record(path: String, flags: FSEventStreamEventFlags) {
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 { rootChanged = true }
        let uncertain = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs |
            kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped |
            kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagItemIsDir)
        if rootChanged || flags & uncertain != 0 {
            paths = nil
        } else if paths != nil, path.hasSuffix(".jsonl") {
            paths?.insert(URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL)
            if (paths?.count ?? 0) > 512 { paths = nil }
        }
    }
}

/// One file-level stream scoped to the existing Pi CLI sessions root. The
/// stream owns its callback context, not the observer or the stream wrapper.
final class PiSessionWatcher {
    let inode: UInt64
    private let stream: FSEventStreamRef

    private final class Sink {
        let queue: DispatchQueue
        let onChange: (PiSessionChanges) -> Void
        var pending = PiSessionChanges()

        init(queue: DispatchQueue, onChange: @escaping (PiSessionChanges) -> Void) {
            self.queue = queue
            self.onChange = onChange
        }

        func receive(_ paths: [String], flags: UnsafePointer<FSEventStreamEventFlags>) {
            let wasEmpty = pending.isEmpty
            for (index, path) in paths.enumerated() { pending.record(path: path, flags: flags[index]) }
            guard wasEmpty, !pending.isEmpty else { return }
            // Fixed window from the first event: continuous writers cannot
            // defer processing indefinitely. Never stop a stream in its callback.
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                guard let self else { return }
                let changes = self.pending
                self.pending = PiSessionChanges()
                self.onChange(changes)
            }
        }
    }

    init?(root: URL, inode: UInt64, queue: DispatchQueue, onChange: @escaping (PiSessionChanges) -> Void) {
        let sink = Sink(queue: queue, onChange: onChange)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { info in
                if let info { _ = Unmanaged<Sink>.fromOpaque(info).retain() }
                return info
            }, release: { info in
                if let info { Unmanaged<Sink>.fromOpaque(info).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        let created = withExtendedLifetime(sink) {
            FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
                guard let info, let urls = unsafeBitCast(paths, to: NSArray.self) as? [String],
                      urls.count == count else { return }
                Unmanaged<Sink>.fromOpaque(info).takeUnretainedValue().receive(urls, flags: flags)
            }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15, flags)
        }
        guard let created else { return nil }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        self.inode = inode
        stream = created
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
