# Building React Native apps on Linux

This was tested with React Native 0.89.1, CocoaPods 1.17.0 and Xcode 27.1 on Ubuntu 26.04 (x86_64). The app was built, but not run on a device.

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
3. **Install the pods.** React Native's scripts expect two macOS commands. `Linux/cocoapods-shims` in this repository has stand-ins:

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

Add `-c release --ipa` for a standalone `.ipa`.

## Limitations

- XIBs and storyboards inside pods can't be compiled either.
- Pods that compile their own asset catalogs in CocoaPods' "Copy Pods Resources" script need `xcrun`, which isn't available.
- The Hermes compiler that comes with React Native only supports x86_64 on Linux.
