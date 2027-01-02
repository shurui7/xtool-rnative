# Fork notes

Branch `rnative`, based on upstream `pre/2.x` at 936e3b3 (after tag 2.0.0-beta.7).

## Changes from upstream

- **CocoaPods projects load.** Upstream rejects the `ATTRIBUTES = (Project, )` headers that CocoaPods writes.
- **Ad-hoc signed Mac apps launch.** Ad-hoc signing no longer turns on the hardened runtime, which made the app crash when loading its own frameworks.
- **Builds no longer hang on ibtool.** `ibtool` and `actool` run outside llbuild on macOS. Otherwise the `ibtoold` daemon keeps llbuild's control pipe open and the build never ends. Test: `InterfaceBuilderToolTests`.
- **React Native builds on Linux.** "Run Script" phases use bash, CocoaPods' scripts use our `codesign`, and React Native uses the Linux Hermes compiler, your `node`, and this computer's address for Metro. See `LinuxScriptPhases` and [the guide](Documentation/React-Native-Linux.md). Test: `LinuxScriptPhasesTests`.
- **Pods' headers work on Linux.** Headers and system frameworks are found even if their letter case is wrong, as on a Mac disk, and C++ files ignore CocoaPods' module maps, which open-source clang mishandles. See `LinuxHeaderOverlays` and `LinuxPathCase`. Test: `LinuxProjectAdaptationTests`.
- **Mac apps don't crash when they draw borders.** react-native-macos marks a block as `NS_NOESCAPE` but keeps it, so it's freed too early. Builds read corrected copies of those files, and `node_modules` doesn't change. Only builds on Linux have this. Apps built with Xcode need the same fix in react-native-macos. See `LinuxSourceFixes`. Test: `LinuxProjectAdaptationTests`.
- **`pod install` can configure glog on Linux.** `Linux/cocoapods-shims` has an `xcrun` that finds the SDKs and a compiler for them.
- **Frameworks in Mac apps are signed.** `codesign` signs the current version of a framework with a `Versions` folder. Upstream reports success without signing it. Test: `CodesignToolTests`.
- **`dev build --jobs` limits memory use.** Test: `BuildJobsTests`.
- **Storyboards explain themselves on Linux.** They can't be compiled there, so the build says which file to replace, and how. Test: `UnavailableInterfaceBuilderToolTests`.
- **Failed scripts show their output.** Upstream only prints "Build failed" unless you pass `--verbose`. Errors that don't say where they are, such as a flag that clang rejects, also name the file that failed. Test: `BuildFailureReporterTests`.
- **The command is `xtool-rnative`.** It can sit next to a normal xtool install. `xtool.yml`, the `xtool/` output folder, caches and saved login keep xtool's names, so the two share them.

## Build and test

    swift build --product xtool-rnative
    swift test

The binary is `.build/debug/xtool-rnative`. Do not run the tests inside `sandbox-exec`: SwiftPM needs its own sandbox, and five package tests fail without it.

## Update from upstream

    git fetch upstream
    git merge upstream/pre/2.x
    swift build --product xtool-rnative && swift test

On Linux, if Swift isn't installed in `/usr`, some tests fail with "unable to execute command: posix_spawn failed" because they can't find the linker. Link it into the toolchain: `ln -s /usr/bin/ld <toolchain>/usr/bin/ld`.

Then build a React Native app for Mac, iPhone and iPad from a copy of its project, because xtool writes `xtool.yml` and `xtool/` into the project folder. Drop a change above once upstream has its own fix.
