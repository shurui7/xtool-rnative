import Foundation
private import XcodeProj

extension XCSchema.Project {
    public func pbxprojRepresentation(name: String, projectDirPath: String = "") throws -> Data {
        let xcprojData = try self.jsonRepresentation()
        let pbxproj = try PBXProj(xcprojData: xcprojData, projectName: name)
        try pbxproj.rootProject()?.projectDirPath = projectDirPath
        // dataRepresentation should never return nil
        return try pbxproj.dataRepresentation() ?? Data()
    }

    public init(pbxprojRepresentation data: Data) throws {
        let pbxproj = try PBXProj(data: data)
        let xcprojData = try pbxproj.normalizedXCProjData()
        try self.init(jsonRepresentation: xcprojData)
    }
}

extension PBXProj {
    /// Converts to the `.xcproj` representation, after dropping build file attributes that
    /// restate a default and that `xcprojData()` would otherwise reject as unknown.
    ///
    /// CocoaPods marks project-visibility headers with an explicit `ATTRIBUTES = (Project, )`.
    /// Xcode treats this the same as having no visibility attribute.
    func normalizedXCProjData() throws -> Data {
        for file in buildFiles {
            guard case .array(let attributes) = file.settings?["ATTRIBUTES"],
                  attributes.contains("Project") else { continue }
            let remaining = attributes.filter { $0 != "Project" }
            file.settings?["ATTRIBUTES"] = remaining.isEmpty ? nil : .array(remaining)
            if file.settings?.isEmpty == true { file.settings = nil }
        }
        return try xcprojData()
    }
}
