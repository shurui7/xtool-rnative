#if !os(macOS)
import Foundation
import Testing
import XCLIUtils
@testable import XToolSupport

struct UnavailableInterfaceBuilderToolTests {
    @Test func reportsVersionForPlanning() async throws {
        let result = try await UnavailableInterfaceBuilderTool().execute(
            commandLine: ["ibtool", "--version", "--output-format", "xml1"]
        )
        guard case .result(.exit(0), let stdout, _) = result else {
            Issue.record("Unexpected result: \(result)")
            return
        }
        let plist = try PropertyListSerialization.propertyList(from: stdout, format: nil) as? [String: [String: String]]
        #expect(plist?["com.apple.ibtool.version"]?["short-bundle-version"] == "1.0")
    }

    @Test func namesTheUnsupportedFile() async throws {
        let result = try await UnavailableInterfaceBuilderTool().execute(
            commandLine: ["ibtool", "--compile", "/out/LaunchScreen.storyboardc", "/App/LaunchScreen.storyboard"]
        )
        guard case .result(.exit(1), let stdout, _) = result else {
            Issue.record("Unexpected result: \(result)")
            return
        }
        let output = String(decoding: stdout, as: UTF8.self)
        #expect(output.contains("/App/LaunchScreen.storyboard: error: "))
        #expect(output.contains("UILaunchScreen"))
    }
}
#endif
