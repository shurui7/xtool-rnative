#if os(macOS)
import Dependencies
import Foundation
import Testing
import XCLIUtils
import XUtils
@testable import XToolSupport

struct InterfaceBuilderToolTests {
    /// A tool that, like `ibtool`, leaves behind a daemon holding every inherited descriptor
    /// except for the standard streams.
    @Test(.timeLimit(.minutes(1))) func doesNotLeakDescriptorsToDaemon() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tool = directory.appending(path: "ibtool")
        try Data("""
        #!/bin/sh
        sleep 5 </dev/null >/dev/null 2>&1 &
        echo "$1 ${LLBUILD_CONTROL_FD-unset} $KEPT"
        echo oops >&2
        exit 3
        """.utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        // Stands in for llbuild's control pipe: inheritable, and only closed once every holder exits.
        var descriptors: [Int32] = [-1, -1]
        try #require(pipe(&descriptors) == 0)
        defer { close(descriptors[0]) }

        let environment = [
            "PATH": "/usr/bin:/bin", "LLBUILD_CONTROL_FD": "\(descriptors[1])", "KEPT": "kept",
        ]
        let result = try await withDependencies {
            $0.workingDirectory = directory
            $0.rawCommandEnvironment = ProcessEnvironment(variables: environment)
        } operation: {
            try await InterfaceBuilderTool(name: "ibtool").execute(commandLine: [tool.path, "argument"])
        }
        close(descriptors[1])

        guard case let .result(.exit(code), stdout, stderr) = result else {
            Issue.record("Unexpected result: \(result)")
            return
        }
        #expect(code == 3)
        #expect(String(decoding: stdout, as: UTF8.self) == "argument unset kept\n")
        #expect(String(decoding: stderr, as: UTF8.self) == "oops\n")

        // The pipe is at EOF right away, although the daemon is still running.
        var event = pollfd(fd: descriptors[0], events: Int16(POLLIN), revents: 0)
        #expect(poll(&event, 1, 1000) == 1)
        #expect(event.revents & Int16(POLLHUP) != 0)
    }
}
#endif
