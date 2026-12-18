/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import Combine
import OpenFeature
import DatadogFlags
import DatadogInternal
@testable import DatadogOpenFeatureProvider

// MARK: - DatadogProvider Integration Tests

@Suite("DatadogProvider Flag Evaluation")
internal struct FlagEvaluationTests {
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

    @Test("Every evaluation type forwards exactly consent and allocation metadata", arguments: [false, true])
    func evaluationMetadataForEveryType(consent: Bool) throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "bool-flag", value: AnyValue.bool(true), allocationKey: "alloc", observeFullEvaluationData: consent)
        mockFlagsClient.setupFlag(key: "string-flag", value: AnyValue.string("on"), allocationKey: "alloc", observeFullEvaluationData: consent)
        mockFlagsClient.setupFlag(key: "int-flag", value: AnyValue.int(42), allocationKey: "alloc", observeFullEvaluationData: consent)
        mockFlagsClient.setupFlag(key: "double-flag", value: AnyValue.double(3.14), allocationKey: "alloc", observeFullEvaluationData: consent)
        mockFlagsClient.setupFlag(
            key: "object-flag",
            value: AnyValue.dictionary(["enabled": .bool(true)]),
            allocationKey: "alloc",
            observeFullEvaluationData: consent
        )

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let expected: [String: FlagMetadataValue] = [
            "__dd_observe_full_evaluation_data": .boolean(consent),
            "allocationKey": .string("alloc"),
        ]

        #expect(try provider.getBooleanEvaluation(key: "bool-flag", defaultValue: false, context: nil).flagMetadata == expected)
        #expect(try provider.getStringEvaluation(key: "string-flag", defaultValue: "", context: nil).flagMetadata == expected)
        #expect(try provider.getIntegerEvaluation(key: "int-flag", defaultValue: 0, context: nil).flagMetadata == expected)
        #expect(try provider.getDoubleEvaluation(key: "double-flag", defaultValue: 0.0, context: nil).flagMetadata == expected)
        #expect(try provider.getObjectEvaluation(key: "object-flag", defaultValue: .null, context: nil).flagMetadata == expected)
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

        #expect(throws: OpenFeatureError.providerNotReadyError) {
            try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: nil)
        }
    }

    @Test("Empty metadata in evaluation results")
    func emptyMetadataInResults() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "test-flag", value: AnyValue.bool(true), variant: "on", reason: "targeting_match")

        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = ImmutableContext(
            targetingKey: "user456",
            structure: ImmutableStructure(attributes: [
                "segment": Value.string("beta"),
                "plan": Value.string("pro"),
            ])
        )

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(result.value == true)
        #expect(result.variant == "on")
        #expect(result.reason == "targeting_match")
        #expect(result.flagMetadata == ["__dd_observe_full_evaluation_data": .boolean(false)])
    }
}

@Suite("DatadogProvider Context Management")
internal struct ContextManagementTests {
    @Test("Provider initialization with context")
    func providerInitializationWithContext() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = ImmutableContext(
            targetingKey: "user123",
            structure: ImmutableStructure(attributes: [
                "email": Value.string("test@example.com"),
                "age": Value.integer(25),
            ])
        )
        #expect(provider.status == .notReady)

        // When
        await provider.initialize(initialContext: context).value

        // Then
        #expect(mockFlagsClient.lastSetContext != nil)
        #expect(mockFlagsClient.lastSetContext?.targetingKey == "user123")
        #expect(provider.status == .ready)
    }

    @Test("Initialization without context reports ready")
    func initializationWithoutContext() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        await provider.initialize(initialContext: nil).value

        #expect(mockFlagsClient.lastSetContext == nil)
        #expect(provider.status == .ready)
    }

    @Test("Initialization without context keeps a native stale status")
    func initializationWithoutContextKeepsNativeStatus() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        await provider.initialize(initialContext: nil).value

        #expect(provider.status == .stale)
    }

    @Test("Initialize reports stale when the native client falls back to cached flags")
    func initializeReportsStaleFallback() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = ImmutableContext(targetingKey: "user123")

        // When
        await provider.initialize(initialContext: context).value

        // Then
        #expect(provider.status == .stale)
    }

    @Test("Initialization and context updates pass opaque credentials to the native SDK and support removal")
    func assignmentTokenContextUpdates() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let first = ImmutableContext(
            targetingKey: "subject",
            structure: ImmutableStructure(attributes: ["dd_assignment_token": .string("first-token")])
        )
        await provider.initialize(initialContext: first).value
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("first-token"))

        let replacement = ImmutableContext(
            targetingKey: "subject",
            structure: ImmutableStructure(attributes: ["dd_assignment_token": .string("replacement-token")])
        )
        await provider.onContextSet(oldContext: first, newContext: replacement).value
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("replacement-token"))

        await provider.onContextSet(oldContext: replacement, newContext: ImmutableContext(targetingKey: "subject")).value
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == nil)
        #expect(provider.status == .ready)
    }

    @Test("Initialize reports an error event with details when the native update fails")
    func initializeReportsError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)
        let context = ImmutableContext(targetingKey: "user123")

        // When
        await provider.initialize(initialContext: context).value

        // Then
        #expect(provider.status == .error)
        // The native `.error` that `addListener` replays predates this context, so only the
        // event with details arrives.
        _ = try await recorder.waitForEvents(count: 1)
        let events = try await recorder.settle()
        #expect(events.count == 1)
        guard case .error(let details?) = events.last else {
            Issue.record("Expected an error event with details, got \(events)")
            return
        }
        #expect(details.errorCode == .general)
        #expect(details.message?.contains("networkError") == true)
    }

    @Test("Initialize reports invalid context for a context the provider cannot convert")
    func initializeReportsUnconvertibleContext() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)
        let context = ImmutableContext(
            targetingKey: "user123",
            structure: ImmutableStructure(attributes: ["date": .date(Date())])
        )

        await provider.initialize(initialContext: context).value

        #expect(mockFlagsClient.lastSetContext == nil)
        #expect(provider.status == .error)
        let events = try await recorder.waitForEvents(count: 1)
        guard case .error(let details?) = events.first else {
            Issue.record("Expected an error event with details, got \(events)")
            return
        }
        #expect(details.errorCode == .invalidContext)
        #expect(details.message == "Could not convert value")
    }

    @Test("onContextSet accepts a same-subject stale fallback after an authorization rejection")
    func onContextSetAcceptsAuthorizationFallback() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user123")).value
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user123")).value

        #expect(provider.status == .stale)
    }

    @Test("onContextSet reports an authorization rejection without an eligible fallback")
    func onContextSetReportsAuthorizationRejection() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user123")).value
        let recorder = ProviderEventRecorder(provider)
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.error)

        await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user123")).value

        #expect(provider.status == .error)
        // Replay of `.ready`, the native `.error`, then the failed update with details.
        let events = try await recorder.waitForEvents(count: 3)
        guard case .error(let details?) = events.last else {
            Issue.record("Expected an error event with details, got \(events)")
            return
        }
        #expect(details.errorCode == .general)
        #expect(details.message == "assignmentAuthorizationFailed")
    }

    @Test("onContextSet reports stale when the native client falls back to cached flags")
    func onContextSetReportsStaleFallback() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user123")).value
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.timedOut)))
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        // When
        await provider.onContextSet(
            oldContext: ImmutableContext(targetingKey: "user123"),
            newContext: ImmutableContext(targetingKey: "user456")
        ).value

        // Then
        #expect(provider.status == .stale)
    }

    @Test("onContextSet reports an error when the native update fails")
    func onContextSetReportsError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user123")).value
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.error)

        // When
        await provider.onContextSet(
            oldContext: ImmutableContext(targetingKey: "user123"),
            newContext: ImmutableContext(targetingKey: "user456")
        ).value

        // Then
        #expect(provider.status == .error)
    }

    @Test("A successful onContextSet sends contextChanged")
    func onContextSetSendsContextChanged() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user123")).value
        let recorder = ProviderEventRecorder(provider)

        await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user456")).value

        let events = try await recorder.waitForEvents(count: 2)
        #expect(events == [.ready(), .contextChanged()])
        #expect(provider.status == .ready)
    }
}

@Suite("DatadogProvider Overlapping Context Updates")
struct DatadogProviderOverlappingContextTests {
    /// Starts two context updates and waits until the mock holds both completions.
    private func startTwoContextUpdates(
        provider: DatadogProvider,
        mock: DatadogFlagsClientMock
    ) async throws -> (older: Task<Void, Never>, newer: Task<Void, Never>) {
        let older = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-a")).value
        }
        try await waitForPendingCompletions(mock, count: 1)
        let newer = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b")).value
        }
        try await waitForPendingCompletions(mock, count: 2)
        return (older, newer)
    }

    private func waitForPendingCompletions(_ mock: DatadogFlagsClientMock, count: Int) async throws {
        for _ in 0..<1_000 where mock.pendingCompletions.count < count {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        try #require(mock.pendingCompletions.count == count)
    }

    /// Returns a provider that finished `initialize` and holds later context-update completions.
    private func initializedProvider(_ mock: DatadogFlagsClientMock) async -> DatadogProvider {
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: nil).value
        mock.holdsSetEvaluationContextCompletions = true
        return provider
    }

    @Test("Older invalidResponse after a newer success keeps the provider ready")
    func olderInvalidResponseAfterNewerSuccessKeepsReady() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        await newer.value
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await older.value
        #expect(provider.status == .ready)
    }

    @Test("Older invalidResponse after a newer success keeps reconciling while a third update runs")
    func olderInvalidResponseWhileThirdUpdateReconcilesKeepsReconciling() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        await newer.value
        let newest = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-c")).value
        }
        try await waitForPendingCompletions(mock, count: 3)
        mock.mockStateManager.simulateStateChange(.reconciling)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await older.value
        #expect(provider.status == .reconciling)
        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[2](.success(()))
        await newest.value
        #expect(provider.status == .ready)
    }

    @Test("Older failure while a newer request runs reports nothing; the newer request reports")
    func olderFailureWhileNewerRunsReportsNothing() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await older.value
        #expect(provider.status == .ready)
        mock.pendingCompletions[1](.success(()))
        await newer.value
        #expect(provider.status == .ready)
    }

    @Test("Older invalidResponse reports an error when the client is not ready")
    func olderInvalidResponseWhenNotReadyReportsError() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        await newer.value
        mock.mockStateManager.simulateStateChange(.error)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await older.value
        #expect(provider.status == .error)
    }

    @Test("Older network failure after a newer success keeps the provider ready")
    func olderNetworkFailureAfterNewerSuccessKeepsReady() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        await newer.value
        // dd-sdk-ios does not change its state for the failure of an older request.
        mock.pendingCompletions[0](.failure(.networkError(URLError(.timedOut))))

        await older.value
        #expect(provider.status == .ready)
    }

    @Test("Older success after a newer failure keeps the newer failure's status")
    func olderSuccessAfterNewerFailureKeepsError() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.error)
        mock.pendingCompletions[1](.failure(.networkError(URLError(.notConnectedToInternet))))
        await newer.value
        #expect(provider.status == .error)

        mock.pendingCompletions[0](.success(()))
        await older.value
        #expect(provider.status == .error)
    }

    @Test("Older success after a newer stale fallback keeps stale")
    func olderSuccessAfterNewerStaleKeepsStale() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.stale)
        mock.pendingCompletions[1](.failure(.networkError(URLError(.notConnectedToInternet))))
        await newer.value
        #expect(provider.status == .stale)

        mock.pendingCompletions[0](.success(()))
        await older.value
        #expect(provider.status == .stale)
    }

    @Test("after an unconvertible context update, evaluations do not serve the previous subject")
    func unconvertibleContextDoesNotServePreviousSubject() async throws {
        let mock = DatadogFlagsClientMock()
        mock.setupFlag(key: "flag", value: AnyValue.bool(true), variant: "on", reason: "TARGETING_MATCH")
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-0")).value
        let bad = ImmutableContext(targetingKey: "user-1", structure: ImmutableStructure(attributes: ["signup": .date(Date())]))
        await provider.onContextSet(oldContext: nil, newContext: bad).value
        #expect(provider.status == .error)
        #expect(mock.lastSetContext?.targetingKey == "user-0", "native never saw user-1")
        #expect(throws: (any Error).self) { _ = try provider.getBooleanEvaluation(key: "flag", defaultValue: false, context: bad) }
    }

    @Test("an unconvertible newest context keeps error when an older update then succeeds")
    func unconvertibleNewestKeepsErrorAfterOlderSuccess() async throws {
        let mock = DatadogFlagsClientMock()
        mock.setupFlag(key: "flag", value: AnyValue.bool(true), variant: "on", reason: "TARGETING_MATCH")
        let provider = await initializedProvider(mock)
        let older = Task { await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-a")).value }
        try await waitForPendingCompletions(mock, count: 1)
        let bad = ImmutableContext(targetingKey: "user-b", structure: ImmutableStructure(attributes: ["signup": .date(Date())]))
        await provider.onContextSet(oldContext: nil, newContext: bad).value
        #expect(provider.status == .error)
        mock.mockStateManager.simulateStateChange(.ready)   // native installs user-a, its latest request
        mock.pendingCompletions[0](.success(()))
        await older.value
        #expect(provider.status == .error)
        #expect(throws: (any Error).self) { _ = try provider.getBooleanEvaluation(key: "flag", defaultValue: false, context: bad) }
    }

    @Test("a successful context update that native installs as stale reports stale")
    func successfulStaleRefreshKeepsStale() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = await initializedProvider(mock)
        let recorder = ProviderEventRecorder(provider)
        try await recorder.waitForEvents(count: 1)
        let update = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b")).value
        }
        try await waitForPendingCompletions(mock, count: 1)
        mock.mockStateManager.simulateStateChange(.reconciling)
        mock.mockStateManager.simulateStateChange(.stale)
        mock.pendingCompletions[0](.success(()))
        await update.value
        #expect(provider.status == .stale)
        #expect(try await recorder.settle() == [.ready(), .reconciling(), .stale()])
    }
}

@Suite("DatadogProvider through OpenFeatureAPI")
internal struct OpenFeatureAPITests {
    // Pins the OpenFeature 0.6.x behavior that the README and CHANGELOG describe, so an
    // OpenFeature upgrade that changes it fails here.
    @Test("Evaluations after a rejected context update reach the provider")
    func evaluationAfterRejectedContextUpdate() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "flag", value: AnyValue.bool(true), variant: "on", reason: "targeting_match")
        let api = OpenFeatureAPI()
        await api.setProviderAndWait(
            provider: DatadogProvider(flagsClient: mockFlagsClient),
            initialContext: ImmutableContext(targetingKey: "user123")
        )
        #expect(api.getProviderStatus() == .ready)

        // When
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        await api.setEvaluationContextAndWait(evaluationContext: ImmutableContext(targetingKey: "user456"))

        // Then
        #expect(api.getProviderStatus() == .error)
        let client = OpenFeatureClient(openFeatureApi: api, name: nil, version: nil)
        let details: FlagEvaluationDetails<Bool> = client.getDetails(key: "flag", defaultValue: false)
        // OpenFeature 0.6.0 removed its status gate. The mock still has the flag, so the
        // evaluation returns it. The native client returns `.general` for a rejected subject.
        #expect(details.value == true)
        #expect(details.errorCode == nil)
    }

    @Test("Evaluations while stale return cached values")
    func evaluationWhileStale() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "flag", value: AnyValue.bool(true), variant: "on", reason: "CACHED")
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.timedOut)))
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let api = OpenFeatureAPI()

        await api.setProviderAndWait(
            provider: DatadogProvider(flagsClient: mockFlagsClient),
            initialContext: ImmutableContext(targetingKey: "user123")
        )

        #expect(api.getProviderStatus() == .stale)
        let details = api.getClient().getBooleanDetails(key: "flag", defaultValue: false)
        #expect(details.value == true)
        #expect(details.errorCode == nil)
    }

    // OpenFeature 0.5.0 delivered `observe()` events inside its `stateQueue`, so a handler that
    // called back into `OpenFeatureAPI` crashed. OpenFeature 0.7.1 delivers them on its own queue.
    @Test("An observe() handler can call back into OpenFeatureAPI while a provider is set")
    func observerCallsBackDuringSetProvider() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        let api = OpenFeatureAPI()
        let lock = NSLock()
        var statuses: [ProviderStatus] = []
        let cancellable = api.observe().sink { _ in
            let status = api.getProviderStatus()
            lock.withLock { statuses.append(status) }
        }

        await api.setProviderAndWait(provider: DatadogProvider(flagsClient: mockFlagsClient))
        for _ in 0..<1_000 where lock.withLock({ statuses.isEmpty }) {
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        #expect(lock.withLock { !statuses.isEmpty })
        cancellable.cancel()
    }
}

@Suite("DatadogProvider State Events")
internal struct StateEventTests {
    /// Returns a provider whose `initialize` started observing the native state.
    private func observingProvider(_ mock: DatadogFlagsClientMock) async -> DatadogProvider {
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: nil).value
        return provider
    }

    @Test("Status is notReady before initialize, even when the native client is ready")
    func statusIsNotReadyBeforeInitialize() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        #expect(provider.status == .notReady)
        #expect(try await recorder.settle().isEmpty)
        #expect(mockFlagsClient.mockStateManager.listenerCount == 0)
    }

    @Test("observe() emits .stale when state transitions to stale")
    func observeEmitsStale() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        #expect(try await recorder.waitForEvents(count: 2) == [.ready(), .stale()])
        #expect(provider.status == .stale)
    }

    @Test("observe() emits .error when state transitions to error")
    func observeEmitsError() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        mockFlagsClient.mockStateManager.simulateStateChange(.error)

        #expect(try await recorder.waitForEvents(count: 2) == [.ready(), .error()])
        #expect(provider.status == .error)
    }

    @Test("observe() emits .reconciling after initialization")
    func observeEmitsReconciling() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        mockFlagsClient.mockStateManager.simulateStateChange(.notReady)

        #expect(try await recorder.waitForEvents(count: 2) == [.ready(), .reconciling()])
        #expect(try await recorder.settle().count == 2)
        #expect(provider.status == .reconciling)
    }

    @Test("Native reconciling during initialization does not change the status")
    func reconcilingDuringInitialization() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        let initialization = Task { await provider.initialize(initialContext: ImmutableContext(targetingKey: "user")).value }
        for _ in 0..<1_000 where mockFlagsClient.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        #expect(provider.status == .notReady)
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        mockFlagsClient.pendingCompletions[0](.success(()))
        await initialization.value

        #expect(try await recorder.waitForEvents(count: 1) == [.ready()])
        #expect(try await recorder.settle() == [.ready()])
    }

    @Test("observe() emits the full state transition sequence without repeats")
    func observeEmitsFullSequence() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        let recorder = ProviderEventRecorder(provider)

        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        mockFlagsClient.mockStateManager.simulateStateChange(.reconciling)
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        let events = try await recorder.waitForEvents(count: 5)
        #expect(events == [.ready(), .reconciling(), .ready(), .reconciling(), .stale()])
    }

    @Test("observe() supports multiple concurrent observers")
    func observeSupportsMultipleObservers() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        let recorder1 = ProviderEventRecorder(provider)
        let recorder2 = ProviderEventRecorder(provider)

        mockFlagsClient.mockStateManager.simulateStateChange(.stale)

        #expect(try await recorder1.waitForEvents(count: 2) == [.ready(), .stale()])
        #expect(try await recorder2.waitForEvents(count: 2) == [.ready(), .stale()])
    }

    @Test("observe() replays the current status on subscription")
    func observeReplaysCurrentStatus() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        let provider = await observingProvider(mockFlagsClient)

        let recorder = ProviderEventRecorder(provider)

        #expect(try await recorder.waitForEvents(count: 1) == [.stale()])
        #expect(try await recorder.settle() == [.stale()])
    }

    @Test("The provider registers one native listener and releases it with the provider")
    func providerRegistersOneListener() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        var provider: DatadogProvider? = await observingProvider(mockFlagsClient)
        await provider?.initialize(initialContext: nil).value
        let recorder = provider.map(ProviderEventRecorder.init)
        #expect(mockFlagsClient.mockStateManager.listenerCount == 1)

        recorder?.cancel()
        provider = nil

        #expect(mockFlagsClient.mockStateManager.listenerCount == 0)
    }

    @Test("shutdown returns the status to notReady and ignores later native and update results")
    func shutdownResetsStatus() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = await observingProvider(mockFlagsClient)
        mockFlagsClient.holdsSetEvaluationContextCompletions = true
        let update = Task { await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user")).value }
        for _ in 0..<1_000 where mockFlagsClient.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        await provider.shutdown().value
        #expect(provider.status == .notReady)
        #expect(mockFlagsClient.mockStateManager.listenerCount == 0)
        mockFlagsClient.mockStateManager.simulateStateChange(.stale)
        mockFlagsClient.pendingCompletions[0](.success(()))
        await update.value
        #expect(provider.status == .notReady)

        // The provider can be registered again.
        mockFlagsClient.holdsSetEvaluationContextCompletions = false
        await provider.initialize(initialContext: nil).value
        #expect(provider.status == .stale)
    }

    @Test("OpenFeatureAPI shuts down a replaced provider")
    func apiShutsDownReplacedProvider() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let api = OpenFeatureAPI()
        await api.setProviderAndWait(provider: provider)
        #expect(provider.status == .ready)

        await api.clearProviderAndWait()

        #expect(provider.status == .notReady)
    }
}
