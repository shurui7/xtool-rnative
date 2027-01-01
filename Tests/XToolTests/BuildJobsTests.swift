import Dependencies
import Foundation
import SwiftBuild
import Testing
import XPIF
import XUtils
@testable import XToolSupport

struct BuildJobsTests {
    /// Builds targets that each take a moment, and counts how many of them ran at once.
    @Test func limitsTheNumberOfTasksThatRunAtOnce() async throws {
        let directory = try TemporaryDirectory(name: "BuildJobsTests")
        let root = directory.url
        let script = #"""
        mkdir "$SRCROOT/running/$TARGET_NAME"
        ls "$SRCROOT/running" | wc -l >> "$SRCROOT/counts"
        sleep 0.3
        rmdir "$SRCROOT/running/$TARGET_NAME"
        """#
        try FileManager.default.createDirectory(at: root.appending(path: "running"), withIntermediateDirectories: true)
        let targets = (0..<8).map { index in
            var target = XPIF.AggregateTarget(id: .init("target\(index)"), name: "target\(index)")
            target.common.buildConfigs = [.init(id: .init("target\(index)-debug"), name: "Debug", settings: .init())]
            target.common.buildPhases = [.shellScript(.init(
                id: .init("phase\(index)"), name: "Script", scriptContents: script, shellPath: "/bin/bash",
                inputPaths: [], outputPaths: [], emitEnvironment: false, alwaysOutOfDate: true,
                originalObjectID: "phase\(index)"
            ))]
            return XPIF.BaseTarget.aggregate(target)
        }
        let project = XPIF.Project(
            id: "project", path: root.appending(path: "App.xcodeproj").path, projectDir: root.path, name: "App",
            buildConfigs: [.init(id: "debug", name: "Debug", settings: .init())], targets: targets
        )
        var pif = XPIF.Container(workspace: .init(id: "workspace", name: "App", path: root.path, projects: [project]))
        try pif.workspace.addUmbrellaTarget(toProjectAt: 0)
        let snapshot = ProjectSnapshot(
            project: .xcode(.init(
                base: .init(rootDirectory: root, schema: .default), container: root.appending(path: "App.xcodeproj")
            )),
            basePIF: pif, schemes: .unsupported
        )
        try await withInstalledComponents {
            try await snapshot.withConfiguredBuild(ConfiguredBuild.Parameters()) { build in
                let host = try await d.toolchain.hostTriple
                let scope = BuildScope(targets: .all, configuration: .debug, triple: host)
                let counts = try await build.withScope(scope) { scoped in
                    let operation = try await scoped.createBuildOperation(jobs: 2)
                    for await _ in try await operation.start() {}
                    await operation.waitForCompletion()
                    #expect(operation.state == .succeeded)
                    return try String(contentsOf: root.appending(path: "counts"), encoding: .utf8)
                        .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
                }
                #expect(counts.count == 8)
                #expect(counts.max() == 2)
            }
        }
    }

    /// Runs `body` with the developer's Xcode and toolchain. On Linux, tests can't see them by default.
    private func withInstalledComponents(_ body: () async throws -> Void) async throws {
        #if os(macOS)
        try await body()
        #else
        let installed = SystemDirectories.liveValue.home.appending(path: ".config/xtool/components")
        let home = try TemporaryDirectory(name: "BuildJobsTests-home")
        let components = home.url.appending(path: ".config/xtool/components")
        try FileManager.default.createDirectory(at: components, withIntermediateDirectories: true)
        for name in ["darwin-toolchain", "xcode"] {
            let component = installed.appending(path: name)
            guard FileManager.default.fileExists(atPath: component.path) else {
                try Test.cancel("Run `xtool-rnative setup` first.")
            }
            try FileManager.default.createSymbolicLink(
                at: components.appending(path: name), withDestinationURL: component
            )
        }
        try await withDependencies {
            $0.systemDirectories.home = home.url
        } operation: {
            try await body()
        }
        #endif
    }

    @Test func rejectsZeroJobs() throws {
        #expect(try PackOperation.BuildOptions.parse(["--jobs", "3"]).jobs == 3)
        #expect(try PackOperation.BuildOptions.parse(["-j", "3"]).jobs == 3)
        #expect(throws: (any Error).self) { try PackOperation.BuildOptions.parse(["--jobs", "0"]) }
    }
}
