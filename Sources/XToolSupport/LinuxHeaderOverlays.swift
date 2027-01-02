import Foundation
import XPIF

/// Makes open-source clang on Linux find headers like Apple's clang does on a Mac.
///
/// This uses clang's virtual file system overlays, so it doesn't change the project's files:
///
/// - Mac disks usually ignore letter case, so pods include e.g. `<openssl/crypto.h>` from
///   `OpenSSL.framework`. When a header can't be found, we look for a framework or pod whose name
///   differs only in case.
/// - CocoaPods passes `-fmodule-map-file` to every file, including C++ files that can't use modules.
///   Open-source clang has no way to turn that off, and treats `#include`s of those headers as module
///   imports. They're errors in some places where `#include`s are fine, such as inside a namespace.
///   So C++ files see empty module maps.
enum LinuxHeaderOverlays {
    /// The build setting with our flags for all C-family files.
    static let cFlagsSetting = "XTL_HEADER_CFLAGS"
    /// The build setting with our additional flags for C++ and Objective-C++ files.
    static let cxxFlagsSetting = "XTL_HEADER_CXXFLAGS"

    /// Writes the overlays for `workspace` to `directory`, and adds the settings above to its projects.
    static func add(to workspace: inout XPIF.Workspace, files: LinuxProjectFiles, directory: URL) throws {
        var settings: [String: String] = [:]
        for sdk in LinuxSDK.all {
            let headers = headerDirectories(files: files, sdk: sdk)
            guard !headers.isEmpty else { continue }
            let root = directory.appending(path: "headers-\(sdk.name)")
            let overlay = directory.appending(path: "headers-\(sdk.name).yaml")
            try ClangOverlay(caseSensitive: "false", roots: [
                .directory(name: root.path, contents: headers.map { .remap(name: $0.name, to: $0.url.path) }),
            ]).write(to: overlay)
            // `-idirafter` is searched last, so this only affects headers that wouldn't be found at all.
            settings["\(cFlagsSetting)[sdk=\(sdk.name)*]"] =
                #"-ivfsoverlay "\#(overlay.path)" -idirafter "\#(root.path)""#
        }

        let moduleMaps = files.pods.map(moduleMaps) ?? []
        if !moduleMaps.isEmpty {
            let empty = directory.appending(path: "empty.modulemap")
            try Data().writeIfChanged(to: empty)
            let overlay = directory.appending(path: "modulemaps.yaml")
            try ClangOverlay(caseSensitive: "true", roots: moduleMaps.map { .file(name: $0.path, contents: empty.path) })
                .write(to: overlay)
            settings[cxxFlagsSetting] = #"-ivfsoverlay "\#(overlay.path)""#
        }

        for project in workspace.projects.indices where !workspace.projects[project].isPackage {
            for index in workspace.projects[project].buildConfigs.indices {
                for (name, value) in settings {
                    workspace.projects[project].buildConfigs[index].settings[single: name] = value
                }
            }
            for target in workspace.projects[project].targets.indices {
                let configurations = workspace.projects[project].targets[target].common.buildConfigs
                for index in configurations.indices where usesCXXModules(configurations[index], files: files) {
                    workspace.projects[project].targets[target].common
                        .buildConfigs[index].settings[single: cxxFlagsSetting] = ""
                }
            }
        }
    }

    /// Whether a target asks for modules in C++ files, so that it needs the real module maps.
    private static func usesCXXModules(_ configuration: XPIF.BuildConfig, files: LinuxProjectFiles) -> Bool {
        let settings = configuration.settings.values
        if settings["CLANG_DISABLE_CXX_MODULES"] == .string("NO") { return true }
        let flags = settings.filter { $0.key.hasPrefix("OTHER_C") }.values.map { "\($0)" } + [
            files.xcconfig(of: configuration) ?? "",
        ]
        return flags.contains {
            $0.contains("-fcxx-modules") || $0.contains(/CLANG_DISABLE_CXX_MODULES\s*=\s*NO/)
        }
    }

    /// The name that each framework's or pod's headers are included with, and where they are.
    private static func headerDirectories(
        files: LinuxProjectFiles, sdk: LinuxSDK
    ) -> [(name: String, url: URL)] {
        var result: [String: (name: String, url: URL)] = [:]
        func add(_ name: String, _ url: URL) {
            guard url.dirExists, result[name.lowercased()] == nil else { return }
            result[name.lowercased()] = (name, url)
        }
        for url in files.urls.values.sorted(by: { $0.path < $1.path }) {
            let framework: URL?
            switch url.pathExtension {
            case "framework": framework = url
            case "xcframework": framework = self.framework(in: url, for: sdk)
            default: framework = nil
            }
            guard let framework else { continue }
            add(framework.deletingPathExtension().lastPathComponent, framework.appending(path: "Headers"))
        }
        if let pods = files.pods {
            for folder in contents(of: pods.appending(path: "Headers/Public")) { add(folder.lastPathComponent, folder) }
        }
        return result.values.sorted { $0.name < $1.name }
    }

    private static func framework(in xcframework: URL, for sdk: LinuxSDK) -> URL? {
        struct Info: Decodable {
            struct Library: Decodable {
                var LibraryIdentifier: String
                var LibraryPath: String
                var SupportedPlatform: String
                var SupportedPlatformVariant: String?
            }
            var AvailableLibraries: [Library]
        }
        guard let data = try? Data(contentsOf: xcframework.appending(path: "Info.plist")),
              let info = try? PropertyListDecoder().decode(Info.self, from: data),
              let library = info.AvailableLibraries.first(where: {
                  $0.SupportedPlatform == sdk.platform && $0.SupportedPlatformVariant == sdk.variant
              }),
              library.LibraryPath.hasSuffix(".framework") else { return nil }
        return xcframework.appending(path: "\(library.LibraryIdentifier)/\(library.LibraryPath)")
    }

    private static func moduleMaps(pods: URL) -> [URL] {
        ["Headers/Public", "Headers/Private", "Target Support Files"]
            .flatMap { contents(of: pods.appending(path: $0)) }
            .flatMap { contents(of: $0) }
            .filter { $0.pathExtension == "modulemap" }
    }

    private static func contents(of directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
            .map { directory.appending(path: $0) }
    }
}

/// A clang virtual file system overlay. See `RedirectingFileSystem` in LLVM's `VirtualFileSystem.h`.
struct ClangOverlay: Encodable {
    struct Entry: Encodable {
        var type: String
        var name: String
        var contents: [Entry]?
        var externalContents: String?

        static func file(name: String, contents: String) -> Entry {
            Entry(type: "file", name: name, externalContents: contents)
        }
        static func directory(name: String, contents: [Entry]) -> Entry {
            Entry(type: "directory", name: name, contents: contents)
        }
        static func remap(name: String, to directory: String) -> Entry {
            Entry(type: "directory-remap", name: name, externalContents: directory)
        }

        enum CodingKeys: String, CodingKey {
            case type, name, contents
            case externalContents = "external-contents"
        }
    }

    var version = 0
    // clang wants a string here
    var caseSensitive: String
    var roots: [Entry]

    enum CodingKeys: String, CodingKey {
        case version, roots
        case caseSensitive = "case-sensitive"
    }

    func write(to url: URL) throws {
        // The format is YAML, which includes JSON.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).writeIfChanged(to: url)
    }
}
