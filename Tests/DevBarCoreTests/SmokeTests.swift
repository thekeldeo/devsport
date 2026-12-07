import Testing
@testable import DevBarCore

@Test func buildInfoMatchesExpectedApp() {
    #expect(DevBarBuildInfo.appName == "DevBar")
    #expect(DevBarBuildInfo.bundleIdentifier == "com.thekeldeo.devbar")
}
