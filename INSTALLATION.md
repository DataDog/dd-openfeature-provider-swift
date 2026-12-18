# Installation Guide

This guide covers how to install the Datadog OpenFeature Provider in your iOS, macOS, tvOS, or watchOS project.

The requirements and installation examples below apply to the upcoming 0.4.0 release, installed with Swift Package Manager. Until it is published, use the [0.3.0 installation guide](https://github.com/DataDog/dd-openfeature-provider-swift/blob/0.3.0/INSTALLATION.md). For CocoaPods, see [CocoaPods](#cocoapods). For older OS targets, use the [0.2.2 installation guide](https://github.com/DataDog/dd-openfeature-provider-swift/blob/0.2.2/INSTALLATION.md).

## Requirements

- **Xcode 26.0+ / Swift 6.2+ toolchain** for Swift Package Manager, required by Datadog SDK 3.24.0 (the provider continues to use Swift 5 language mode)
- **Platform Support:**
  - **Swift Package Manager**: iOS 15.0+, macOS 12.6+, watchOS 9.0+, tvOS 15.0+
- **Dependencies:**
  - Datadog SDK: `>= 3.24.0, < 4.0.0`
  - OpenFeature Swift SDK: `>= 0.7.1, < 0.8.0`

If your app also declares the Datadog SDK directly, its dependency requirement must overlap `>= 3.24.0, < 4.0.0`.

If your app also declares the OpenFeature Swift SDK directly, its dependency requirement must overlap `>= 0.7.1, < 0.8.0`.

### Xcode 16

Datadog SDK 3.19.0 and later require Swift tools 6.2 (Xcode 26 or later) for Swift Package Manager. Apps that must build with Xcode 16 and Swift 6.0 must stay on provider `>= 0.3.0, < 0.4.0` and select Datadog SDK `>= 3.17.0, < 3.19.0`, for example `.package(url: "https://github.com/DataDog/dd-sdk-ios.git", exact: "3.17.0")`. Provider 0.3.x does not support subject authorization.

### Older OS Targets

Apps that need iOS 14, tvOS 14, or watchOS 8 must stay on provider `>= 0.2.2, < 0.3.0`, which requires Datadog SDK `>= 3.13.0, < 3.17.0`. Use `"0.2.2"..<"0.3.0"` in Swift Package Manager.

## Prerequisites

1. **Install Xcode** from the Mac App Store or Apple Developer portal
2. **Verify Xcode Command Line Tools** are installed:
   ```bash
   xcode-select --install
   ```

## Package Managers

### Swift Package Manager

Add this package to your `Package.swift` file:

```swift
dependencies: [
    .package(url: "https://github.com/Datadog/dd-openfeature-provider-swift.git", "0.4.0"..<"0.5.0")
]
```

**Via Xcode:**
1. **File** → **Add Package Dependencies**
2. Enter: `https://github.com/Datadog/dd-openfeature-provider-swift.git`
3. Choose a version range of `0.4.0..<0.5.0`.

### CocoaPods

> **Note:** Provider 0.3.0 is the last release published to CocoaPods, because CocoaPods Trunk is now read-only. Later releases support only Swift Package Manager. To keep using CocoaPods, stay on provider 0.3.0 and follow the [0.3.0 installation guide](https://github.com/DataDog/dd-openfeature-provider-swift/blob/0.3.0/INSTALLATION.md). With CocoaPods, provider 0.3.0 supports iOS 15.0+ only, uses OpenFeature Swift SDK 0.3.0, and resolves Datadog SDK 3.17.0 through 3.20.0, the last Datadog SDK version published to CocoaPods.

## Releases

Check [releases](https://github.com/DataDog/dd-openfeature-provider-swift/releases) for available versions.

## Next Steps

After installation, see the main [README.md](README.md) for usage examples and configuration.
