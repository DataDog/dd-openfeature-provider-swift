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

    /// Owns the OpenFeature `status` and the events that `observe()` publishes.
    private let statusTracker = ProviderStatusTracker()
    /// Guards `stateListener`, `isInitializing`, `lifecycleGeneration`, `ignoresNativeStateReplay`,
    /// and `pendingContextUpdates`, and serializes every status change, so that native state
    /// callbacks and context-update completions cannot interleave.
    private let eventLock = NSLock()
    /// Forwards native state changes after `initialize` starts. The provider retains it, because
    /// the native client holds listeners weakly.
    private var stateListener: ProviderStateListener?
    private var isInitializing = false
    /// Increases on each `shutdown`. Work that started before a shutdown does not change the status.
    private var lifecycleGeneration: UInt64 = 0
    /// `true` while `addListener` replays the native state that existed before `initialize`
    /// applied its context. That state can describe a previous context.
    private var ignoresNativeStateReplay = false
    /// The number of `onContextSet` updates of the current lifecycle that have not completed.
    /// Their completions report the outcome, so the provider does not forward the native `.ready`
    /// or `.error` meanwhile. `shutdown` resets it, because older updates report nothing.
    private var pendingContextUpdates = 0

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
            let generation = eventLock.withLock {
                isInitializing = true
                if initialContext != nil {
                    // A status from an earlier context does not describe this one.
                    statusTracker.reset()
                }
                return lifecycleGeneration
            }
            startObservingNativeState(ignoringReplay: initialContext != nil)
            guard let initialContext else {
                // Without a context, the native client has nothing to fetch. Report ready, as
                // provider 0.3.0 did, unless the native state already set a status.
                finishInitializing(with: .ready(), generation: generation, onlyIfNotReady: true)
                promise(.success(()))
                return
            }
            setEvaluationContext(initialContext) { outcome in
                switch outcome {
                case .updated:
                    self.finishInitializing(with: .ready(), generation: generation)
                case .staleFallback:
                    self.finishInitializing(with: .stale(), generation: generation)
                case .superseded:
                    self.finishInitializing(with: nil, generation: generation)
                case .failed(let error):
                    self.finishInitializing(with: .error(Self.eventDetails(for: error)), generation: generation)
                }
                promise(.success(()))
            }
        }
    }

    public func onContextSet(oldContext: EvaluationContext?, newContext: EvaluationContext) -> Future<Void, Never> {
        Future { [self] promise in
            let generation = eventLock.withLock {
                pendingContextUpdates += 1
                return lifecycleGeneration
            }
            setEvaluationContext(newContext) { outcome in
                switch outcome {
                case .updated:
                    self.finishContextUpdate(with: .contextChanged(), generation: generation)
                case .staleFallback:
                    self.finishContextUpdate(with: .stale(), generation: generation)
                case .superseded:
                    // A newer update succeeded and reported its own outcome.
                    self.finishContextUpdate(with: nil, generation: generation)
                case .failed(let error):
                    self.finishContextUpdate(with: .error(Self.eventDetails(for: error)), generation: generation)
                }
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
                pendingContextUpdates = 0
                statusTracker.reset()
                defer { stateListener = nil }
                return stateListener
            }
            listener.map { flagsClient.state.removeListener($0) }
            promise(.success(()))
        }
    }

    private enum ContextUpdateOutcome {
        /// The native client installed assignments for the context.
        case updated
        /// The fetch failed, and the native client kept serving cached assignments.
        case staleFallback
        /// The fetch failed after a newer context update succeeded.
        case superseded
        case failed(Error)
    }

    private func setEvaluationContext(
        _ context: EvaluationContext,
        completion: @escaping (ContextUpdateOutcome) -> Void
    ) {
        let ddContext: FlagsEvaluationContext
        do {
            ddContext = try FlagsEvaluationContext(context)
        } catch {
            completion(.failed(error))
            return
        }
        let requestID = contextLock.withLock {
            contextRequestID += 1
            return contextRequestID
        }
        flagsClient.setEvaluationContext(ddContext) { [flagsClient] result in
            switch result {
            case .success:
                self.contextLock.withLock {
                    self.successfulContextRequestID = max(self.successfulContextRequestID, requestID)
                }
                completion(.updated)
            case .failure(let error):
                // Reading `state.currentState` relies on an ordering guarantee: in dd-sdk-ios
                // 3.23.0, `FlagsRepository.setEvaluationContext` sets the state (`.stale` or
                // `.error`) before it calls the failure completion, for fetch failures, the
                // initialization timeout, and invalid contexts. A change to that order would
                // break this check.
                //
                // `currentState` is global to the native client. Since OpenFeature 0.6.0,
                // `OpenFeatureAPI` does not wait for an `onContextSet` future before it starts
                // the next one, so overlapping updates can read each other's outcome here. The
                // superseded branch below handles a failure that a newer success replaced.
                let state = flagsClient.state.currentState
                if state == .stale {
                    // The client fell back to cached flags, so the provider stays usable with
                    // status `.stale`.
                    completion(.staleFallback)
                } else if state == .ready || state == .reconciling,
                          self.isSuperseded(requestID) {
                    // A newer context update succeeded. The native SDK does not change its
                    // state for the failure of an older request (for example `invalidResponse`
                    // for a replaced response, or a late network error), so this failure must
                    // not move the OpenFeature provider to `.error`. The client is `.ready`, or
                    // `.reconciling` when a third update is in flight. That third update
                    // reports its own outcome.
                    completion(.superseded)
                } else {
                    completion(.failed(error))
                }
            }
        }
    }

    private func isSuperseded(_ requestID: UInt64) -> Bool {
        contextLock.withLock { requestID < successfulContextRequestID }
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

    private func finishInitializing(with event: ProviderEvent?, generation: UInt64, onlyIfNotReady: Bool = false) {
        eventLock.withLock {
            guard generation == lifecycleGeneration else {
                return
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
            // While an `onContextSet` update runs, its completion reports `.contextChanged` or
            // a detailed `.error`. The native `.ready` or `.error` would duplicate it.
            let contextUpdateReportsOutcome = pendingContextUpdates > 0 && !isInitializing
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

    private func finishContextUpdate(with event: ProviderEvent?, generation: UInt64) {
        eventLock.withLock {
            // An update that started before a `shutdown` does not change the status or the
            // count of the current lifecycle.
            guard generation == lifecycleGeneration else {
                return
            }
            pendingContextUpdates -= 1
            guard let event else {
                return
            }
            sendLocked(event)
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
