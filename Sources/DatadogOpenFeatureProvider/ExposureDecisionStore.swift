/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
import DatadogFlags

/// The exposure decisions of the evaluations that `DatadogProvider` resolved, keyed by a decision ID.
///
/// The provider puts the ID in the evaluation's flag metadata, so the hook finds exactly that evaluation's decision,
/// as the Android provider does. Matching on the evaluation's fields would take another evaluation's decision when a
/// hook re-evaluates the same flag, or when the SDK evaluated another subject than the OpenFeature context.
internal enum ExposureDecisionStore {
    /// OpenFeature runs every hook of an evaluation before it returns, so only nested and concurrent evaluations
    /// stand between an ID's record and its lookup.
    static let capacity = 1_024

    private static let lock = NSLock()
    private static var lastID: Int64 = 0
    private static var decisions: [Int64: FlagExposureDecision] = [:]
    private static var order: [Int64] = []
    private static var isRecording = false

    /// Lets a test observe a process that never created an ``ExposureHook``, independently of other tests.
    @TaskLocal static var recordingOverride: Bool?

    /// Starts recording decisions. ``ExposureHook`` calls this when it is created. OpenFeature collects an
    /// evaluation's hooks before it calls the provider, so a hook that reads a decision was created before the
    /// provider recorded it. Until then, equal evaluations keep equal flag metadata.
    static func startRecording() {
        lock.lock()
        defer { lock.unlock() }
        isRecording = true
    }

    /// Records `decision` and returns its ID, or records nothing and returns `nil` until an ``ExposureHook`` exists.
    static func record(_ decision: FlagExposureDecision) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        guard recordingOverride ?? isRecording else {
            return nil
        }
        lastID += 1
        decisions[lastID] = decision
        order.append(lastID)
        if order.count > capacity {
            let evicted = order.count - capacity
            order.prefix(evicted).forEach { decisions[$0] = nil }
            order.removeFirst(evicted)
        }
        return lastID
    }

    static func find(_ id: Int64) -> FlagExposureDecision? {
        lock.lock()
        defer { lock.unlock() }
        return decisions[id]
    }
}
