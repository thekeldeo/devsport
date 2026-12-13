import Darwin
import Foundation

public enum FileLogTailEvent: Equatable, Sendable {
    case lines([String])
    case status(String)
}

public protocol FileLogTailing: Sendable {
    func tailFile(path: String, maxInitialBytes: Int, maxInitialLines: Int) -> AsyncStream<FileLogTailEvent>
    func consumeFile(path: String, receive: @escaping @Sendable (FileLogTailEvent) async -> Void) async
}

public extension FileLogTailing {
    func tailFile(path: String) -> AsyncStream<FileLogTailEvent> {
        tailFile(path: path, maxInitialBytes: 65_536, maxInitialLines: 400)
    }

    func consumeFile(path: String, receive: @escaping @Sendable (FileLogTailEvent) async -> Void) async {
        for await event in tailFile(path: path) {
            guard !Task.isCancelled else { break }
            await receive(event)
        }
    }
}

public struct DiskFileLogTailer: FileLogTailing {
    public let pollInterval: TimeInterval
    private let notifications: Bool

    public init(pollInterval: TimeInterval = 0.25, notifications: Bool = true) {
        self.pollInterval = max(0.02, pollInterval)
        self.notifications = notifications
    }

    public func tailFile(path: String, maxInitialBytes: Int = 65_536, maxInitialLines: Int = 400) -> AsyncStream<FileLogTailEvent> {
        AsyncStream { continuation in
            let worker = Task.detached(priority: .utility) {
                await follow(path, bytes: max(1024, maxInitialBytes), lines: max(1, maxInitialLines)) { event in
                    continuation.yield(event)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    public func consumeFile(path: String, receive: @escaping @Sendable (FileLogTailEvent) async -> Void) async {
        await follow(path, bytes: 65536, lines: 400, receive: receive)
    }

    private func follow(_ path: String, bytes: Int, lines: Int,
                        receive: @escaping @Sendable (FileLogTailEvent) async -> Void) async {
        guard var handle = FileHandle(forReadingAtPath: path) else {
            return await receive(.status("Unable to read log file: \(path)"))
        }
        let (signals, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        func watch(_ file: FileHandle) -> DispatchSourceFileSystemObject? {
            guard notifications else { return nil }
            let fd = dup(file.fileDescriptor)
            guard fd >= 0 else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .revoke], queue: .global(qos: .utility))
            source.setEventHandler { wake.yield(()) }
            source.setCancelHandler { close(fd) }
            source.resume()
            return source
        }
        var source = watch(handle)
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        let interval = source == nil ? pollInterval : max(2, pollInterval)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { wake.yield(()) }
        timer.resume()
        defer {
            source?.cancel()
            timer.cancel()
            wake.finish()
            try? handle.close()
        }

        var metadata = stat()
        guard fstat(handle.fileDescriptor, &metadata) == 0 else {
            return await receive(.status("Unable to read log file: \(path)"))
        }
        var offset = UInt64(max(0, metadata.st_size - Int64(bytes)))
        var framer = LogFramer()
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: bytes) ?? Data()
            let skip = offset > 0 ? data.firstIndex(of: 10).map { $0 + 1 } ?? 0 : 0
            offset += UInt64(data.count)
            let initial = framer.consume(data.dropFirst(skip)).suffix(lines)
            if !initial.isEmpty { await receive(.lines(Array(initial))) }
        } catch {
            await receive(.status("Failed reading \(path): \(error.localizedDescription)"))
        }
        wake.yield(())
        for await _ in signals {
            if Task.isCancelled { break }
            #if CONSOLE_BENCHMARK
            ConsoleTrace.event("FileWake")
            #endif
            var latest = stat()
            guard stat(path, &latest) == 0 else { continue }
            if latest.st_ino != metadata.st_ino || latest.st_dev != metadata.st_dev {
                guard let replacement = FileHandle(forReadingAtPath: path) else { continue }
                source?.cancel()
                try? handle.close()
                handle = replacement
                source = watch(handle)
                guard fstat(handle.fileDescriptor, &latest) == 0 else { continue }
                metadata = latest
                offset = 0
                framer = LogFramer()
            } else if latest.st_size < Int64(offset) {
                offset = 0
                framer = LogFramer()
            }
            do {
                try handle.seek(toOffset: offset)
                while !Task.isCancelled && offset < UInt64(latest.st_size) {
                    guard let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty else { break }
                    offset += UInt64(chunk.count)
                    let batch = framer.consume(chunk)
                    for i in stride(from: 0, to: batch.count, by: 256) {
                        if Task.isCancelled { return }
                        await receive(.lines(Array(batch[i...].prefix(256))))
                    }
                }
            } catch { continue } // Retry from the last consumed offset on replacement or fallback.
        }
    }
}
