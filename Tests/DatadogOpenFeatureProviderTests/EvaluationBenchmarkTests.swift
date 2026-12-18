/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// Measures the OpenFeature client evaluation path. It prints the results and has no time limit,
/// so slow CI hosts do not fail it. It runs only when `DD_RUN_BENCHMARKS` is set, for example
/// `DD_RUN_BENCHMARKS=1 swift test --filter EvaluationBenchmarkTests`.
@Suite(
    "DatadogProvider Evaluation Benchmark",
    .enabled(if: ProcessInfo.processInfo.environment["DD_RUN_BENCHMARKS"] != nil)
)
internal struct EvaluationBenchmarkTests {
    @Test("1,000 mixed evaluations through OpenFeatureClient")
    func mixedEvaluations() async throws {
        let mockFlagsClient = DatadogFlagsClientMock()
        mockFlagsClient.setupFlag(key: "bool-flag", value: .bool(true), variant: "on", reason: "TARGETING_MATCH")
        mockFlagsClient.setupFlag(key: "string-flag", value: .string("blue"), variant: "blue", reason: "TARGETING_MATCH")
        mockFlagsClient.setupFlag(key: "int-flag", value: .int(42), variant: "42", reason: "TARGETING_MATCH")
        mockFlagsClient.setupFlag(key: "double-flag", value: .double(0.5), variant: "half", reason: "TARGETING_MATCH")
        mockFlagsClient.setupFlag(
            key: "object-flag",
            value: .dictionary(["color": .string("blue"), "size": .int(3), "tags": .array([.string("a"), .string("b")])]),
            variant: "object",
            reason: "TARGETING_MATCH"
        )
        let api = OpenFeatureAPI()
        await api.setProviderAndWait(
            provider: DatadogProvider(flagsClient: mockFlagsClient),
            initialContext: ImmutableContext(targetingKey: "benchmark-user")
        )
        let client = api.getClient()
        let evaluations: [() -> Void] = [
            { _ = client.getBooleanDetails(key: "bool-flag", defaultValue: false) },
            { _ = client.getStringDetails(key: "string-flag", defaultValue: "default") },
            { _ = client.getIntegerDetails(key: "int-flag", defaultValue: 0) },
            { _ = client.getDoubleDetails(key: "double-flag", defaultValue: 0) },
            { _ = client.getObjectDetails(key: "object-flag", defaultValue: .null) },
        ]

        // Warm up, then measure each evaluation.
        for index in 0..<200 {
            evaluations[index % evaluations.count]()
        }
        var samples: [UInt64] = []
        samples.reserveCapacity(1_000)
        for index in 0..<1_000 {
            let start = DispatchTime.now().uptimeNanoseconds
            evaluations[index % evaluations.count]()
            samples.append(DispatchTime.now().uptimeNanoseconds - start)
        }

        samples.sort()
        let p50 = Double(samples[samples.count / 2]) / 1_000
        let p95 = Double(samples[samples.count * 95 / 100]) / 1_000
        let max = Double(samples[samples.count - 1]) / 1_000
        print(String(format: "BENCHMARK mixed-evaluations n=1000 p50=%.2fus p95=%.2fus max=%.2fus", p50, p95, max))
        #expect(samples.count == 1_000)
    }
}
