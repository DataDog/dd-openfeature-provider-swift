/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import Combine
@_spi(Internal)
import DatadogFlags
import OpenFeature
@testable import DatadogOpenFeatureProvider

// MARK: - Shared Test Utilities

/// Mock DatadogFlags Client for Testing
internal class DatadogFlagsClientMock: FlagsClientProtocol {
    private struct FlagData {
        let value: AnyValue
        let variant: String?
        let reason: String?
        let allocationKey: String?
        let observeFullEvaluationData: Bool
    }

    private var flags: [String: FlagData] = [:]
    var lastSetContext: FlagsEvaluationContext?
    let mockStateManager = MockFlagsStateObservable()
    var setEvaluationContextResult: Result<Void, FlagsError> = .success(())
    /// When `true`, `setEvaluationContext` stores its completion in `pendingCompletions`
    /// instead of calling it, so tests can complete overlapping requests in any order.
    var holdsSetEvaluationContextCompletions = false
    private let pendingLock = NSLock()
    private var _pendingCompletions: [(Result<Void, FlagsError>) -> Void] = []

    var pendingCompletions: [(Result<Void, FlagsError>) -> Void] {
        pendingLock.withLock { _pendingCompletions }
    }

    var state: FlagsStateObservable { mockStateManager }

    func setupFlag(
        key: String,
        value: AnyValue,
        variant: String? = nil,
        reason: String? = nil,
        allocationKey: String? = nil,
        observeFullEvaluationData: Bool = false
    ) {
        flags[key] = FlagData(
            value: value,
            variant: variant,
            reason: reason,
            allocationKey: allocationKey,
            observeFullEvaluationData: observeFullEvaluationData
        )
    }

    func setEvaluationContext(_ context: FlagsEvaluationContext, completion: @escaping (Result<Void, FlagsError>) -> Void) {
        lastSetContext = context
        if holdsSetEvaluationContextCompletions {
            pendingLock.withLock { _pendingCompletions.append(completion) }
        } else {
            completion(setEvaluationContextResult)
        }
    }

    func getDetails<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        if let flag = flags[key] {
            if let value = convertAnyValueToType(flag.value, as: T.self) {
                var details = FlagDetails(
                    key: key,
                    value: value,
                    variant: flag.variant,
                    reason: flag.reason,
                    error: nil,
                    allocationKey: flag.allocationKey
                )
                details.observeFullEvaluationData = flag.observeFullEvaluationData
                return details
            }
        }
        return FlagDetails(
            key: key,
            value: defaultValue,
            variant: nil,
            reason: "default",
            error: nil
        )
    }

    private func convertAnyValueToType<T>(_ anyValue: AnyValue, as type: T.Type) -> T? {
        switch anyValue {
        case .bool(let bool) where T.self == Bool.self:
            return bool as? T
        case .string(let string) where T.self == String.self:
            return string as? T
        case .int(let int) where T.self == Int.self:
            return int as? T
        case .double(let double) where T.self == Double.self:
            return double as? T
        case _ where T.self == AnyValue.self:
            return anyValue as? T
        default:
            return nil
        }
    }
}

// MARK: - Mock State Observable

/// Mirrors production `FlagsStateManager`: listeners are held weakly and unchanged state
/// transitions are deduplicated, so tests exercise the same lifecycle and notification
/// semantics as the SDK rather than diverging behavior that could mask a production regression.
internal class MockFlagsStateObservable: FlagsStateObservable {
    /// Weak wrapper mirroring production's `WeakListener`, so a listener retained only by its
    /// subscription is released once that subscription goes away.
    private struct WeakListener {
        weak var value: FlagsStateListener?

        init(_ value: FlagsStateListener) {
            self.value = value
        }
    }

    private(set) var _currentState: FlagsClientState = .notReady
    private var listeners: [WeakListener] = []

    var currentState: FlagsClientState { _currentState }

    /// Number of live (non-deallocated) listeners. Used by tests to assert cleanup on cancel.
    var listenerCount: Int {
        listeners.filter { $0.value != nil }.count
    }

    func simulateStateChange(_ newState: FlagsClientState) {
        // Mirror production `FlagsStateManager.updateState`, which early-returns when the
        // state is unchanged.
        guard newState != _currentState else {
            return
        }
        _currentState = newState
        for weakListener in listeners {
            weakListener.value?.flagsStateDidChange(newState)
        }
    }

    func addListener(_ listener: FlagsStateListener) {
        listeners.removeAll { $0.value == nil }
        listeners.append(WeakListener(listener))
        listener.flagsStateDidChange(_currentState)
    }

    func removeListener(_ listener: FlagsStateListener) {
        listeners.removeAll { $0.value === listener || $0.value == nil }
    }
}

// MARK: - Provider Event Recorder

/// Records the events of `DatadogProvider.observe()`. `ProviderStatusTracker` delivers events
/// on its own queue, so tests wait for the events they expect.
internal final class ProviderEventRecorder {
    private let lock = NSLock()
    private var _events: [ProviderEvent] = []
    private var cancellable: AnyCancellable?

    var events: [ProviderEvent] {
        lock.withLock { _events }
    }

    init(_ provider: DatadogProvider) {
        cancellable = provider.observe().sink { [weak self] event in
            guard let self else {
                return
            }
            self.lock.withLock { self._events.append(event) }
        }
    }

    /// Waits until at least `count` events arrive, or until the timeout expires.
    @discardableResult
    func waitForEvents(count: Int, timeout: TimeInterval = 2) async throws -> [ProviderEvent] {
        let deadline = Date().addingTimeInterval(timeout)
        while events.count < count && Date() < deadline {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        return events
    }

    /// Lets queued deliveries arrive, for tests that expect no more events.
    func settle() async throws -> [ProviderEvent] {
        try await Task.sleep(nanoseconds: 50_000_000)
        return events
    }

    func cancel() {
        cancellable?.cancel()
    }
}
