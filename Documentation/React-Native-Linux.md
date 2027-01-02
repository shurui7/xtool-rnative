# Building React Native apps on Linux

This was tested with React Native 0.89.1 and 0.81.6 (iOS), react-native-macos 0.81.9 and 0.81.13, CocoaPods 1.17.0 and Xcode 27.1 on Ubuntu 26.04 (x86_64). The apps were built, but not run on a device or a Mac.

## Set up

You need Swift 6.4, Node, Ruby with CocoaPods (`gem install cocoapods`), and an `Xcode.xip` downloaded from <https://developer.apple.com/download/all/?q=Xcode>. On Ubuntu, building xtool-rnative also needs:

```bash
sudo apt install build-essential binutils-gold pkg-config libssl-dev libcurl4-openssl-dev libxml2-dev liblzma-dev zlib1g-dev libsqlite3-dev libncurses-dev libedit2 libz3-dev libpython3-dev unzip libimobiledevice-dev libusbmuxd-dev libplist-dev libtatsu-dev
```

Build xtool-rnative, add `.build/debug` to your `PATH`, and install Xcode:

```bash
swift build --product xtool-rnative
xtool-rnative xcode install path/to/Xcode.xip
```

## Prepare your app

1. **Replace the launch storyboard.** Storyboards can only be compiled on macOS. Remove `LaunchScreen.storyboard` from the app target. In `Info.plist`, replace `UILaunchStoryboardName` with an empty `UILaunchScreen` dictionary.
2. **Add an app icon.** A new React Native app has empty icon slots, which fail to compile on Linux.
3. **Install the pods.** React Native's scripts expect a few macOS commands. `Linux/cocoapods-shims` in this repository has stand-ins. They need `swiftc` and `xtool-rnative` in your `PATH`:

   ```bash
   cd ios
   PATH="$PATH:path/to/xtool-rnative/Linux/cocoapods-shims" pod install
   ```

4. **Add an `xtool.yml`** next to `package.json`:

   ```yaml
   version: 1
   project: ios/YourApp.xcworkspace
   scheme: YourApp
   ```

## Build

```bash
xtool-rnative dev build
```

Add `-c release --ipa` for a standalone `.ipa`, or `--triple arm64-apple-macosx` to build a react-native-macos app.

Each compiler uses up to 450 MB of memory, and by default there's one per CPU thread. If that's too much, limit them with e.g. `--jobs 6`.

Builds don't see your shell's environment variables, so that they give the same result everywhere. The exception is `node`, which is taken from your `PATH`. To pass on another variable, set `XTL_ENV_<NAME>`. For example, `XTL_ENV_SENTRY_DISABLE_AUTO_UPLOAD=true` sets `SENTRY_DISABLE_AUTO_UPLOAD`.

## Limitations

- Storyboards can't be compiled. For a macOS app, that means creating the menu bar and the app delegate in code instead of `Main.storyboard`. XIBs and storyboards inside pods don't work either.
- Pods that compile their own asset catalogs in CocoaPods' "Copy Pods Resources" script don't work: the script runs `xcrun actool`, which isn't available.
- react-native-macos has a bug that crashes apps when they draw borders. Builds on Linux work around it, but this wasn't tested with `use_frameworks!`.
- The Hermes compiler that comes with React Native only supports x86_64 on Linux.
