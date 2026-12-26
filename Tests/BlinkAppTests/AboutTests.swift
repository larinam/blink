import Testing
@testable import Blink

@MainActor
@Suite("About Blink")
struct AboutTests {
    @Test("A download names its commit and never the build number")
    func download() {
        let info: [String: Any] = [
            "CFBundleShortVersionString": "1.1.5", "CFBundleVersion": "1001005",
            "BlinkSourceRevision": "1dcaa2c4f0a1b2c3d4e5f60718293a4b5c6d7e8f",
        ]
        #expect(AppDelegate.buildSource(info) == "1dcaa2c")
    }

    @Test("A build without a recorded commit says so")
    func localBuild() {
        #expect(AppDelegate.buildSource(["CFBundleVersion": "1001005"]) == "local build")
    }
}
