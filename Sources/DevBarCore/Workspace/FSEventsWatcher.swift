import CoreServices
import Foundation

public final class FSEventsWatcher: @unchecked Sendable {
    private final class CallbackBox {
        let handler: ([String]) -> Void
        init(handler: @escaping ([String]) -> Void) {
            self.handler = handler
        }
    }

    private let queue = DispatchQueue(label: "com.thekeldeo.devbar.fsevents")
    private let debounceInterval: TimeInterval
    private let onEvents: @Sendable ([String]) -> Void

    private var streamRef: FSEventStreamRef?
    private var callbackBox: CallbackBox?
    private var pendingPaths = Set<String>()
    private var debounceWorkItem: DispatchWorkItem?

    public init(
        debounceInterval: TimeInterval = 0.25,
        onEvents: @escaping @Sendable ([String]) -> Void
    ) {
        self.debounceInterval = max(0.05, debounceInterval)
        self.onEvents = onEvents
    }

    deinit {
        stopSynchronously()
    }

    public func watch(paths: [String]) {
        queue.sync {
            stopStreamLocked()
            let validPaths = paths
                .map(CanonicalPath.resolve)
                .filter { path in
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
                }

            guard !validPaths.isEmpty else { return }

            let box = CallbackBox { [weak self] changed in
                self?.scheduleDebounced(paths: changed)
            }
            self.callbackBox = box

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(box).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, _, _ in
                guard let clientCallBackInfo, numEvents > 0 else { return }
                let box = Unmanaged<CallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
                let cfArray = unsafeBitCast(eventPaths, to: CFArray.self)
                var paths: [String] = []
                let count = CFArrayGetCount(cfArray)
                paths.reserveCapacity(count)
                for idx in 0..<count {
                    if let rawPtr = CFArrayGetValueAtIndex(cfArray, idx) {
                        let cfStr = unsafeBitCast(rawPtr, to: CFString.self)
                        paths.append(cfStr as String)
                    }
                }
                box.handler(paths)
            }

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagNoDefer
            )

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                validPaths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.10,
                flags
            ) else {
                return
            }

            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
            self.streamRef = stream
        }
    }

    public func stop() {
        stopSynchronously()
    }

    private func stopSynchronously() {
        queue.sync {
            stopStreamLocked()
        }
    }

    private func stopStreamLocked() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pendingPaths.removeAll()

        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        callbackBox = nil
    }

    private func scheduleDebounced(paths: [String]) {
        for p in paths {
            pendingPaths.insert(p)
        }
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let collected = Array(self.pendingPaths).sorted()
            self.pendingPaths.removeAll()
            if !collected.isEmpty {
                self.onEvents(collected)
            }
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }
}
