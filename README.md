# dd-openfeature-provider-swift

## Overview

This package provides a bridge between [OpenFeature](https://openfeature.dev/) and Datadog feature flags, allowing applications to use OpenFeature's standardized interface with Datadog's feature flagging services running under the hood.

## Requirements

- **Xcode 26.0+ / Swift 6.2+ toolchain** for Swift Package Manager, required by Datadog SDK 3.23.0 (the provider continues to use Swift 5 language mode)
- **iOS 15.0+ / macOS 12.6+ / watchOS 9.0+ / tvOS 15.0+**

### Datadog SDK Version

The upcoming provider 0.4.0 release requires Datadog SDK versions `>= 3.23.0, < 4.0.0`, the first release with subject authorization. Datadog SDK 3.23.0 requires Swift tools 6.2 (Xcode 26 or later) for Swift Package Manager. Its minimum platform versions are unchanged from provider 0.3.0.

To keep using Xcode 16, stay on provider `>= 0.3.0, < 0.4.0` with Datadog SDK `>= 3.17.0, < 3.19.0`. See the [installation guide](INSTALLATION.md) for details.

For apps targeting iOS 14, tvOS 14, or watchOS 8, use provider `>= 0.2.2, < 0.3.0` with Datadog SDK `>= 3.13.0, < 3.17.0`. See the [installation guide](INSTALLATION.md) for version constraints.

### OpenFeature SDK Version

Swift Package Manager uses OpenFeature Swift SDK 0.3.1, the first release with watchOS and tvOS support. OpenFeature 0.4 and later require compatibility changes that will be handled separately.

## Installation

- **Swift Package Manager**: iOS 15+, macOS 12.6+, watchOS 9+, and tvOS 15+

Releases after 0.3.0 support only Swift Package Manager. CocoaPods users can stay on provider 0.3.0 from CocoaPods Trunk; see the [0.3.0 installation guide](https://github.com/DataDog/dd-openfeature-provider-swift/blob/0.3.0/INSTALLATION.md).

For installation instructions, see **[INSTALLATION.md](INSTALLATION.md)**.

## Platform Compatibility Validation

Platform support is enforced by a required CI contract in addition to platform builds. Run the same validation locally after changing a dependency or deployment target:

```bash
make platform-compatibility
```

The check verifies that:

- `Package.swift` deployment floors match `xcconfigs/Base.xcconfig`.
- The OpenFeature minimum accepted by Swift Package Manager matches the version pinned and tested in `Package.resolved`.
- Resolved dependency checkouts match their locked revisions.
- OpenFeature and `dd-sdk-ios` explicitly support every advertised iOS, macOS, watchOS, and tvOS target without requiring a higher deployment version.

CI also requires generic watchOS and tvOS device builds. The tvOS job additionally runs the package test suite on an Apple TV simulator.

## Development

See [DEVELOPMENT.md](DEVELOPMENT.md) for detailed development setup, testing, and contribution guidelines.

## Usage

### Quick Start

```swift
import OpenFeature
import DatadogOpenFeatureProvider
import DatadogCore
import DatadogFlags

// 1. Initialize Datadog SDK and enable flags
let config = Datadog.Configuration.builderUsing(
    clientToken: "YOUR_CLIENT_TOKEN",
    environment: "production"
).build()

Datadog.initialize(with: config, trackingConsent: .granted)

let flagsConfig = Flags.Configuration()
Flags.enable(with: flagsConfig)

// 2. Create user context for targeting
let context = MutableContext(targetingKey: "user123")

// 3. Create and register the OpenFeature provider
let provider = DatadogProvider()
await OpenFeatureAPI.shared.setProviderAndWait(provider: provider, initialContext: context)

// 4. Get OpenFeature client and evaluate flags
let client = OpenFeatureAPI.shared.getClient()
let flagValue = client.getBooleanValue(key: "my-feature-flag", defaultValue: false)
```

### Subject authorization for assignment downloads

This capability requires Datadog SDK 3.23.0 or later, which the provider's dependency range enforces. Do not supply a token with provider 0.3.x: older native SDKs treat `dd_assignment_token` as an ordinary targeting attribute.

For protected environments, obtain a JWT from your backend and include it in the complete OpenFeature context update:

```swift
let context = MutableContext(
    targetingKey: "user-123",
    structure: MutableStructure(attributes: [
        "country": .string("US"),
        "dd_assignment_token": .string(jwtFromYourBackend)
    ])
)
await OpenFeatureAPI.shared.setEvaluationContextAndWait(evaluationContext: context)
```

The Datadog SDK sends the token only as the `DD-Assignment-Token` assignment-request header. It excludes the reserved field from targeting, persistence, Datadog tracking, and diagnostics, and treats JWT contents as opaque. OpenFeature hooks can still access the original OpenFeature context, so scope token-bearing contexts to the Datadog provider instead of sharing them with providers that might forward context attributes.

A usable token immediately prevents retained assignments for another targeting key from being evaluated. Same-subject assignments can remain available and become stale if refresh fails. Until a download succeeds or falls back to same-subject assignments, evaluations return OpenFeature `GENERAL` whenever no eligible same-subject assignments exist, including while the download is in progress, after an authorization rejection, and after a network failure. Do not treat `GENERAL` alone as an authorization rejection. When a context update fails without a same-subject fallback, OpenFeature 0.3.x sets its provider status to `error` and returns its own `GENERAL` error with the message `General error: unknown` without calling the provider. A successful download or eligible same-subject stale fallback ends the temporary boundary; later no-token updates use the native SDK's ordinary behavior. Include the appropriate token in each complete context update that requires authorization. See the Datadog Flags SDK documentation for token validation, fallback, and proxy requirements.

## Contributing

We welcome contributions! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and [DEVELOPMENT.md](DEVELOPMENT.md) for detailed setup instructions, testing guidelines, and development workflow.

## License

This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.
