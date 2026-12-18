/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
import DatadogFlags
import OpenFeature

extension FlagDetails {
    func throwIfError() throws {
        if let error = openFeatureError {
            throw error
        }
    }
}

// MARK: - ProviderEvaluation Extensions

extension ProviderEvaluation where T == Bool {
    /// Creates ProviderEvaluation<Bool> from DatadogFlags FlagDetails<Bool>
    init(_ details: FlagDetails<Bool>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata,
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == String {
    /// Creates ProviderEvaluation<String> from DatadogFlags FlagDetails<String>
    init(_ details: FlagDetails<String>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata,
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Double {
    /// Creates ProviderEvaluation<Double> from DatadogFlags FlagDetails<Double>
    init(_ details: FlagDetails<Double>) {
        let error = details.openFeatureError
        self.init(
            value: details.value,
            flagMetadata: details.providerMetadata,
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Int64 {
    /// Specialized initializer for Int64 evaluations that handles Int->Int64 conversion
    /// from DatadogFlags FlagDetails<Int> to ProviderEvaluation<Int64>
    init(_ details: FlagDetails<Int>) {
        let error = details.openFeatureError
        self.init(
            value: Int64(details.value),
            flagMetadata: details.providerMetadata,
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension ProviderEvaluation where T == Value {
    /// Specialized initializer for Value evaluations that handles AnyValue->Value conversion
    /// from DatadogFlags FlagDetails<AnyValue> to ProviderEvaluation<Value>
    init(_ details: FlagDetails<AnyValue>) {
        let error = details.openFeatureError
        self.init(
            value: Value(details.value),
            flagMetadata: details.providerMetadata,
            variant: details.variant,
            reason: error == nil ? details.reason : Reason.error.rawValue,
            errorCode: error?.errorCode(),
            errorMessage: error?.description
        )
    }
}

extension FlagDetails {
    /// The evaluation-time consent, the allocation key and the split features for customer code (`__dd_feature.<key>`).
    var providerMetadata: [String: FlagMetadataValue] {
        var metadata = flagMetadata.compactMapValues(FlagMetadataValue.init(splitFeature:))
        metadata["__dd_observe_full_evaluation_data"] = .boolean(observeFullEvaluationData)
        if let allocationKey {
            metadata[DatadogProviderMetadata.allocationKey] = .string(allocationKey)
        }
        return metadata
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
        case .general:
            return .generalError(
                message: "Flag assignments are not available for the current subject. The download can be in progress, rejected, or failed."
            )
        case .parseError:
            return .parseError(message: "The flag assignment cannot be parsed.")
        @unknown default:
            // Later native SDKs in the supported range can add cases.
            return .generalError(message: "Flag evaluation failed.")
        }
    }
}
