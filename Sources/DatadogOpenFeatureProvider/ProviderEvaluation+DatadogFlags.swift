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
        self.init(
            value: result.details.value,
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: result.details.error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: result.details.openFeatureErrorCode
        )
    }

    /// Creates ProviderEvaluation<Bool> from DatadogFlags FlagDetails<Bool>
    init(_ details: FlagDetails<Bool>) {
        self.init(details, extendedEvaluationDetails: nil)
    }

    init(_ details: FlagDetails<Bool>, extendedEvaluationDetails: String?) {
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails),
            variant: details.variant,
            reason: details.error == nil ? details.reason : Reason.error.rawValue,
            errorCode: details.openFeatureErrorCode
        )
    }
}

extension ProviderEvaluation where T == String {
    init(_ result: FlagDetailsWithExposure<String>) {
        self.init(
            value: result.details.value,
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: result.details.error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: result.details.openFeatureErrorCode
        )
    }

    /// Creates ProviderEvaluation<String> from DatadogFlags FlagDetails<String>
    init(_ details: FlagDetails<String>) {
        self.init(details, extendedEvaluationDetails: nil)
    }

    init(_ details: FlagDetails<String>, extendedEvaluationDetails: String?) {
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails),
            variant: details.variant,
            reason: details.error == nil ? details.reason : Reason.error.rawValue,
            errorCode: details.openFeatureErrorCode
        )
    }
}

extension ProviderEvaluation where T == Double {
    init(_ result: FlagDetailsWithExposure<Double>) {
        self.init(
            value: result.details.value,
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: result.details.error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: result.details.openFeatureErrorCode
        )
    }

    /// Creates ProviderEvaluation<Double> from DatadogFlags FlagDetails<Double>
    init(_ details: FlagDetails<Double>) {
        self.init(details, extendedEvaluationDetails: nil)
    }

    init(_ details: FlagDetails<Double>, extendedEvaluationDetails: String?) {
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails),
            variant: details.variant,
            reason: details.error == nil ? details.reason : Reason.error.rawValue,
            errorCode: details.openFeatureErrorCode
        )
    }
}

extension ProviderEvaluation where T == Int64 {
    init(_ result: FlagDetailsWithExposure<Int>) {
        self.init(
            value: Int64(result.details.value),
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: result.details.error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: result.details.openFeatureErrorCode
        )
    }

    /// Specialized initializer for Int64 evaluations that handles Int->Int64 conversion
    /// from DatadogFlags FlagDetails<Int> to ProviderEvaluation<Int64>
    init(_ details: FlagDetails<Int>) {
        self.init(details, extendedEvaluationDetails: nil)
    }

    init(_ details: FlagDetails<Int>, extendedEvaluationDetails: String?) {
        self.init(
            value: Int64(details.value),
            flagMetadata: details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails),
            variant: details.variant,
            reason: details.error == nil ? details.reason : Reason.error.rawValue,
            errorCode: details.openFeatureErrorCode
        )
    }
}

extension ProviderEvaluation where T == Value {
    init(_ result: FlagDetailsWithExposure<AnyValue>) {
        self.init(
            value: Value(result.details.value),
            flagMetadata: result.providerMetadata,
            variant: result.details.variant,
            reason: result.details.error == nil ? result.details.reason : Reason.error.rawValue,
            errorCode: result.details.openFeatureErrorCode
        )
    }

    /// Specialized initializer for Value evaluations that handles AnyValue->Value conversion
    /// from DatadogFlags FlagDetails<AnyValue> to ProviderEvaluation<Value>
    init(_ details: FlagDetails<AnyValue>) {
        self.init(details, extendedEvaluationDetails: nil)
    }

    init(_ details: FlagDetails<AnyValue>, extendedEvaluationDetails: String?) {
        self.init(
            value: Value(details.value),
            flagMetadata: details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails),
            variant: details.variant,
            reason: details.error == nil ? details.reason : Reason.error.rawValue,
            errorCode: details.openFeatureErrorCode
        )
    }
}

extension FlagDetails {
    var openFeatureErrorCode: ErrorCode? {
        switch error {
        case nil: return nil
        case .providerNotReady: return .providerNotReady
        case .flagNotFound: return .flagNotFound
        case .typeMismatch: return .typeMismatch
        case .invalidContext: return .invalidContext
        case .parseError: return .parseError
        case .general: return .general
        }
    }

    /// The allocation key and the split features for customer code (`__dd_feature.<key>`).
    func providerMetadata(extendedEvaluationDetails: String? = nil) -> [String: FlagMetadataValue] {
        var metadata = flagMetadata.compactMapValues(FlagMetadataValue.init(splitFeature:))
        if let allocationKey {
            metadata[DatadogProviderMetadata.allocationKey] = .string(allocationKey)
        }
        if let extendedEvaluationDetails {
            metadata[DatadogProviderMetadata.extendedEvaluationDetails] = .string(extendedEvaluationDetails)
        }
        return metadata
    }
}

extension FlagDetailsWithExposure {
    var providerMetadata: [String: FlagMetadataValue] {
        var metadata = details.providerMetadata(extendedEvaluationDetails: extendedEvaluationDetails)
        for (key, value) in exposure.features {
            metadata[DatadogProviderMetadata.publicHookFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        guard let telemetry else {
            return metadata
        }
        metadata[DatadogProviderMetadata.evaluatedAtMs] = .integer(telemetry.evaluatedAtMs)
        metadata[DatadogProviderMetadata.observeFullEvaluationData] = .boolean(telemetry.observeFullEvaluationData)
        metadata[DatadogProviderMetadata.evaluationTelemetryOptedOut] = .boolean(telemetry.evaluationTelemetryOptedOut)
        metadata[DatadogProviderMetadata.doLog] = .boolean(telemetry.doLog)
        metadata[DatadogProviderMetadata.valueType] = telemetry.valueType.map(FlagMetadataValue.string)
        metadata[DatadogProviderMetadata.serialID] = telemetry.serialID.flatMap { value in
            guard value.isFinite else {
                return nil
            }
            if value.rounded() == value, let integer = Int64(exactly: value) {
                return .integer(integer)
            }
            return .double(value)
        }
        metadata[DatadogProviderMetadata.targetingRuleKey] = telemetry.targetingRuleKey.map(FlagMetadataValue.string)
        metadata[DatadogProviderMetadata.exposureCacheHit] = exposure.isExposure ? .boolean(exposure.isCacheHit) : nil
        for (key, value) in telemetry.exposureFeatures {
            metadata[DatadogProviderMetadata.exposureFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        for (key, value) in telemetry.evaluationFeatures {
            metadata[DatadogProviderMetadata.evaluationFeaturePrefix + key] = FlagMetadataValue(splitFeature: value)
        }
        return metadata
    }
}
