import Foundation
import XPIF

/// Adapts an Xcode project's "Run Script" build phases, which are written for macOS, to Linux.
///
/// - `/bin/sh` is bash on macOS, and scripts rely on that. On Linux it's often a smaller shell.
/// - CocoaPods' scripts run `/usr/bin/codesign`, which we emulate.
/// - React Native's scripts run a macOS build of the Hermes compiler, although the same package
///   includes a Linux build. They also use `ipconfig` to tell the app where to find Metro.
/// - Scripts run with a minimal `PATH` (see `BuildEnvironment`), but on Linux there's no standard
///   place for Node, so they also get the one from the `PATH` that the build was started with.
enum LinuxScriptPhases {
    /// The build setting with the directory of the user's `node`, which the prelude adds to `PATH`.
    static let nodeDirectorySetting = "XTL_NODE_DIR"

    /// The directory of the `node` in `path`, the `PATH` of whoever started the build.
    static func nodeDirectory(path: String) -> String? {
        path.split(separator: ":").map(String.init).first {
            // A relative entry would mean something else in a script's working directory.
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: "\($0)/node")
        }
    }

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
    if [[ -n "${XTL_NODE_DIR:-}" && ":$PATH:" != *":$XTL_NODE_DIR:"* ]]; then
      # Before the system's directories, as in the user's PATH, but after the build's own tools.
      PATH=":$PATH:"
      PATH="${PATH/:\/usr\/bin:/:$XTL_NODE_DIR:/usr/bin:}"
      PATH="${PATH#:}"
      export PATH="${PATH%:}"
    fi
    xtl_use_linux_hermesc() {
      [[ "$(uname -m)" == x86_64 ]] || return 0
      if [[ "${HERMES_CLI_PATH:-}" == */osx-bin/hermesc ]]; then
        local linux="${HERMES_CLI_PATH%/osx-bin/hermesc}/linux64-bin/hermesc"
        [[ ! -x "$linux" ]] || export HERMES_CLI_PATH="$linux"
        return 0
      fi
      # Older versions, such as 0.81, leave this empty and run the macOS compiler in the hermes-engine pod.
      # react-native-macos doesn't include any compilers, but react-native does. Find it like Node does:
      # in a monorepo, it can be in the node_modules of any parent folder.
      [[ -z "${HERMES_CLI_PATH:-}" && -n "${REACT_NATIVE_PATH:-}" && -d "${PODS_ROOT:-}/hermes-engine" ]] || return 0
      local package version engine directory
      directory=$(cd "$REACT_NATIVE_PATH" 2>/dev/null && pwd -P) || return 0
      local packages=("$directory")
      while [[ -n "$directory" ]]; do
        directory="${directory%/*}"
        packages+=("$directory/node_modules/react-native")
      done
      for package in "${packages[@]}"; do
        [[ -x "$package/sdks/hermesc/linux64-bin/hermesc" ]] || continue
        # The app can only run bytecode from its own version of the engine.
        version=$(sed -n 's/^  "version": "\(.*\)",*$/\1/p' "$package/package.json" 2>/dev/null)
        engine=$(sed -n 's/^  - hermes-engine (\([0-9][^)]*\)).*/\1/p' "$PODS_ROOT/Manifest.lock" 2>/dev/null)
        if [[ -n "$version" && "$version" == "$engine" ]]; then
          export HERMES_CLI_PATH="$package/sdks/hermesc/linux64-bin/hermesc"
          return 0
        fi
        echo "warning: Not using $package/sdks/hermesc: it's for Hermes ${version:-(unknown)}, but the" \
          "app uses ${engine:-(unknown)}. Set HERMES_CLI_PATH to a matching Linux hermesc." >&2
      done
    }
    xtl_use_linux_hermesc

    """#
}
