import Foundation
import XPIF

/// Adapts an Xcode project's "Run Script" build phases, which are written for macOS, to Linux.
///
/// - `/bin/sh` is bash on macOS, and scripts rely on that. On Linux it's often a smaller shell.
/// - CocoaPods' scripts run `/usr/bin/codesign`, which we emulate.
/// - React Native's scripts run a macOS build of the Hermes compiler, although the same package
///   includes a Linux build. They also use `ipconfig` to tell the app where to find Metro.
enum LinuxScriptPhases {
    static func adapt(_ workspace: inout XPIF.Workspace) {
        for project in workspace.projects.indices {
            for target in workspace.projects[project].targets.indices {
                workspace.projects[project].targets[target].common.buildPhases =
                    workspace.projects[project].targets[target].common.buildPhases.map(adapt)
            }
        }
    }

    private static func adapt(_ phase: XPIF.BuildPhase) -> XPIF.BuildPhase {
        guard case .shellScript(var script) = phase,
              ["/bin/sh", "/bin/bash"].contains(script.shellPath) else { return phase }
        script.shellPath = "/bin/bash"
        script.scriptContents = prelude + sourcingCocoaPodsScript(script.scriptContents)
        return .shellScript(script)
    }

    /// CocoaPods' phases only run a generated script, whose `#!/bin/sh` would bring back the wrong
    /// shell. Run it in the phase's own shell instead, which also lets it use the prelude's functions.
    private static func sourcingCocoaPodsScript(_ contents: String) -> String {
        let command = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        guard command.wholeMatch(of: /"\$\{PODS_ROOT\}\/Target Support Files\/[^"\n]+\.sh"/) != nil else {
            return contents
        }
        return "source \(command)\n"
    }

    static let prelude = #"""
    # Added by xtool to run macOS build scripts on Linux.
    /bin/sh() { /bin/bash "$@"; }
    /usr/bin/codesign() { "${XTL_LOOPBACK_PATH}" _emulate codesign "$@"; }
    ipconfig() {
      [[ "${1:-}" == getifaddr && "${2:-}" == en0 ]] || return 1
      ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p'
    }
    export -f ipconfig
    if [[ "${HERMES_CLI_PATH:-}" == */osx-bin/hermesc && "$(uname -m)" == x86_64 \
      && -x "${HERMES_CLI_PATH%/osx-bin/hermesc}/linux64-bin/hermesc" ]]; then
      export HERMES_CLI_PATH="${HERMES_CLI_PATH%/osx-bin/hermesc}/linux64-bin/hermesc"
    fi

    """#
}
