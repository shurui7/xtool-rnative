import Foundation
import XPIF

/// Corrects the letter case of names in build settings. Mac disks usually ignore it, so projects can
/// have mistakes there that nobody notices until they're built on Linux.
enum LinuxPathCase {
    /// Settings with the path of one of the project's files.
    private static let pathSettings = ["INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"]

    static func correctPathSettings(in workspace: inout XPIF.Workspace) {
        for project in workspace.projects.indices where !workspace.projects[project].isPackage {
            let root = URL(filePath: workspace.projects[project].projectDir, directoryHint: .isDirectory)
            for target in workspace.projects[project].targets.indices {
                let configurations = workspace.projects[project].targets[target].common.buildConfigs
                for (index, configuration) in configurations.enumerated() {
                    for (name, value) in configuration.settings.values {
                        guard pathSettings.contains(where: { name == $0 || name.hasPrefix("\($0)[") }),
                              case .string(let path) = value,
                              let corrected = correct(path, root: root) else { continue }
                        workspace.projects[project].targets[target].common
                            .buildConfigs[index].settings[single: name] = corrected
                    }
                }
            }
        }
    }

    /// `path` as it's spelled on disk, or `nil` if it's already right or there's no such file.
    static func correct(_ path: String, root: URL) -> String? {
        let prefix = ["$(SRCROOT)/", "${SRCROOT}/", "$(PROJECT_DIR)/", "${PROJECT_DIR}/"]
            .first(where: path.hasPrefix) ?? ""
        let relative = String(path.dropFirst(prefix.count))
        guard !relative.isEmpty, !relative.hasPrefix("/"), !relative.contains("$"),
              !FileManager.default.fileExists(atPath: root.appending(path: relative).path) else { return nil }
        var directory = root
        var components: [String] = []
        for component in relative.split(separator: "/").map(String.init) {
            let actual: String
            if [".", ".."].contains(component)
                || FileManager.default.fileExists(atPath: directory.appending(path: component).path) {
                actual = component
            } else {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                let matches = names.filter { $0.lowercased() == component.lowercased() }
                guard matches.count == 1, let match = matches.first else { return nil }
                actual = match
            }
            components.append(actual)
            directory.append(path: actual)
        }
        return prefix + components.joined(separator: "/")
    }
}

/// Lets the linker find system frameworks that a project misspells, such as `-framework Appkit`.
enum LinuxFrameworkAliases {
    /// The build setting with our linker flags.
    static let linkerFlagsSetting = "XTL_FRAMEWORK_ALIASES"

    /// Creates aliases in `directory` for misspelled frameworks, and adds the setting above to `workspace`.
    static func add(
        to workspace: inout XPIF.Workspace, files: LinuxProjectFiles, directory: URL, platformsDirectory: URL
    ) throws {
        let linked = linkedFrameworks(in: workspace, files: files)
        for sdk in LinuxSDK.all {
            guard let frameworks = systemFrameworks(sdk: sdk, platformsDirectory: platformsDirectory) else { continue }
            let names = Set((try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? [])
            let actual = Dictionary(names.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
            let aliases = directory.appending(path: "frameworks-\(sdk.name)")
            var found = false
            for name in linked where !names.contains("\(name).framework") {
                guard let framework = actual["\(name.lowercased()).framework"] else { continue }
                found = true
                let alias = aliases.appending(path: "\(name).framework/\(name).tbd")
                let target = frameworks.appending(path: framework)
                    .appending(path: framework.replacing(".framework", with: ".tbd")).path
                guard (try? FileManager.default.destinationOfSymbolicLink(atPath: alias.path)) != target else { continue }
                try FileManager.default.createDirectory(
                    at: alias.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try? FileManager.default.removeItem(at: alias)
                try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: target)
            }
            guard found else { continue }
            for project in workspace.projects.indices where !workspace.projects[project].isPackage {
                for index in workspace.projects[project].buildConfigs.indices {
                    workspace.projects[project].buildConfigs[index]
                        .settings[single: "\(linkerFlagsSetting)[sdk=\(sdk.name)*]"] = #"-F "\#(aliases.path)""#
                }
            }
        }
    }

    /// The names of all frameworks that are linked with flags, rather than build phases.
    private static func linkedFrameworks(in workspace: XPIF.Workspace, files: LinuxProjectFiles) -> Set<String> {
        var names: Set<String> = []
        for project in workspace.projects where !project.isPackage {
            for configuration in project.buildConfigs + project.targets.flatMap(\.common.buildConfigs) {
                var flags = files.xcconfig(of: configuration).map { [$0] } ?? []
                for (name, value) in configuration.settings.values where name.hasPrefix("OTHER_LDFLAGS") {
                    switch value {
                    case .string(let value): flags.append(value)
                    case .array(let values): flags.append(values.joined(separator: " "))
                    }
                }
                for match in flags.flatMap({ $0.matches(of: /framework\s+"?([\w.+-]+)"?/) }) {
                    names.insert(String(match.1))
                }
            }
        }
        return names
    }

    private static func systemFrameworks(sdk: LinuxSDK, platformsDirectory: URL) -> URL? {
        let platforms = (try? FileManager.default.contentsOfDirectory(atPath: platformsDirectory.path)) ?? []
        guard let platform = platforms.first(where: { $0.lowercased() == "\(sdk.name).platform" }) else { return nil }
        let name = platform.replacing(".platform", with: "")
        let url = platformsDirectory
            .appending(path: "\(platform)/Developer/SDKs/\(name).sdk/System/Library/Frameworks")
        return url.dirExists ? url : nil
    }
}
