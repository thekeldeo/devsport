import Foundation
import Testing
@testable import DevBarCore

@Test func savedProjectJSONCodecRoundTripsAllFields() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-json-codec-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    let workerDir = tempBase.appendingPathComponent("worker", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: workerDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let original = SavedProject(
        name: "My SaaS",
        processes: [
            SavedProjectProcess(
                name: "web",
                command: "npm run dev",
                workingDirectory: webDir.path,
                port: 3000,
                startByDefault: true
            ),
            SavedProjectProcess(
                name: "worker",
                command: "npm run worker",
                workingDirectory: workerDir.path,
                port: nil,
                startByDefault: false
            )
        ]
    )

    let jsonURL = tempBase.appendingPathComponent("project.json")
    try SavedProjectJSONCodec.exportProject(original, to: jsonURL)

    let decoded = try SavedProjectJSONCodec.importProject(from: jsonURL)
    #expect(decoded.name == "My SaaS")
    #expect(decoded.processes.count == 2)
    #expect(decoded.processes[0].name == "web")
    #expect(decoded.processes[0].command == "npm run dev")
    #expect(decoded.processes[0].workingDirectory == CanonicalPath.resolve(webDir.path))
    #expect(decoded.processes[0].port == 3000)
    #expect(decoded.processes[0].startByDefault == true)

    #expect(decoded.processes[1].name == "worker")
    #expect(decoded.processes[1].command == "npm run worker")
    #expect(decoded.processes[1].workingDirectory == CanonicalPath.resolve(workerDir.path))
    #expect(decoded.processes[1].port == nil)
    #expect(decoded.processes[1].startByDefault == false)
}

@Test func savedProjectJSONCodecResolvesRelativeWorkingDirectories() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-json-rel-\(UUID().uuidString)", isDirectory: true)
    let apiDir = tempBase.appendingPathComponent("services/api", isDirectory: true)
    try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let json = """
    {
      "version": 1,
      "name": "Relative Paths",
      "processes": [
        {
          "name": "api",
          "command": "uvicorn main:app",
          "workingDirectory": "./services/api",
          "port": 8000
        }
      ]
    }
    """
    let fileURL = tempBase.appendingPathComponent("porthole.json")
    try json.write(to: fileURL, atomically: true, encoding: .utf8)

    let imported = try SavedProjectJSONCodec.importProject(from: fileURL)
    #expect(imported.name == "Relative Paths")
    #expect(imported.processes.count == 1)
    #expect(imported.processes[0].workingDirectory == CanonicalPath.resolve(apiDir.path))
    #expect(imported.processes[0].startByDefault == true)
}

@MainActor
@Test func runtimeStoreImportSavedProjectAutoDetectsJSONAndLegacyMprocsYAML() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-import-auto-\(UUID().uuidString)", isDirectory: true)
    let webDir = tempBase.appendingPathComponent("web", isDirectory: true)
    try FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let prefsStore = PreferencesStore(jsonFileURL: tempBase.appendingPathComponent("prefs.json"))
    let store = RuntimeStore(preferencesStore: prefsStore)

    let jsonProject = SavedProject(
        name: "JSON Project",
        processes: [
            SavedProjectProcess(name: "web", command: "npm run dev", workingDirectory: webDir.path, port: 5173, startByDefault: false)
        ]
    )
    let jsonURL = tempBase.appendingPathComponent("stack.json")
    try SavedProjectJSONCodec.exportProject(jsonProject, to: jsonURL)

    let yamlContent = """
    procs:
      api:
        shell: "python3 app.py"
        cwd: ./web
    """
    let yamlURL = tempBase.appendingPathComponent("mprocs.yaml")
    try yamlContent.write(to: yamlURL, atomically: true, encoding: .utf8)

    let importedJSON = try store.importSavedProject(from: jsonURL)
    #expect(importedJSON.name == "JSON Project")
    #expect(importedJSON.processes.first?.startByDefault == false)
    #expect(importedJSON.processes.first?.port == 5173)

    let importedYAML = try store.importSavedProject(from: yamlURL)
    #expect(importedYAML.processes.first?.name == "api")
    #expect(importedYAML.processes.first?.command == "python3 app.py")
    #expect(importedYAML.processes.first?.workingDirectory == CanonicalPath.resolve(webDir.path))
    #expect(store.savedProjects.count == 2)
}
