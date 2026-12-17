/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import OpenFeature
import Combine
@_spi(Internal)
import DatadogFlags
import DatadogInternal

public class DatadogProvider: FeatureProvider {
    public let hooks: [any Hook] = []
    public let metadata: ProviderMetadata

    private let flagsClient: FlagsClientProtocol
    private let contextLock = NSLock()
    private var contextRequestID: UInt64 = 0
    private var successfulContextRequestID: UInt64 = 0

    public init(
        name: String = FlagsClient.defaultName,
        core: DatadogCoreProtocol = CoreRegistry.default
    ) {
        self.flagsClient = FlagsClient.create(name: name, in: core)
        self.metadata = DatadogProviderMetadata()
    }

    /// Creates a provider whose native Flags client uses the given configuration.
    ///
    /// An existing native client with the same name keeps its original configuration.
    ///
    /// - Parameters:
    ///   - configuration: The configuration for the native Flags client.
    ///   - name: A unique native client name. Defaults to the default Flags client name.
    ///   - core: The Datadog SDK core. Defaults to the shared instance.
    public init(
        configuration: FlagsClient.Configuration,
        name: String = FlagsClient.defaultName,
        core: DatadogCoreProtocol = CoreRegistry.default
    ) {
        self.flagsClient = FlagsClient.create(configuration: configuration, name: name, in: core)
        self.metadata = DatadogProviderMetadata()
    }

    /// Internal initializer for testing purposes only
    internal init(flagsClient: FlagsClientProtocol) {
        self.flagsClient = flagsClient
        self.metadata = DatadogProviderMetadata()
    }

    public func initialize(initialContext: EvaluationContext?) async throws {
        if let context = initialContext {
            let ddContext = try FlagsEvaluationContext(context)
            try await setEvaluationContextAsync(ddContext)
        }
    }

    public func onContextSet(oldContext: EvaluationContext?, newContext: EvaluationContext) async throws {
        let ddContext = try FlagsEvaluationContext(newContext)
        try await setEvaluationContextAsync(ddContext)
    }

    private func setEvaluationContextAsync(_ context: FlagsEvaluationContext) async throws {
        let requestID = contextLock.withLock {
            contextRequestID += 1
            return contextRequestID
        }
        return try await withCheckedThrowingContinuation { [flagsClient] continuation in
            flagsClient.setEvaluationContext(context) { result in
                switch result {
                case .success:
                    self.contextLock.withLock {
                        self.successfulContextRequestID = max(self.successfulContextRequestID, requestID)
                    }
                    continuation.resume()
                case .failure(let error):
                    // Reading `state.currentState` here relies on a load-bearing ordering
                    // guarantee: upstream `FlagsRepository.setEvaluationContext` updates the
                    // state (to `.stale` or `.error`) *before* invoking this failure
                    // completion. Verified against dd-sdk-ios 3.11.0 and, for subject-authorization
                    // rejections, 3.23.0. A refactor on either side
                    // that reorders the state update relative to the callback would silently
                    // break this check.
                    //
                    // This also assumes context-set calls do not overlap: `currentState` is
                    // global to the client, so a concurrent `setEvaluationContext` could leave
                    // it reflecting the other call's outcome. Since OpenFeature 0.5.0, each
                    // `OpenFeatureAPI` instance serializes `initialize` and context changes, but
                    // direct callers of `onContextSet`, other `OpenFeatureAPI` instances, and other
                    // users of the same native client can still overlap and read each other's
                    // outcome here. The superseded `invalidResponse` branch below
                    // handles one such case. Tracked in FFL-3904.
                    let state = flagsClient.state.currentState
                    if state == .stale {
                        // The client fell back to cached flags, so treat the context change as
                        // a success and surface staleness via `observe()` (matches Android).
                        continuation.resume()
                    } else if case .invalidResponse = error,
                              state == .ready || state == .reconciling,
                              self.isSuperseded(requestID) {
                        // The native SDK reports `invalidResponse` for a response that a newer
                        // request already replaced. A newer context update succeeded, so this
                        // older failure must not move the OpenFeature provider to `.error`.
                        // The client is `.ready`, or `.reconciling` when a third update is in
                        // flight. That third update reports its own outcome.
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private func isSuperseded(_ requestID: UInt64) -> Bool {
        contextLock.withLock { requestID < successfulContextRequestID }
    }

    public func getBooleanEvaluation(key: String, defaultValue: Bool, context: EvaluationContext?) throws -> ProviderEvaluation<Bool> {
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getStringEvaluation(key: String, defaultValue: String, context: EvaluationContext?) throws -> ProviderEvaluation<String> {
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getIntegerEvaluation(key: String, defaultValue: Int64, context: EvaluationContext?) throws -> ProviderEvaluation<Int64> {
        let details = evaluate(key: key, defaultValue: Int(defaultValue))
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getDoubleEvaluation(key: String, defaultValue: Double, context: EvaluationContext?) throws -> ProviderEvaluation<Double> {
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getObjectEvaluation(key: String, defaultValue: Value, context: EvaluationContext?) throws -> ProviderEvaluation<Value> {
        let defaultAnyValue = try AnyValue(defaultValue)
        let details = evaluate(key: key, defaultValue: defaultAnyValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    /// Evaluates through the native client and records the exposure decision for ``ExposureHook``.
    private func evaluate<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        guard let result = (flagsClient as? FlagsClientInternal)?.getDetailsWithExposure(key: key, defaultValue: defaultValue) else {
            return flagsClient.getDetails(key: key, defaultValue: defaultValue)
        }
        var details = result.details
        if result.exposure.isExposure || !result.exposure.features.isEmpty,
           let id = ExposureDecisionStore.record(result.exposure) {
            details.flagMetadata[DatadogProviderMetadata.decisionID] = .int(Int(id))
        }
        return details
    }
}

internal struct DatadogProviderMetadata: ProviderMetadata {
    static let providerName = "datadog"
    static let allocationKey = "allocationKey"
    /// Identifies the evaluation's exposure decision for ``ExposureHook``, with the Android provider's key.
    static let decisionID = "__dd_exposure_decision"

    let name: String? = Self.providerName
}

extension DatadogProvider: EventPublisher {
    public func observe() -> AnyPublisher<ProviderEvent?, Never> {
        Deferred { [flagsClient] in
            // Seed a `CurrentValueSubject` and let `addListener` populate the initial value.
            // `addListener` synchronously calls `flagsStateDidChange` with the current state,
            // so the initial event is captured atomically with listener registration.
            //
            // Reading `currentState` separately and using `.prepend` instead would open a
            // race: if the state changed between that read and `addListener`, the prepended
            // snapshot would be stale while the listener's immediate callback would be dropped
            // (no subscriber yet), leaving the subscriber stuck on the wrong state until the
            // next transition.
            //
            // Delivers the initial state on subscription per OpenFeature Requirement 5.3.3.
            //
            // The `nil` seed is filtered out below. When the current state maps to no event
            // (`.notReady`/`.reconciling`), `addListener` sends nothing, so the subject still
            // holds its seed; dropping `nil` avoids replaying a spurious non-event to new
            // subscribers during startup. The listener only ever forwards mapped, non-nil
            // events, so `nil` uniquely identifies the unpopulated seed.
            //
            // `listener` is retained solely by the subscription, via the `handleEvents` cancel
            // closure below (the client holds it weakly). When the subscriber cancels or
            // releases the subscription, the listener is removed and deallocated.
            let subject = CurrentValueSubject<ProviderEvent?, Never>(nil)
            let listener = ProviderStateListener(subject: subject)
            flagsClient.state.addListener(listener)
            return subject
                .filter { $0 != nil }
                .handleEvents(receiveCancel: {
                    flagsClient.state.removeListener(listener)
                })
        }
        .eraseToAnyPublisher()
    }

    fileprivate static func mapStateToEvent(_ state: FlagsClientState) -> ProviderEvent? {
        switch state {
        case .notReady, .reconciling:
            nil
        case .ready:
            .ready()
        case .stale:
            .stale()
        case .error:
            // `FlagsClientState` carries no error payload, so the emitted `.error` event
            // intentionally has no code or message.
            .error()
        }
    }
}

private final class ProviderStateListener: FlagsStateListener {
    private let subject: CurrentValueSubject<ProviderEvent?, Never>

    init(subject: CurrentValueSubject<ProviderEvent?, Never>) {
        self.subject = subject
    }

    func flagsStateDidChange(_ newState: FlagsClientState) {
        if let event = DatadogProvider.mapStateToEvent(newState) {
            subject.send(event)
        }
    }
}
