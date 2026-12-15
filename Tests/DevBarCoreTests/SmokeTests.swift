import Testing
@testable import DevBarCore

@Test func buildInfoMatchesExpectedApp() {
    #expect(DevBarBuildInfo.appName == "Devsport")
    #expect(DevBarBuildInfo.bundleIdentifier == "com.thekeldeo.devbar")
}

@Test func logViewModePrefersDevsportWithPortholeAndDevBarFallback() {
    #expect(DevBarBuildInfo.logViewMode(environment: [:]) == nil)
    #expect(DevBarBuildInfo.logViewMode(environment: ["DEVBAR_LOG_VIEW": "swift"]) == "swift")
    #expect(DevBarBuildInfo.logViewMode(environment: ["PORTHOLE_LOG_VIEW": "paged"]) == "paged")
    #expect(DevBarBuildInfo.logViewMode(environment: ["DEVSPORT_LOG_VIEW": "swift"]) == "swift")
    #expect(
        DevBarBuildInfo.logViewMode(environment: [
            "DEVSPORT_LOG_VIEW": "swift",
            "PORTHOLE_LOG_VIEW": "paged",
            "DEVBAR_LOG_VIEW": "legacy",
        ]) == "swift"
    )
    #expect(
        DevBarBuildInfo.logViewMode(environment: [
            "DEVSPORT_LOG_VIEW": "",
            "PORTHOLE_LOG_VIEW": "paged",
            "DEVBAR_LOG_VIEW": "swift",
        ]) == "paged"
    )
    #expect(
        DevBarBuildInfo.logViewMode(environment: [
            "DEVSPORT_LOG_VIEW": "",
            "PORTHOLE_LOG_VIEW": "",
            "DEVBAR_LOG_VIEW": "swift",
        ]) == "swift"
    )
}
