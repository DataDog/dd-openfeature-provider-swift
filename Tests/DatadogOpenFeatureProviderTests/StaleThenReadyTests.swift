/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import Combine
import OpenFeature
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// A native client that serves cached assignments at once and completes the context update after a
/// simulated fetch. A native prefer-cache startup mode would do this. Datadog SDK 3.24.0 does not:
/// it reports `.stale` only after a failed fetch or the initialization timeout (5 seconds by
/// default), or when the served flags reach `Flags.Configuration.staleAfter`.
private final class StaleThenReadyFlagsClient: FlagsClientProtocol {
    private let lock = NSLock()
    private var assignments: [String: AnyValue]
    private let freshAssignments: [String: AnyValue]
    private let fetchDelay: TimeInterval
    private let stateManager = MockFlagsStateObservable()
    private let stateQueue = DispatchQueue(label: "StaleThenReadyFlagsClient.state")
    private var _readySentAt: UInt64?

    var state: FlagsStateObservable { stateManager }

    /// The uptime, in nanoseconds, when the client sent `.ready`.
    var readySentAt: UInt64? {
        lock.withLock { _readySentAt }
    }

    init(cached: [String: AnyValue], fresh: [String: AnyValue], fetchDelay: TimeInterval) {
        self.assignments = cached
        self.freshAssignments = fresh
        self.fetchDelay = fetchDelay
    }

    func setEvaluationContext(_ context: FlagsEvaluationContext, completion: @escaping (Result<Void, FlagsError>) -> Void) {
        stateQueue.sync { stateManager.simulateStateChange(.stale) }
        stateQueue.asyncAfter(deadline: .now() + fetchDelay) { [self] in
            lock.withLock {
                assignments = freshAssignments
                _readySentAt = DispatchTime.now().uptimeNanoseconds
            }
            stateManager.simulateStateChange(.ready)
            completion(.success(()))
        }
    }

    func getDetails<T>(key: String, defaultValue: T) -> FlagDetails<T> where T: Equatable, T: FlagValue {
        let assignment = lock.withLock { assignments[key] }
        let value: T? = switch assignment {
        case .bool(let bool): bool as? T
        case .string(let string): string as? T
        default: nil
        }
        guard let value else {
            return FlagDetails(key: key, value: defaultValue, variant: nil, reason: "ERROR", error: .flagNotFound)
        }
        return FlagDetails(key: key, value: value, variant: "variant", reason: "TARGETING_MATCH", error: nil)
    }
}

@Suite("DatadogProvider stale-then-ready startup")
internal struct StaleThenReadyTests {
    @Test("The provider is stale at once, serves cached values, and finishes initialize after ready")
    func staleThenReady() async throws {
        var staleTimes: [Double] = []
        var readyTimes: [Double] = []
        var resolveLags: [Double] = []
        let fetchDelay: TimeInterval = 0.2

        for _ in 0..<10 {
            let mock = StaleThenReadyFlagsClient(
                cached: ["cached-flag": .bool(true)],
                fresh: ["cached-flag": .bool(false), "new-flag": .string("fresh")],
                fetchDelay: fetchDelay
            )
            let api = OpenFeatureAPI()
            let staleSeen = UptimeBox()
            let cancellable = api.observe().sink { event in
                if case .stale = event {
                    staleSeen.setOnce(DispatchTime.now().uptimeNanoseconds)
                }
            }
            let provider = DatadogProvider(flagsClient: mock)

            // When
            let start = DispatchTime.now().uptimeNanoseconds
            let initialization = Task {
                await api.setProviderAndWait(provider: provider, initialContext: ImmutableContext(targetingKey: "user"))
                return DispatchTime.now().uptimeNanoseconds
            }

            // Then the status is stale before the fetch completes.
            for _ in 0..<1_000 where staleSeen.value == nil {
                try await Task.sleep(nanoseconds: 100_000)
            }
            let staleAt = try #require(staleSeen.value)
            #expect(mock.readySentAt == nil)
            #expect(api.getProviderStatus() == .stale)
            let client = api.getClient()
            #expect(client.getBooleanValue(key: "cached-flag", defaultValue: false) == true)
            let missing = client.getStringDetails(key: "new-flag", defaultValue: "default")
            #expect(missing.value == "default")
            #expect(missing.errorCode == .flagNotFound)

            // And initialize finishes only after the native client is ready.
            let resolvedAt = await initialization.value
            let readySentAt = try #require(mock.readySentAt)
            #expect(resolvedAt >= readySentAt)
            #expect(api.getProviderStatus() == .ready)
            #expect(client.getBooleanValue(key: "cached-flag", defaultValue: true) == false)
            #expect(client.getStringValue(key: "new-flag", defaultValue: "default") == "fresh")
            cancellable.cancel()

            staleTimes.append(Double(staleAt - start) / 1_000_000)
            readyTimes.append(Double(resolvedAt - start) / 1_000_000)
            resolveLags.append(Double(resolvedAt - readySentAt) / 1_000_000)
        }

        func summary(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "p50=%.3fms max=%.3fms", sorted[sorted.count / 2], sorted[sorted.count - 1])
        }
        print("TIMING stale-then-ready runs=10 fetchDelay=\(Int(fetchDelay * 1_000))ms")
        print("TIMING time-to-STALE \(summary(staleTimes))")
        print("TIMING time-to-READY \(summary(readyTimes))")
        print("TIMING READY-to-initialize-resolved \(summary(resolveLags))")
    }
}

private final class UptimeBox {
    private let lock = NSLock()
    private var _value: UInt64?

    var value: UInt64? {
        lock.withLock { _value }
    }

    func setOnce(_ newValue: UInt64) {
        lock.withLock {
            if _value == nil {
                _value = newValue
            }
        }
    }
}
