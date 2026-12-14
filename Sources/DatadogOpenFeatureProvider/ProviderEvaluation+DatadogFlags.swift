/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
import DatadogFlags
import OpenFeature

// MARK: - ProviderEvaluation Extensions

extension ProviderEvaluation where T == Bool {
    init(_ result: FlagDetailsWithExposure<Bool>) {
        self.init(result, value: result.details.value)
    }

    /// Creates ProviderEvaluation<Bool> from DatadogFlags FlagDetails<Bool>
    init(_ details: FlagDetails<Bool>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == String {
    init(_ result: FlagDetailsWithExposure<String>) {
        self.init(result, value: result.details.value)
    }

    /// Creates ProviderEvaluation<String> from DatadogFlags FlagDetails<String>
    init(_ details: FlagDetails<String>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Double {
    init(_ result: FlagDetailsWithExposure<Double>) {
        self.init(result, value: result.details.value)
    }

    /// Creates ProviderEvaluation<Double> from DatadogFlags FlagDetails<Double>
    init(_ details: FlagDetails<Double>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Int64 {
    init(_ result: FlagDetailsWithExposure<Int>) {
        self.init(result, value: Int64(result.details.value))
    }

    /// Specialized initializer for Int64 evaluations that handles Int->Int64 conversion
    /// from DatadogFlags FlagDetails<Int> to ProviderEvaluation<Int64>
    init(_ details: FlagDetails<Int>) {
        let error = details.openFeatureError
        self.init(
            value: Int64(details.value),
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Value {
    init(_ result: FlagDetailsWithExposure<AnyValue>) {
        self.init(result, value: Value(result.details.value))
    }

    /// Specialized initializer for Value evaluations that handles AnyValue->Value conversion
    /// from DatadogFlags FlagDetails<AnyValue> to ProviderEvaluation<Value>
    init(_ details: FlagDetails<AnyValue>) {
        let error = details.openFeatureError
        self.init(
            value: Value(details.value),
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation {
    fileprivate init<NativeValue>(_ result: FlagDetailsWithExposure<NativeValue>, value: T) where NativeValue: Equatable {
        let error = result.details.openFeatureError
        self.init(
            value: value,
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

private extension FlagDetails {
    fileprivate var providerMetadata: [String: FlagMetadataValue] {
        var metadata = flagMetadata.compactMapValues(FlagMetadataValue.init(splitFeature:))
        if let allocationKey {
            metadata[DatadogProviderMetadata.allocationKey] = .string(allocationKey)
        }
        return metadata
    }
}

extension FlagDetailsWithExposure {
    fileprivate var providerMetadata: [String: FlagMetadataValue] {
        var metadata = details.providerMetadata
        for (key, value) in exposure.features {
            metadata[DatadogProviderMetadata.publicHookFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        guard let telemetry else {
            return metadata
        }
        for (key, value) in telemetry.flagMetadata {
            metadata[key] = FlagMetadataValue(splitFeature: value)
        }
        metadata[DatadogProviderMetadata.doLog] = .boolean(telemetry.doLog)
        metadata[DatadogProviderMetadata.valueType] = telemetry.valueType.map(FlagMetadataValue.string)
        metadata[DatadogProviderMetadata.serialID] = telemetry.serialID.map(FlagMetadataValue.integer)
        metadata[DatadogProviderMetadata.targetingRuleKey] = telemetry.targetingRuleKey.map(FlagMetadataValue.string)
        metadata[DatadogProviderMetadata.exposureCacheHit] = telemetry.doLog
            ? telemetry.exposureCacheHit.map(FlagMetadataValue.boolean)
            : nil
        metadata[DatadogProviderMetadata.telemetryErrorCode] = telemetry.telemetryErrorCode.map(FlagMetadataValue.string)
        for (key, value) in telemetry.exposureFeatures {
            metadata[DatadogProviderMetadata.exposureFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        for (key, value) in telemetry.evaluationFeatures {
            metadata[DatadogProviderMetadata.evaluationFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        return metadata
    }
}

extension FlagMetadataValue {
    fileprivate init?(splitFeature value: AnyValue) {
        switch value {
        case .bool(let value): self = .boolean(value)
        case .string(let value): self = .string(value)
        case .int(let value): self = .integer(Int64(value))
        case .double(let value): self = .double(value)
        case .dictionary, .array, .null: return nil
        }
    }
}

private extension FlagDetails {
    var openFeatureError: OpenFeatureError? {
        guard let error else {
            return nil
        }
        switch error {
        case .providerNotReady:
            return .providerNotReadyError
        case .flagNotFound:
            return .flagNotFoundError(key: key)
        case .typeMismatch:
            return .typeMismatchError
        case .invalidContext:
            return .invalidContextError
        case .parseError:
            return .parseError(message: "Flag assignment could not be parsed.")
        case .general:
            return .generalError(
                message: "Flag assignments are not available for the current subject. The download can be in progress, rejected, or failed."
            )
        @unknown default:
            // Later native SDKs in the supported range can add cases.
            return .generalError(message: "Flag evaluation failed.")
        }
    }
}
