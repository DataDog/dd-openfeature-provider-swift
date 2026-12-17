# Unreleased

- [CHANGED] Require OpenFeature Swift SDK `>= 0.5.0, < 0.6.0`. Replace `MutableContext` and `MutableStructure` with `ImmutableContext` and `ImmutableStructure`. `ProviderEvent` cases now carry optional `ProviderEventDetails`: compare with `.ready()` instead of `.ready`, and match `case .error(let details)` instead of `.error(errorCode:message:)`. Apps that must stay on OpenFeature 0.3.x must remain on provider `>= 0.3.0, < 0.4.0`.
- [FEATURE] Support subject-authorized assignment downloads through the reserved `dd_assignment_token` evaluation-context attribute and surface subject-authorization evaluation failures as OpenFeature `GENERAL` errors.
- [FEATURE] `ExposureHook`, an OpenFeature hook that receives every `DatadogProvider` evaluation with the exposure decision that the Datadog SDK uses for Datadog, including `isExposure`, `isCacheHit`, `shouldSend` and the split features for customer code.
- [FEATURE] Flag metadata carries the split features for customer code as `__dd_feature.<key>` entries.
- [CHANGED] Map native `providerNotReady`, `flagNotFound`, and `typeMismatch` evaluation errors to OpenFeature `PROVIDER_NOT_READY`, `FLAG_NOT_FOUND`, and `TYPE_MISMATCH`, with reason `error` and an error message. These evaluations previously returned no error code and kept the native reason.
- [CHANGED] Map native invalid-context evaluation errors to OpenFeature `INVALID_CONTEXT` instead of `GENERAL`. Through `OpenFeatureAPI` 0.5.x, callers get `INVALID_CONTEXT` only from evaluations that reach the provider before the failed context update completes. After that, OpenFeature returns its own `GENERAL` error.
- [CHANGED] Require Datadog SDK `>= 3.24.0, < 4.0.0`. Datadog SDK 3.23.0 is the first release with subject authorization, and 3.24.0 is the first with the exposure decisions that `ExposureHook` reads.
- [CHANGED] Require Xcode 26 and a Swift 6.2+ toolchain for Swift Package Manager, as Datadog SDK 3.23.0 does. Minimum platform versions are unchanged. Apps that must build with Xcode 16 must remain on provider `>= 0.3.0, < 0.4.0`.
- [CHANGED] Drop CocoaPods support. Provider 0.3.0 is the last release published to CocoaPods, because CocoaPods Trunk is now read-only. This matches the Datadog SDK, which no longer publishes to CocoaPods. Install later releases with Swift Package Manager. CocoaPods users can stay on provider 0.3.0; see the [0.3.0 installation guide](https://github.com/DataDog/dd-openfeature-provider-swift/blob/0.3.0/INSTALLATION.md).
- [CHANGED] `getBooleanEvaluation`, `getStringEvaluation`, `getIntegerEvaluation`, `getDoubleEvaluation`, and `getObjectEvaluation` now throw when the native evaluation returns an error. Through `OpenFeatureAPI` 0.5.x, these evaluations now run `error` hooks instead of `after` hooks.
- [FEATURE] Add `DatadogProvider(configuration:name:core:)` to configure the native Flags client, including per-subject evaluation telemetry opt-out. Flag evaluation and experiment exposures are preserved.
- [FEATURE] Support the native SDK's experimentation opt-out modes through provider configuration and flag selection through `Flags.Configuration`.
- [FEATURE] Add the native SDK's evaluation-time `observeFullEvaluationData` decision to OpenFeature `flagMetadata` as the boolean `__dd_observe_full_evaluation_data` on successful evaluations. The value is informational. The native SDK alone decides and emits flag-evaluation telemetry. `flagMetadata` is therefore no longer empty when a flag has no allocation key.
- [CHANGED] Map the native `parseError` evaluation error of Datadog SDK 3.24.0 to OpenFeature `PARSE_ERROR`.
- [FIXED] Translate native evaluation errors from direct provider calls into OpenFeature errors, including invalid experimentation context and missing flags.
- [FIXED] Keep the provider ready when an older context update fails with `invalidResponse` after a newer update succeeded.

# 0.3.0 / 2026-10-08

- [CHANGED] Require Datadog SDK `>= 3.17.0, < 4.0.0` in Swift Package Manager and CocoaPods.
- [CHANGED] Raise the minimum supported platforms to iOS 15, tvOS 15, and watchOS 9 to match Datadog SDK 3.17.0. macOS 12.6 and visionOS 1 requirements are unchanged. Apps targeting older OS versions must remain on provider `>= 0.2.2, < 0.3.0`.
- [CHANGED] Require at least Xcode 16 and a Swift 6.0+ toolchain for Datadog SDK 3.17.0. Newer SDK versions may require a newer toolchain; SDK 3.19.0 requires Swift 6.2 (Xcode 26 or later). The provider's Swift language mode is unchanged.

# 0.2.2 / 2026-10-08

- [FIXED] Constrain the Datadog SDK dependency to `>= 3.13.0, < 3.17.0` in Swift Package Manager and CocoaPods to preserve the provider's existing deployment targets, including iOS 14.

# 0.2.1 / 2026-08-26

- [FIXED] Require OpenFeature Swift SDK 0.3.1 for Swift Package Manager so the advertised watchOS and tvOS platforms use the first upstream release that supports them.
- [FIXED] Align the shared Xcode configuration with the watchOS 8 deployment target declared by the package.
- [CHANGED] Raise the minimum supported watchOS version from 7 to 8.
- [CHANGED] Make generic watchOS and tvOS device builds and cross-package platform compatibility validation required CI checks.

# 0.2.0 / 2026-07-02

- [FEATURE] Implement `observe()` and STALE state support. See [#21](https://github.com/DataDog/dd-openfeature-provider-swift/pull/21)
- [CHANGED] Raise the minimum macOS deployment target from 12.0 to 12.6 to match dd-sdk-ios 3.13.0. See [#21](https://github.com/DataDog/dd-openfeature-provider-swift/pull/21)
- [FIXED] Thread flag metadata (`allocationKey`) into OpenFeature `flagMetadata` instead of always returning empty. See [#23](https://github.com/DataDog/dd-openfeature-provider-swift/pull/23)

# 0.1.0 / 2026-01-14

Initial release of Datadog's Provider for the OpenFeature iOS SDK.

- [FEATURE] Support for OpenFeature Boolean, String, Integer, Double, and Object flag types
- [FEATURE] Integration with Datadog Feature Flags client
- [FEATURE] Context management and conversion between OpenFeature and Datadog formats
- [FEATURE] Swift Package Manager and CocoaPods integration
