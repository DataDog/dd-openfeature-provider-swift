/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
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
        let context = ImmutableContext(targetingKey: "user123")

        // When/Then
        try await provider.initialize(initialContext: context)
    }

    @Test("Initialization and context updates pass opaque credentials to the native SDK and support removal")
    func assignmentTokenContextUpdates() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let first = ImmutableContext(
            targetingKey: "subject",
            structure: ImmutableStructure(attributes: ["dd_assignment_token": .string("first-token")])
        )
        try await provider.initialize(initialContext: first)
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("first-token"))

        let replacement = ImmutableContext(
            targetingKey: "subject",
            structure: ImmutableStructure(attributes: ["dd_assignment_token": .string("replacement-token")])
        )
        try await provider.onContextSet(oldContext: first, newContext: replacement)
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == .string("replacement-token"))

        try await provider.onContextSet(oldContext: replacement, newContext: ImmutableContext(targetingKey: "subject"))
        #expect(mockFlagsClient.lastSetContext?.attributes["dd_assignment_token"] == nil)
    }

    @Test("Initialize throws when state is error")
    func initializeThrowsWhenError() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.networkError(URLError(.notConnectedToInternet)))
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)
        let context = ImmutableContext(targetingKey: "user123")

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

        try await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user123"))
    }

    @Test("onContextSet throws an authorization rejection without an eligible fallback")
    func onContextSetThrowsAuthorizationRejection() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setEvaluationContextResult = .failure(.assignmentAuthorizationFailed)
        mockFlagsClient.mockStateManager.simulateStateChange(.error)
        let provider = DatadogProvider(flagsClient: mockFlagsClient)

        var thrownError: Error?
        do {
            try await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user123"))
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
        let oldContext = ImmutableContext(targetingKey: "user123")
        let newContext = ImmutableContext(targetingKey: "user456")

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
        let oldContext = ImmutableContext(targetingKey: "user123")
        let newContext = ImmutableContext(targetingKey: "user456")

        // When/Then
        await #expect(throws: FlagsError.self) {
            try await provider.onContextSet(oldContext: oldContext, newContext: newContext)
        }
    }
}

@Suite("DatadogProvider Overlapping Context Updates")
struct DatadogProviderOverlappingContextTests {
    /// Starts two context updates and waits until the mock holds both completions.
    private func startTwoContextUpdates(
        provider: DatadogProvider,
        mock: DatadogFlagsClientMock
    ) async throws -> (older: Task<Void, Error>, newer: Task<Void, Error>) {
        let older = Task {
            try await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-a"))
        }
        try await waitForPendingCompletions(mock, count: 1)
        let newer = Task {
            try await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b"))
        }
        try await waitForPendingCompletions(mock, count: 2)
        return (older, newer)
    }

    private func waitForPendingCompletions(_ mock: DatadogFlagsClientMock, count: Int) async throws {
        for _ in 0..<1_000 where mock.pendingCompletions.count < count {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(mock.pendingCompletions.count == count)
    }

    @Test("Older invalidResponse after a newer success does not throw")
    func olderInvalidResponseAfterNewerSuccessDoesNotThrow() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        try await newer.value
        mock.pendingCompletions[0](.failure(.invalidResponse))

        try await older.value
    }

    @Test("Older invalidResponse after a newer success does not throw while a third update reconciles")
    func olderInvalidResponseWhileThirdUpdateReconcilesDoesNotThrow() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        try await newer.value
        let newest = Task {
            try await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-c"))
        }
        try await waitForPendingCompletions(mock, count: 3)
        mock.mockStateManager.simulateStateChange(.reconciling)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        try await older.value
        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[2](.success(()))
        try await newest.value
    }

    @Test("Older invalidResponse throws when no newer request succeeded")
    func olderInvalidResponseWithoutNewerSuccessThrows() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await #expect(throws: FlagsError.self) {
            try await older.value
        }
        mock.pendingCompletions[1](.success(()))
        try await newer.value
    }

    @Test("Older invalidResponse throws when the client is not ready")
    func olderInvalidResponseWhenNotReadyThrows() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        try await newer.value
        mock.mockStateManager.simulateStateChange(.error)
        mock.pendingCompletions[0](.failure(.invalidResponse))

        await #expect(throws: FlagsError.self) {
            try await older.value
        }
    }

    @Test("Older non-invalidResponse failure after a newer success throws")
    func olderOtherFailureAfterNewerSuccessThrows() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let (older, newer) = try await startTwoContextUpdates(provider: provider, mock: mock)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[1](.success(()))
        try await newer.value
        mock.pendingCompletions[0](.failure(.invalidContext))

        await #expect(throws: FlagsError.self) {
            try await older.value
        }
    }
}

@Suite("DatadogProvider through OpenFeatureAPI")
internal struct OpenFeatureAPITests {
    // Pins the OpenFeature 0.5.x behavior that the README and CHANGELOG describe, so an
    // OpenFeature upgrade that changes it fails here.
    @Test("Evaluations after a rejected context update return OpenFeature's own GENERAL error")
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
        #expect(details.value == false)
        #expect(details.errorCode == .general)
        #expect(details.errorMessage == "General error: unknown")
        #expect(details.reason == Reason.error.rawValue)
    }

    // OpenFeature 0.5.0 serializes `initialize` and `onContextSet` calls (open-feature/swift-sdk#84).
    // The provider still handles overlapping direct calls, but `OpenFeatureAPI` no longer makes them.
    @Test("OpenFeatureAPI does not overlap context updates")
    func contextUpdatesDoNotOverlap() async throws {
        // Given
        let mockFlagsClient = DatadogFlagsClientMock()
        let api = OpenFeatureAPI()
        await api.setProviderAndWait(provider: DatadogProvider(flagsClient: mockFlagsClient))
        mockFlagsClient.holdsSetEvaluationContextCompletions = true

        // When
        let first = Task { await api.setEvaluationContextAndWait(evaluationContext: ImmutableContext(targetingKey: "user-a")) }
        try await waitForPendingCompletions(mockFlagsClient, count: 1)
        let second = Task { await api.setEvaluationContextAndWait(evaluationContext: ImmutableContext(targetingKey: "user-b")) }
        try await Task.sleep(nanoseconds: 50_000_000)

        // Then
        #expect(mockFlagsClient.pendingCompletions.count == 1)
        mockFlagsClient.mockStateManager.simulateStateChange(.ready)
        mockFlagsClient.pendingCompletions[0](.success(()))
        await first.value
        try await waitForPendingCompletions(mockFlagsClient, count: 2)
        #expect(mockFlagsClient.lastSetContext?.targetingKey == "user-b")
        mockFlagsClient.pendingCompletions[1](.success(()))
        await second.value
        #expect(api.getProviderStatus() == .ready)
    }

    private func waitForPendingCompletions(_ mock: DatadogFlagsClientMock, count: Int) async throws {
        for _ in 0..<1_000 where mock.pendingCompletions.count < count {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(mock.pendingCompletions.count == count)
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
        #expect(receivedEvents.contains(.ready()))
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
        #expect(receivedEvents.contains(.stale()))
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
        #expect(receivedEvents == [.ready()])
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
        #expect(receivedEvents[0] == .ready())
        #expect(receivedEvents[1] == .stale())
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
        #expect(events1.contains(.ready()))
        #expect(events2.contains(.ready()))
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
        #expect(receivedEvents == [.ready()])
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
