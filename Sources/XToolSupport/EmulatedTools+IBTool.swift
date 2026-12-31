#if !os(macOS)
import Foundation
import XCLIUtils

/// Explains that storyboards and XIBs can't be compiled, in place of Xcode's `ibtool`.
///
/// Nothing on Linux can compile these. Without this, the build fails because `ibtool` can't be launched,
/// which doesn't tell the user which file is at fault or what to do about it.
struct UnavailableInterfaceBuilderTool: EmulatedTool {
    var name: String { "ibtool" }

    func execute(commandLine: [String]) async throws -> EmulatedToolResult {
        if commandLine.contains("--version") {
            // Swift Build checks the version while planning, before it compiles anything.
            let version = ["bundle-version": "1", "short-bundle-version": "1.0"]
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["com.apple.ibtool.version": version], format: .xml, options: 0
            )
            return .result(status: .exit(0), stdout: data, stderr: Data())
        }
        let documents = commandLine.filter { $0.hasSuffix(".storyboard") || $0.hasSuffix(".xib") }
        let messages = (documents.isEmpty ? ["ibtool"] : documents).map { document in
            """
            \(document): error: Storyboards and XIBs can only be compiled on macOS. If this is a launch screen, \
            remove it from the target, and replace UILaunchStoryboardName in Info.plist with an empty \
            UILaunchScreen dictionary.

            """
        }
        let output = "/* com.apple.ibtool.errors */\n" + messages.joined()
        return .result(status: .exit(1), stdout: Data(output.utf8), stderr: Data())
    }
}
#endif
