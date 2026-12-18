/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// Copies the dd-sdk-ios 3.23.0 order for a context update after the first one: the state is
/// `.reconciling` at once, and listeners receive the outcome before the completion runs.
private final class NativeOrderFlagsClientMock: DatadogFlagsClientMock {
    var copiesNativeOrder = false
    var nativeOutcome: Result<Void, FlagsError> = .success(())

    override func setEvaluationContext(_ context: FlagsEvaluationContext, completion: @escaping (Result<Void, FlagsError>) -> Void) {
        guard copiesNativeOrder else {
            return super.setEvaluationContext(context, completion: completion)
        }
        mockStateManager.simulateStateChange(.reconciling)
        switch nativeOutcome {
        case .success:
            mockStateManager.simulateStateChange(.ready)
        case .failure:
            mockStateManager.simulateStateChange(.error)
        }
        completion(nativeOutcome)
    }
}

@Suite("DatadogProvider Native State Order")
internal struct NativeStateOrderTests {
    @Test("initialize with a context does not report the previous context's native state", arguments: [FlagsClientState.ready, .stale, .error])
    func initializeIgnoresPreviousContextState(_ previousState: FlagsClientState) async throws {
        // Given a shared native client that already reports a state for a previous context
        let mock = DatadogFlagsClientMock()
        mock.mockStateManager.simulateStateChange(previousState)
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let recorder = ProviderEventRecorder(provider)

        // When
        let initialization = Task {
            await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-b")).value
        }
        for _ in 0..<1_000 where mock.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        mock.mockStateManager.simulateStateChange(.reconciling)

        // Then nothing is reported while the update for the new context runs
        #expect(provider.status == .notReady)
        #expect(try await recorder.settle().isEmpty)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[0](.success(()))
        await initialization.value
        #expect(provider.status == .ready)
        #expect(try await recorder.settle() == [.ready()])
    }

    @Test("A context change sends reconciling and contextChanged, without a second ready")
    func contextChangeSendsOneOutcome() async throws {
        let mock = NativeOrderFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: nil).value
        let recorder = ProviderEventRecorder(provider)
        try await recorder.waitForEvents(count: 1)
        mock.copiesNativeOrder = true

        await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b")).value

        #expect(try await recorder.settle() == [.ready(), .reconciling(), .contextChanged()])
        #expect(provider.status == .ready)
    }

    @Test("A failed context change sends one error event, with details")
    func failedContextChangeSendsOneError() async throws {
        let mock = NativeOrderFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: nil).value
        let recorder = ProviderEventRecorder(provider)
        try await recorder.waitForEvents(count: 1)
        mock.copiesNativeOrder = true
        mock.nativeOutcome = .failure(.networkError(URLError(.notConnectedToInternet)))

        await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b")).value

        let events = try await recorder.settle()
        #expect(events.count == 3, "events: \(events)")
        guard case .error(let details?) = events.last else {
            Issue.record("Expected an error event with details, got \(events)")
            return
        }
        #expect(details.errorCode == .general)
        #expect(provider.status == .error)
    }

    @Test("A native ready without a provider context update is still forwarded")
    func nativeReadyWithoutContextUpdate() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mock)
        await provider.initialize(initialContext: nil).value
        mock.mockStateManager.simulateStateChange(.stale)
        mock.mockStateManager.simulateStateChange(.ready)
        let recorder = ProviderEventRecorder(provider)
        #expect(try await recorder.waitForEvents(count: 1) == [.ready()])
        #expect(provider.status == .ready)
    }

    @Test("initialize again on the same instance does not keep the previous context's status")
    func reinitializeSameInstance() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mock)
        mock.mockStateManager.simulateStateChange(.ready)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-a")).value
        #expect(provider.status == .ready)

        // OpenFeature 0.7.1 calls `initialize` again without `shutdown` for the same instance.
        mock.holdsSetEvaluationContextCompletions = true
        let second = Task {
            await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-b")).value
        }
        for _ in 0..<1_000 where mock.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        mock.mockStateManager.simulateStateChange(.reconciling)
        #expect(provider.status == .notReady)

        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[0](.success(()))
        await second.value
        #expect(provider.status == .ready)
    }

    @Test("shutdown during initialize ignores the late result")
    func shutdownDuringInitialize() async throws {
        let mock = DatadogFlagsClientMock()
        mock.holdsSetEvaluationContextCompletions = true
        let provider = DatadogProvider(flagsClient: mock)
        let recorder = ProviderEventRecorder(provider)
        let initialization = Task {
            await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-a")).value
        }
        for _ in 0..<1_000 where mock.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        await provider.shutdown().value
        await provider.shutdown().value
        mock.mockStateManager.simulateStateChange(.ready)
        mock.pendingCompletions[0](.success(()))
        await initialization.value

        #expect(provider.status == .notReady)
        #expect(try await recorder.settle().isEmpty)
    }

    @Test("A context update from before shutdown does not hold back native events after initialize")
    func shutdownDuringContextUpdate() async throws {
        let mock = DatadogFlagsClientMock()
        let provider = DatadogProvider(flagsClient: mock)
        mock.mockStateManager.simulateStateChange(.ready)
        await provider.initialize(initialContext: ImmutableContext(targetingKey: "user-a")).value
        #expect(provider.status == .ready)

        mock.holdsSetEvaluationContextCompletions = true
        let update = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-b")).value
        }
        for _ in 0..<1_000 where mock.pendingCompletions.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await provider.shutdown().value
        await provider.initialize(initialContext: nil).value
        #expect(provider.status == .ready)

        // A native refresh in the new lifecycle reports both of its states.
        mock.mockStateManager.simulateStateChange(.reconciling)
        #expect(provider.status == .reconciling)
        mock.mockStateManager.simulateStateChange(.ready)
        #expect(provider.status == .ready)

        // The old update completes. It must not change the count of the new lifecycle, so a
        // new update still reports its own outcome instead of the native `.ready`.
        mock.pendingCompletions[0](.success(()))
        await update.value
        let newUpdate = Task {
            await provider.onContextSet(oldContext: nil, newContext: ImmutableContext(targetingKey: "user-c")).value
        }
        for _ in 0..<1_000 where mock.pendingCompletions.count < 2 {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        mock.mockStateManager.simulateStateChange(.reconciling)
        mock.mockStateManager.simulateStateChange(.ready)
        #expect(provider.status == .reconciling)
        mock.pendingCompletions[1](.success(()))
        await newUpdate.value
        #expect(provider.status == .ready)
    }
}
