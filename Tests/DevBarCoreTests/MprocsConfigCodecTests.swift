import Foundation
import Testing
@testable import DevBarCore

@Test func mprocsCodecParsesShellCmdRelativeAndAbsoluteCwdAndIgnoresCommentsAndUnknownKeys() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-mprocs-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("apps/web", isDirectory: true)
    let workerDir = tempBase.appendingPathComponent("services/worker", isDirectory: true)
    let apiDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-mprocs-abs-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: workerDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: tempBase)
        try? FileManager.default.removeItem(at: apiDir)
    }

    let yaml = """
    # mprocs workspace configuration
    mouse_scroll_speed: 5
    procs:
      # Frontend Vite server
      web:
        shell: "pnpm dev --port 5173" # inline comment
        cwd: ./apps/web
        autostart: true
      api:
        cmd: ["uvicorn", "main:app", "--reload", "--port", "8000"]
        cwd: \(apiDir.path)
        env:
          LOG_LEVEL: debug
          PORT: "8000"
      worker:
        cmd:
          - python3
          - -m
          - "celery worker"
        cwd: ./services/worker
      root_task:
        shell: 'echo "hello # world"'
    keymap_procs:
      x: quit
    """

    let yamlURL = tempBase.appendingPathComponent("mprocs.yaml")
    try yaml.write(to: yamlURL, atomically: true, encoding: .utf8)

    let project = try MprocsConfigCodec.importProject(from: yamlURL, projectName: "My SaaS")
    #expect(project.name == "My SaaS")
    #expect(project.processes.count == 4)

    #expect(project.processes[0].name == "web")
    #expect(project.processes[0].command == "pnpm dev --port 5173")
    #expect(project.processes[0].workingDirectory == CanonicalPath.resolve(webDir.path))

    #expect(project.processes[1].name == "api")
    #expect(project.processes[1].command == "uvicorn main:app --reload --port 8000")
    #expect(project.processes[1].workingDirectory == CanonicalPath.resolve(apiDir.path))

    #expect(project.processes[2].name == "worker")
    #expect(project.processes[2].command == "python3 -m \"celery worker\"")
    #expect(project.processes[2].workingDirectory == CanonicalPath.resolve(workerDir.path))

    #expect(project.processes[3].name == "root_task")
    #expect(project.processes[3].command == "echo \"hello # world\"")
    #expect(project.processes[3].workingDirectory == CanonicalPath.resolve(tempBase.path))
}

@Test func mprocsCodecRoundTripsExportAndImport() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-mprocs-rt-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("api", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let original = SavedProject(
        name: "Fullstack",
        processes: [
            SavedProjectProcess(
                name: "web frontend",
                command: "npm run dev -- --port 3000",
                workingDirectory: webDir.path,
                port: 3000
            ),
            SavedProjectProcess(
                name: "api:server",
                command: "go run ./cmd/api",
                workingDirectory: apiDir.path,
                port: 8080
            )
        ]
    )

    let exportURL = tempBase.appendingPathComponent("mprocs.yaml")
    try MprocsConfigCodec.exportProject(original, to: exportURL)

    let reimported = try MprocsConfigCodec.importProject(from: exportURL)
    #expect(reimported.name == tempBase.lastPathComponent)
    #expect(reimported.processes.count == 2)
    #expect(reimported.processes[0].name == "web frontend")
    #expect(reimported.processes[0].command == "npm run dev -- --port 3000")
    #expect(reimported.processes[0].workingDirectory == CanonicalPath.resolve(webDir.path))
    #expect(reimported.processes[1].name == "api:server")
    #expect(reimported.processes[1].command == "go run ./cmd/api")
    #expect(reimported.processes[1].workingDirectory == CanonicalPath.resolve(apiDir.path))
}

@Test func mprocsCodecRejectsMissingProcsSection() {
    #expect(throws: MprocsConfigCodecError.missingProcsSection) {
        _ = try MprocsConfigCodec.decode(yaml: "mouse_scroll_speed: 3\n", baseDirectory: "/tmp")
    }
}

@Test func mprocsCodecIncludesOrOmitsAttributionHeaderAndRoundTrips() throws {
    let project = SavedProject(
        name: "Attribution Check",
        processes: [
            SavedProjectProcess(
                name: "api",
                command: "npm run api",
                workingDirectory: "/tmp/api",
                port: 8080
            )
        ]
    )

    let withAttribution = MprocsConfigCodec.encode(project, includeAttribution: true)
    #expect(withAttribution.hasPrefix("# Generated with Porthole (https://porthole.app) — open in Porthole for 1-click Start All\nprocs:\n"))
    let decodedWith = try MprocsConfigCodec.decode(yaml: withAttribution, baseDirectory: "/tmp", projectName: "Attribution Check")
    #expect(decodedWith.processes.count == 1)
    #expect(decodedWith.processes.first?.command == "npm run api")

    let withoutAttribution = MprocsConfigCodec.encode(project, includeAttribution: false)
    #expect(withoutAttribution.hasPrefix("procs:\n"))
    #expect(!withoutAttribution.contains("Generated with Porthole"))
    let decodedWithout = try MprocsConfigCodec.decode(yaml: withoutAttribution, baseDirectory: "/tmp", projectName: "Attribution Check")
    #expect(decodedWithout.processes.count == 1)
    #expect(decodedWithout.processes.first?.command == "npm run api")
}
