/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
import DatadogInternal
@_spi(Internal)
import DatadogFlags
@testable import DatadogOpenFeatureProvider

private final class RecordingApplicationHook: Hook {
    typealias HookValue = Bool

    private let record: (String) -> Void

    init(record: @escaping (String) -> Void) {
        self.record = record
    }

    func supportsFlagValueType(flagValueType: FlagValueType) -> Bool { true }

    func after<Value>(ctx: HookContext<Value>, details: FlagEvaluationDetails<Value>, hints: [String: Any]) {
        record("application-after")
    }
}

private final class UnsupportedAttributeApplicationHook: Hook {
    typealias HookValue = Bool

    func supportsFlagValueType(flagValueType: FlagValueType) -> Bool { true }

    func before<Value>(ctx: HookContext<Value>, hints: [String: Any]) {
        (ctx.ctx as? MutableContext)?.add(
            key: "unsupported-date",
            value: .date(Date(timeIntervalSince1970: 1_609_459_200))
        )
    }
}

// MARK: - DatadogProvider Integration Tests

@Suite("DatadogProvider Flag Evaluation", .serialized)
internal struct FlagEvaluationTests {
    @Test("Serial metadata preserves integers and rejects invalid doubles")
    func serialMetadataValidation() {
        let key = DatadogProviderMetadata.serialID
        let largeSerialID: Int64 = 9_007_199_254_740_993

        #expect([key: FlagMetadataValue.integer(largeSerialID)].number(key) == largeSerialID)
        #expect([key: FlagMetadataValue.double(7)].number(key) == 7)
        #expect([key: FlagMetadataValue.double(7.5)].number(key) == nil)
        #expect([key: FlagMetadataValue.double(.infinity)].number(key) == nil)
        #expect([key: FlagMetadataValue.double(.nan)].number(key) == nil)
    }

    @Test("The Datadog final hook observes after application after hooks")
    func finalHookRunsAfterApplicationAfterHook() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        mockFlagsClient.serialID = 9_007_199_254_740_993
        let parentEnvelope = #"{"v":1,"p":[{"k":"parent","v":true,"t":"boolean","r":"TARGETING_MATCH","l":true,"p":true,"c":false}]}"#
        mockFlagsClient.extendedEvaluationDetails = parentEnvelope
        mockFlagsClient.setupFlag(key: "test-flag", value: .bool(true), variant: "on", reason: "TARGETING_MATCH")
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(targetingKey: "user-1")
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)
        client.addHooks(RecordingApplicationHook(record: mockFlagsClient.record))

        let result = client.getBooleanDetails(key: "test-flag", defaultValue: false)

        #expect(result.value == true)
        #expect(mockFlagsClient.lifecycle == ["application-after", "datadog-finally"])
        let observation = try #require(mockFlagsClient.observations.first?.0)
        #expect(observation.value == .bool(true))
        #expect(observation.errorCode == nil)
        #expect(observation.doLog)
        #expect(observation.exposureCacheHit == false)
        #expect(observation.telemetryTargetingKey == "user-1")
        #expect(observation.serialID == 9_007_199_254_740_993)
        #expect(observation.flagMetadata["__dd_feature.hook"] == .string("value"))
        #expect(observation.flagMetadata["__dd_exposure_feature.exposure"] == .string("value"))
        #expect(observation.flagMetadata["__dd_evaluation_feature.evaluation"] == .string("value"))
        #expect(observation.flagMetadata["__dd_extended_evaluation_details"] == .string(parentEnvelope))
    }

    @Test("The Datadog final hook preserves a telemetry-specific error without changing the public error")
    func finalHookPreservesTelemetryError() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        mockFlagsClient.evaluationError = .general
        mockFlagsClient.telemetryErrorCode = "PARSE_ERROR"
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(targetingKey: "user-1")
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

        let result = client.getBooleanDetails(key: "invalid-dependent-graph", defaultValue: false)

        #expect(result.errorCode == .general)
        let observation = try #require(mockFlagsClient.observations.first?.0)
        #expect(observation.errorCode == "PARSE_ERROR")
    }

    @Test("The Datadog final hook observes every supported value type exactly once")
    func finalHookObservesEveryValueType() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        let largeInteger = 9_007_199_254_740_993
        let object = AnyValue.dictionary([
            "nested": .array([.int(1), .string("two")])
        ])
        mockFlagsClient.setupFlag(key: "string", value: .string("value"))
        mockFlagsClient.setupFlag(key: "integer", value: .int(largeInteger))
        mockFlagsClient.setupFlag(key: "double", value: .double(3.25))
        mockFlagsClient.setupFlag(key: "object", value: object)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(targetingKey: "user-1")
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

        _ = client.getStringDetails(key: "string", defaultValue: "default")
        _ = client.getIntegerDetails(key: "integer", defaultValue: 0)
        _ = client.getDoubleDetails(key: "double", defaultValue: 0)
        _ = client.getObjectDetails(key: "object", defaultValue: .structure([:]))

        #expect(mockFlagsClient.observations.count == 4)
        let observations = mockFlagsClient.observations.map(\.0)
        #expect(observations[0].value == .string("value"))
        #expect(observations[0].valueType == "string")
        #expect(observations[1].value == .int(largeInteger))
        #expect(observations[1].valueType == "integer")
        #expect(observations[2].value == .double(3.25))
        #expect(observations[2].valueType == "double")
        #expect(observations[3].value == object)
        #expect(observations[3].valueType == "object")
    }

    @Test("The Datadog final hook preserves usable context when an attribute is unsupported")
    func finalHookPreservesUsableContextAroundUnsupportedAttribute() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: .bool(true), variant: "on", reason: "TARGETING_MATCH")
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(
                targetingKey: "user-1",
                structure: MutableStructure(attributes: [
                    "plan": .string("paid"),
                ])
            )
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)
        client.addHooks(UnsupportedAttributeApplicationHook())

        let details = client.getBooleanDetails(key: "test-flag", defaultValue: false)

        #expect(details.value)
        #expect(details.errorCode == nil)
        #expect(mockFlagsClient.observations.first?.0.doLog == true)
        let observedContext = try #require(mockFlagsClient.observations.first?.1)
        #expect(observedContext.targetingKey == "user-1")
        #expect(observedContext.attributes == ["plan": .string("paid")])
    }

    @Test("The Datadog final hook preserves every evaluation policy")
    func finalHookPreservesEvaluationPolicy() async throws {
        for policy in ["NONE", "ANONYMOUS", "PSEUDONYMOUS", "FULL"] {
            let mockFlagsClient = TelemetryFlagsClientMock()
            mockFlagsClient.evaluationsPolicy = policy
            mockFlagsClient.setupFlag(
                key: "test-flag",
                value: .bool(true),
                variant: "on",
                reason: "TARGETING_MATCH"
            )
            let provider = DatadogProvider(flagsClient: mockFlagsClient)
            await OpenFeatureAPI.shared.setProviderAndWait(
                provider: provider,
                initialContext: MutableContext(targetingKey: "user-1")
            )
            defer { OpenFeatureAPI.shared.clearProvider() }
            let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

            let result = client.getBooleanDetails(key: "test-flag", defaultValue: false)

            #expect(result.value == true)
            let observation = try #require(mockFlagsClient.observations.first?.0)
            for (key, value) in mockFlagsClient.emittedTelemetryMetadata {
                #expect(observation.flagMetadata[key] == value, "\(policy): \(key)")
            }
        }
    }

    @Test("The Datadog final hook preserves the raw cache verdict when the public exposure is filtered")
    func finalHookPreservesRawCacheVerdict() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        mockFlagsClient.publicExposureEligible = false
        mockFlagsClient.exposureCacheHit = true
        mockFlagsClient.setupFlag(
            key: "test-flag",
            value: .bool(true),
            variant: "on",
            reason: "TARGETING_MATCH"
        )
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(targetingKey: "user-1")
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

        _ = client.getBooleanDetails(key: "test-flag", defaultValue: false)

        let observation = try #require(mockFlagsClient.observations.first?.0)
        #expect(observation.doLog)
        #expect(observation.exposureCacheHit == true)
    }

    @Test("The provider preserves absent, miss, and hit cache verdicts")
    func providerPreservesTriStateCacheVerdict() async throws {
        for verdict in [Bool?.none, false, true] {
            do {
                defer { OpenFeatureAPI.shared.clearProvider() }
                let mockFlagsClient = TelemetryFlagsClientMock()
                mockFlagsClient.exposureCacheHit = verdict
                mockFlagsClient.setupFlag(
                    key: "test-flag",
                    value: .bool(true),
                    variant: "on",
                    reason: "TARGETING_MATCH"
                )
                let provider = DatadogProvider(flagsClient: mockFlagsClient)
                await OpenFeatureAPI.shared.setProviderAndWait(
                    provider: provider,
                    initialContext: MutableContext(targetingKey: "user-1")
                )
                let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

                let result = client.getBooleanDetails(key: "test-flag", defaultValue: false)

                #expect(
                    result.flagMetadata[DatadogProviderMetadata.exposureCacheHit]
                        == verdict.map(FlagMetadataValue.boolean)
                )
                let observation = try #require(mockFlagsClient.observations.first?.0)
                #expect(observation.exposureCacheHit == verdict)
            }
        }
    }

    @Test("The Datadog final hook observes the effective provider error and default")
    func finalHookObservesEffectiveErrorAndDefault() async throws {
        let mockFlagsClient = TelemetryFlagsClientMock()
        mockFlagsClient.evaluationError = .flagNotFound
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: provider,
            initialContext: MutableContext(targetingKey: "user-1")
        )
        defer { OpenFeatureAPI.shared.clearProvider() }
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)

        let result = client.getBooleanDetails(key: "missing", defaultValue: false)

        #expect(result.value == false)
        #expect(result.reason == Reason.error.rawValue)
        #expect(result.errorCode == .flagNotFound)
        let observation = try #require(mockFlagsClient.observations.first?.0)
        #expect(observation.value == .bool(false))
        #expect(observation.reason == Reason.error.rawValue)
        #expect(observation.errorCode == "FLAG_NOT_FOUND")
        #expect(!observation.doLog)
        #expect(observation.exposureCacheHit == nil)
    }

    @Test("Boolean flag evaluation")
    func booleanEvaluation() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.bool(true), variant: "test-variant", reason: "test-reason")
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        // When
        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: nil)

        // Then
        #expect(result.value == true)
        #expect(result.variant == "test-variant")
        #expect(result.reason == "test-reason")
    }

    @Test("String flag evaluation")
    func stringEvaluation() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.string("test-value"), variant: "test-variant", reason: "test-reason")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let result = try provider.getStringEvaluation(key: "test-flag", defaultValue: "default", context: nil)

        #expect(result.value == "test-value")
        #expect(result.variant == "test-variant")
        #expect(result.reason == "test-reason")
    }

    @Test("Integer flag evaluation")
    func integerEvaluation() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.int(42), variant: "test-variant", reason: "test-reason")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let result = try provider.getIntegerEvaluation(key: "test-flag", defaultValue: 0, context: nil)

        #expect(result.value == 42)
        #expect(result.variant == "test-variant")
        #expect(result.reason == "test-reason")
    }

    @Test("Double flag evaluation")
    func doubleEvaluation() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.double(3.14), variant: "test-variant", reason: "test-reason")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let result = try provider.getDoubleEvaluation(key: "test-flag", defaultValue: 0.0, context: nil)

        #expect(result.value == 3.14)
        #expect(result.variant == "test-variant")
        #expect(result.reason == "test-reason")
    }

    @Test("Direct provider integration")
    func directProviderIntegration() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-bool", value: AnyValue.bool(true), variant: "on", reason: "targeting_match")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        let result = try provider.getBooleanEvaluation(key: "test-bool", defaultValue: false, context: nil)

        #expect(result.value == true)
        #expect(result.variant == "on")
        #expect(result.reason == "targeting_match")
    }
}

@Suite("DatadogProvider Metadata & Configuration")
internal struct ProviderMetadataTests {
    @Test("Provider metadata")
    func providerMetadata() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        #expect(provider.metadata.name == "datadog")
    }

    @Test("Provider with mock client")
    func providerWithMockClient() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        #expect(provider.metadata.name == "datadog")
    }

    @Test("Provider with default constructor")
    func providerWithDefaultConstructor() async throws {
        let provider = DatadogProvider()
        #expect(provider.metadata.name == "datadog")

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: nil)
        #expect(result.value == false)
    }

    @Test("Empty metadata in evaluation results")
    func emptyMetadataInResults() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.bool(true), variant: "on", reason: "targeting_match")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = MutableContext(
            targetingKey: "user456",
            structure: MutableStructure(attributes: [
                "segment": Value.string("beta"),
                "plan": Value.string("pro"),
            ])
        )

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(result.value == true)
        #expect(result.variant == "on")
        #expect(result.reason == "targeting_match")
        #expect(result.flagMetadata.isEmpty)
    }
}

@Suite("DatadogProvider Context Management")
internal struct ContextManagementTests {
    @Test("Provider initialization with context")
    func providerInitializationWithContext() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = MutableContext(
            targetingKey: "user123",
            structure: MutableStructure(attributes: [
                "email": Value.string("test@example.com"),
                "age": Value.integer(25),
            ])
        )

        // When
        try await provider.initialize(initialContext: context)

        // Then
        #expect(mockFlagsClient.lastSetContext != nil)
        #expect(mockFlagsClient.lastSetContext?.targetingKey == "user123")
    }

    @Test("Initialize does not throw when state is stale")
    func initializeDoesNotThrowWhenStale() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = MutableContext(targetingKey: "user123")

        // When/Then
        try await provider.initialize(initialContext: context)
    }

    @Test("Initialization and context updates pass opaque credentials to the native SDK and support removal")
    func assignmentTokenContextUpdates() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let first = MutableContext(
            targetingKey: "subject",
            structure: MutableStructure(attributes: ["dd_assignment_token": .string("first-token")])
        )
        try await provider.initialize(initialContext: first)
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("first-token"))

        let replacement = MutableContext(
            targetingKey: "subject",
            structure: MutableStructure(attributes: ["dd_assignment_token": .string("replacement-token")])
        )
        try await provider.onContextSet(oldContext: first, newContext: replacement)
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("replacement-token"))

        try await provider.onContextSet(oldContext: replacement, newContext: MutableContext(targetingKey: "subject"))
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == nil)
    }

    @Test("Initialize throws when state is error")
    func initializeThrowsWhenError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = MutableContext(targetingKey: "user123")

        // When/Then
        await #expect(throws: FlagsError.self) {
            try await provider.initialize(initialContext: context)
        }
    }

    @Test("onContextSet accepts a same-subject stale fallback after an authorization rejection")
    func onContextSetDoesNotThrowForAuthorizationFallback() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        try await provider.onContextSet(oldContext: nil, newContext: MutableContext(targetingKey: "user123"))
    }

    @Test("onContextSet throws an authorization rejection without an eligible fallback")
    func onContextSetThrowsAuthorizationRejection() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        var thrownError: Error?
        do {
            try await provider.onContextSet(oldContext: nil, newContext: MutableContext(targetingKey: "user123"))
        } catch {
            thrownError = error
        }
        guard let flagsError = thrownError as? FlagsError, case .assignmentAuthorizationFailed = flagsError else {
            Issue.record("Expected an authorization rejection, got \(String(describing: thrownError))")
            return
        }
    }

    @Test("onContextSet does not throw when state is stale")
    func onContextSetDoesNotThrowWhenStale() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.timedOut)))
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let oldContext = MutableContext(targetingKey: "user123")
        let newContext = MutableContext(targetingKey: "user456")

        // When/Then
        try await provider.onContextSet(oldContext: oldContext, newContext: newContext)
    }

    @Test("onContextSet throws when state is error")
    func onContextSetThrowsWhenError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let oldContext = MutableContext(targetingKey: "user123")
        let newContext = MutableContext(targetingKey: "user456")

        // When/Then
        await #expect(throws: FlagsError.self) {
            try await provider.onContextSet(oldContext: oldContext, newContext: newContext)
        }
    }
}

@Suite("DatadogProvider through OpenFeatureAPI")
internal struct OpenFeatureAPITests {
    // Pins the OpenFeature 0.3.x behavior that the README and CHANGELOG describe, so an
    // OpenFeature upgrade that changes it fails here.
    @Test("Evaluations after a rejected context update return OpenFeature's own GENERAL error")
    func evaluationAfterRejectedContextUpdate() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "flag", value: AnyValue.bool(true), variant: "on", reason: "targeting_match")
        let api = OpenFeatureAPI()
        await api.setProviderAndWait(
            provider: DatadogProvider(flagsClient: mockFlagsClient),
            initialContext: MutableContext(targetingKey: "user123")
        )
        #expect(api.getProviderStatus() == .ready)

        // When
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        await api.setEvaluationContextAndWait(evaluationContext: MutableContext(targetingKey: "user456"))

        // Then
        #expect(api.getProviderStatus() == .error)
        let client = OpenFeatureClient(openFeatureApi: api, name: nil, version: nil)
        let details: FlagEvaluationDetails<Bool> = client.getDetails(key: "flag", defaultValue: false)
        #expect(details.value == false)
        #expect(details.errorCode == .general)
        #expect(details.errorMessage == "General error: unknown")
        #expect(details.reason == Reason.error.rawValue)
    }
}

@Suite("DatadogProvider State Events")
internal struct StateEventTests {
    @Test("observe() emits .ready when state transitions to ready")
    func observeEmitsReady() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)

        // Then
        #expect(receivedEvents.contains(.ready))
        _ = cancellable
    }

    @Test("observe() emits .stale when state transitions to stale")
    func observeEmitsStale() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        // Then
        #expect(receivedEvents.contains(.stale))
        _ = cancellable
    }

    @Test("observe() emits .error when state transitions to error")
    func observeEmitsError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.error)

        // Then
        #expect(receivedEvents.contains(where: {
            if case .error = $0 {
                return true
            } else {
                return false
            }
        }))
        _ = cancellable
    }

    @Test("observe() filters notReady and reconciling states")
    func observeFiltersNotReadyAndReconciling() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.notReady)
        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)

        // Then
        #expect(receivedEvents.isEmpty)
        _ = cancellable
    }

    @Test("observe() does not replay the nil seed for a filtered initial state")
    func observeSuppressesInitialNilForFilteredState() async throws {
        // Given a client whose current state maps to no event at subscription time
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.notReady)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        // When — capture the raw optional stream (unlike other tests, do NOT discard nil)
        var receivedEvents: [ProviderEvent?] = []
        let cancellable = provider.observe().sink { event in
            receivedEvents.append(event)
        }

        // Then — the seeded nil is not replayed for a filtered initial state
        #expect(receivedEvents.isEmpty)

        // And a subsequent real transition still flows through the filter
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        #expect(receivedEvents == [.ready])
        _ = cancellable
    }

    @Test("observe() emits full state transition sequence")
    func observeEmitsFullSequence() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        // Then
        #expect(receivedEvents.count == 2)
        #expect(receivedEvents[0] == .ready)
        #expect(receivedEvents[1] == .stale)
        _ = cancellable
    }

    @Test("observe() supports multiple concurrent observers")
    func observeSupportsMultipleObservers() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var events1: [ProviderEvent] = []
        var events2: [ProviderEvent] = []
        let cancellable1 = provider.observe().sink { event in
            if let event { events1.append(event) }
        }
        let cancellable2 = provider.observe().sink { event in
            if let event { events2.append(event) }
        }

        // When
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)

        // Then
        #expect(events1.contains(.ready))
        #expect(events2.contains(.ready))
        _ = cancellable1
        _ = cancellable2
    }

    @Test("observe() receives initial state on subscription")
    func observeReceivesInitialState() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        var receivedEvents: [ProviderEvent] = []

        // When
        let cancellable = provider.observe().sink { event in
            if let event { receivedEvents.append(event) }
        }

        // Then
        #expect(receivedEvents == [.ready])
        _ = cancellable
    }

    @Test("observe() removes listener on cancellation")
    func observeRemovesListenerOnCancel() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        // When: subscribing registers exactly one listener
        let cancellable = provider.observe().sink { _ in }
        #expect(mockFlagsClient.mockStateManager.listenerCount == 1)

        // Then: cancelling removes it via handleEvents(receiveCancel:)
        cancellable.cancel()
        #expect(mockFlagsClient.mockStateManager.listenerCount == 0)
    }
}
