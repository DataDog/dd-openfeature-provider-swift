/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import OpenFeature
@_spi(Internal)
import DatadogFlags

/// Observes the result after every application `after` hook has completed.
/// All observation state is reconstructed from the final details and their Datadog metadata.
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
        let context = ctx.ctx.map(FlagsEvaluationContext.init(telemetryContext:))
            ?? FlagsEvaluationContext(targetingKey: "", attributes: [:])
        observe(
            FlagEvaluationObservation(
                details: details,
                flagKey: ctx.flagKey,
                telemetryTargetingKey: ctx.ctx?.getTargetingKey()
            ),
            context
        )
    }
}

extension FlagEvaluationObservation {
    fileprivate init<Value>(
        details: FlagEvaluationDetails<Value>,
        flagKey: String,
        telemetryTargetingKey: String?
    ) {
        let metadata = details.flagMetadata
        self.init(
            flagKey: flagKey,
            value: AnyValue(openFeatureValue: details.value),
            variant: details.variant,
            reason: details.reason ?? "UNKNOWN",
            errorCode: metadata.string(DatadogProviderMetadata.telemetryErrorCode)
                ?? details.errorCode?.canonicalName,
            allocationKey: metadata.string(DatadogProviderMetadata.allocationKey),
            flagMetadata: metadata.compactMapValues(AnyValue.init(flagMetadata:)),
            valueType: metadata.string(DatadogProviderMetadata.valueType),
            doLog: metadata.bool(DatadogProviderMetadata.doLog) ?? false,
            serialID: metadata.number(DatadogProviderMetadata.serialID),
            exposureCacheHit: metadata.bool(DatadogProviderMetadata.exposureCacheHit),
            telemetryTargetingKey: telemetryTargetingKey
        )
    }
}

extension ErrorCode {
    fileprivate var canonicalName: String {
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

    func number(_ key: String) -> Int64? {
        switch self[key] {
        case .integer(let value): return value
        case .double(let value):
            guard value.isFinite, value.rounded() == value else {
                return nil
            }
            return Int64(exactly: value)
        default: return nil
        }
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
