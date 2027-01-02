import Foundation
import XPIF

/// Fixes bugs in React Native that make apps crash, without changing the project's files.
///
/// Clang reads corrected copies instead, by way of a virtual file system overlay.
///
/// react-native-macos promises (with `NS_NOESCAPE`) that `-[RCTUIGraphicsImageRenderer imageWithActions:]`
/// doesn't keep its block, but the image it returns does. Clang relies on the promise and never moves the
/// block off the stack, so the app crashes once AppKit draws or frees the image. That affects almost any
/// view with a border. Other versions, including 0.81.13, have the same bug, so look for the code itself.
enum LinuxSourceFixes {
    /// The build setting with our flags for all C-family files.
    static let cFlagsSetting = "XTL_SOURCE_FIX_CFLAGS"

    private static let fileNames: Set = [
        "RCTUIKit.h", "RCTUIKit.m",
        // where the code is in versions after 0.81
        "RCTUIGraphicsImageRenderer.h", "RCTUIGraphicsImageRenderer.m",
    ]

    /// Writes corrected copies of `workspace`'s files to `directory`, and adds the setting above to its projects.
    static func add(to workspace: inout XPIF.Workspace, files: LinuxProjectFiles, directory: URL) throws {
        // The corrected copy of each file, by the file's real path.
        var copies: [String: URL] = [:]
        var paths: Set<String> = []
        for url in files.urls.values where fileNames.contains(url.lastPathComponent) {
            let real = url.resolvingSymlinksInPath()
            guard let contents = try? String(contentsOf: real, encoding: .utf8),
                  let corrected = correct(contents) else { continue }
            let copy = directory.appending(path: "sources\(real.path)")
            try Data(corrected.utf8).writeIfChanged(to: copy)
            copies[real.path] = copy
            paths.formUnion([real.path, url.standardizedFileURL.path])
        }
        guard !copies.isEmpty else { return }
        // Files also include the headers through CocoaPods' links to them.
        if let headers = files.pods?.appending(path: "Headers"),
           let links = FileManager.default.enumerator(at: headers, includingPropertiesForKeys: nil) {
            for case let link as URL in links where fileNames.contains(link.lastPathComponent) {
                paths.insert(link.standardizedFileURL.path)
            }
        }
        let roots = paths.sorted().compactMap { path in
            copies[URL(filePath: path).resolvingSymlinksInPath().path].map {
                ClangOverlay.Entry.file(name: path, contents: $0.path)
            }
        }
        let overlay = directory.appending(path: "sources.yaml")
        try ClangOverlay(caseSensitive: "true", roots: roots).write(to: overlay)
        for project in workspace.projects.indices where !workspace.projects[project].isPackage {
            for index in workspace.projects[project].buildConfigs.indices {
                // On iOS, these files use UIKit's renderer, which keeps the promise.
                workspace.projects[project].buildConfigs[index].settings[single: "\(cFlagsSetting)[sdk=macosx*]"] =
                    #"-ivfsoverlay "\#(overlay.path)""#
            }
        }
    }

    /// `contents` without the wrong promise, or `nil` if it doesn't make one.
    static func correct(_ contents: String) -> String? {
        let corrected = contents.replacing(
            /(imageWithActions:\s*\(\s*)NS_NOESCAPE\s+(RCTUIGraphicsImageDrawingActions\s*\))/
        ) { "\($0.1)\($0.2)" }
        return corrected == contents ? nil : corrected
    }
}
