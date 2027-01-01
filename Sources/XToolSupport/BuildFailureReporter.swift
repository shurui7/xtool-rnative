import SwiftBuild

/// Collects the output of build tasks, to explain failures that have no diagnostics.
///
/// Compilers report errors in code as diagnostics, which are always shown. Other tasks, such as "Run Script"
/// phases, often only write to their output, so without this the build would fail for no visible reason.
struct BuildFailureReporter {
    /// How much of a failed task's output to show. The error is usually at the end.
    static let maxLines = 40

    private var descriptions: [Int: String] = [:]
    private var outputs: [Int: String] = [:]
    private var diagnosed: Set<Int> = []

    /// Handles `event`, returning a report if it's the failure of a task that hasn't shown an error yet.
    mutating func handle(_ event: SwiftBuildMessage) -> String? {
        switch event {
        case .taskStarted(let task):
            started(task.taskID, description: task.executionDescription)
        case .taskOutput(let output):
            received(output.data, from: output.taskID)
        case .diagnostic(let diagnostic) where diagnostic.kind == .error:
            switch diagnostic.locationContext {
            case .task(let id, _), .globalTask(let id): reportedError(id, at: diagnostic.location)
            case .target, .global: break
            }
        case .taskComplete(let task):
            return completed(task.taskID, failed: task.result == .failed)
        default:
            break
        }
        return nil
    }

    mutating func started(_ id: Int, description: String) {
        descriptions[id] = description
    }

    mutating func received(_ output: String, from id: Int) {
        outputs[id, default: ""] += output
    }

    mutating func reportedError(_ id: Int, at location: SwiftBuildMessage.DiagnosticInfo.Location) {
        // An error without a location, such as clang rejecting a flag, doesn't say which file failed.
        if case .unknown = location { return }
        diagnosed.insert(id)
    }

    mutating func completed(_ id: Int, failed: Bool) -> String? {
        let description = descriptions.removeValue(forKey: id) ?? "Build task"
        let output = outputs.removeValue(forKey: id) ?? ""
        let wasDiagnosed = diagnosed.remove(id) != nil
        guard failed, !wasDiagnosed else { return nil }
        let lines = output.split(whereSeparator: \.isNewline)
        guard !lines.isEmpty else { return "\(description) failed" }
        let omitted = lines.count - Self.maxLines
        let shown = (omitted > 0 ? ["[\(omitted) earlier lines omitted; use --verbose to see everything]"] : [])
            + lines.suffix(Self.maxLines)
        return "\(description) failed:\n" + shown.joined(separator: "\n")
    }
}
