#if LAUNCH_SCREENSHOTS
import AppKit
import DevBarCore
import SwiftUI

private struct ShotPreferences: PreferencesPersisting {
    let preferences: AppPreferences
    func load() -> AppPreferences { preferences }
    func save(_ preferences: AppPreferences) throws {}
}

private struct ShotDockerRunner: DockerCLIRunning {
    let psOutput: String

    func resolveDockerExecutable() -> String? { "/usr/local/bin/docker" }

    func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: String?
    ) async throws -> DockerCommandResult {
        if arguments.first == "ps" {
            return DockerCommandResult(exitCode: 0, stdout: psOutput, stderr: "")
        }
        return DockerCommandResult(exitCode: 0, stdout: "", stderr: "")
    }

    func streamEvents(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { _ in }
    }

    func streamLogs(executable: String, arguments: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let sample = [
                "2026-12-16T03:08:01.102Z PostgreSQL init process complete; ready for start up.",
                "2026-12-16T03:08:01.418Z LOG:  starting PostgreSQL 16.4 on aarch64-unknown-linux-musl",
                "2026-12-16T03:08:01.430Z LOG:  listening on IPv4 address \"0.0.0.0\", port 5432",
                "2026-12-16T03:08:01.512Z LOG:  database system is ready to accept connections",
                "2026-12-16T03:08:04.221Z LOG:  statement: SELECT id, name, port, branch FROM projects WHERE org_id = 42 ORDER BY updated_at DESC;",
                "2026-12-16T03:08:07.890Z LOG:  checkpoint complete: wrote 12 buffers (0.1%); 0 WAL file(s) added, 0 removed"
            ]
            for line in sample {
                continuation.yield(line)
            }
            continuation.finish()
        }
    }
}

private final class ShotPortProbe: PortProbing, @unchecked Sendable {
    let listeners: [RawPortSample]
    let allProcesses: [RawProcessSample]
    let openFilesByPID: [Int32: [ProcessOpenFile]]

    init(
        listeners: [RawPortSample],
        allProcesses: [RawProcessSample],
        openFilesByPID: [Int32: [ProcessOpenFile]]
    ) {
        self.listeners = listeners
        self.allProcesses = allProcesses
        self.openFilesByPID = openFilesByPID
    }

    func scanListeners() -> [RawPortSample] { listeners }
    func scanAllProcesses() -> [RawProcessSample] { allProcesses }
    func inspectProcess(pid: Int32) -> RawProcessInfo? {
        allProcesses.first { $0.process.pid == pid }?.process
            ?? listeners.first { $0.process.pid == pid }?.process
    }
    func inspectOpenFiles(pid: Int32) -> [ProcessOpenFile] {
        openFilesByPID[pid] ?? []
    }
}

private struct PopoverFrameView<Content: View>: View {
    let activePortCount: Int
    let content: Content

    init(activePortCount: Int, @ViewBuilder content: () -> Content) {
        self.activePortCount = activePortCount
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.08, blue: 0.11), Color(red: 0.10, green: 0.14, blue: 0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Spacer()
                    HStack(spacing: 5) {
                        DevsportMark(size: 13)
                            .foregroundStyle(.white)
                        Text("\(activePortCount)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                    Text("Wed Dec 16  10:15 AM")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.trailing, 14)
                }
                .frame(height: 28)
                .background(Color.black.opacity(0.45))

                Spacer(minLength: 14)

                content
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 24, x: 0, y: 12)

                Spacer(minLength: 24)
            }
        }
        .frame(width: 560, height: 620)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }
}

private struct ConsoleFrameView<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
                }
                Spacer()
                HStack(spacing: 6) {
                    DevsportMark(size: 13)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                Spacer()
                Color.clear.frame(width: 47, height: 11)
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Color(red: 0.13, green: 0.14, blue: 0.16))

            Divider()

            content
                .scrollContentBackground(.hidden)
                .background(Color(red: 0.11, green: 0.12, blue: 0.14))
        }
        .frame(width: 1120, height: 700)
        .background(Color(red: 0.11, green: 0.12, blue: 0.14))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }
}

@main
@MainActor
enum LaunchScreenshots {
    static let darkAppearance = NSAppearance(named: .darkAqua)!

    static func main() {
        UserDefaults.standard.set("Dark", forKey: "AppleInterfaceStyle")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = darkAppearance
        Task {
            do {
                try await run()
                NSApp.terminate(nil)
            } catch {
                fputs("LaunchScreenshots error: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    private static func runGit(_ args: [String], in dir: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath: dir)
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "LaunchScreenshots", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "git \(args.joined(separator: " ")) failed"
            ])
        }
    }

    private static func run() async throws {
        let outDir = CommandLine.arguments.count > 1
            ? CommandLine.arguments[1]
            : FileManager.default.currentDirectoryPath + "/docs/media"
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        let tempRoot = URL(fileURLWithPath: "/private/tmp/devsport-demo-shots", isDirectory: true)
        try? FileManager.default.removeItem(at: tempRoot)
        let mainRepoDir = tempRoot.appendingPathComponent("acme-web", isDirectory: true)
        let billingWorktreeDir = tempRoot.appendingPathComponent("acme-web-billing", isDirectory: true)
        let dockerDir = tempRoot.appendingPathComponent("acme-stack", isDirectory: true)
        let logsDir = tempRoot.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: mainRepoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dockerDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Create real Git repository with two worktrees: main + feat/billing
        try runGit(["init", "-b", "main"], in: mainRepoDir.path)
        try runGit(["config", "user.name", "Devsport Demo"], in: mainRepoDir.path)
        try runGit(["config", "user.email", "demo@devsport.app"], in: mainRepoDir.path)
        try "export default {};\n".write(
            to: mainRepoDir.appendingPathComponent("vite.config.ts"),
            atomically: true,
            encoding: .utf8
        )
        try runGit(["add", "."], in: mainRepoDir.path)
        try runGit(["commit", "-m", "Initial commit"], in: mainRepoDir.path)
        try runGit(["worktree", "add", "-b", "feat/billing", billingWorktreeDir.path], in: mainRepoDir.path)

        let apiLogFile = logsDir.appendingPathComponent("acme-api.log")
        let apiLogs = """
        2026-12-16T03:08:11.104Z INFO  acme-api listening on http://127.0.0.1:8080 (env=development)
        2026-12-16T03:08:12.240Z INFO  GET /api/v1/projects 200 11ms request_id=req_01J9A4
        2026-12-16T03:08:13.081Z DEBUG {"event":"session.refresh","user":{"id":42,"plan":"pro","worktrees":2},"ports":[5173,5174,8080]}
        2026-12-16T03:08:14.512Z DEBUG SELECT p.id, p.name, p.port, p.branch FROM projects p WHERE p.org_id = $1 ORDER BY p.updated_at DESC;
        2026-12-16T03:08:15.190Z INFO  POST /api/v1/billing/preview 200 24ms prisma.subscription.findMany({ where: { active: true, plan: "pro" } })
        2026-12-16T03:08:16.842Z WARN  Slow query detected (184ms) on table usage_events — missing composite index (org_id, created_at)
        2026-12-16T03:08:17.305Z ERROR TypeError: Cannot read properties of undefined (reading 'customerId')
            at resolveBillingAccount (src/billing/accounts.ts:48:19)
            at handlePreview (src/routes/billing.ts:112:24)
            at processTicksAndRejections (node:internal/process/task_queues:95:5)
        2026-12-16T03:08:18.019Z INFO  POST /api/v1/webhooks/stripe 200 14ms event=invoice.payment_succeeded
        """
        try apiLogs.write(to: apiLogFile, atomically: true, encoding: .utf8)

        let uid = getuid()
        let webMainProc = RawProcessInfo(
            pid: 41010, ppid: 1, pgid: 41010, uid: uid,
            name: "node", executablePath: "/opt/homebrew/bin/node",
            workingDirectory: mainRepoDir.path,
            commandLine: "npm run dev -- --port 5173",
            memoryBytes: 148 * 1024 * 1024
        )
        let apiMainProc = RawProcessInfo(
            pid: 41011, ppid: 1, pgid: 41011, uid: uid,
            name: "node", executablePath: "/opt/homebrew/bin/node",
            workingDirectory: mainRepoDir.path,
            commandLine: "tsx watch src/server.ts --port 8080",
            memoryBytes: 112 * 1024 * 1024
        )
        let webBillingProc = RawProcessInfo(
            pid: 41012, ppid: 1, pgid: 41012, uid: uid,
            name: "node", executablePath: "/opt/homebrew/bin/node",
            workingDirectory: billingWorktreeDir.path,
            commandLine: "npm run dev -- --port 5174",
            memoryBytes: 136 * 1024 * 1024
        )
        let pgHostProc = RawProcessInfo(
            pid: 41020, ppid: 1, pgid: 41020, uid: uid,
            name: "postgres", executablePath: "/opt/homebrew/opt/postgresql@16/bin/postgres",
            workingDirectory: "/opt/homebrew/var/postgresql@16",
            commandLine: "postgres -D /opt/homebrew/var/postgresql@16",
            memoryBytes: 94 * 1024 * 1024
        )
        let redisHostProc = RawProcessInfo(
            pid: 41021, ppid: 1, pgid: 41021, uid: uid,
            name: "redis-server", executablePath: "/opt/homebrew/bin/redis-server",
            workingDirectory: "/opt/homebrew/var/db/redis",
            commandLine: "redis-server 127.0.0.1:6379",
            memoryBytes: 24 * 1024 * 1024
        )
        let mongoHostProc = RawProcessInfo(
            pid: 41022, ppid: 1, pgid: 41022, uid: uid,
            name: "mongod", executablePath: "/opt/homebrew/bin/mongod",
            workingDirectory: "/opt/homebrew/var/mongodb",
            commandLine: "mongod --config /opt/homebrew/etc/mongod.conf",
            memoryBytes: 128 * 1024 * 1024
        )
        let clickhouseProc = RawProcessInfo(
            pid: 41023, ppid: 1, pgid: 41023, uid: uid,
            name: "clickhouse-server", executablePath: "/opt/homebrew/bin/clickhouse",
            workingDirectory: "/opt/homebrew/var/clickhouse",
            commandLine: "clickhouse server --config-file=/opt/homebrew/etc/clickhouse.xml",
            memoryBytes: 210 * 1024 * 1024
        )
        let ollamaProc = RawProcessInfo(
            pid: 41030, ppid: 1, pgid: 41030, uid: uid,
            name: "ollama", executablePath: "/opt/homebrew/bin/ollama",
            workingDirectory: mainRepoDir.path,
            commandLine: "ollama serve",
            memoryBytes: 420 * 1024 * 1024
        )
        let mcpProc = RawProcessInfo(
            pid: 41031, ppid: 1, pgid: 41031, uid: uid,
            name: "node", executablePath: "/opt/homebrew/bin/node",
            workingDirectory: mainRepoDir.path,
            commandLine: "npx @modelcontextprotocol/server-postgres --port 3100",
            memoryBytes: 62 * 1024 * 1024
        )

        let listeners: [RawPortSample] = [
            RawPortSample(port: 5173, process: webMainProc),
            RawPortSample(port: 8080, process: apiMainProc),
            RawPortSample(port: 5174, process: webBillingProc),
            RawPortSample(port: 5432, process: pgHostProc),
            RawPortSample(port: 6379, process: redisHostProc),
            RawPortSample(port: 27017, process: mongoHostProc),
            RawPortSample(port: 8123, process: clickhouseProc),
            RawPortSample(port: 11434, process: ollamaProc),
            RawPortSample(port: 3100, process: mcpProc)
        ]

        let allProcesses = listeners.map { RawProcessSample(process: $0.process) }
        let probe = ShotPortProbe(
            listeners: listeners,
            allProcesses: allProcesses,
            openFilesByPID: [
                apiMainProc.pid: [ProcessOpenFile(fd: 1, kind: .regularFile, path: apiLogFile.path)]
            ]
        )

        let dockerPS = """
        {"ID":"a1b2c3d4e5f6","Image":"postgres:16-alpine","Labels":"com.docker.compose.project=acme-stack,com.docker.compose.project.config_files=\(dockerDir.path)/docker-compose.yml,com.docker.compose.project.working_dir=\(dockerDir.path),com.docker.compose.service=postgres","Names":"acme-stack-postgres-1","Ports":"0.0.0.0:5433->5432/tcp","State":"running","Status":"Up 14 minutes"}
        {"ID":"b2c3d4e5f6a1","Image":"redis:7-alpine","Labels":"com.docker.compose.project=acme-stack,com.docker.compose.project.config_files=\(dockerDir.path)/docker-compose.yml,com.docker.compose.project.working_dir=\(dockerDir.path),com.docker.compose.service=redis","Names":"acme-stack-redis-1","Ports":"127.0.0.1:6380->6379/tcp","State":"running","Status":"Up 14 minutes"}
        {"ID":"c3d4e5f6a1b2","Image":"qdrant/qdrant:latest","Labels":"com.docker.compose.project=acme-stack,com.docker.compose.project.config_files=\(dockerDir.path)/docker-compose.yml,com.docker.compose.project.working_dir=\(dockerDir.path),com.docker.compose.service=qdrant","Names":"acme-stack-qdrant-1","Ports":"127.0.0.1:6333->6333/tcp","State":"running","Status":"Up 14 minutes"}
        {"ID":"d4e5f6a1b2c3","Image":"nginx:alpine","Labels":"com.docker.compose.project=acme-stack,com.docker.compose.project.config_files=\(dockerDir.path)/docker-compose.yml,com.docker.compose.project.working_dir=\(dockerDir.path),com.docker.compose.service=edge-proxy","Names":"acme-stack-edge-proxy-1","Ports":"127.0.0.1:8088->80/tcp","State":"running","Status":"Up 14 minutes"}
        """

        let dockerRunner = ShotDockerRunner(psOutput: dockerPS)
        let repoIndex = WorkspaceRepoIndex()
        let supervisor = ProcessSupervisor(portProbe: probe)
        let composeService = DockerComposeService(
            runner: dockerRunner,
            repositoriesProvider: { [repoIndex] in await repoIndex.allRepositories() }
        )
        let logService = ProcessLogService(
            portProbe: probe,
            dockerRunner: dockerRunner,
            supervisor: supervisor,
            flushInterval: 0.033
        )

        // Start WITHOUT saved projects first so Shot 1 showcases Git Worktrees (main + feat/billing)
        let prefs = AppPreferences(
            watchedWorkspaceRoots: [tempRoot.path],
            savedProjects: []
        )

        let store = RuntimeStore(
            preferencesStore: ShotPreferences(preferences: prefs),
            notesStore: LogNotesStore.inMemoryStore(),
            repoIndex: repoIndex,
            portProbe: probe,
            supervisor: supervisor,
            composeService: composeService,
            processLogService: logService,
            openPollInterval: 60,
            closedPollInterval: 60,
            aiCLIDiscoverer: {
                [
                    InstalledAIAgentCLI(cli: .claude, executablePath: "/opt/homebrew/bin/claude"),
                    InstalledAIAgentCLI(cli: .codex, executablePath: "/opt/homebrew/bin/codex"),
                    InstalledAIAgentCLI(cli: .gemini, executablePath: "/opt/homebrew/bin/gemini")
                ]
            }
        )

        store.start()
        await repoIndex.configureWatchedRoots([tempRoot.path])
        await store.refreshNow()
        try await Task.sleep(for: .milliseconds(450))
        await store.refreshNow()
        try await Task.sleep(for: .milliseconds(300))

        // 1. Menu Bar & Git Worktrees (Dev tab)
        store.selectedPopoverTab = .dev
        try await capturePopover(
            store: store,
            to: "\(outDir)/shot-menubar-worktrees.png"
        )

        // 2. Databases Tab (DB tab)
        store.selectedPopoverTab = .databases
        try await capturePopover(
            store: store,
            to: "\(outDir)/shot-databases-tab.png"
        )

        // Add Saved Project now so Console shots showcase Saved Projects + Worktrees + Docker Compose
        _ = store.createSavedProject(
            name: "acme-stack",
            processes: [
                SavedProjectProcess(name: "acme-web", command: "npm run dev -- --port 5173", workingDirectory: mainRepoDir.path, port: 5173),
                SavedProjectProcess(name: "acme-api", command: "tsx watch src/server.ts --port 8080", workingDirectory: mainRepoDir.path, port: 8080),
                SavedProjectProcess(name: "acme-web-billing", command: "npm run dev -- --port 5174", workingDirectory: billingWorktreeDir.path, port: 5174)
            ]
        )

        // 3. Console Live Logs
        store.selectedPopoverTab = .dev
        store.consoleTab = .dev
        store.consoleDetailTab = .logs
        store.setConsoleWindowOpen(true)
        await store.refreshNow()
        try await Task.sleep(for: .milliseconds(250))

        let consoleWindow = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1120, height: 700),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        consoleWindow.appearance = darkAppearance
        consoleWindow.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
        consoleWindow.isOpaque = true
        let consoleHost = NSHostingView(
            rootView: ConsoleFrameView(title: "Devsport Console") {
                ProcessConsoleWindowView(store: store)
            }
        )
        consoleHost.appearance = darkAppearance
        consoleHost.frame = NSRect(x: 0, y: 0, width: 1120, height: 700)
        consoleWindow.contentView = consoleHost
        consoleWindow.makeKeyAndOrderFront(nil)

        store.selectedConsoleItems = [.hostProcess(pid: apiMainProc.pid)]
        try await Task.sleep(for: .milliseconds(700))
        consoleWindow.displayIfNeeded()
        try saveRetinaPNG(of: consoleHost, to: "\(outDir)/shot-console-live-logs.png")

        // 4. Notes & AI Export
        let notesSample = """
        {"event": "session.refresh", "user": {"id": 42, "plan": "pro"}, "ports": [5173, 5174, 8080]}

        SELECT p.id, p.name, p.port
        FROM projects p
        WHERE p.org_id = 42
        ORDER BY p.updated_at DESC;

        prisma.subscription.findMany({ where: { active: true, plan: "pro" } })

        TypeError: Cannot read properties of undefined (reading 'customerId')
            at resolveBillingAccount (src/billing/accounts.ts:48:19)
            at handlePreview (src/routes/billing.ts:112:24)
        """
        store.consoleDetailTab = .notes
        try await Task.sleep(for: .milliseconds(450))
        store.documents.clearAll()
        store.documents.append(notesSample)
        try await Task.sleep(for: .milliseconds(700))
        consoleWindow.displayIfNeeded()
        try saveRetinaPNG(of: consoleHost, to: "\(outDir)/shot-notes-ai-export.png")

        // 5. Saved Projects & Docker Compose
        store.consoleDetailTab = .logs
        store.consoleTab = .docker
        try await Task.sleep(for: .milliseconds(350))
        if let firstStack = store.activeComposeStacks.first,
           let pgService = firstStack.services.first(where: { $0.serviceName == "postgres" }) ?? firstStack.services.first {
            store.selectedConsoleItems = [
                .container(
                    containerID: pgService.containerID,
                    projectName: firstStack.projectName,
                    serviceName: pgService.serviceName
                )
            ]
        }
        try await Task.sleep(for: .milliseconds(700))
        consoleWindow.displayIfNeeded()
        try saveRetinaPNG(of: consoleHost, to: "\(outDir)/shot-saved-projects-docker.png")

        store.stop()
        print("Captured 5 screenshots in \(outDir)")
    }

    private static func capturePopover(store: RuntimeStore, to path: String) async throws {
        let size = NSSize(width: 560, height: 620)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = darkAppearance
        let root = PopoverFrameView(activePortCount: store.activeDevPortCount) {
            MenuBarPopoverView(store: store)
        }
        let host = NSHostingView(rootView: root)
        host.appearance = darkAppearance
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(450))
        window.displayIfNeeded()
        try saveRetinaPNG(of: host, to: path)
        window.orderOut(nil)
    }

    private static func prepareSubtreeForCapture(_ view: NSView) {
        view.appearance = darkAppearance
        if let vfx = view as? NSVisualEffectView {
            vfx.material = .underWindowBackground
            vfx.state = .active
            vfx.appearance = darkAppearance
        }
        if let tableView = view as? NSTableView {
            tableView.appearance = darkAppearance
            tableView.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
            tableView.selectionHighlightStyle = .regular
            tableView.reloadData()
            tableView.layoutSubtreeIfNeeded()
            tableView.enumerateAvailableRowViews { rowView, _ in
                rowView.appearance = darkAppearance
                rowView.isEmphasized = true
                for col in 0..<rowView.numberOfColumns {
                    if let cell = rowView.view(atColumn: col) as? NSView {
                        cell.appearance = darkAppearance
                    }
                }
            }
        }
        if let scrollView = view as? NSScrollView {
            scrollView.appearance = darkAppearance
            if scrollView.rulersVisible, let textView = scrollView.documentView as? NSTextView {
                let rulerWidth = scrollView.verticalRulerView?.ruleThickness ?? 52
                textView.textContainerInset = NSSize(width: rulerWidth + 12, height: 10)
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                textView.needsDisplay = true
            }
        }
        for subview in view.subviews {
            prepareSubtreeForCapture(subview)
        }
        view.needsDisplay = true
    }

    private static func saveRetinaPNG(of view: NSView, to path: String) throws {
        prepareSubtreeForCapture(view)
        view.layoutSubtreeIfNeeded()
        view.window?.display()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        if let window = view.window,
           let cgImage = CGWindowListCreateImage(
               .null,
               .optionIncludingWindow,
               CGWindowID(window.windowNumber),
               [.boundsIgnoreFraming, .bestResolution]
           ),
           cgImage.width > 100 {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let pngData = rep.representation(using: .png, properties: [:]) {
                try pngData.write(to: URL(fileURLWithPath: path), options: .atomic)
                print("Wrote \(path) via WindowServer (\(cgImage.width)x\(cgImage.height))")
                return
            }
        }

        let bounds = view.bounds
        let scale = 2
        let pxWidth = max(1, Int(bounds.width) * scale)
        let pxHeight = max(1, Int(bounds.height) * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxWidth,
            pixelsHigh: pxHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "LaunchScreenshots", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create bitmap rep"])
        }
        rep.size = bounds.size
        darkAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: bounds, to: rep)
        }

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "LaunchScreenshots", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try pngData.write(to: URL(fileURLWithPath: path), options: .atomic)
        print("Wrote \(path) (\(pxWidth)x\(pxHeight))")
    }
}
#endif
