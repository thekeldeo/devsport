import Testing
@testable import DevBarCore

@Test func buildInfoMatchesExpectedApp() {
    #expect(DevBarBuildInfo.appName == "Porthole")
    #expect(DevBarBuildInfo.bundleIdentifier == "com.thekeldeo.devbar")
}

@Test func logViewModePrefersPortholeWithDevBarFallback() {
    #expect(DevBarBuildInfo.logViewMode(environment: [:]) == nil)
    #expect(DevBarBuildInfo.logViewMode(environment: ["DEVBAR_LOG_VIEW": "swift"]) == "swift")
    #expect(DevBarBuildInfo.logViewMode(environment: ["PORTHOLE_LOG_VIEW": "paged"]) == "paged")
    #expect(
        DevBarBuildInfo.logViewMode(environment: [
            "PORTHOLE_LOG_VIEW": "paged",
            "DEVBAR_LOG_VIEW": "swift",
        ]) == "paged"
    )
    #expect(
        DevBarBuildInfo.logViewMode(environment: [
            "PORTHOLE_LOG_VIEW": "",
            "DEVBAR_LOG_VIEW": "swift",
        ]) == "swift"
    )
}
