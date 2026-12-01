/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import DatadogFlags
import OpenFeature

// MARK: - ProviderEvaluation Extensions

extension ProviderEvaluation where T == Bool {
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
            metadata["__dd_extended_evaluation_details"] = .string(extendedEvaluationDetails)
        }
        return metadata
    }
}
