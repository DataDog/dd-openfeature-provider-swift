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
    public let hooks: [any Hook]
    public let metadata: ProviderMetadata

    private let flagsClient: FlagsClientProtocol

    public init(
        name: String = FlagsClient.defaultName,
        core: DatadogCoreProtocol = CoreRegistry.default
    ) {
        let flagsClient = FlagsClient.create(name: name, in: core)
        self.flagsClient = flagsClient
        self.metadata = DatadogProviderMetadata()
        self.hooks = [DatadogTelemetryHook(flagsClient: flagsClient)]
    }

    /// Internal initializer for testing purposes only
    internal init(flagsClient: FlagsClientProtocol) {
        self.flagsClient = flagsClient
        self.metadata = DatadogProviderMetadata()
        self.hooks = [DatadogTelemetryHook(flagsClient: flagsClient)]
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
        return try await withCheckedThrowingContinuation { [flagsClient] continuation in
            flagsClient.setEvaluationContext(context) { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    // Reading `state.currentState` here relies on a load-bearing ordering
                    // guarantee: upstream `FlagsRepository.setEvaluationContext` updates the
                    // state (to `.stale` or `.error`) *before* invoking this failure
                    // completion. Verified against dd-sdk-ios 3.11.0. A refactor on either side
                    // that reorders the state update relative to the callback would silently
                    // break this check.
                    //
                    // This also assumes context-set calls do not overlap: `currentState` is
                    // global to the client, so a concurrent `setEvaluationContext` could leave
                    // it reflecting the other call's outcome. OpenFeature serializes context
                    // changes, so this holds in practice.
                    if flagsClient.state.currentState == .stale {
                        // The client fell back to cached flags, so treat the context change as
                        // a success and surface staleness via `observe()` (matches Android).
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    public func getBooleanEvaluation(
        key: String,
        defaultValue: Bool,
        context: EvaluationContext?
    ) throws -> ProviderEvaluation<Bool> {
        let result = evaluate(key: key, defaultValue: defaultValue)
        return ProviderEvaluation(result)
    }

    public func getStringEvaluation(
        key: String,
        defaultValue: String,
        context: EvaluationContext?
    ) throws -> ProviderEvaluation<String> {
        let result = evaluate(key: key, defaultValue: defaultValue)
        return ProviderEvaluation(result)
    }

    public func getIntegerEvaluation(
        key: String,
        defaultValue: Int64,
        context: EvaluationContext?
    ) throws -> ProviderEvaluation<Int64> {
        let result = evaluate(key: key, defaultValue: Int(defaultValue))
        return ProviderEvaluation(result)
    }

    public func getDoubleEvaluation(
        key: String,
        defaultValue: Double,
        context: EvaluationContext?
    ) throws -> ProviderEvaluation<Double> {
        let result = evaluate(key: key, defaultValue: defaultValue)
        return ProviderEvaluation(result)
    }

    public func getObjectEvaluation(
        key: String,
        defaultValue: Value,
        context: EvaluationContext?
    ) throws -> ProviderEvaluation<Value> {
        let defaultAnyValue = try AnyValue(defaultValue)
        let result = evaluate(key: key, defaultValue: defaultAnyValue)
        return ProviderEvaluation(result)
    }

    /// Resolves through the native SPI without observation. The provider-owned final hook observes exactly once.
    private func evaluate<T>(
        key: String,
        defaultValue: T
    ) -> FlagDetailsWithExposure<T> where T: Equatable, T: FlagValue {
        guard let result = (flagsClient as? FlagsClientInternal)?.resolveDetails(
            key: key,
            defaultValue: defaultValue
        ) else {
            return FlagDetailsWithExposure(
                details: flagsClient.getDetails(key: key, defaultValue: defaultValue),
                exposure: FlagExposureDecision(
                    isExposure: false,
                    isCacheHit: false,
                    targetingKey: nil,
                    features: [:]
                )
            )
        }
        return result
    }
}

internal struct DatadogProviderMetadata: ProviderMetadata {
    static let providerName = "datadog"
    static let allocationKey = "allocationKey"
    static let extendedEvaluationDetails = "__dd_extended_evaluation_details"
    static let evaluatedAtMs = "__dd_eval_timestamp_ms"
    static let observeFullEvaluationData = "__dd_observe_full_evaluation_data"
    static let evaluationTelemetryOptedOut = "__dd_evaluation_telemetry_opted_out"
    static let doLog = "__dd_do_log"
    static let serialID = "__dd_split_serial_id"
    static let targetingRuleKey = "__dd_targeting_rule_key"
    static let exposureCacheHit = "__dd_exposure_cache_hit"
    static let valueType = "variationType"
    static let publicHookFeaturePrefix = "__dd_feature."
    static let exposureFeaturePrefix = "__dd_exposure_feature."
    static let evaluationFeaturePrefix = "__dd_evaluation_feature."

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
            .ready
        case .stale:
            .stale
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
