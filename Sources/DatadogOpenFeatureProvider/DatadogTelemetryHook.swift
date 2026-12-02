/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import OpenFeature
@_spi(Internal)
import DatadogFlags

/// Observes the final OpenFeature result before application hooks run. It owns no mutable evaluation sidecar:
/// every fact is reconstructed from the final details and their Datadog metadata.
internal final class DatadogTelemetryHook: Hook, @unchecked Sendable {
    typealias HookValue = Bool

    private let observe: @Sendable (FlagEvaluationObservation, FlagsEvaluationContext) -> Void

    init(flagsClient: FlagsClientProtocol) {
        observe = { [weak observer = flagsClient as? FlagsClientInternal] evaluation, context in
            observer?.observeEvaluation(evaluation, context: context)
        }
    }

    func supportsFlagValueType(flagValueType: FlagValueType) -> Bool { true }

    func finally<Value>(ctx: HookContext<Value>, details: FlagEvaluationDetails<Value>, hints: [String: Any]) {
        guard ctx.providerMetadata?.name == DatadogProviderMetadata.providerName else {
            return
        }
        let context = ctx.ctx.flatMap { try? FlagsEvaluationContext($0) }
            ?? FlagsEvaluationContext(targetingKey: "", attributes: [:])
        observe(FlagEvaluationObservation(details: details, flagKey: ctx.flagKey), context)
    }
}

extension FlagEvaluationObservation {
    internal init<Value>(details: FlagEvaluationDetails<Value>, flagKey: String) {
        let metadata = details.flagMetadata
        let publicHookFeatures = metadata.features(prefix: DatadogProviderMetadata.publicHookFeaturePrefix)
        let exposureFeatures = metadata.features(prefix: DatadogProviderMetadata.exposureFeaturePrefix)
        let evaluationFeatures = metadata.features(prefix: DatadogProviderMetadata.evaluationFeaturePrefix)
        self.init(
            flagKey: flagKey,
            value: AnyValue(openFeatureValue: details.value),
            variant: details.variant,
            reason: details.reason ?? "UNKNOWN",
            errorCode: details.errorCode?.canonicalName,
            allocationKey: metadata.string(DatadogProviderMetadata.allocationKey),
            evaluatedAtMs: metadata.int64(DatadogProviderMetadata.evaluatedAtMs),
            observeFullEvaluationData: metadata.bool(DatadogProviderMetadata.observeFullEvaluationData),
            evaluationTelemetryOptedOut: metadata.bool(DatadogProviderMetadata.evaluationTelemetryOptedOut) ?? false,
            valueType: metadata.string(DatadogProviderMetadata.valueType),
            doLog: metadata.bool(DatadogProviderMetadata.doLog) ?? false,
            serialID: metadata.number(DatadogProviderMetadata.serialID),
            exposureCacheHit: metadata.bool(DatadogProviderMetadata.exposureCacheHit),
            features: RoutedFeatures(
                publicHook: publicHookFeatures.isEmpty ? nil : publicHookFeatures,
                exposureEvent: exposureFeatures.isEmpty ? nil : exposureFeatures,
                evaluationEvent: evaluationFeatures.isEmpty ? nil : evaluationFeatures
            ),
            extendedEvaluationDetails: metadata.string(DatadogProviderMetadata.extendedEvaluationDetails),
            errorMessage: details.errorMessage,
            targetingRuleKey: metadata.string(DatadogProviderMetadata.targetingRuleKey)
        )
    }
}

extension ErrorCode {
    /// OpenFeature Swift 0.3.x uses an integer-backed enum, while Datadog's serialized evaluation
    /// provenance carries the specification's canonical error-code strings.
    var canonicalName: String {
        switch self {
        case .providerNotReady: return "PROVIDER_NOT_READY"
        case .flagNotFound: return "FLAG_NOT_FOUND"
        case .parseError: return "PARSE_ERROR"
        case .typeMismatch: return "TYPE_MISMATCH"
        case .targetingKeyMissing: return "TARGETING_KEY_MISSING"
        case .invalidContext: return "INVALID_CONTEXT"
        case .general: return "GENERAL"
        case .providerFatal: return "PROVIDER_FATAL"
        }
    }

    init?(canonicalName: String) {
        switch canonicalName {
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

extension Dictionary where Key == String, Value == FlagMetadataValue {
    fileprivate func string(_ key: String) -> String? {
        guard case .string(let value) = self[key] else {
            return nil
        }
        return value
    }

    fileprivate func bool(_ key: String) -> Bool? {
        guard case .boolean(let value) = self[key] else {
            return nil
        }
        return value
    }

    fileprivate func int64(_ key: String) -> Int64? {
        guard case .integer(let value) = self[key] else {
            return nil
        }
        return value
    }

    fileprivate func number(_ key: String) -> Double? {
        switch self[key] {
        case .integer(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    fileprivate func features(prefix: String) -> [String: AnyValue] {
        var result: [String: AnyValue] = [:]
        for (key, value) in self where key.hasPrefix(prefix) {
            guard let value = AnyValue(flagMetadata: value) else { continue }
            result[String(key.dropFirst(prefix.count))] = value
        }
        return result
    }
}

extension AnyValue {
    fileprivate init?<Value>(openFeatureValue: Value) {
        switch openFeatureValue {
        case let value as Bool: self = .bool(value)
        case let value as String: self = .string(value)
        case let value as Int64:
            guard let value = Int(exactly: value) else {
                return nil
            }
            self = .int(value)
        case let value as Double: self = .double(value)
        case let value as OpenFeature.Value:
            guard let converted = try? AnyValue(value) else {
                return nil
            }
            self = converted
        default: return nil
        }
    }

    fileprivate init?(flagMetadata: FlagMetadataValue) {
        switch flagMetadata {
        case .boolean(let value): self = .bool(value)
        case .integer(let value):
            guard let value = Int(exactly: value) else {
                return nil
            }
            self = .int(value)
        case .double(let value): self = .double(value)
        case .string(let value): self = .string(value)
        }
    }
}
