import CoreServices
import Foundation
import os

public final class TranscriptHistoryWatcher: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.recall.app", category: "history-watcher")

    private let index: LocalSearchIndex
    private let latency: CFTimeInterval
    private let debounceInterval: TimeInterval
    private let queue = DispatchQueue(label: "com.recall.history-watcher", qos: .utility)
    private let stateLock = NSLock()
    private var stream: FSEventStreamRef?
    private var pendingPaths: Set<String> = []
    private var needsFullRefresh = false
    private var pendingRefresh: DispatchWorkItem?

    public init(
        index: LocalSearchIndex = .shared,
        latency: CFTimeInterval = 0.75,
        debounceInterval: TimeInterval = 1.5
    ) {
        self.index = index
        self.latency = latency
        self.debounceInterval = debounceInterval
    }

    deinit { stop() }

    @discardableResult
    public func start() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard stream == nil else { return true }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagWatchRoot
        )
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.callback,
            &context,
            index.historyDirectories.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            Self.logger.error("Could not create transcript history event stream")
            return false
        }

        FSEventStreamSetDispatchQueue(newStream, queue)
        guard FSEventStreamStart(newStream) else {
            FSEventStreamInvalidate(newStream)
            FSEventStreamRelease(newStream)
            Self.logger.error("Could not start transcript history event stream")
            return false
        }
        stream = newStream
        return true
    }

    public func stop() {
        stateLock.lock()
        let activeStream = stream
        stream = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        pendingPaths.removeAll()
        needsFullRefresh = false
        stateLock.unlock()

        guard let activeStream else { return }
        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
    }

    private static let callback: FSEventStreamCallback = {
        _, callbackInfo, eventCount, eventPaths, eventFlags, _ in
        guard let callbackInfo else { return }
        let watcher = Unmanaged<TranscriptHistoryWatcher>
            .fromOpaque(callbackInfo)
            .takeUnretainedValue()
        let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
        watcher.receive(paths: paths, flags: eventFlags, count: Int(eventCount))
    }

    private func receive(
        paths: [String],
        flags: UnsafePointer<FSEventStreamEventFlags>,
        count: Int
    ) {
        var changedPaths: Set<String> = []
        var requiresReconciliation = false

        for index in 0..<min(count, paths.count) {
            let path = paths[index]
            let eventFlags = flags[index]
            if eventFlags & Self.reconciliationFlags != 0 {
                requiresReconciliation = true
            }

            if URL(fileURLWithPath: path).pathExtension == "jsonl" {
                changedPaths.insert(path)
            } else if eventFlags & Self.directoryStructureFlags != 0,
                      eventFlags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0 {
                requiresReconciliation = true
            }
        }

        guard requiresReconciliation || !changedPaths.isEmpty else { return }
        scheduleRefresh(paths: changedPaths, fullRefresh: requiresReconciliation)
    }

    private func scheduleRefresh(paths: Set<String>, fullRefresh: Bool) {
        stateLock.lock()
        pendingPaths.formUnion(paths)
        needsFullRefresh = needsFullRefresh || fullRefresh
        pendingRefresh?.cancel()
        let workItem = DispatchWorkItem { [weak self] in self?.flushPendingChanges() }
        pendingRefresh = workItem
        stateLock.unlock()

        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private func flushPendingChanges() {
        stateLock.lock()
        let paths = Array(pendingPaths)
        let fullRefresh = needsFullRefresh
        pendingPaths.removeAll()
        needsFullRefresh = false
        pendingRefresh = nil
        stateLock.unlock()

        do {
            if fullRefresh {
                try index.refresh()
            } else {
                try index.refreshChangedFiles(at: paths)
            }
        } catch {
            Self.logger.error("Background transcript refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let reconciliationFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs |
        kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped |
        kFSEventStreamEventFlagEventIdsWrapped |
        kFSEventStreamEventFlagRootChanged
    )

    private static let directoryStructureFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemCreated |
        kFSEventStreamEventFlagItemRemoved |
        kFSEventStreamEventFlagItemRenamed
    )
}
