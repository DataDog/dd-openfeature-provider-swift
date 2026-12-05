/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import DatadogFlags
import OpenFeature

extension FlagDetails {
    func throwIfError() throws {
        switch error {
        case .providerNotReady:
            throw OpenFeatureError.providerNotReadyError
        case .flagNotFound:
            throw OpenFeatureError.flagNotFoundError(key: key)
        case .typeMismatch:
            throw OpenFeatureError.typeMismatchError
        case .invalidContext:
            throw OpenFeatureError.invalidContextError
        case nil:
            return
        @unknown default:
            // Datadog SDK 3.23.0 adds `.general` (no authorized assignments for the subject).
            // The provider also builds with 3.22.0, which lacks that case.
            throw OpenFeatureError.generalError(message: String(describing: error))
        }
    }
}

// MARK: - ProviderEvaluation Extensions

extension ProviderEvaluation where T == Bool {
    /// Creates ProviderEvaluation<Bool> from DatadogFlags FlagDetails<Bool>
    init(_ details: FlagDetails<Bool>) {
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: details.reason
        )
    }
}

extension ProviderEvaluation where T == String {
    /// Creates ProviderEvaluation<String> from DatadogFlags FlagDetails<String>
    init(_ details: FlagDetails<String>) {
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: details.reason
        )
    }
}

extension ProviderEvaluation where T == Double {
    /// Creates ProviderEvaluation<Double> from DatadogFlags FlagDetails<Double>
    init(_ details: FlagDetails<Double>) {
        self.init(
            value: details.value,
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: details.reason
        )
    }
}

extension ProviderEvaluation where T == Int64 {
    /// Specialized initializer for Int64 evaluations that handles Int->Int64 conversion
    /// from DatadogFlags FlagDetails<Int> to ProviderEvaluation<Int64>
    init(_ details: FlagDetails<Int>) {
        self.init(
            value: Int64(details.value),
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: details.reason
        )
    }
}

extension ProviderEvaluation where T == Value {
    /// Specialized initializer for Value evaluations that handles AnyValue->Value conversion
    /// from DatadogFlags FlagDetails<AnyValue> to ProviderEvaluation<Value>
    init(_ details: FlagDetails<AnyValue>) {
        self.init(
            value: Value(details.value),
            flagMetadata: details.allocationKey.map { ["allocationKey": FlagMetadataValue.string($0)] } ?? [:],
            variant: details.variant,
            reason: details.reason
        )
    }
}
