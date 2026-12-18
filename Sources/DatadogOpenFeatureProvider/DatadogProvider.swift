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

    /// Owns the OpenFeature `status` and the events that `observe()` publishes.
    private let statusTracker = ProviderStatusTracker()
    /// Guards every property below and serializes every status change, so that native state
    /// callbacks and context-update completions cannot interleave.
    private let eventLock = NSLock()
    /// Forwards native state changes after `initialize` starts. The provider retains it, because
    /// the native client holds listeners weakly.
    private var stateListener: ProviderStateListener?
    /// `true` while `initialize` runs and no newer context update has started.
    private var isInitializing = false
    /// Increases on each `shutdown`. Work that started before a shutdown does not change the status.
    private var lifecycleGeneration: UInt64 = 0
    /// `true` while `addListener` replays the native state that existed before `initialize`
    /// applied its context. That state can describe a previous context.
    private var ignoresNativeStateReplay = false
    /// Identifies the newest context update. Only the newest update reports an outcome: the native
    /// client installs an older request only when it is for the newest context, and it can report
    /// success for an older request that it did not install.
    private var newestRequestID: UInt64 = 0
    /// `true` until the newest context update completes. Its completion reports the outcome, so the
    /// provider does not forward the native `.ready` or `.error` meanwhile.
    private var isNewestRequestPending = false
    /// `true` after the newest context update failed because the provider cannot convert the
    /// context. The native client never received that context and still serves the previous
    /// subject, so evaluations fail with `INVALID_CONTEXT` until the next context update.
    private var isNewestContextUnconvertible = false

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

    public var status: ProviderStatus {
        statusTracker.status
    }

    public func initialize(initialContext: EvaluationContext?) -> Future<Void, Never> {
        Future { [self] promise in
            let (generation, requestID) = eventLock.withLock { () -> (UInt64, UInt64?) in
                isInitializing = true
                guard initialContext != nil else {
                    return (lifecycleGeneration, nil)
                }
                // A status from an earlier context does not describe this one.
                statusTracker.reset()
                return (lifecycleGeneration, beginRequestLocked())
            }
            startObservingNativeState(ignoringReplay: initialContext != nil)
            guard let initialContext, let requestID else {
                // Without a context, the native client has nothing to fetch. Report ready, as
                // provider 0.3.0 did, unless the native state already set a status.
                finishInitializing(with: .ready(), generation: generation, requestID: nil, onlyIfNotReady: true)
                promise(.success(()))
                return
            }
            setEvaluationContext(initialContext) { outcome in
                self.finishInitializing(with: Self.event(for: outcome, onSuccess: .ready()), generation: generation, requestID: requestID, outcome: outcome)
                promise(.success(()))
            }
        }
    }

    public func onContextSet(oldContext: EvaluationContext?, newContext: EvaluationContext) -> Future<Void, Never> {
        Future { [self] promise in
            let (generation, requestID) = eventLock.withLock {
                isInitializing = false
                return (lifecycleGeneration, beginRequestLocked())
            }
            setEvaluationContext(newContext) { outcome in
                self.finishContextUpdate(with: Self.event(for: outcome, onSuccess: .contextChanged()), generation: generation, requestID: requestID, outcome: outcome)
                promise(.success(()))
            }
        }
    }

    /// Stops reporting native state and returns the status to `.notReady`.
    ///
    /// The native Flags client is shared by name, so the provider does not reset it. Context
    /// updates that are still in flight finish, but they do not change the status.
    public func shutdown() -> Future<Void, Never> {
        Future { [self] promise in
            let listener: ProviderStateListener? = eventLock.withLock {
                lifecycleGeneration += 1
                isInitializing = false
                isNewestRequestPending = false
                isNewestContextUnconvertible = false
                statusTracker.reset()
                defer { stateListener = nil }
                return stateListener
            }
            listener.map { flagsClient.state.removeListener($0) }
            promise(.success(()))
        }
    }

    private func beginRequestLocked() -> UInt64 {
        newestRequestID += 1
        isNewestRequestPending = true
        isNewestContextUnconvertible = false
        return newestRequestID
    }

    private enum ContextUpdateOutcome {
        /// The native client reported success. For the newest request, it installed assignments
        /// for the context.
        case updated
        /// The provider cannot convert the context, so the native client did not receive it.
        case unconvertible(Error)
        /// The native client serves stale assignments: the fetch failed and it kept cached
        /// assignments, or it installed a response older than `staleAfter`.
        case staleFallback
        case failed(Error)
    }

    private static func event(for outcome: ContextUpdateOutcome, onSuccess: ProviderEvent) -> ProviderEvent {
        switch outcome {
        case .updated:
            return onSuccess
        case .staleFallback:
            return .stale()
        case .failed(let error), .unconvertible(let error):
            return .error(eventDetails(for: error))
        }
    }

    private func setEvaluationContext(
        _ context: EvaluationContext,
        completion: @escaping (ContextUpdateOutcome) -> Void
    ) {
        let ddContext: FlagsEvaluationContext
        do {
            ddContext = try FlagsEvaluationContext(context)
        } catch {
            completion(.unconvertible(error))
            return
        }
        flagsClient.setEvaluationContext(ddContext) { [flagsClient] result in
            switch result {
            case .success:
                // With `Flags.Configuration.staleAfter`, dd-sdk-ios 3.24.0 can install a slow
                // response with the state `.stale`.
                completion(flagsClient.state.currentState == .stale ? .staleFallback : .updated)
            case .failure(let error):
                // Reading `state.currentState` relies on an ordering guarantee: in dd-sdk-ios
                // 3.24.0, `FlagsRepository.setEvaluationContext` sets any new state before it
                // calls the failure completion. A failure does not always change the state, for
                // example after an older success for the same context installed assignments. A
                // change to that order would break this check. Only the newest request reports
                // its outcome.
                completion(flagsClient.state.currentState == .stale ? .staleFallback : .failed(error))
            }
        }
    }

    // MARK: - Status and events

    private func startObservingNativeState(ignoringReplay: Bool) {
        let listener: ProviderStateListener? = eventLock.withLock {
            guard stateListener == nil else {
                return nil
            }
            let listener = ProviderStateListener(provider: self)
            stateListener = listener
            ignoresNativeStateReplay = ignoringReplay
            return listener
        }
        guard let listener else {
            return
        }
        // `addListener` calls back at once with the current native state. With an initial
        // context, that state can belong to a previous context, so the provider ignores it.
        flagsClient.state.addListener(listener)
        eventLock.withLock { ignoresNativeStateReplay = false }
    }

    private func finishInitializing(
        with event: ProviderEvent?,
        generation: UInt64,
        requestID: UInt64?,
        outcome: ContextUpdateOutcome? = nil,
        onlyIfNotReady: Bool = false
    ) {
        eventLock.withLock {
            guard generation == lifecycleGeneration else {
                return
            }
            if let requestID {
                // A newer context update reports the outcome.
                guard requestID == newestRequestID else {
                    return
                }
                isNewestRequestPending = false
                isNewestContextUnconvertible = outcome.map(Self.isUnconvertible) ?? false
            }
            isInitializing = false
            guard let event, !onlyIfNotReady || statusTracker.status == .notReady else {
                return
            }
            sendLocked(event)
        }
    }

    fileprivate func nativeStateDidChange(_ state: FlagsClientState, from listener: ProviderStateListener) {
        eventLock.withLock {
            // Ignore a callback that arrives after `shutdown` removed this listener, and the
            // replay of a previous context's state.
            guard listener === stateListener, !ignoresNativeStateReplay else {
                return
            }
            // While the newest context update runs, its completion reports the outcome with
            // details. The native `.ready` or `.error` would duplicate it.
            let contextUpdateReportsOutcome = isNewestRequestPending
            // The native state describes the previous context, which the native client still serves.
            guard !isNewestContextUnconvertible else {
                return
            }
            switch state {
            case .notReady:
                // OpenFeature has no event for this state.
                break
            case .reconciling:
                // `initialize` reports the first fetch as a status change from `.notReady`.
                // `.reconciling` describes a change of context after that.
                if !isInitializing && statusTracker.status != .notReady {
                    sendLocked(.reconciling())
                }
            case .ready:
                if !contextUpdateReportsOutcome {
                    sendLocked(.ready())
                }
            case .stale:
                sendLocked(.stale())
            case .error:
                // `FlagsClientState` carries no error payload, so this event has no code or
                // message. A failed context update sends an event with details.
                if !contextUpdateReportsOutcome {
                    sendLocked(.error())
                }
            }
        }
    }

    private func finishContextUpdate(with event: ProviderEvent, generation: UInt64, requestID: UInt64, outcome: ContextUpdateOutcome) {
        eventLock.withLock {
            // An update that started before a `shutdown`, or that a newer update replaced, does
            // not change the status.
            guard generation == lifecycleGeneration, requestID == newestRequestID else {
                return
            }
            isNewestRequestPending = false
            isNewestContextUnconvertible = Self.isUnconvertible(outcome)
            if case .contextChanged = event, statusTracker.status == .notReady {
                // This update replaced the context of an `initialize` that has not reported yet.
                sendLocked(.ready())
            } else {
                sendLocked(event)
            }
        }
    }

    private static func isUnconvertible(_ outcome: ContextUpdateOutcome) -> Bool {
        if case .unconvertible = outcome {
            return true
        }
        return false
    }

    private func throwIfContextIsUnconvertible() throws {
        if eventLock.withLock({ isNewestContextUnconvertible }) {
            throw OpenFeatureError.invalidContextError
        }
    }

    /// Sends `event` unless it repeats the current status without new details. The native state
    /// and the context-update completion often report the same transition.
    private func sendLocked(_ event: ProviderEvent) {
        switch (event, statusTracker.status) {
        case (.ready(nil), .ready), (.stale(nil), .stale), (.reconciling(nil), .reconciling), (.error(nil), .error):
            return
        default:
            statusTracker.send(event)
        }
    }

    private static func eventDetails(for error: Error) -> ProviderEventDetails {
        let errorCode: ErrorCode
        switch error {
        case OpenFeatureError.valueNotConvertableError:
            // The provider cannot convert an attribute of the evaluation context.
            errorCode = .invalidContext
        case let error as OpenFeatureError:
            errorCode = error.errorCode()
        case FlagsError.invalidContext:
            errorCode = .invalidContext
        default:
            errorCode = .general
        }
        return ProviderEventDetails(message: String(describing: error), errorCode: errorCode)
    }

    // MARK: - Evaluation

    public func getBooleanEvaluation(key: String, defaultValue: Bool, context: EvaluationContext?) throws -> ProviderEvaluation<Bool> {
        try throwIfContextIsUnconvertible()
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getStringEvaluation(key: String, defaultValue: String, context: EvaluationContext?) throws -> ProviderEvaluation<String> {
        try throwIfContextIsUnconvertible()
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getIntegerEvaluation(key: String, defaultValue: Int64, context: EvaluationContext?) throws -> ProviderEvaluation<Int64> {
        try throwIfContextIsUnconvertible()
        let details = evaluate(key: key, defaultValue: Int(defaultValue))
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getDoubleEvaluation(key: String, defaultValue: Double, context: EvaluationContext?) throws -> ProviderEvaluation<Double> {
        try throwIfContextIsUnconvertible()
        let details = evaluate(key: key, defaultValue: defaultValue)
        try details.throwIfError()
        return ProviderEvaluation(details)
    }

    public func getObjectEvaluation(key: String, defaultValue: Value, context: EvaluationContext?) throws -> ProviderEvaluation<Value> {
        try throwIfContextIsUnconvertible()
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
    /// Publishes provider events. A new subscriber first receives an event for the current
    /// status, unless the status is `.notReady` (OpenFeature Requirement 5.3.3).
    public func observe() -> AnyPublisher<ProviderEvent, Never> {
        statusTracker.observe()
    }
}

private final class ProviderStateListener: FlagsStateListener {
    // The provider owns the listener. A weak reference prevents a retain cycle.
    private weak var provider: DatadogProvider?

    init(provider: DatadogProvider) {
        self.provider = provider
    }

    func flagsStateDidChange(_ newState: FlagsClientState) {
        provider?.nativeStateDidChange(newState, from: self)
    }
}
