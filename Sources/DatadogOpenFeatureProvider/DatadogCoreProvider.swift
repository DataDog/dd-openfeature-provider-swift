/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import Combine
import OpenFeature
@_spi(Internal)
import DatadogFlags
import DatadogInternal

/// An OpenFeature provider that evaluates a ``FlagsConfiguration`` that the app supplies, like the browser SDK's
/// `DatadogCoreProvider`.
///
/// The provider makes no request. Give it a configuration that you fetched or saved, with ``setConfiguration(_:)``,
/// before or after you set it with OpenFeature:
///
/// ```swift
/// let provider = DatadogCoreProvider()
/// provider.setConfiguration(FlagsConfiguration.fromString(savedConfiguration))
/// await OpenFeatureAPI.shared.setProviderAndWait(provider: provider, initialContext: context)
/// let enabled = OpenFeatureAPI.shared.getClient().getBooleanValue(key: "new-checkout", defaultValue: false)
/// ```
///
/// A precomputed configuration serves the context that it was fetched for. Rules serve any context.
///
/// When `Flags.enable()` ran before the provider was created, the provider sends exposures, evaluation events and RUM
/// flag evaluations, as `Flags.Configuration` enables them. Repeat exposures follow the browser SDK's rule.
///
/// OpenFeature Swift 0.3.1 does not update the provider status from provider events. Set the configuration before
/// OpenFeature initializes the provider: if `initialize` fails, evaluations return an error until the next context change.
public final class DatadogCoreProvider: FeatureProvider {
    /// The options of the provider, like the browser's `DatadogCoreProviderConfiguration`.
    public struct Configuration {
        /// Enables the per-subject opt-out from evaluation telemetry with `dd_evaluation_telemetry_opt_out`.
        ///
        /// When enabled, boolean `true` in the context stops evaluation events and RUM flag evaluations. Exposures are
        /// still sent, and the attribute remains available to targeting. Default: `false`.
        public var enableEvaluationTelemetryOptOutParameter: Bool

        /// How the subject's `dd_experimentation_opt_out_at` applies. Default: `.disabled`.
        ///
        /// Use the same mode for ``FlagsConfiguration/fetchPrecomputed(context:experimentationOptOutMode:core:)``.
        public var experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode

        /// Creates the options.
        /// - Parameters:
        ///   - enableEvaluationTelemetryOptOutParameter: Enables the opt-out with `dd_evaluation_telemetry_opt_out`.
        ///   - experimentationOptOutMode: How the subject's `dd_experimentation_opt_out_at` applies.
        public init(
            enableEvaluationTelemetryOptOutParameter: Bool = false,
            experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled
        ) {
            self.enableEvaluationTelemetryOptOutParameter = enableEvaluationTelemetryOptOutParameter
            self.experimentationOptOutMode = experimentationOptOutMode
        }
    }

    /// The provider has no hooks: it tracks each evaluation when it resolves it.
    public let hooks: [any Hook] = []
    /// The provider name, `datadog-core`, as in the browser.
    public let metadata: ProviderMetadata = DatadogCoreProviderMetadata()

    private let events: EventHandler
    private let evaluator: FlagsCoreEvaluator
    private let telemetryPolicy: EvaluationTelemetryPolicy
    private let tracker: FlagsTracking?

    /// Creates a provider without a configuration.
    /// - Parameters:
    ///   - configuration: The options of the provider.
    ///   - core: The Datadog SDK instance. Its `Flags.enable()` must run first for the provider to track evaluations.
    public convenience init(configuration: Configuration = .init(), core: DatadogCoreProtocol = CoreRegistry.default) {
        self.init(configuration: configuration, tracker: Flags.tracker(in: core))
    }

    internal init(configuration: Configuration, tracker: FlagsTracking?) {
        let events = EventHandler()
        self.events = events
        self.tracker = tracker
        self.telemetryPolicy = EvaluationTelemetryPolicy(enabled: configuration.enableEvaluationTelemetryOptOutParameter)
        self.evaluator = FlagsCoreEvaluator(experimentationOptOutMode: configuration.experimentationOptOutMode) { event in
            events.send(DatadogCoreProvider.providerEvent(event))
        }
    }

    /// The installed configuration, like the browser's `getConfiguration`.
    /// - Returns: The configuration, or `nil` before the first ``setConfiguration(_:)``.
    public func getConfiguration() -> FlagsConfiguration? {
        evaluator.configuration.map(FlagsConfiguration.init(configuration:))
    }

    /// Installs a configuration, like the browser's `setConfiguration`. It replaces the previous one, also when it carries
    /// an error.
    ///
    /// With a context set, the provider emits an error when the configuration cannot serve the context. Otherwise it emits
    /// `ready` the first time it can serve it, then `configurationChanged`.
    /// - Parameter configuration: The configuration.
    public func setConfiguration(_ configuration: FlagsConfiguration) {
        evaluator.setConfiguration(configuration.configuration)
    }

    public func initialize(initialContext: EvaluationContext?) async throws {
        try setContext(initialContext)
        // As the browser's provider awaits its shared cache: evaluations cannot run before the saved exposures load.
        if let tracker {
            await withCheckedContinuation { continuation in
                tracker.loadExposureCache { continuation.resume() }
            }
        }
    }

    public func onContextSet(oldContext: EvaluationContext?, newContext: EvaluationContext) async throws {
        try setContext(newContext)
    }

    public func getBooleanEvaluation(key: String, defaultValue: Bool, context: EvaluationContext?) throws -> ProviderEvaluation<Bool> {
        try resolve(key: key, defaultValue: defaultValue, context: context) { $0 }
    }

    public func getStringEvaluation(key: String, defaultValue: String, context: EvaluationContext?) throws -> ProviderEvaluation<String> {
        try resolve(key: key, defaultValue: defaultValue, context: context) { $0 }
    }

    public func getIntegerEvaluation(key: String, defaultValue: Int64, context: EvaluationContext?) throws -> ProviderEvaluation<Int64> {
        try resolve(key: key, defaultValue: Int(defaultValue), context: context) { Int64($0) }
    }

    public func getDoubleEvaluation(key: String, defaultValue: Double, context: EvaluationContext?) throws -> ProviderEvaluation<Double> {
        try resolve(key: key, defaultValue: defaultValue, context: context) { $0 }
    }

    public func getObjectEvaluation(key: String, defaultValue: Value, context: EvaluationContext?) throws -> ProviderEvaluation<Value> {
        try resolve(key: key, defaultValue: try AnyValue(defaultValue), context: context) { Value($0) }
    }

    // MARK: - Context

    /// The browser's `initialize` and `onContextChange` checks: an error for a context that the configuration cannot
    /// serve, as the browser's `toOpenFeatureError` picks it.
    private func setContext(_ context: EvaluationContext?) throws {
        let context = try Self.targetingContext(context)
        telemetryPolicy.setContext(context)
        do {
            try evaluator.setContext(context)
        } catch let error as FlagsCoreEvaluator.ConfigurationError {
            throw Self.openFeatureError(error)
        }
    }

    /// The context without the reserved `dd_assignment_token`, as the browser's `extractAssignmentToken` gives it.
    /// Without a context, the browser's empty context: OpenFeature Swift has no unset targeting key, only an empty one.
    private static func targetingContext(_ context: EvaluationContext?) throws -> FlagsEvaluationContext {
        guard let context else {
            return FlagsEvaluationContext(targetingKey: "")
        }
        let converted = try FlagsEvaluationContext(context)
        return FlagsEvaluationContext(
            targetingKey: converted.targetingKey,
            attributes: converted.attributes.filter { $0.key != "dd_assignment_token" }
        )
    }

    private static func openFeatureError(_ error: FlagsCoreEvaluator.ConfigurationError) -> OpenFeatureError {
        switch error.error {
        case .parseError: return .parseError(message: error.message)
        case .invalidContext: return .invalidContextError
        default: return .providerNotReadyError
        }
    }

    // MARK: - Resolution

    /// The browser's `resolve`, then its tracking hooks:
    /// 1. remove the assignment token from the context;
    /// 2. evaluate with the core, which adds the configuration ID to the flag metadata, under the browser's key;
    /// 3. send the exposure of each prerequisite on the served path, then the exposure of the flag, with the tracker's
    ///    repeat rule, and put the verdict of the flag in the flag metadata;
    /// 4. send the evaluation event of each prerequisite, then of the flag, and the RUM flag evaluation of each prerequisite
    ///    on the served path, then of the flag, unless the subject opted out of evaluation telemetry.
    ///
    /// The browser's provider completes the exposure decision in a `finally` hook, and its tracking hooks send the events.
    /// Here the resolution does both: flag metadata is a value, so a hook could not change the verdict that later hooks
    /// read, and in OpenFeature Swift 0.3.1 no hook can reject a result after the resolution.
    private func resolve<T, V>(
        key: String,
        defaultValue: T,
        context: EvaluationContext?,
        value: (T) -> V
    ) throws -> ProviderEvaluation<V> where T: Equatable, T: FlagValue {
        let context = try Self.targetingContext(context)
        let evaluation = evaluator.evaluate(key: key, defaultValue: defaultValue, context: context)
        var flagMetadata = Self.flagMetadata(of: evaluation)
        if let tracker {
            // As in the browser, the prerequisites share the configuration, the consent, the context and the date of the flag.
            let evaluatedAt = Date()
            func tracked(_ key: String, _ assignment: FlagAssignment?, _ errorCode: String?) -> FlagsTracker.Evaluation {
                FlagsTracker.Evaluation(
                    key: key,
                    assignment: assignment,
                    context: context,
                    configurationID: evaluation.configurationID,
                    // The consent of the configuration that the core read, with or without an assignment.
                    observeFullEvaluationData: evaluation.observeFullEvaluationData,
                    errorCode: errorCode,
                    evaluatedAt: evaluatedAt
                )
            }
            let flag = tracked(key, evaluation.assignment, evaluation.errorCode)
            let prerequisites = evaluation.dependencies.map { tracked($0.key, $0.assignment, $0.errorCode) }
            let onServedPath = zip(evaluation.dependencies, prerequisites).filter { $0.0.isPresentInAssignment }.map { $0.1 }
            for prerequisite in onServedPath {
                tracker.sendFlagExposure(prerequisite)
            }
            let decision = tracker.sendFlagExposure(flag)
            if decision.isExposure {
                flagMetadata[MetadataKey.exposureCacheHit] = .boolean(decision.isCacheHit)
            }
            if telemetryPolicy.allowsTelemetry(context) {
                prerequisites.forEach(tracker.sendFlagEvaluationEvent)
                tracker.sendFlagEvaluationEvent(flag)
                onServedPath.forEach(tracker.sendFlagRUMEvaluation)
                tracker.sendFlagRUMEvaluation(flag)
            }
        }
        return ProviderEvaluation(
            value: value(evaluation.details.value),
            flagMetadata: flagMetadata,
            variant: evaluation.details.variant,
            reason: evaluation.details.reason,
            errorCode: evaluation.errorCode.map { ErrorCode(openFeatureCode: $0) ?? .general },
            errorMessage: evaluation.errorMessage
        )
    }

    /// The browser's flag metadata keys that the core does not add.
    internal enum MetadataKey {
        static let allocationKey = "allocationKey"
        static let doLog = "doLog"
        static let ddAllocationKey = "__dd_allocation_key"
        static let ddDoLog = "__dd_do_log"
        static let splitSerialID = "__dd_split_serial_id"
        static let exposureCacheHit = "__dd_exposure_cache_hit"
    }

    /// The flag metadata of the browser: the hook features (`__dd_feature.<key>`) and the configuration ID that the core
    /// adds, and the allocation and `doLog` of a served value.
    private static func flagMetadata<T>(of evaluation: FlagsCoreEvaluator.Evaluation<T>) -> [String: FlagMetadataValue] {
        var flagMetadata = evaluation.details.flagMetadata.compactMapValues(FlagMetadataValue.init(metadataValue:))
        if let assignment = evaluation.assignment {
            flagMetadata[MetadataKey.allocationKey] = .string(assignment.allocationKey)
            flagMetadata[MetadataKey.doLog] = .boolean(assignment.doLog)
            flagMetadata[MetadataKey.ddAllocationKey] = .string(assignment.allocationKey)
            flagMetadata[MetadataKey.ddDoLog] = .boolean(assignment.doLog)
            if let serialID = assignment.serialID {
                flagMetadata[MetadataKey.splitSerialID] = .integer(Int64(serialID))
            }
        }
        return flagMetadata
    }

    private static func providerEvent(_ event: FlagsCoreEvaluator.Event) -> ProviderEvent {
        switch event {
        case .ready: return .ready
        case .configurationChanged: return .configurationChanged
        case .error(let error): return .error(errorCode: ErrorCode(openFeatureCode: error.errorCode), message: error.message)
        }
    }
}

extension DatadogCoreProvider: EventPublisher {
    public func observe() -> AnyPublisher<ProviderEvent?, Never> {
        events.observe()
    }
}

internal struct DatadogCoreProviderMetadata: ProviderMetadata {
    let name: String? = "datadog-core"
}

/// The tracker calls of ``DatadogCoreProvider``.
internal protocol FlagsTracking: AnyObject {
    func loadExposureCache(completion: @escaping () -> Void)
    @discardableResult
    func sendFlagExposure(_ evaluation: FlagsTracker.Evaluation) -> FlagExposureDecision
    func sendFlagEvaluationEvent(_ evaluation: FlagsTracker.Evaluation)
    func sendFlagRUMEvaluation(_ evaluation: FlagsTracker.Evaluation)
}

extension FlagsTracker: FlagsTracking {}

/// The browser's evaluation telemetry policy of `DatadogCoreProvider`: with the option enabled, boolean `true` in
/// `dd_evaluation_telemetry_opt_out` stops evaluation telemetry, in the evaluated context or in the last context set.
internal final class EvaluationTelemetryPolicy {
    static let attribute = "dd_evaluation_telemetry_opt_out"

    private let enabled: Bool
    private let lock = NSLock()
    private var currentContextOptedOut = false

    init(enabled: Bool) {
        self.enabled = enabled
    }

    func setContext(_ context: FlagsEvaluationContext) {
        lock.lock()
        defer { lock.unlock() }
        currentContextOptedOut = enabled && Self.isOptedOut(context)
    }

    func allowsTelemetry(_ context: FlagsEvaluationContext) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !enabled || !(Self.isOptedOut(context) || currentContextOptedOut)
    }

    private static func isOptedOut(_ context: FlagsEvaluationContext) -> Bool {
        guard case .bool(true)? = context.attributes[attribute] else {
            return false
        }
        return true
    }
}

extension FlagMetadataValue {
    /// A flag metadata value of the core: a string, a number or a boolean. Other values have no metadata form.
    fileprivate init?(metadataValue value: AnyValue) {
        switch value {
        case .bool(let value): self = .boolean(value)
        case .int(let value): self = .integer(Int64(value))
        case .double(let value): self = .double(value)
        case .string(let value): self = .string(value)
        case .dictionary, .array, .null: return nil
        }
    }
}

extension ErrorCode {
    /// The OpenFeature error code with this name, as the core and the browser write it.
    fileprivate init?(openFeatureCode code: String) {
        switch code {
        case "PROVIDER_NOT_READY": self = .providerNotReady
        case "FLAG_NOT_FOUND": self = .flagNotFound
        case "PARSE_ERROR": self = .parseError
        case "TYPE_MISMATCH": self = .typeMismatch
        case "TARGETING_KEY_MISSING": self = .targetingKeyMissing
        case "INVALID_CONTEXT": self = .invalidContext
        case "GENERAL": self = .general
        case "PROVIDER_FATAL": self = .providerFatal
        default: return nil
        }
    }
}
