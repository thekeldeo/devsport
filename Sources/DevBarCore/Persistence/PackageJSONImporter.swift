import Foundation

public enum PackageJSONImporterError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON(String)
    case noScriptsFound
    case noSelectedScripts

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Could not read package.json: \(detail)"
        case .noScriptsFound:
            return "No scripts found in package.json."
        case .noSelectedScripts:
            return "Select at least one script to import."
        }
    }
}

public enum PackageManagerKind: String, Equatable, CaseIterable, Sendable {
    case npm
    case pnpm
    case yarn
    case bun

    public var runPrefix: String {
        switch self {
        case .npm: return "npm run"
        case .pnpm: return "pnpm run"
        case .yarn: return "yarn"
        case .bun: return "bun run"
        }
    }

    public func command(forScript script: String) -> String {
        "\(runPrefix) \(script)"
    }
}

public struct PackageJSONScriptCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var rawScript: String
    public var command: String
    public var isSelected: Bool
    public var portText: String

    public init(
        name: String,
        rawScript: String,
        command: String,
        isSelected: Bool,
        portText: String = ""
    ) {
        self.id = name
        self.name = name
        self.rawScript = rawScript
        self.command = command
        self.isSelected = isSelected
        self.portText = portText
    }
}

public struct PackageJSONImportPreview: Equatable, Sendable {
    public var projectName: String
    public let workingDirectory: String
    public let packageManager: PackageManagerKind
    public var scripts: [PackageJSONScriptCandidate]

    public init(
        projectName: String,
        workingDirectory: String,
        packageManager: PackageManagerKind,
        scripts: [PackageJSONScriptCandidate]
    ) {
        self.projectName = projectName
        self.workingDirectory = workingDirectory
        self.packageManager = packageManager
        self.scripts = scripts
    }

    public func buildProcesses() -> [SavedProjectProcess] {
        scripts.compactMap { candidate in
            guard candidate.isSelected else { return nil }
            let trimmedCmd = candidate.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCmd.isEmpty else { return nil }
            let trimmedPort = candidate.portText.trimmingCharacters(in: .whitespacesAndNewlines)
            return SavedProjectProcess(
                name: candidate.name,
                command: trimmedCmd,
                workingDirectory: workingDirectory,
                port: UInt16(trimmedPort),
                startByDefault: true
            )
        }
    }
}

/// Parses `package.json` scripts and detects the appropriate package manager runner.
public enum PackageJSONImporter {
    private struct PackageManifest: Decodable {
        var name: String?
        var packageManager: String?
        var scripts: [String: String]?
    }

    private static let exactAutoEnabledNames: Set<String> = [
        "dev",
        "start",
        "serve",
        "watch",
        "preview",
        "develop",
        "server",
        "local"
    ]

    public static func inspect(fileURL: URL) throws -> PackageJSONImportPreview {
        let data = try Data(contentsOf: fileURL)
        return try inspect(data: data, directoryURL: fileURL.deletingLastPathComponent())
    }

    public static func inspect(data: Data, directoryURL: URL) throws -> PackageJSONImportPreview {
        let manifest: PackageManifest
        do {
            manifest = try JSONDecoder().decode(PackageManifest.self, from: data)
        } catch {
            throw PackageJSONImporterError.invalidJSON(error.localizedDescription)
        }

        let scriptsMap = manifest.scripts ?? [:]
        let nonEmptyScripts = scriptsMap.filter {
            !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !nonEmptyScripts.isEmpty else {
            throw PackageJSONImporterError.noScriptsFound
        }

        let resolvedDirectory = CanonicalPath.resolve(directoryURL.path)
        let folderName = URL(fileURLWithPath: resolvedDirectory).lastPathComponent
        let rawName = manifest.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName: String
        if let rawName, !rawName.isEmpty {
            projectName = rawName
        } else if !folderName.isEmpty, folderName != "/" {
            projectName = folderName
        } else {
            projectName = "Imported Project"
        }

        let packageManager = detectPackageManager(
            packageManagerField: manifest.packageManager,
            inDirectory: directoryURL
        )

        let candidates: [PackageJSONScriptCandidate] = nonEmptyScripts.map { name, rawScript in
            let autoEnabled = isAutoEnabledScriptName(name)
            return PackageJSONScriptCandidate(
                name: name,
                rawScript: rawScript,
                command: packageManager.command(forScript: name),
                isSelected: autoEnabled
            )
        }
        .sorted { lhs, rhs in
            if lhs.isSelected != rhs.isSelected {
                return lhs.isSelected && !rhs.isSelected
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return PackageJSONImportPreview(
            projectName: projectName,
            workingDirectory: resolvedDirectory,
            packageManager: packageManager,
            scripts: candidates
        )
    }

    public static func detectPackageManager(
        packageManagerField: String?,
        inDirectory directoryURL: URL
    ) -> PackageManagerKind {
        if let rawField = packageManagerField?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawField.isEmpty {
            if rawField.hasPrefix("pnpm") { return .pnpm }
            if rawField.hasPrefix("yarn") { return .yarn }
            if rawField.hasPrefix("bun") { return .bun }
            if rawField.hasPrefix("npm") { return .npm }
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: directoryURL.appendingPathComponent("pnpm-lock.yaml").path) {
            return .pnpm
        }
        if fm.fileExists(atPath: directoryURL.appendingPathComponent("yarn.lock").path) {
            return .yarn
        }
        if fm.fileExists(atPath: directoryURL.appendingPathComponent("bun.lock").path)
            || fm.fileExists(atPath: directoryURL.appendingPathComponent("bun.lockb").path) {
            return .bun
        }
        return .npm
    }

    public static func isAutoEnabledScriptName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if exactAutoEnabledNames.contains(lower) {
            return true
        }
        return lower.hasPrefix("dev:")
            || lower.hasPrefix("start:")
            || lower.hasSuffix(":dev")
            || lower.hasSuffix(":start")
    }
}
