import Foundation
import Testing
@testable import DevBarCore

@Test func packageJSONImporterSelectsCommonRunScriptsAndExcludesUtilityScriptsByDefault() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-pkgjson-scripts-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    let pkg = """
    {
      "name": "acme-web",
      "scripts": {
        "dev": "vite",
        "start": "node server.js",
        "serve": "vite preview",
        "watch": "tsc --watch",
        "preview": "next start",
        "develop": "gatsby develop",
        "dev:worker": "tsx watch worker.ts",
        "api:start": "node api.js",
        "build": "vite build",
        "test": "vitest",
        "lint": "eslint ."
      }
    }
    """
    let pkgURL = tempBase.appendingPathComponent("package.json")
    try pkg.write(to: pkgURL, atomically: true, encoding: .utf8)

    var preview = try PackageJSONImporter.inspect(fileURL: pkgURL)
    #expect(preview.projectName == "acme-web")
    #expect(preview.packageManager == .npm)
    #expect(preview.workingDirectory == CanonicalPath.resolve(tempBase.path))

    let byName = Dictionary(uniqueKeysWithValues: preview.scripts.map { ($0.name, $0) })
    #expect(byName["dev"]?.isSelected == true)
    #expect(byName["dev"]?.command == "npm run dev")
    #expect(byName["start"]?.isSelected == true)
    #expect(byName["serve"]?.isSelected == true)
    #expect(byName["watch"]?.isSelected == true)
    #expect(byName["preview"]?.isSelected == true)
    #expect(byName["develop"]?.isSelected == true)
    #expect(byName["dev:worker"]?.isSelected == true)
    #expect(byName["api:start"]?.isSelected == true)

    #expect(byName["build"]?.isSelected == false)
    #expect(byName["test"]?.isSelected == false)
    #expect(byName["lint"]?.isSelected == false)

    // Disabling "start" omits it from built processes
    if let idx = preview.scripts.firstIndex(where: { $0.name == "start" }) {
        preview.scripts[idx].isSelected = false
    }
    let processes = preview.buildProcesses()
    #expect(!processes.contains { $0.name == "start" })
    #expect(processes.contains { $0.name == "dev" && $0.command == "npm run dev" })
    #expect(processes.allSatisfy { $0.workingDirectory == CanonicalPath.resolve(tempBase.path) })
}

@Test func packageJSONImporterDetectsPackageManagerFromFieldAndLockfiles() throws {
    let tempBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("devbar-pkgjson-pm-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempBase) }

    // 1. pnpm-lock.yaml
    let pnpmDir = tempBase.appendingPathComponent("pnpm-app", isDirectory: true)
    try FileManager.default.createDirectory(at: pnpmDir, withIntermediateDirectories: true)
    try "lockfileVersion: '9.0'\n".write(to: pnpmDir.appendingPathComponent("pnpm-lock.yaml"), atomically: true, encoding: .utf8)
    let pnpmPkg = pnpmDir.appendingPathComponent("package.json")
    try "{\"scripts\":{\"dev\":\"vite\"}}".write(to: pnpmPkg, atomically: true, encoding: .utf8)
    let pnpmPreview = try PackageJSONImporter.inspect(fileURL: pnpmPkg)
    #expect(pnpmPreview.projectName == "pnpm-app")
    #expect(pnpmPreview.packageManager == .pnpm)
    #expect(pnpmPreview.scripts.first?.command == "pnpm run dev")

    // 2. yarn.lock
    let yarnDir = tempBase.appendingPathComponent("yarn-app", isDirectory: true)
    try FileManager.default.createDirectory(at: yarnDir, withIntermediateDirectories: true)
    try "".write(to: yarnDir.appendingPathComponent("yarn.lock"), atomically: true, encoding: .utf8)
    let yarnPkg = yarnDir.appendingPathComponent("package.json")
    try "{\"name\":\"y\",\"scripts\":{\"start\":\"node index.js\"}}".write(to: yarnPkg, atomically: true, encoding: .utf8)
    let yarnPreview = try PackageJSONImporter.inspect(fileURL: yarnPkg)
    #expect(yarnPreview.packageManager == .yarn)
    #expect(yarnPreview.scripts.first?.command == "yarn start")

    // 3. bun.lockb and packageManager override
    let bunDir = tempBase.appendingPathComponent("bun-app", isDirectory: true)
    try FileManager.default.createDirectory(at: bunDir, withIntermediateDirectories: true)
    try "".write(to: bunDir.appendingPathComponent("bun.lockb"), atomically: true, encoding: .utf8)
    let bunPkg = bunDir.appendingPathComponent("package.json")
    try "{\"scripts\":{\"dev\":\"bun --hot index.ts\"}}".write(to: bunPkg, atomically: true, encoding: .utf8)
    let bunPreview = try PackageJSONImporter.inspect(fileURL: bunPkg)
    #expect(bunPreview.packageManager == .bun)
    #expect(bunPreview.scripts.first?.command == "bun run dev")

    // 4. packageManager field overrides lockfile
    let overrideDir = tempBase.appendingPathComponent("override-app", isDirectory: true)
    try FileManager.default.createDirectory(at: overrideDir, withIntermediateDirectories: true)
    try "".write(to: overrideDir.appendingPathComponent("yarn.lock"), atomically: true, encoding: .utf8)
    let overridePkg = overrideDir.appendingPathComponent("package.json")
    try "{\"packageManager\":\"pnpm@9.1.0\",\"scripts\":{\"dev\":\"vite\"}}".write(to: overridePkg, atomically: true, encoding: .utf8)
    let overridePreview = try PackageJSONImporter.inspect(fileURL: overridePkg)
    #expect(overridePreview.packageManager == .pnpm)
    #expect(overridePreview.scripts.first?.command == "pnpm run dev")
}
