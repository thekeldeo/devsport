import AppKit
import Foundation
import ServiceManagement

public enum ExternalToolKind: String, Codable, Equatable, Sendable {
    case ide
    case terminal
}

public struct ExternalToolApp: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { bundleIdentifier }
    public var name: String
    public var bundleIdentifier: String
    public var appBundlePath: String
    public var kind: ExternalToolKind

    public init(
        name: String,
        bundleIdentifier: String,
        appBundlePath: String,
        kind: ExternalToolKind
    ) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.appBundlePath = appBundlePath
        self.kind = kind
    }
}

public struct LaunchCommandSpec: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

public protocol ExternalToolLaunching: Sendable {
    func discoverInstalledTools() -> [ExternalToolApp]
    func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String?) throws
    func openFile(filePath: String, line: Int?, column: Int?, with tool: ExternalToolApp?) throws
    func revealInFinder(directoryPath: String) throws
}

public extension ExternalToolLaunching {
    func openFile(filePath: String, line: Int?, column: Int?, with tool: ExternalToolApp?) throws {
        let resolved = CanonicalPath.resolve(filePath)
        if let tool {
            try openWorkspace(directoryPath: resolved, with: tool, command: nil)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: resolved))
        }
    }
}

public struct ExternalToolService: ExternalToolLaunching {
    public struct KnownCandidate: Sendable {
        public let name: String
        public let bundleIdentifier: String
        public let appFolderNames: [String]
        public let kind: ExternalToolKind
    }

    public static let knownCatalog: [KnownCandidate] = [
        // IDEs
        KnownCandidate(name: "Antigravity", bundleIdentifier: "com.google.antigravity", appFolderNames: ["Antigravity.app"], kind: .ide),
        KnownCandidate(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92", appFolderNames: ["Cursor.app"], kind: .ide),
        KnownCandidate(name: "Visual Studio Code", bundleIdentifier: "com.microsoft.VSCode", appFolderNames: ["Visual Studio Code.app"], kind: .ide),
        KnownCandidate(name: "Zed", bundleIdentifier: "dev.zed.Zed", appFolderNames: ["Zed.app"], kind: .ide),
        KnownCandidate(name: "Windsurf", bundleIdentifier: "com.exafunction.windsurf", appFolderNames: ["Windsurf.app"], kind: .ide),
        KnownCandidate(name: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", appFolderNames: ["Xcode.app"], kind: .ide),
        KnownCandidate(name: "IntelliJ IDEA", bundleIdentifier: "com.jetbrains.intellij", appFolderNames: ["IntelliJ IDEA.app", "IntelliJ IDEA CE.app"], kind: .ide),
        KnownCandidate(name: "WebStorm", bundleIdentifier: "com.jetbrains.WebStorm", appFolderNames: ["WebStorm.app"], kind: .ide),
        KnownCandidate(name: "GoLand", bundleIdentifier: "com.jetbrains.goland", appFolderNames: ["GoLand.app"], kind: .ide),
        KnownCandidate(name: "PyCharm", bundleIdentifier: "com.jetbrains.pycharm", appFolderNames: ["PyCharm.app", "PyCharm CE.app"], kind: .ide),
        KnownCandidate(name: "Sublime Text", bundleIdentifier: "com.sublimetext.4", appFolderNames: ["Sublime Text.app"], kind: .ide),

        // Terminals
        KnownCandidate(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", appFolderNames: ["Ghostty.app"], kind: .terminal),
        KnownCandidate(name: "iTerm2", bundleIdentifier: "com.googlecode.iterm2", appFolderNames: ["iTerm.app"], kind: .terminal),
        KnownCandidate(name: "Warp", bundleIdentifier: "dev.warp.Warp-Stable", appFolderNames: ["Warp.app"], kind: .terminal),
        KnownCandidate(name: "WezTerm", bundleIdentifier: "com.github.wez.wezterm", appFolderNames: ["WezTerm.app"], kind: .terminal),
        KnownCandidate(name: "Alacritty", bundleIdentifier: "org.alacritty", appFolderNames: ["Alacritty.app"], kind: .terminal),
        KnownCandidate(name: "kitty", bundleIdentifier: "net.kovidgoyal.kitty", appFolderNames: ["kitty.app"], kind: .terminal),
        KnownCandidate(name: "Terminal", bundleIdentifier: "com.apple.Terminal", appFolderNames: ["Terminal.app"], kind: .terminal)
    ]

    public var applicationSearchRoots: [String]

    public init(
        applicationSearchRoots: [String] = [
            "/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
            "/System/Applications/Utilities",
            "/System/Applications"
        ]
    ) {
        self.applicationSearchRoots = applicationSearchRoots
    }

    public func discoverInstalledTools() -> [ExternalToolApp] {
        Self.discoverTools(
            in: applicationSearchRoots,
            directoryExists: { path in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            },
            bundleIDReader: { appPath in
                Bundle(path: appPath)?.bundleIdentifier
            }
        )
    }

    public static func discoverTools(
        in searchRoots: [String],
        directoryExists: (String) -> Bool,
        bundleIDReader: (String) -> String? = { _ in nil }
    ) -> [ExternalToolApp] {
        var found: [ExternalToolApp] = []
        var seenBundles = Set<String>()

        for candidate in knownCatalog {
            for root in searchRoots {
                var matchedPath: String?
                for folder in candidate.appFolderNames {
                    let fullPath = (root as NSString).appendingPathComponent(folder)
                    if directoryExists(fullPath) {
                        matchedPath = fullPath
                        break
                    }
                }
                if let matchedPath {
                    let actualBundleID = bundleIDReader(matchedPath) ?? candidate.bundleIdentifier
                    if seenBundles.insert(actualBundleID).inserted {
                        found.append(
                            ExternalToolApp(
                                name: candidate.name,
                                bundleIdentifier: actualBundleID,
                                appBundlePath: matchedPath,
                                kind: candidate.kind
                            )
                        )
                    }
                    break
                }
            }
        }
        return found
    }

    public static func selectPreferredTool(
        kind: ExternalToolKind,
        preferredBundleID: String?,
        installed: [ExternalToolApp]
    ) -> ExternalToolApp? {
        let matching = installed.filter { $0.kind == kind }
        if let preferredBundleID,
           let preferred = matching.first(where: { $0.bundleIdentifier == preferredBundleID }) {
            return preferred
        }
        return matching.first
    }

    public static func supportsLaunchCommand(for tool: ExternalToolApp) -> Bool {
        guard tool.kind == .terminal else { return false }
        return tool.bundleIdentifier == "com.apple.Terminal"
            || tool.bundleIdentifier == "com.googlecode.iterm2"
            || tool.bundleIdentifier == "com.mitchellh.ghostty"
    }

    public static func buildLaunchSpec(
        directoryPath: String,
        tool: ExternalToolApp,
        command: String? = nil
    ) -> LaunchCommandSpec {
        let normalizedDir = WorktreeEntry.normalizePath(directoryPath)
        let trimmedCmd = command?.trimmingCharacters(in: .whitespacesAndNewlines)

        if tool.kind == .terminal, let cmd = trimmedCmd, !cmd.isEmpty {
            let shellLine = "cd \(shellSingleQuote(normalizedDir)) && \(cmd)"
            if tool.bundleIdentifier == "com.apple.Terminal" {
                let escaped = appleScriptEscape(shellLine)
                return LaunchCommandSpec(
                    executable: "/usr/bin/osascript",
                    arguments: [
                        "-e", "tell application \"Terminal\" to activate",
                        "-e", "tell application \"Terminal\" to do script \"\(escaped)\""
                    ]
                )
            }
            if tool.bundleIdentifier == "com.googlecode.iterm2" {
                let escaped = appleScriptEscape(shellLine)
                return LaunchCommandSpec(
                    executable: "/usr/bin/osascript",
                    arguments: [
                        "-e", "tell application \"iTerm\" to activate",
                        "-e", "tell application \"iTerm\" to create window with default profile command \"/bin/zsh -lic '\(escaped)'\""
                    ]
                )
            }
            if tool.bundleIdentifier == "com.mitchellh.ghostty" {
                return LaunchCommandSpec(
                    executable: "/usr/bin/open",
                    arguments: [
                        "-na", tool.appBundlePath,
                        "--args",
                        "--working-directory=\(normalizedDir)",
                        "-e", "/bin/zsh", "-lic", "\(cmd); exec /bin/zsh -i"
                    ]
                )
            }
        }

        return LaunchCommandSpec(
            executable: "/usr/bin/open",
            arguments: ["-a", tool.appBundlePath, normalizedDir]
        )
    }

    public static func buildFinderOpenSpec(directoryPath: String) -> LaunchCommandSpec {
        let normalizedDir = WorktreeEntry.normalizePath(directoryPath)
        return LaunchCommandSpec(
            executable: "/usr/bin/open",
            arguments: [normalizedDir]
        )
    }

    public static func buildFileOpenSpec(
        filePath: String,
        line: Int? = nil,
        column: Int? = nil,
        tool: ExternalToolApp?,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> LaunchCommandSpec {
        let normalizedPath = CanonicalPath.resolve(filePath)
        guard let tool else {
            return LaunchCommandSpec(executable: "/usr/bin/open", arguments: [normalizedPath])
        }

        let locationTarget: String = {
            guard let line, line > 0 else { return normalizedPath }
            if let column, column > 0 {
                return "\(normalizedPath):\(line):\(column)"
            }
            return "\(normalizedPath):\(line)"
        }()

        let vscodeFamilyCLI: [String: String] = [
            "com.microsoft.VSCode": "code",
            "com.todesktop.230313mzl4w4u92": "cursor",
            "com.exafunction.windsurf": "windsurf",
            "com.google.antigravity": "antigravity"
        ]

        if let cliName = vscodeFamilyCLI[tool.bundleIdentifier] {
            let cliPath = (tool.appBundlePath as NSString)
                .appendingPathComponent("Contents/Resources/app/bin/\(cliName)")
            if isExecutable(cliPath) {
                return LaunchCommandSpec(executable: cliPath, arguments: ["--goto", locationTarget])
            }
            return LaunchCommandSpec(executable: "/usr/bin/open", arguments: ["-a", tool.appBundlePath, normalizedPath])
        }

        if tool.bundleIdentifier == "dev.zed.Zed" {
            let cliPath = (tool.appBundlePath as NSString).appendingPathComponent("Contents/MacOS/cli")
            if isExecutable(cliPath) {
                return LaunchCommandSpec(executable: cliPath, arguments: [locationTarget])
            }
            return LaunchCommandSpec(executable: "/usr/bin/open", arguments: ["-a", tool.appBundlePath, normalizedPath])
        }

        if tool.bundleIdentifier == "com.sublimetext.4" {
            let cliPath = (tool.appBundlePath as NSString).appendingPathComponent("Contents/SharedSupport/bin/subl")
            if isExecutable(cliPath) {
                return LaunchCommandSpec(executable: cliPath, arguments: [locationTarget])
            }
            return LaunchCommandSpec(executable: "/usr/bin/open", arguments: ["-a", tool.appBundlePath, normalizedPath])
        }

        if tool.bundleIdentifier == "com.apple.dt.Xcode" {
            if let line, line > 0, isExecutable("/usr/bin/xed") {
                return LaunchCommandSpec(executable: "/usr/bin/xed", arguments: ["--line", "\(line)", normalizedPath])
            }
            return LaunchCommandSpec(executable: "/usr/bin/open", arguments: ["-a", tool.appBundlePath, normalizedPath])
        }

        if tool.bundleIdentifier.hasPrefix("com.jetbrains."), let line, line > 0 {
            return LaunchCommandSpec(
                executable: "/usr/bin/open",
                arguments: ["-a", tool.appBundlePath, "--args", "--line", "\(line)", normalizedPath]
            )
        }

        return LaunchCommandSpec(executable: "/usr/bin/open", arguments: ["-a", tool.appBundlePath, normalizedPath])
    }

    public func openFile(filePath: String, line: Int?, column: Int?, with tool: ExternalToolApp?) throws {
        let resolvedPath = CanonicalPath.resolve(filePath)
        guard let tool else {
            NSWorkspace.shared.open(URL(fileURLWithPath: resolvedPath))
            return
        }

        let spec = Self.buildFileOpenSpec(filePath: resolvedPath, line: line, column: column, tool: tool)
        if spec.executable == "/usr/bin/open",
           spec.arguments == ["-a", tool.appBundlePath, resolvedPath] {
            let appURL = URL(fileURLWithPath: tool.appBundlePath)
            let fileURL = URL(fileURLWithPath: resolvedPath)
            if FileManager.default.fileExists(atPath: appURL.path) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: config, completionHandler: nil)
                return
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: spec.executable)
        proc.arguments = spec.arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
    }

    public func openWorkspace(directoryPath: String, with tool: ExternalToolApp, command: String? = nil) throws {
        let spec = Self.buildLaunchSpec(directoryPath: directoryPath, tool: tool, command: command)

        // When no interactive command needs AppleScript/CLI flags, prefer NSWorkspace first
        if command == nil, spec.executable == "/usr/bin/open" {
            let appURL = URL(fileURLWithPath: tool.appBundlePath)
            let dirURL = URL(fileURLWithPath: CanonicalPath.resolve(directoryPath), isDirectory: true)
            if FileManager.default.fileExists(atPath: appURL.path) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: config, completionHandler: nil)
                return
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: spec.executable)
        proc.arguments = spec.arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
    }

    public func revealInFinder(directoryPath: String) throws {
        let resolvedPath = CanonicalPath.resolve(directoryPath)
        if NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: resolvedPath) {
            return
        }
        let spec = Self.buildFinderOpenSpec(directoryPath: resolvedPath)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: spec.executable)
        proc.arguments = spec.arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
    }

    private static func shellSingleQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

public protocol LoginItemManaging: Sendable {
    func isEnabled() -> Bool
    func setEnabled(_ enabled: Bool) throws
}

public struct SystemLoginItemManager: LoginItemManaging {
    public init() {}

    public func isEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
