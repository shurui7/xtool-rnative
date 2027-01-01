import SwiftBuild
import Testing
@testable import XToolSupport

struct BuildFailureReporterTests {
    @Test func showsOutputOfFailedTask() {
        var reporter = BuildFailureReporter()
        reporter.started(1, description: "Run custom shell script 'Bundle'")
        reporter.received("bundling\nip", from: 1)
        reporter.received("config: not found\n", from: 1)
        let report = reporter.completed(1, failed: true)
        #expect(report == """
        Run custom shell script 'Bundle' failed:
        bundling
        ipconfig: not found
        """)
    }

    @Test func staysQuietWhenThereIsNothingToAdd() {
        var reporter = BuildFailureReporter()
        reporter.started(1, description: "Succeeds")
        reporter.received("output", from: 1)
        let success = reporter.completed(1, failed: false)
        #expect(success == nil)
        // The compiler's error was already shown as a diagnostic.
        reporter.started(2, description: "Compile")
        reporter.received("main.c:1:1: error: oops", from: 2)
        reporter.reportedError(2, at: .path("main.c", fileLocation: .textual(line: 1, column: 1)))
        let diagnosed = reporter.completed(2, failed: true)
        #expect(diagnosed == nil)
    }

    @Test func onlyShowsTheEndOfLongOutput() throws {
        var reporter = BuildFailureReporter()
        reporter.started(1, description: "Script")
        reporter.received((1...100).map { "line \($0)" }.joined(separator: "\n"), from: 1)
        let report = reporter.completed(1, failed: true)
        let lines = try #require(report).split(separator: "\n")
        #expect(lines.count == BuildFailureReporter.maxLines + 2)
        #expect(lines[1] == "[60 earlier lines omitted; use --verbose to see everything]")
        #expect(lines.last == "line 100")
    }

    @Test func reportsFailureWithoutOutput() {
        var reporter = BuildFailureReporter()
        reporter.started(1, description: "Script")
        let report = reporter.completed(1, failed: true)
        #expect(report == "Script failed")
    }

    @Test func namesTheFileWhenTheErrorHasNoLocation() {
        var reporter = BuildFailureReporter()
        for id in [1, 2] {
            reporter.started(id, description: "Compile \(id).cpp")
            reporter.received("clang: error: oops", from: id)
        }
        reporter.reportedError(1, at: .unknown)
        reporter.reportedError(2, at: .path("2.cpp", fileLocation: .textual(line: 1, column: 1)))
        let unlocated = reporter.completed(1, failed: true)
        #expect(unlocated == "Compile 1.cpp failed:\nclang: error: oops")
        let located = reporter.completed(2, failed: true)
        #expect(located == nil)
    }
}
