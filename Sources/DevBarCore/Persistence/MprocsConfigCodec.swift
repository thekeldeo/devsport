import Foundation

public enum MprocsConfigCodecError: Error, LocalizedError, Equatable, Sendable {
    case missingProcsSection
    case emptyProject

    public var errorDescription: String? {
        switch self {
        case .missingProcsSection:
            return "No 'procs' section found in mprocs.yaml."
        case .emptyProject:
            return "No runnable processes found in mprocs.yaml."
        }
    }
}

/// Zero-dependency parser and serializer for the `mprocs.yaml` `procs.<name>.{shell, cmd, cwd}` schema.
public enum MprocsConfigCodec {
    public static func importProject(from fileURL: URL, projectName: String? = nil) throws -> SavedProject {
        let yaml = try String(contentsOf: fileURL, encoding: .utf8)
        let baseDir = CanonicalPath.resolve(fileURL.deletingLastPathComponent().path)
        let resolvedName: String
        if let projectName, !projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let folderName = URL(fileURLWithPath: baseDir).lastPathComponent
            resolvedName = folderName.isEmpty || folderName == "/" ? "Imported Project" : folderName
        }
        return try decode(yaml: yaml, baseDirectory: baseDir, projectName: resolvedName)
    }

    public static func decode(
        yaml: String,
        baseDirectory: String,
        projectName: String = "Imported Project"
    ) throws -> SavedProject {
        let resolvedBase = CanonicalPath.resolve(baseDirectory)
        let rawLines = yaml.components(separatedBy: .newlines)

        var foundProcs = false
        var procsIndent: Int?
        var procNameIndent: Int?
        var fieldIndent: Int?

        struct DraftProcess {
            var name: String
            var shell: String?
            var cmdArgs: [String] = []
            var cwd: String?
        }

        var drafts: [DraftProcess] = []
        var currentProcIndex: Int?
        var activeListKey: String?
        var skippingUnknownBlockIndent: Int?

        for rawLine in rawLines {
            let cleaned = stripCommentsOutsideQuotes(rawLine)
            let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" || trimmed == "..." {
                continue
            }

            let indent = leadingSpaceCount(cleaned)

            if !foundProcs {
                if let (key, _) = splitKeyValue(trimmed), unquoteScalar(key) == "procs" {
                    foundProcs = true
                    procsIndent = indent
                }
                continue
            }

            guard let pIndent = procsIndent else { continue }
            if indent <= pIndent {
                // Exited the top-level `procs:` block.
                break
            }

            if let skipIndent = skippingUnknownBlockIndent {
                if indent > skipIndent {
                    continue
                } else {
                    skippingUnknownBlockIndent = nil
                }
            }

            // Detect or handle process entry level (`procs.<name>:`)
            if procNameIndent == nil || indent <= (procNameIndent ?? Int.max) {
                if procNameIndent == nil {
                    procNameIndent = indent
                }
                guard let (rawName, valuePart) = splitKeyValue(trimmed) else {
                    continue
                }
                let procName = unquoteScalar(rawName)
                guard !procName.isEmpty else { continue }
                activeListKey = nil
                fieldIndent = nil
                drafts.append(DraftProcess(name: procName))
                currentProcIndex = drafts.count - 1
                _ = valuePart
                continue
            }

            guard let procIdx = currentProcIndex else { continue }

            // Handle block sequence items (`- arg`) for `cmd:`
            if activeListKey == "cmd" && trimmed.hasPrefix("-") {
                let afterDash = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if !afterDash.isEmpty {
                    drafts[procIdx].cmdArgs.append(unquoteScalar(afterDash))
                }
                continue
            }

            if fieldIndent == nil {
                fieldIndent = indent
            }

            if let fIndent = fieldIndent, indent > fIndent {
                // Nested content under an unknown key (or non-cmd list), ignore safely.
                continue
            }

            activeListKey = nil

            guard let (rawKey, rawValue) = splitKeyValue(trimmed) else {
                continue
            }
            let key = unquoteScalar(rawKey)
            let val = rawValue.trimmingCharacters(in: .whitespaces)

            switch key {
            case "shell":
                if !val.isEmpty {
                    drafts[procIdx].shell = unquoteScalar(val)
                }
            case "cmd":
                if val.isEmpty {
                    activeListKey = "cmd"
                } else if val.hasPrefix("[") && val.hasSuffix("]") {
                    drafts[procIdx].cmdArgs = parseInlineArray(val)
                } else {
                    drafts[procIdx].cmdArgs = [unquoteScalar(val)]
                }
            case "cwd":
                if !val.isEmpty {
                    drafts[procIdx].cwd = unquoteScalar(val)
                }
            default:
                if val.isEmpty {
                    skippingUnknownBlockIndent = indent
                }
            }
        }

        guard foundProcs else {
            throw MprocsConfigCodecError.missingProcsSection
        }

        let processes: [SavedProjectProcess] = drafts.compactMap { draft in
            let command: String
            if let shell = draft.shell?.trimmingCharacters(in: .whitespacesAndNewlines), !shell.isEmpty {
                command = shell
            } else if !draft.cmdArgs.isEmpty {
                command = formatShellCommand(fromArgs: draft.cmdArgs)
            } else {
                return nil
            }

            let resolvedCwd = resolveWorkingDirectory(draft.cwd, baseDirectory: resolvedBase)
            return SavedProjectProcess(
                name: draft.name,
                command: command,
                workingDirectory: resolvedCwd,
                port: nil
            )
        }

        guard !processes.isEmpty else {
            throw MprocsConfigCodecError.emptyProject
        }

        return SavedProject(name: projectName, processes: processes)
    }

    public static let attributionHeader = "# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All"

    public static func encode(_ project: SavedProject, includeAttribution: Bool = true) -> String {
        var lines: [String] = []
        if includeAttribution {
            lines.append(attributionHeader)
        }
        lines.append("procs:")
        var usedKeys = Set<String>()

        for process in project.processes {
            let baseName = process.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = baseName.isEmpty ? "process" : baseName
            var uniqueName = fallbackName
            var suffix = 2
            while usedKeys.contains(uniqueName) {
                uniqueName = "\(fallbackName)-\(suffix)"
                suffix += 1
            }
            usedKeys.insert(uniqueName)

            lines.append("  \(formatYAMLKey(uniqueName)):")
            lines.append("    shell: \(formatYAMLScalar(process.command))")
            if !process.workingDirectory.isEmpty {
                lines.append("    cwd: \(formatYAMLScalar(process.workingDirectory))")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportProject(
        _ project: SavedProject,
        to fileURL: URL,
        includeAttribution: Bool = true
    ) throws {
        let yaml = encode(project, includeAttribution: includeAttribution)
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try yaml.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    // MARK: - Helpers

    private static func resolveWorkingDirectory(_ rawCwd: String?, baseDirectory: String) -> String {
        guard let rawCwd else { return baseDirectory }
        let trimmed = rawCwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return baseDirectory }

        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return CanonicalPath.resolve(trimmed)
        }

        let joined = URL(fileURLWithPath: baseDirectory)
            .appendingPathComponent(trimmed)
            .path
        return CanonicalPath.resolve(joined)
    }

    private static func leadingSpaceCount(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " {
                count += 1
            } else if ch == "\t" {
                count += 2
            } else {
                break
            }
        }
        return count
    }

    private static func stripCommentsOutsideQuotes(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var result = ""
        var previousWasWhitespace = true

        for ch in line {
            if escaped {
                result.append(ch)
                escaped = false
                previousWasWhitespace = false
                continue
            }
            if ch == "\\" && inDouble {
                result.append(ch)
                escaped = true
                previousWasWhitespace = false
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                result.append(ch)
                previousWasWhitespace = false
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                result.append(ch)
                previousWasWhitespace = false
                continue
            }
            if ch == "#" && !inSingle && !inDouble && previousWasWhitespace {
                break
            }
            result.append(ch)
            previousWasWhitespace = ch.isWhitespace
        }

        return result
    }

    private static func splitKeyValue(_ trimmedLine: String) -> (String, String)? {
        var inSingle = false
        var inDouble = false
        var escaped = false

        for idx in trimmedLine.indices {
            let ch = trimmedLine[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }
            if ch == ":" && !inSingle && !inDouble {
                let nextIndex = trimmedLine.index(after: idx)
                if nextIndex == trimmedLine.endIndex || trimmedLine[nextIndex].isWhitespace {
                    let key = String(trimmedLine[..<idx]).trimmingCharacters(in: .whitespaces)
                    let value = nextIndex == trimmedLine.endIndex
                        ? ""
                        : String(trimmedLine[nextIndex...]).trimmingCharacters(in: .whitespaces)
                    return (key, value)
                }
            }
        }
        return nil
    }

    private static func parseInlineArray(_ raw: String) -> [String] {
        guard raw.count >= 2 else { return [] }
        let inner = String(raw.dropFirst().dropLast())
        var items: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        for ch in inner {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                current.append(ch)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                current.append(ch)
                continue
            }
            if ch == "," && !inSingle && !inDouble {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    items.append(unquoteScalar(trimmed))
                }
                current = ""
                continue
            }
            current.append(ch)
        }

        let trailing = current.trimmingCharacters(in: .whitespaces)
        if !trailing.isEmpty {
            items.append(unquoteScalar(trailing))
        }
        return items
    }

    private static func unquoteScalar(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }

        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            let inner = String(trimmed.dropFirst().dropLast())
            var output = ""
            var escaped = false
            for ch in inner {
                if escaped {
                    switch ch {
                    case "n": output.append("\n")
                    case "t": output.append("\t")
                    case "r": output.append("\r")
                    case "\\": output.append("\\")
                    case "\"": output.append("\"")
                    default: output.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else {
                    output.append(ch)
                }
            }
            if escaped { output.append("\\") }
            return output
        }

        if trimmed.hasPrefix("'") && trimmed.hasSuffix("'") {
            let inner = String(trimmed.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "''", with: "'")
        }

        return trimmed
    }

    private static func formatShellCommand(fromArgs args: [String]) -> String {
        args.map { arg in
            if arg.isEmpty {
                return "\"\""
            }
            let needsQuoting = arg.contains(where: { $0.isWhitespace || "\"'$\\|&;<>()*?!`".contains($0) })
            if !needsQuoting {
                return arg
            }
            let escaped = arg
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }.joined(separator: " ")
    }

    private static func formatYAMLKey(_ key: String) -> String {
        let safeChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        if !key.isEmpty && key.unicodeScalars.allSatisfy({ safeChars.contains($0) }) {
            return key
        }
        return formatYAMLScalar(key)
    }

    private static func formatYAMLScalar(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
