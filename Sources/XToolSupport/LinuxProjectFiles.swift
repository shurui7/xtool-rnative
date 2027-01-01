import Foundation
import XPIF

/// The files that an Xcode workspace refers to, with their locations on disk.
struct LinuxProjectFiles {
    /// Every file in the workspace's projects whose location doesn't depend on build settings.
    private(set) var urls: [XPIF.GUID: URL] = [:]
    /// The folder of the project that CocoaPods generates, if there is one.
    private(set) var pods: URL?

    init(workspace: XPIF.Workspace) {
        for project in workspace.projects where !project.isPackage {
            let root = URL(filePath: project.projectDir, directoryHint: .isDirectory)
            if URL(filePath: project.path).lastPathComponent == "Pods.xcodeproj" { pods = root }
            add(.group(project.mainGroup), parent: root, root: root)
        }
    }

    private mutating func add(_ reference: XPIF.Reference, parent: URL?, root: URL) {
        switch reference {
        case .file(let file):
            urls[file.id] = Self.resolve(file.common, parent: parent, root: root)
        case .group(let group):
            let location = Self.resolve(group.common, parent: parent, root: root)
            for item in group.subitems { add(item, parent: location, root: root) }
        }
    }

    private static func resolve(_ reference: XPIF.ReferenceCommon, parent: URL?, root: URL) -> URL? {
        guard !reference.path.contains("$(") else { return nil }
        let base: URL?
        switch reference.pathBase {
        case .absolute: return URL(filePath: reference.path)
        case .groupDir: base = parent
        case .projectDir: base = root
        case .buildSetting: base = nil
        }
        return reference.path.isEmpty ? base : base?.appending(path: reference.path)
    }

    /// The contents of the xcconfig file that `configuration` is based on.
    func xcconfig(of configuration: XPIF.BuildConfig) -> String? {
        configuration.baseConfigurationFileReference.flatMap { urls[$0] }
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

/// An SDK that projects can be built for.
struct LinuxSDK {
    /// The SDK's name without its version, as used in `[sdk=<name>*]` conditions.
    var name: String
    /// The SDK's platform in the `Info.plist` of XCFrameworks.
    var platform: String
    var variant: String?

    static let all = [
        LinuxSDK(name: "iphoneos", platform: "ios"),
        LinuxSDK(name: "iphonesimulator", platform: "ios", variant: "simulator"),
        LinuxSDK(name: "macosx", platform: "macos"),
        LinuxSDK(name: "watchos", platform: "watchos"),
        LinuxSDK(name: "watchsimulator", platform: "watchos", variant: "simulator"),
        LinuxSDK(name: "appletvos", platform: "tvos"),
        LinuxSDK(name: "appletvsimulator", platform: "tvos", variant: "simulator"),
        LinuxSDK(name: "xros", platform: "xros"),
        LinuxSDK(name: "xrsimulator", platform: "xros", variant: "simulator"),
    ]
}

extension Data {
    /// Writes the data, unless `url` already has it. This keeps timestamps stable for incremental builds.
    func writeIfChanged(to url: URL) throws {
        guard (try? Data(contentsOf: url)) != self else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(to: url, options: .atomic)
    }
}
