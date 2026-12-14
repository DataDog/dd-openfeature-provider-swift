/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import DatadogFlags
import OpenFeature

// MARK: - FlagsEvaluationContext Extensions

extension FlagsEvaluationContext {
    /// Creates DatadogFlags context from OpenFeature EvaluationContext
    /// Preserves original attribute types when converting from OpenFeature Value to AnyValue
    init(_ context: EvaluationContext) throws {
        let targetingKey = context.getTargetingKey()

        var attributes: [String: AnyValue] = [:]
        for (key, value) in context.asMap() {
            if key == "dd_assignment_token" {
                switch value {
                case .string(let token): attributes[key] = .string(token)
                case .null: attributes[key] = .null
                default:
                    // Let the native SDK omit and warn for any non-string credential without
                    // converting nested values that may be unsupported targeting attributes.
                    attributes[key] = .bool(false)
                }
                continue
            }
            // Convert OpenFeature Value to DatadogFlags AnyValue, preserving original types
            attributes[key] = try AnyValue(value)
        }

        self.init(targetingKey: targetingKey, attributes: attributes)
    }

    /// Captures the usable evaluation-time context for telemetry even when OpenFeature carries a value,
    /// such as `Date`, that Datadog flag evaluation does not support.
    init(telemetryContext context: EvaluationContext) {
        let attributes = context.asMap().compactMapValues { try? AnyValue($0) }
        self.init(targetingKey: context.getTargetingKey(), attributes: attributes)
    }
}
