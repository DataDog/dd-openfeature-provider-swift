/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import OpenFeature
@_spi(Internal)
import DatadogFlags
import DatadogInternal

/// A flags configuration that ``DatadogCoreProvider`` evaluates, like the browser SDK's `FlagsConfiguration`:
/// assignments that Datadog precomputed for one context, rules that serve any context, or both.
///
/// Get one with a fetch, or read one that you saved with ``toString()``. Reading a configuration makes no request,
/// so a saved configuration serves flags at the next app start, offline too.
public struct FlagsConfiguration {
    internal let configuration: PortableFlagsConfiguration

    internal init(configuration: PortableFlagsConfiguration) {
        self.configuration = configuration
    }

    /// Reads a configuration that ``toString()`` wrote, like the browser's `configurationFromString`.
    ///
    /// It never fails. The configuration of a string that cannot be read carries the error: the provider reports it
    /// as a `PARSE_ERROR`, and each evaluation returns the default value with that error.
    /// - Parameter string: A string that ``toString()`` wrote.
    /// - Returns: The configuration.
    public static func fromString(_ string: String) -> FlagsConfiguration {
        FlagsConfiguration(configuration: .fromString(string))
    }

    /// Writes the configuration as a string that ``fromString(_:)`` reads, like the browser's `configurationToString`.
    /// - Returns: The string.
    public func toString() throws -> String {
        try configuration.toString()
    }

    /// Fetches the assignments that Datadog precomputes for a context, like the browser's `fetchPrecomputedConfiguration`.
    ///
    /// The configuration serves this context only. The request uses the client token, site and environment of the
    /// Datadog SDK, and the custom endpoint, custom headers and flag selection of `Flags.Configuration`. It needs
    /// `Flags.enable()`.
    /// - Parameters:
    ///   - context: The evaluation context.
    ///   - experimentationOptOutMode: The mode of the provider that evaluates the configuration.
    ///   - core: The Datadog SDK instance.
    /// - Returns: The configuration.
    /// - Throws: A `FlagsError`, or `OpenFeatureError.valueNotConvertableError` for a context with a date value.
    public static func fetchPrecomputed(
        context: EvaluationContext,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled,
        core: DatadogCoreProtocol = CoreRegistry.default
    ) async throws -> FlagsConfiguration {
        let context = try FlagsEvaluationContext(context)
        return try await withCheckedThrowingContinuation { continuation in
            Flags.fetchPrecomputedConfiguration(for: context, experimentationOptOutMode: experimentationOptOutMode, in: core) { result in
                continuation.resume(with: result.map(FlagsConfiguration.init(configuration:)))
            }
        }
    }

    /// Fetches the rules of the flags, like the browser's `fetchRulesConfiguration`.
    ///
    /// The configuration serves any context: the provider evaluates the rules on the device. The request uses the client
    /// token, site and environment of the Datadog SDK, and the custom endpoint and custom headers of `Flags.Configuration`.
    /// It needs `Flags.enable()`.
    /// - Parameters:
    ///   - flagSelection: Loads only the flags that match these tags or key patterns.
    ///   - core: The Datadog SDK instance.
    /// - Returns: The configuration.
    /// - Throws: A `FlagsError`.
    public static func fetchRules(
        flagSelection: Flags.FlagSelection? = nil,
        core: DatadogCoreProtocol = CoreRegistry.default
    ) async throws -> FlagsConfiguration {
        try await withCheckedThrowingContinuation { continuation in
            Flags.fetchRulesConfiguration(flagSelection: flagSelection, in: core) { result in
                continuation.resume(with: result.map(FlagsConfiguration.init(configuration:)))
            }
        }
    }
}
