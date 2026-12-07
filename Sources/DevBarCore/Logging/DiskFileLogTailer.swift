import Foundation

public enum FileLogTailEvent: Equatable, Sendable {
    case lines([String])
    case status(String)
}

public protocol FileLogTailing: Sendable {
    func tailFile(path: String, maxInitialBytes: Int, maxInitialLines: Int) -> AsyncStream<FileLogTailEvent>
}

public extension FileLogTailing {
    func tailFile(path: String) -> AsyncStream<FileLogTailEvent> {
        tailFile(path: path, maxInitialBytes: 65_536, maxInitialLines: 400)
    }
}

public struct DiskFileLogTailer: FileLogTailing {
    public let pollInterval: TimeInterval

    public init(pollInterval: TimeInterval = 0.25) {
        self.pollInterval = max(0.02, pollInterval)
    }

    public func tailFile(
        path: String,
        maxInitialBytes: Int = 65_536,
        maxInitialLines: Int = 400
    ) -> AsyncStream<FileLogTailEvent> {
        let intervalNs = UInt64(pollInterval * 1_000_000_000)
        let safeMaxBytes = max(1024, maxInitialBytes)
        let safeMaxLines = max(1, maxInitialLines)

        return AsyncStream { continuation in
            let worker = Task.detached(priority: .utility) {
                guard FileManager.default.isReadableFile(atPath: path),
                      var handle = FileHandle(forReadingAtPath: path)
                else {
                    continuation.yield(.status("Unable to read log file: \(path)"))
                    continuation.finish()
                    return
                }
                defer {
                    try? handle.close()
                }

                var currentInode = Self.fileInode(atPath: path)
                var offset: UInt64 = 0
                var partialLine = ""

                // 1. Initial trailing read (up to safeMaxBytes / safeMaxLines)
                if let initialSize = Self.fileSize(atPath: path), initialSize > 0 {
                    let startOffset: UInt64 = initialSize > UInt64(safeMaxBytes)
                        ? (initialSize - UInt64(safeMaxBytes))
                        : 0
                    do {
                        try handle.seek(toOffset: startOffset)
                        let data = handle.readDataToEndOfFile()
                        offset = startOffset + UInt64(data.count)
                        if !data.isEmpty, var text = Self.decodeText(data) {
                            text = text.replacingOccurrences(of: "\r\n", with: "\n")
                            if startOffset > 0, let firstNewline = text.firstIndex(of: "\n") {
                                text = String(text[text.index(after: firstNewline)...])
                            }
                            var lines = text.components(separatedBy: "\n")
                            partialLine = lines.popLast() ?? ""
                            if !partialLine.isEmpty && !text.hasSuffix("\n") {
                                // Keep incomplete trailing line buffered for next append
                            }
                            if lines.count > safeMaxLines {
                                lines = Array(lines.suffix(safeMaxLines))
                            }
                            if !lines.isEmpty {
                                continuation.yield(.lines(lines))
                            }
                        }
                    } catch {
                        continuation.yield(.status("Failed reading \(path): \(error.localizedDescription)"))
                    }
                }

                // 2. Live tail loop
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(nanoseconds: intervalNs)
                    } catch {
                        break
                    }
                    if Task.isCancelled { break }

                    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
                        continue
                    }
                    let newSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    let newInode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value

                    if let newInode, let oldInode = currentInode, newInode != oldInode {
                        // Log file was rotated/replaced
                        if let reopened = FileHandle(forReadingAtPath: path) {
                            try? handle.close()
                            handle = reopened
                            currentInode = newInode
                            offset = 0
                            partialLine = ""
                        }
                    } else if newSize < offset {
                        // Log file was truncated
                        try? handle.seek(toOffset: 0)
                        offset = 0
                        partialLine = ""
                    }

                    guard newSize > offset else { continue }

                    do {
                        try handle.seek(toOffset: offset)
                        let chunk = handle.readDataToEndOfFile()
                        guard !chunk.isEmpty else { continue }
                        offset += UInt64(chunk.count)

                        if let text = Self.decodeText(chunk) {
                            let combined = (partialLine + text).replacingOccurrences(of: "\r\n", with: "\n")
                            var lines = combined.components(separatedBy: "\n")
                            partialLine = lines.popLast() ?? ""
                            if !lines.isEmpty {
                                continuation.yield(.lines(lines))
                            }
                        }
                    } catch {
                        // Ignore transient read errors while file is being rotated
                    }
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    private static func fileSize(atPath path: String) -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        return (attrs[.size] as? NSNumber)?.uint64Value
    }

    private static func fileInode(atPath path: String) -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        return (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    private static func decodeText(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}
