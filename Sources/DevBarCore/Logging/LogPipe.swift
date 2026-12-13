import Darwin
import Foundation

/// Decode only complete records. A read can end inside CRLF or a UTF-8 scalar.
struct LogFramer {
    private var partial: [UInt8] = []

    mutating func consume<C: Collection>(_ bytes: C) -> [String] where C.Element == UInt8 {
        var result = [String]()
        var start = bytes.startIndex
        for i in bytes.indices where bytes[i] == 10 {
            partial.append(contentsOf: bytes[start..<i])
            if partial.last == 13 { partial.removeLast() }
            result.append(decode())
            start = bytes.index(after: i)
        }
        partial.append(contentsOf: bytes[start...])
        return result
    }

    mutating func finish() -> [String] { partial.isEmpty ? [] : [decode()] }

    private mutating func decode() -> String {
        defer { partial.removeAll(keepingCapacity: partial.count <= 65536) }
        return String(bytes: partial, encoding: .utf8)
            ?? String(bytes: partial, encoding: .isoLatin1)
            ?? String(decoding: partial, as: UTF8.self)
    }
}

enum LogPipe {
    typealias Receiver = @Sendable ([String]) async -> Void
    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// Readiness is coalescible. Records remain in the pipe until the consumer
    /// finishes its previous batch, with one independent reader per descriptor.
    static func drain(_ handle: FileHandle, receive: Receiver) async throws -> String {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var framer = LogFramer()
        var last = ""
        let (ready, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let arm: () -> Void = {
            handle.readabilityHandler = { readable in
                readable.readabilityHandler = nil
                wake.yield(())
            }
        }
        defer { handle.readabilityHandler = nil; wake.finish() }
        arm()
        for await _ in ready {
            try Task.checkCancellation()
            var size: Int
            repeat {
                size = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
            } while size < 0 && errno == EINTR
            guard size >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let lines = size == 0 ? framer.finish() : framer.consume(buffer.prefix(size))
            if let line = lines.last { last = line }
            for start in stride(from: 0, to: lines.count, by: 256) {
                try Task.checkCancellation()
                await receive(Array(lines[start...].prefix(256)))
                await Task.yield()
            }
            if size == 0 { break }
            arm()
        }
        return last
    }

    static func run(_ process: Process, stdout: @escaping Receiver, stderr: @escaping Receiver) async throws {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let (exit, signal) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in signal.finish() }
        try Task.checkCancellation()
        try process.run()
        try await withTaskCancellationHandler {
            defer { if process.isRunning { process.terminate() } }
            async let output = drain(out.fileHandleForReading, receive: stdout)
            async let error = drain(err.fileHandleForReading, receive: stderr)
            let (_, reason) = try await (output, error)
            for await _ in exit {}
            try Task.checkCancellation()
            if process.terminationStatus != 0 && process.terminationReason != .uncaughtSignal {
                throw Failure(reason: reason.isEmpty ? "status \(process.terminationStatus)" : reason)
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
