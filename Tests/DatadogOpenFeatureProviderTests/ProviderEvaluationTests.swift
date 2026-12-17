/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
@_spi(Internal)
import DatadogFlags
@testable import DatadogOpenFeatureProvider

// MARK: - ProviderEvaluation Creation Tests

@Suite("Basic ProviderEvaluation Creation")
internal struct BasicProviderEvaluationTests {
    @Test("Boolean evaluation creation")
    func booleanProviderEvaluationCreation() async throws {
        // Given
        let flagDetails = FlagDetails<Bool>(
            key: "test-bool",
            value: true,
            variant: "enabled",
            reason: "targeting_match",
            error: nil
        )

        // When
        let evaluation = ProviderEvaluation(flagDetails)

        // Then
        #expect(evaluation.value == true)
        #expect(evaluation.variant == "enabled")
        #expect(evaluation.reason == "targeting_match")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("String evaluation creation")
    func stringProviderEvaluationCreation() async throws {
        let flagDetails = FlagDetails<String>(
            key: "test-string",
            value: "feature-enabled",
            variant: "variation-a",
            reason: "rule_match",
            error: nil
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == "feature-enabled")
        #expect(evaluation.variant == "variation-a")
        #expect(evaluation.reason == "rule_match")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("Double evaluation creation")
    func doubleProviderEvaluationCreation() async throws {
        let flagDetails = FlagDetails<Double>(
            key: "test-double",
            value: 42.5,
            variant: "high",
            reason: "percentage_rollout",
            error: nil
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == 42.5)
        #expect(evaluation.variant == "high")
        #expect(evaluation.reason == "percentage_rollout")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("Integer evaluation creation")
    func int64ProviderEvaluationCreation() async throws {
        let flagDetails = FlagDetails<Int>(
            key: "test-int",
            value: 1_000,
            variant: "large",
            reason: "default",
            error: nil
        )

        let evaluation: ProviderEvaluation<Int64> = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == Int64(1_000))
        #expect(evaluation.variant == "large")
        #expect(evaluation.reason == "default")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("Large integer conversion")
    func providerEvaluationLargeIntConversion() async throws {
        let flagDetails = FlagDetails<Int>(
            key: "large-number",
            value: Int.max,
            variant: "maximum",
            reason: "boundary_test",
            error: nil
        )

        let evaluation: ProviderEvaluation<Int64> = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == Int64(Int.max))
        #expect(evaluation.variant == "maximum")
        #expect(evaluation.reason == "boundary_test")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }
}

@Suite("Complex Value ProviderEvaluation")
internal struct ComplexValueEvaluationTests {
    @Test("Simple object evaluation creation")
    func valueProviderEvaluationCreation() async throws {
        let anyValue = AnyValue.dictionary([
            "feature": AnyValue.string("advanced"),
            "level": AnyValue.int(3),
            "enabled": AnyValue.bool(true),
        ])

        let flagDetails = FlagDetails<AnyValue>(
            key: "test-object",
            value: anyValue,
            variant: "complex-config",
            reason: "experiment",
            error: nil
        )

        let evaluation: ProviderEvaluation<Value> = ProviderEvaluation(flagDetails)

        if case .structure(let structure) = evaluation.value {
            #expect(structure["feature"] == Value.string("advanced"))
            #expect(structure["level"] == Value.integer(3))
            #expect(structure["enabled"] == Value.boolean(true))
        } else {
            #expect(Bool(false), "Expected structure value")
        }

        #expect(evaluation.variant == "complex-config")
        #expect(evaluation.reason == "experiment")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("Complex nested object evaluation")
    func providerEvaluationWithComplexAnyValue() async throws {
        let complexAnyValue = AnyValue.dictionary([
            "config": AnyValue.dictionary([
                "timeout": AnyValue.int(30),
                "retries": AnyValue.int(3),
                "endpoint": AnyValue.string("https://api.example.com"),
            ]),
            "features": AnyValue.array([
                AnyValue.string("feature-a"),
                AnyValue.string("feature-b"),
                AnyValue.string("feature-c"),
            ]),
            "metadata": AnyValue.dictionary([
                "version": AnyValue.string("2.1.0"),
                "beta": AnyValue.bool(false),
            ]),
        ])

        let flagDetails = FlagDetails<AnyValue>(
            key: "app-config",
            value: complexAnyValue,
            variant: "full-config",
            reason: "admin_override",
            error: nil
        )

        let evaluation: ProviderEvaluation<Value> = ProviderEvaluation(flagDetails)

        if case .structure(let structure) = evaluation.value {
            // Check config section
            if case .structure(let config) = structure["config"] {
                #expect(config["timeout"] == Value.integer(30))
                #expect(config["retries"] == Value.integer(3))
                #expect(config["endpoint"] == Value.string("https://api.example.com"))
            } else {
                #expect(Bool(false), "Expected config structure")
            }

            // Check features array
            if case .list(let features) = structure["features"] {
                #expect(features.count == 3)
                #expect(features[0] == Value.string("feature-a"))
                #expect(features[1] == Value.string("feature-b"))
                #expect(features[2] == Value.string("feature-c"))
            } else {
                #expect(Bool(false), "Expected features list")
            }

            // Check metadata section
            if case .structure(let metadata) = structure["metadata"] {
                #expect(metadata["version"] == Value.string("2.1.0"))
                #expect(metadata["beta"] == Value.boolean(false))
            } else {
                #expect(Bool(false), "Expected metadata structure")
            }
        } else {
            #expect(Bool(false), "Expected structure value")
        }

        #expect(evaluation.variant == "full-config")
        #expect(evaluation.reason == "admin_override")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }
}

@Suite("ProviderEvaluation Metadata")
internal struct ProviderEvaluationMetadataTests {
    @Test("allocationKey threaded into flagMetadata")
    func metadataThreadedIntoFlagMetadata() async throws {
        let flagDetails = FlagDetails<Bool>(
            key: "test-flag",
            value: true,
            variant: "on",
            reason: "targeting_match",
            allocationKey: "alloc-abc"
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.flagMetadata == [
            "__dd_observe_full_evaluation_data": .boolean(false),
            "allocationKey": .string("alloc-abc"),
        ])
    }

    @Test("Missing allocation still carries protected consent")
    func missingAllocationCarriesProtectedConsent() async throws {
        let flagDetails = FlagDetails<Bool>(
            key: "test-flag",
            value: true,
            variant: "on",
            reason: "default"
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }
}

@Suite("ProviderEvaluation Edge Cases")
internal struct ProviderEvaluationEdgeCaseTests {
    @Test("Native evaluation errors map to OpenFeature error details")
    func providerEvaluationMapsNativeErrors() {
        let cases: [(FlagEvaluationError, ErrorCode, String)] = [
            (.providerNotReady, .providerNotReady, "The value was resolved before the provider was ready"),
            (.flagNotFound, .flagNotFound, "Could not find flag for key: flag"),
            (.typeMismatch, .typeMismatch, "Type mismatch"),
            (
                .general,
                .general,
                "General error: Flag assignments are not available for the current subject. The download can be in progress, rejected, or failed."
            ),
            (.invalidContext, .invalidContext, "Invalid or missing context"),
            (.parseError, .parseError, "Parse error: The flag assignment cannot be parsed."),
        ]
        for (error, expectedCode, expectedMessage) in cases {
            // A native reason must not replace the OpenFeature error reason.
            let boolean = ProviderEvaluation(FlagDetails<Bool>(key: "flag", value: false, reason: "DEFAULT", error: error))
            let string = ProviderEvaluation(FlagDetails<String>(key: "flag", value: "default", error: error))
            let integer = ProviderEvaluation<Int64>(FlagDetails<Int>(key: "flag", value: 0, error: error))
            let double = ProviderEvaluation(FlagDetails<Double>(key: "flag", value: 0, error: error))
            let object = ProviderEvaluation<Value>(FlagDetails<AnyValue>(key: "flag", value: .null, error: error))

            #expect(boolean.value == false)
            #expect(string.value == "default")
            #expect(integer.value == 0)
            #expect(double.value == 0)
            #expect(object.value == .null)
            for code in [boolean.errorCode, string.errorCode, integer.errorCode, double.errorCode, object.errorCode] {
                #expect(code == expectedCode)
            }
            for reason in [boolean.reason, string.reason, integer.reason, double.reason, object.reason] {
                #expect(reason == Reason.error.rawValue)
            }
            for message in [boolean.errorMessage, string.errorMessage, integer.errorMessage, double.errorMessage, object.errorMessage] {
                #expect(message == expectedMessage)
            }
        }
    }

    @Test("Evaluation with nil variant and reason")
    func providerEvaluationWithNilVariantAndReason() async throws {
        let flagDetails = FlagDetails<Bool>(
            key: "simple-flag",
            value: false,
            variant: nil,
            reason: nil,
            error: nil
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == false)
        #expect(evaluation.variant == nil)
        #expect(evaluation.reason == nil)
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }

    @Test("Evaluation with context")
    func providerEvaluationWithContext() async throws {
        // Note: Context is created but not passed to ProviderEvaluation since
        // it's handled at a higher level in the OpenFeature architecture
        _ = ImmutableContext(
            targetingKey: "user123",
            structure: ImmutableStructure(attributes: [
                "plan": Value.string("premium"),
                "region": Value.string("us-east"),
            ])
        )

        let flagDetails = FlagDetails<String>(
            key: "premium-feature",
            value: "enabled",
            variant: "premium-variant",
            reason: "user_segment",
            error: nil
        )

        let evaluation = ProviderEvaluation(flagDetails)

        #expect(evaluation.value == "enabled")
        #expect(evaluation.variant == "premium-variant")
        #expect(evaluation.reason == "user_segment")
        #expect(evaluation.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }
}

@Suite("Evaluation-time privacy metadata")
internal struct EvaluationPrivacyMetadataTests {
    @Test("ProviderEvaluation.init maps errors and carries consent (internal mapping; the provider throws first)", arguments: [false, true])
    func consentAndErrors(consent: Bool) {
        let cases: [(FlagEvaluationError?, ErrorCode?)] = [
            (nil, nil), (.providerNotReady, .providerNotReady), (.flagNotFound, .flagNotFound), (.typeMismatch, .typeMismatch),
            (.invalidContext, .invalidContext), (.general, .general)
        ]
        for (error, code) in cases {
            func details<T: Equatable>(_ value: T) -> FlagDetails<T> {
                var result = FlagDetails(key: "flag", value: value, error: error, allocationKey: "allocation")
                result.observeFullEvaluationData = consent
                return result
            }
            func check<T>(_ result: ProviderEvaluation<T>) {
                #expect(result.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(consent), "allocationKey": .string("allocation")])
                #expect(result.errorCode == code)
                #expect((result.errorMessage == nil) == (error == nil))
            }
            check(ProviderEvaluation(details(true)))
            check(ProviderEvaluation(details("value")))
            check(ProviderEvaluation(details(1.5)))
            check(ProviderEvaluation<Int64>(details(1)))
            check(ProviderEvaluation<Value>(details(AnyValue.string("value"))))
        }
    }
}
