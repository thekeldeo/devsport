import Foundation

public enum SavedProjectJSONCodecError: Error, LocalizedError, Equatable, Sendable {
    case invalidEncoding
    case invalidFormat(String)
    case emptyProject

    public var errorDescription: String? {
        switch self {
        case .invalidEncoding:
            return "Could not decode project JSON as UTF-8."
        case .invalidFormat(let detail):
            return "Invalid Devsport project JSON: \(detail)"
        case .emptyProject:
            return "No runnable processes found in project JSON."
        }
    }
}

/// JSON serializer and parser for Devsport saved project files.
public enum SavedProjectJSONCodec {
    public struct Document: Codable, Equatable, Sendable {
        public var version: Int?
        public var name: String?
        public var processes: [ProcessEntry]

        public init(version: Int? = 1, name: String? = nil, processes: [ProcessEntry]) {
            self.version = version
            self.name = name
            self.processes = processes
        }
    }

    public struct ProcessEntry: Codable, Equatable, Sendable {
        public var name: String
        public var command: String
        public var workingDirectory: String?
        public var port: UInt16?
        public var startByDefault: Bool?

        public init(
            name: String,
            command: String,
            workingDirectory: String? = nil,
            port: UInt16? = nil,
            startByDefault: Bool? = true
        ) {
            self.name = name
            self.command = command
            self.workingDirectory = workingDirectory
            self.port = port
            self.startByDefault = startByDefault
        }
    }

    public static func importProject(from fileURL: URL, projectName: String? = nil) throws -> SavedProject {
        let data = try Data(contentsOf: fileURL)
        let baseDir = CanonicalPath.resolve(fileURL.deletingLastPathComponent().path)
        let folderName = URL(fileURLWithPath: baseDir).lastPathComponent
        let defaultName = (folderName.isEmpty || folderName == "/") ? "Imported Project" : folderName
        return try decode(
            data: data,
            baseDirectory: baseDir,
            projectName: projectName,
            fallbackName: defaultName
        )
    }

    public static func decode(
        json: String,
        baseDirectory: String,
        projectName: String? = nil
    ) throws -> SavedProject {
        guard let data = json.data(using: .utf8) else {
            throw SavedProjectJSONCodecError.invalidEncoding
        }
        return try decode(data: data, baseDirectory: baseDirectory, projectName: projectName)
    }

    public static func decode(
        data: Data,
        baseDirectory: String,
        projectName: String? = nil,
        fallbackName: String = "Imported Project"
    ) throws -> SavedProject {
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw SavedProjectJSONCodecError.invalidFormat(error.localizedDescription)
        }

        let resolvedBase = CanonicalPath.resolve(baseDirectory)
        let resolvedName = resolveProjectName(
            explicit: projectName,
            documentName: document.name,
            fallback: fallbackName
        )

        let processes: [SavedProjectProcess] = document.processes.compactMap { entry in
            let trimmedCmd = entry.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCmd.isEmpty else { return nil }
            let trimmedName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedProcName = trimmedName.isEmpty ? "process" : trimmedName
            let resolvedDir = resolveWorkingDirectory(entry.workingDirectory, baseDirectory: resolvedBase)
            return SavedProjectProcess(
                name: resolvedProcName,
                command: trimmedCmd,
                workingDirectory: resolvedDir,
                port: entry.port,
                startByDefault: entry.startByDefault ?? true
            )
        }

        guard !processes.isEmpty else {
            throw SavedProjectJSONCodecError.emptyProject
        }

        return SavedProject(name: resolvedName, processes: processes)
    }

    public static func encode(_ project: SavedProject) throws -> String {
        let entries = project.processes.map { process in
            ProcessEntry(
                name: process.name,
                command: process.command,
                workingDirectory: process.workingDirectory,
                port: process.port,
                startByDefault: process.startByDefault
            )
        }
        let document = Document(version: 1, name: project.name, processes: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(document)
        guard let json = String(data: data, encoding: .utf8) else {
            throw SavedProjectJSONCodecError.invalidEncoding
        }
        return json + "\n"
    }

    public static func exportProject(_ project: SavedProject, to fileURL: URL) throws {
        let json = try encode(project)
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try json.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private static func resolveProjectName(
        explicit: String?,
        documentName: String?,
        fallback: String
    ) -> String {
        if let explicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        if let docName = documentName?.trimmingCharacters(in: .whitespacesAndNewlines), !docName.isEmpty {
            return docName
        }
        return fallback
    }

    private static func resolveWorkingDirectory(_ rawDir: String?, baseDirectory: String) -> String {
        guard let rawDir else { return baseDirectory }
        let trimmed = rawDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return baseDirectory }

        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return CanonicalPath.resolve(trimmed)
        }

        let joined = URL(fileURLWithPath: baseDirectory)
            .appendingPathComponent(trimmed)
            .path
        return CanonicalPath.resolve(joined)
    }
}
