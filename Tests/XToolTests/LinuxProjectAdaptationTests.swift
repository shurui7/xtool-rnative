#if os(Linux)
import Foundation
import Subprocess
import Testing
import XPIF
import XUtils
@testable import XToolSupport

final class LinuxProjectAdaptationTests {
    private let directory: TemporaryDirectory
    private var root: URL { directory.url }

    init() throws { directory = try TemporaryDirectory(name: "Linux Project Tests") }

    @Test func correctsTheCaseOfPathSettings() throws {
        try write("", to: "App-macOS/Info.plist")
        #expect(LinuxPathCase.correct("App-macos/info.plist", root: root) == "App-macOS/Info.plist")
        #expect(LinuxPathCase.correct("$(SRCROOT)/App-macos/Info.plist", root: root) == "$(SRCROOT)/App-macOS/Info.plist")
        #expect(LinuxPathCase.correct("App-macOS/Info.plist", root: root) == nil)
        #expect(LinuxPathCase.correct("$(TARGET_NAME)/Info.plist", root: root) == nil)
        #expect(LinuxPathCase.correct("Missing/Info.plist", root: root) == nil)
        // It's impossible to tell which one a Mac would use.
        try write("", to: "App-MACOS/Info.plist")
        #expect(LinuxPathCase.correct("App-macos/Info.plist", root: root) == nil)

        var workspace = workspace(settings: ["INFOPLIST_FILE": "app/Info.plist"])
        try write("", to: "App/Info.plist")
        LinuxPathCase.correctPathSettings(in: &workspace)
        #expect(workspace.projects[1].targets[0].common.buildConfigs[0].settings[.INFOPLIST_FILE] == "App/Info.plist")
    }

    @Test func aliasesMisspelledSystemFrameworks() throws {
        let sdk = "Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks"
        try write("tbd", to: "\(sdk)/AppKit.framework/AppKit.tbd")
        try write("tbd", to: "\(sdk)/Metal.framework/Metal.tbd")
        try write(#"OTHER_LDFLAGS = -framework "Appkit" -weak_framework "Metal" -framework "OpenSSL""#, to: "Pods/App.xcconfig")
        var workspace = workspace(settings: [:])
        let output = root.appending(path: "out")
        try LinuxFrameworkAliases.add(
            to: &workspace, files: LinuxProjectFiles(workspace: workspace), directory: output,
            platformsDirectory: root.appending(path: "Platforms")
        )
        let aliases = output.appending(path: "frameworks-macosx")
        #expect(try FileManager.default.contentsOfDirectory(atPath: aliases.path) == ["Appkit.framework"])
        #expect(try String(contentsOf: aliases.appending(path: "Appkit.framework/Appkit.tbd"), encoding: .utf8) == "tbd")
        for project in workspace.projects {
            #expect(project.buildConfigs[0].settings[single: "XTL_FRAMEWORK_ALIASES[sdk=macosx*]"] == #"-F "\#(aliases.path)""#)
            #expect(project.buildConfigs[0].settings[single: "XTL_FRAMEWORK_ALIASES[sdk=iphoneos*]"] == nil)
        }
    }

    /// Compiles code that fails without the overlays, for the reasons in `LinuxHeaderOverlays`.
    @Test func overlaysFixHeaders() async throws {
        try PropertyListSerialization.data(fromPropertyList: ["AvailableLibraries": [
            ["LibraryIdentifier": "ios-arm64", "LibraryPath": "OpenSSL.framework", "SupportedPlatform": "ios"],
            ["LibraryIdentifier": "macos-arm64", "LibraryPath": "OpenSSL.framework", "SupportedPlatform": "macos"],
        ]], format: .xml, options: 0).write(to: url("Pods/OpenSSL.xcframework/Info.plist"))
        try write("#define PLATFORM 1\n", to: "Pods/OpenSSL.xcframework/ios-arm64/OpenSSL.framework/Headers/crypto.h")
        try write("#define PLATFORM 2\n", to: "Pods/OpenSSL.xcframework/macos-arm64/OpenSSL.framework/Headers/crypto.h")
        try write("#pragma once\nextern int severity;\n", to: "Pods/Headers/Public/glog/severity.h")
        try write("#pragma once\nnamespace google {\n#include \"glog/severity.h\"\n}\n", to: "Pods/Headers/Public/glog/logging.h")
        try write("#import \"glog/logging.h\"\n#import \"glog/severity.h\"\n", to: "Pods/Headers/Public/glog/glog-umbrella.h")
        try write("""
        module glog {
          umbrella header "glog-umbrella.h"
          module * { export * }
        }
        """, to: "Pods/Headers/Public/glog/glog.modulemap")
        try write("#include <openssl/crypto.h>\nstatic_assert(PLATFORM == 2);\n#include <glog/logging.h>\n", to: "test.cpp")

        var workspace = workspace(settings: [:])
        try LinuxHeaderOverlays.add(
            to: &workspace, files: LinuxProjectFiles(workspace: workspace), directory: root.appending(path: "out")
        )
        let settings = workspace.projects[1].buildConfigs[0].settings
        let flags = try [
            #require(settings[single: "XTL_HEADER_CFLAGS[sdk=macosx*]"]), #require(settings[single: "XTL_HEADER_CXXFLAGS"]),
        ]
        #expect(try await compile(flags: flags[0]).contains("appears within namespace"))
        #expect(try await compile(flags: flags[1]).contains("'openssl/crypto.h' file not found"))
        #expect(try await compile(flags: flags.joined(separator: " ")) == "")
    }

    @Test func keepsModuleMapsForTargetsWithCXXModules() throws {
        try write("module a {}", to: "Pods/Headers/Public/a/a.modulemap")
        func flags(_ settings: [String: String], xcconfig: String = "") throws -> String? {
            try write(xcconfig, to: "Pods/App.xcconfig")
            var workspace = workspace(settings: settings)
            try LinuxHeaderOverlays.add(
                to: &workspace, files: LinuxProjectFiles(workspace: workspace), directory: root.appending(path: "out")
            )
            return workspace.projects[1].targets[0].common.buildConfigs[0].settings[single: "XTL_HEADER_CXXFLAGS"]
        }
        #expect(try flags([:]) == nil)
        #expect(try flags(["CLANG_DISABLE_CXX_MODULES": "NO"]) == "")
        #expect(try flags(["OTHER_CPLUSPLUSFLAGS": "-fcxx-modules"]) == "")
        #expect(try flags([:], xcconfig: "OTHER_CPLUSPLUSFLAGS = $(inherited) -fcxx-modules") == "")
    }

    /// Compiles react-native-macos's code for drawing images, which leaves a block on the stack that outlives it.
    @Test func keepsImageDrawingBlocksAlive() async throws {
        let package = "node_modules/react-native-macos/React/Base"
        try write("#define OTHER 1\n", to: "\(package)/macOS/Other.h")
        try write("""
        #pragma once
        #define NS_NOESCAPE __attribute__((noescape))
        typedef void (^RCTUIGraphicsImageDrawingActions)(int);
        @interface Renderer
        - (id)imageWithActions:(NS_NOESCAPE RCTUIGraphicsImageDrawingActions)actions;
        - (void)run:(NS_NOESCAPE RCTUIGraphicsImageDrawingActions)actions;
        @end

        """, to: "\(package)/RCTUIKit.h")
        try write("""
        #import <React/RCTUIKit.h>
        #import "Other.h"
        #import "../RCTUIKit.h"
        _Static_assert(OTHER, "");
        id keep(void (^)(void));
        @implementation Renderer
        - (id)imageWithActions:(NS_NOESCAPE RCTUIGraphicsImageDrawingActions)actions { return keep(^{ actions(1); }); }
        - (void)run:(NS_NOESCAPE RCTUIGraphicsImageDrawingActions)actions { actions(1); }
        @end

        """, to: "\(package)/macOS/RCTUIKit.m")
        try write("""
        #import <React/RCTUIKit.h>
        void use(int);
        id draw(Renderer *renderer, int size) { return [renderer imageWithActions:^(int context) { use(size); }]; }

        """, to: "RCTBorderDrawing.m")
        try FileManager.default.createSymbolicLink(
            atPath: url("Pods/Headers/Public/React-Core/React/RCTUIKit.h").path,
            withDestinationPath: "../../../../../\(package)/RCTUIKit.h"
        )
        let original = try String(contentsOf: url("\(package)/RCTUIKit.h"), encoding: .utf8)

        var workspace = workspace(settings: [:], files: ["../\(package)/RCTUIKit.h", "../\(package)/macOS/RCTUIKit.m"])
        try LinuxSourceFixes.add(
            to: &workspace, files: LinuxProjectFiles(workspace: workspace), directory: root.appending(path: "out")
        )
        let settings = workspace.projects[1].buildConfigs[0].settings
        let flags = try #require(settings[single: "XTL_SOURCE_FIX_CFLAGS[sdk=macosx*]"])
        #expect(try await compileObjectiveC("RCTBorderDrawing.m", flags: "").contains("_NSConcreteStackBlock") == false)
        #expect(try await compileObjectiveC("RCTBorderDrawing.m", flags: flags).contains("_NSConcreteStackBlock"))
        // Headers next to the file must still be found.
        #expect(try await compileObjectiveC("\(package)/macOS/RCTUIKit.m", flags: flags).contains("_NSConcreteStackBlock"))
        // Other methods might rely on their promise, and the project itself doesn't change.
        let corrected = try #require(LinuxSourceFixes.correct(original))
        #expect(corrected.contains("imageWithActions:(RCTUIGraphicsImageDrawingActions)actions"))
        #expect(corrected.contains("run:(NS_NOESCAPE RCTUIGraphicsImageDrawingActions)actions"))
        #expect(LinuxSourceFixes.correct(corrected) == nil)
        #expect(try String(contentsOf: url("\(package)/RCTUIKit.h"), encoding: .utf8) == original)
    }

    /// Returns the LLVM IR of an Objective-C file, compiled for a Mac. The shell handles the quotes in `flags`.
    private func compileObjectiveC(_ file: String, flags: String) async throws -> String {
        let clang = try await d.toolchain.toolchainRoot.appending("usr/bin/clang").string
        let result = try await Subprocess.run(
            .path("/bin/bash"),
            arguments: ["-c", """
            '\(clang)' --target=arm64-apple-macosx14 -nostdinc -fobjc-arc -Wno-objc-root-class -S -emit-llvm -o - \
            -IPods/Headers/Public/React-Core \(flags) '\(url(file).path)'
            """],
            workingDirectory: FilePath(root.path),
            output: .string(limit: .max), error: .string(limit: .max)
        )
        #expect(result.terminationStatus.isSuccess, "\(result.standardError ?? "")")
        return result.standardOutput ?? ""
    }

    /// Like clang in an Xcode build with CocoaPods, and returns its errors. The shell handles the quotes in `flags`.
    private func compile(flags: String) async throws -> String {
        let clang = try await d.toolchain.toolchainRoot.appending("usr/bin/clang").string
        let result = try await Subprocess.run(
            .path("/bin/bash"),
            arguments: ["-c", """
            '\(clang)' --target=arm64-apple-macosx14 -nostdinc -std=c++20 -fno-cxx-modules -fsyntax-only \
            -IPods/Headers/Public -fmodule-map-file='\(url("Pods/Headers/Public/glog/glog.modulemap").path)' \(flags) test.cpp
            """],
            workingDirectory: FilePath(root.path),
            output: .discarded, error: .string(limit: .max)
        )
        return result.standardError ?? ""
    }

    /// A workspace with CocoaPods' project and an app, both based on `Pods/App.xcconfig`.
    private func workspace(settings: [String: String], files: [String] = []) -> XPIF.Workspace {
        func configuration(_ id: String, settings: [String: String] = [:]) -> XPIF.BuildConfig {
            var values = XPIF.BuildSettings()
            for (name, value) in settings { values[single: name] = value }
            return XPIF.BuildConfig(id: .init(id), name: "Release", settings: values)
        }
        var target = XPIF.AggregateTarget(id: "target", name: "App")
        var targetConfiguration = configuration("target-release", settings: settings)
        targetConfiguration.baseConfigurationFileReference = "xcconfig"
        target.common.buildConfigs = [targetConfiguration]
        let pods = XPIF.Group(id: "pods-group", path: "", subitems: [
            .file(.init(id: "xcconfig", path: "App.xcconfig")), .file(.init(id: "openssl", path: "OpenSSL.xcframework")),
        ] + files.map { .file(.init(id: .init($0), path: $0)) })
        return XPIF.Workspace(id: "workspace", name: "App", path: root.path, projects: [
            XPIF.Project(
                id: "pods", path: url("Pods/Pods.xcodeproj").path, projectDir: url("Pods").path, name: "Pods",
                mainGroup: pods, buildConfigs: [configuration("pods-release")]
            ),
            XPIF.Project(
                id: "app", path: url("App.xcodeproj").path, projectDir: root.path, name: "App",
                buildConfigs: [configuration("app-release")], targets: [.aggregate(target)]
            ),
        ])
    }

    private func url(_ path: String) -> URL {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    private func write(_ contents: String, to path: String) throws {
        try Data(contents.utf8).write(to: url(path))
    }
}
#endif
