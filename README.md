# dd-openfeature-provider-swift

## Overview

This package provides a bridge between [OpenFeature](https://openfeature.dev/) and Datadog feature flags, allowing applications to use OpenFeature's standardized interface with Datadog's feature flagging services running under the hood.

## Requirements

- **Xcode 26.0+ / Swift 6.2+ toolchain** for Swift Package Manager, required by Datadog SDK 3.24.0 (the provider continues to use Swift 5 language mode)
- **iOS 15.0+ / macOS 12.6+ / watchOS 9.0+ / tvOS 15.0+**

### Datadog SDK Version

The upcoming provider 0.4.0 release requires Datadog SDK versions `>= 3.24.0, < 4.0.0`. Datadog SDK 3.23.0 is the first release with subject authorization, and 3.24.0 is the first with the exposure decisions that `ExposureHook` reads. Datadog SDK 3.24.0 requires Swift tools 6.2 (Xcode 26 or later) for Swift Package Manager. Its minimum platform versions are unchanged from provider 0.3.0.

To keep using Xcode 16, stay on provider `>= 0.3.0, < 0.4.0` with Datadog SDK `>= 3.17.0, < 3.19.0`. See the [installation guide](INSTALLATION.md) for details.

For apps targeting iOS 14, tvOS 14, or watchOS 8, use provider `>= 0.2.2, < 0.3.0` with Datadog SDK `>= 3.13.0, < 3.17.0`. See the [installation guide](INSTALLATION.md) for version constraints.

### OpenFeature SDK Version

Swift Package Manager uses OpenFeature Swift SDK `>= 0.7.1, < 0.8.0`. The provider depends only on the `OpenFeature` product, not on `OpenFeatureSwiftLog`. OpenFeature 0.6.0 and later require iOS 15, macOS 12, watchOS 8, and tvOS 15, all at or below the provider's minimums. Build evaluation contexts with `ImmutableContext` and `ImmutableStructure`. OpenFeature 0.4.0 removed `MutableContext`.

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
let config = Datadog.Configuration(
    clientToken: "YOUR_CLIENT_TOKEN",
    env: "production"
)

Datadog.initialize(with: config, trackingConsent: .granted)

let flagsConfig = Flags.Configuration()
Flags.enable(with: flagsConfig)

// 2. Create user context for targeting
let context = ImmutableContext(targetingKey: "user123")

// 3. Create and register the OpenFeature provider
let provider = DatadogProvider()
await OpenFeatureAPI.shared.setProviderAndWait(provider: provider, initialContext: context)

// 4. Get OpenFeature client and evaluate flags
let client = OpenFeatureAPI.shared.getClient()
let flagValue = client.getBooleanValue(key: "my-feature-flag", defaultValue: false)
```

### Evaluation telemetry control

Provider 0.4.0 uses `FlagsClient.Configuration`, which Datadog SDK 3.22.0 added. For runtime validation, see [Native SDK validation](Tests/LocalRuntime/README.md).

Enable the control when creating the provider:

```swift
let provider = DatadogProvider(configuration: .init(enableEvaluationTelemetryOptOutParameter: true))
let context = ImmutableContext(
    targetingKey: "user123",
    structure: ImmutableStructure(attributes: [
        "dd_evaluation_telemetry_opt_out": .boolean(true)
    ])
)
await OpenFeatureAPI.shared.setProviderAndWait(provider: provider, initialContext: context)
```

The original `DatadogProvider(name:core:)` initializer leaves the control disabled. When enabled, evaluation telemetry is suppressed until the initial cached policy is known or an explicit context is supplied. After that, only typed boolean `true` opts a subject out of new evaluation events, counts, and automatic RUM flag annotations. Missing, false, null, strings, numbers, and other types do not opt a subject out.

Update the context through `OpenFeatureAPI.setEvaluationContextAndWait(evaluationContext:)`. The attribute remains available in assignment requests, stored context, and exposure attributes. Applications can use it in targeting rules. Changes use the normal assignment refresh and exposure deduplication behavior. Telemetry is suppressed while either the latest requested subject or the subject whose assignments are loaded has opted out. Each subject's latest requested value decides for that subject.

Telemetry suppression does not change flag evaluation, exposure logging, unrelated telemetry, or customer hooks. A targeting rule can change an assignment when the attribute changes. Each named client keeps its own configuration. Reusing a name keeps its original configuration. The control does not remove previously recorded events or RUM annotations.

Exposure events can still contain subject data. This control does not replace SDK tracking consent.

### Flag selection

Configure flag selection when enabling the native Flags feature, before creating a provider:

```swift
Flags.enable(with: .init(
    flagSelection: .init(tags: ["mobile"], keyPatterns: ["checkout-*"])
))
let provider = DatadogProvider()
```

The selection applies to every native client in the same Datadog core. A flag matches any supplied tag or key pattern.
Key patterns match the whole key, and `*` matches any sequence of characters.
The selection is fixed when Flags is enabled. An unsupported or invalid selection can load all flags.
See the [native SDK selection rules](https://github.com/DataDog/dd-sdk-ios/blob/3.22.0/DatadogFlags/Sources/Flags.swift) for limits and fallback behavior.

### Experimentation opt-out

After enabling Flags, configure the provider with a native experimentation opt-out mode:

```swift
let provider = DatadogProvider(configuration: .init(
    experimentationOptOutMode: .immediate
))
let context = ImmutableContext(
    targetingKey: "user123",
    structure: ImmutableStructure(attributes: [
        "dd_experimentation_opt_out_at": .string("2026-11-12T12:00:00Z")
    ])
)
await OpenFeatureAPI.shared.setProviderAndWait(provider: provider, initialContext: context)
```

The default mode, `.disabled`, ignores the attribute. `.immediate` excludes experiment allocations for a valid timestamp, including a future timestamp.
`.futureExperimentsOnly` retains experiments activated before the timestamp. It excludes experiments with equal, later, or unknown activation times.
Ordinary feature allocations remain available. Experimentation opt-out does not enable evaluation telemetry suppression.

Supply a timestamp string in the [native SDK's supported format](https://github.com/DataDog/dd-sdk-ios/blob/3.22.0/DatadogFlags/Sources/Models/FlagsEvaluationContext.swift).
In an enabled mode, malformed timestamps fail context initialization or refresh without sending an assignment request.
Direct provider evaluation methods translate native errors, including `.invalidContext`, into OpenFeature errors.
When a context initialization or refresh fails, the provider sets its status to `.error` and sends an `.error` event with the error code and message.
OpenFeature 0.6.0 and later still call the provider's evaluation methods in every status. These evaluations return the application default with the native error, for example `.invalidContext`.
Reusing a named native client retains its original mode and configuration.

### Subject authorization for assignment downloads

This capability requires Datadog SDK 3.23.0 or later, which the provider's dependency range enforces. Do not supply a token with provider 0.3.x: older native SDKs treat `dd_assignment_token` as an ordinary targeting attribute.

For protected environments, obtain a JWT from your backend and include it in the complete OpenFeature context update:

```swift
let context = ImmutableContext(
    targetingKey: "user-123",
    structure: ImmutableStructure(attributes: [
        "country": .string("US"),
        "dd_assignment_token": .string(jwtFromYourBackend)
    ])
)
await OpenFeatureAPI.shared.setEvaluationContextAndWait(evaluationContext: context)
```

The Datadog SDK sends the token only as the `DD-Assignment-Token` assignment-request header. It excludes the reserved field from targeting, persistence, Datadog tracking, and diagnostics, and treats JWT contents as opaque. OpenFeature hooks can still access the original OpenFeature context, so scope token-bearing contexts to the Datadog provider instead of sharing them with providers that might forward context attributes.

A usable token immediately prevents retained assignments for another targeting key from being evaluated. Same-subject assignments can remain available and become stale if refresh fails. Until a download succeeds or falls back to same-subject assignments, evaluations return OpenFeature `GENERAL` whenever no eligible same-subject assignments exist, including while the download is in progress, after an authorization rejection, and after a network failure. Do not treat `GENERAL` alone as an authorization rejection. When a context update fails without a same-subject fallback, the provider sets its status to `error`. Evaluations still reach the provider and return the native `GENERAL` error. A successful download or eligible same-subject stale fallback ends the temporary boundary; later no-token updates use the native SDK's ordinary behavior. Include the appropriate token in each complete context update that requires authorization. See the Datadog Flags SDK documentation for token validation, fallback, and proxy requirements.

### Exposures in your own data store

Register `ExposureHook` to receive every evaluation of `DatadogProvider` with the exposure decision that the Datadog SDK uses for Datadog. Set `Flags.Configuration.trackExposures` to `false` to stop sending exposures to Datadog at the same time. Since OpenFeature 0.6.0, OpenFeature runs hooks and calls `DatadogProvider` in every provider status, including `notReady` and `error`. The hook also receives failed evaluations, and evaluations that the Datadog SDK serves from assignments cached for an earlier subject.

Keep `FlagsClient.Configuration.trackExposures` at its default, `true`, for a provider whose exposures you record. A provider created with `DatadogProvider(configuration: .init(trackExposures: false))` gives the hook no exposures: `isExposure` and `shouldSend` are `false` for all its evaluations. Only the SDK-wide `Flags.Configuration.trackExposures = false` stops the sends to Datadog and keeps the decisions for the hook.

```swift
let flagsConfig = Flags.Configuration(trackExposures: false)
Flags.enable(with: flagsConfig)

OpenFeatureAPI.shared.addHooks(hooks: ExposureHook { evaluation in
    guard evaluation.shouldSend else {
        return
    }
    exposureQueue.enqueue(
        flag: evaluation.flagKey,
        variant: evaluation.variant,
        allocation: evaluation.allocationKey,
        subject: evaluation.targetingKey,
        holdoutKey: evaluation.features["holdout.key"]
    )
})
```

`ExposureEvaluation` has these members:

| Member | Meaning |
| --- | --- |
| `isExposure` | A successful evaluation of an allocation that logs exposures, with a non-blank allocation key and variant, repeats included. |
| `isCacheHit` | For an exposure, the client's exposure cache holds the same allocation, variant and split for the subject and flag. After an exposure of another assignment, or after the cache evicts the entry, the next exposure is new. |
| `shouldSend` | A new exposure (`isExposure` and a cache miss). The Datadog write depends on `trackExposures` and the tracking consent. |
| `features` | Features of the selected split for customer code, for example `holdout.key`, `holdout.assignment_group` and `holdout.should_include_in_holdout_analysis`. Values are `.string`, `.double` (whole numbers too) or `.boolean`. |
| `targetingKey` | The subject whose assignments the Datadog SDK evaluated, as in the Datadog exposure. Before the first context is set, the SDK can evaluate assignments cached for an earlier subject, and while a context change is in flight it still evaluates the previous subject, so this can differ from the OpenFeature context. A context without a targeting key gives `""`, the subject id of the Datadog exposure. The provider passes the SDK's decision only for an exposure or an evaluation with hook features. For other evaluations, including failed ones, it is the OpenFeature context's targeting key, or `nil` without a context. |
| `evaluationContext` | A copy of the OpenFeature context without the reserved `dd_assignment_token` attribute. When the SDK evaluated another subject, it holds only `targetingKey`. |
| `flagKey`, `variant`, `allocationKey`, `errorCode` | The evaluation. A failed evaluation has a `nil` `variant` and `allocationKey`, and its `errorCode`. |

- Register the hook on `OpenFeatureAPI.shared` or on a client, before the first evaluation. The SDK records exposures whether or not a hook is registered, so a hook registered later reports repeats of earlier exposures as cache hits. It reports evaluations of `DatadogProvider` and skips other providers, with one warning.
- The callback runs synchronously in the hook's `finally` stage, on the thread that evaluated the flag, including the main thread. Several threads can call it at the same time, so it must be thread-safe. Keep it short and move I/O to another queue. An evaluation inside the callback calls the hook again, so avoid unbounded recursion.
- The hook catches an error thrown by the callback and leaves the evaluation unchanged. It logs the first error as a warning and later errors at debug level. Swift runtime traps, such as a failed force unwrap, stop the app as usual.
- Each `FlagsClient` deduplicates exposures in memory, for up to 5,000 subject and flag pairs. After the app restarts, the first evaluation of a flag is a new exposure.
- The SDK records each exposure when the flag resolves, for Datadog and for the hook. OpenFeature Swift hooks are non-throwing, so the result that the provider returns is final.
- Flag metadata carries the split features as `__dd_feature.<key>` entries, next to `allocationKey`. The `__dd_feature.` prefix is the stable contract. The `__dd_exposure_decision` entry identifies the evaluation's exposure decision for the hook; it is internal and its value can change. The provider adds it only after an `ExposureHook` is created, and its value differs for each evaluation, so leave it out when you compare `FlagEvaluationDetails` values or copy flag metadata elsewhere.

## Contributing

We welcome contributions! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines and [DEVELOPMENT.md](DEVELOPMENT.md) for detailed setup instructions, testing guidelines, and development workflow.

## License

This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.
