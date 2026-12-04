/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
@_spi(Internal)
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// The browser SDK's tracking tests of `DatadogCoreProvider` that apply to iOS (`core-tracking.spec.ts`,
/// `core-provider-exposure-cache.spec.ts` and `evaluation-telemetry-opt-out.spec.ts`), ported.
@Suite("DatadogCoreProvider tracking")
internal struct DatadogCoreProviderTrackingTests {
    private typealias Fixtures = CoreProviderFixtures

    private let rulesUser = Fixtures.context("rules-user", ["country": .string("US")])
    private let staticUser = Fixtures.context("static-user", ["plan": .string("free")])

    private func makeProvider(
        _ wire: String,
        tracker: FlagsTrackerMock,
        configuration: DatadogCoreProvider.Configuration = .init()
    ) -> DatadogCoreProvider {
        let provider = DatadogCoreProvider(configuration: configuration, tracker: tracker)
        provider.setConfiguration(.fromString(wire))
        return provider
    }

    @Test("does not track without the Flags feature")
    func noTrackingWithoutFlags() async throws {
        let provider = DatadogCoreProvider()
        provider.setConfiguration(.fromString(Fixtures.precomputedWire))
        try await provider.initialize(initialContext: staticUser)

        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: staticUser)

        #expect(result.value == "static-value")
        #expect(result.flagMetadata["__dd_exposure_cache_hit"] == nil)
    }

    @Test("tracks rules-based evaluations with the supplied context")
    func tracksRulesEvaluations() async throws {
        let tracker = FlagsTrackerMock()
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker)
        try await provider.initialize(initialContext: rulesUser)

        let first = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: rulesUser)
        let second = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: rulesUser)

        // The exposure, the evaluation event and the RUM flag evaluation each get the evaluation.
        #expect(tracker.exposures.count == 2)
        #expect(tracker.evaluationEvents.count == 2)
        #expect(tracker.rumEvaluations.count == 2)
        let tracked = try #require(tracker.exposures.first)
        #expect(tracked.key == "test-flag")
        #expect(tracked.assignment?.allocationKey == "allocation")
        #expect(tracked.assignment?.variationKey == "on")
        #expect(tracked.context == FlagsEvaluationContext(targetingKey: "rules-user", attributes: ["country": .string("US")]))
        #expect(tracked.errorCode == nil)
        #expect(tracked.configurationID != nil)
        #expect(tracked.configurationID == first.flagMetadata["__dd_core_configuration_id"]?.asString())
        // The verdict of the tracker's repeat rule.
        #expect(first.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
        #expect(second.flagMetadata["__dd_exposure_cache_hit"] == .boolean(true))
    }

    @Test("does not stamp a verdict when evaluation returns a default")
    func defaultIsNotAnExposure() async throws {
        let tracker = FlagsTrackerMock()
        let provider = makeProvider(Fixtures.precomputedWire, tracker: tracker)
        try await provider.initialize(initialContext: staticUser)

        let result = try provider.getStringEvaluation(key: "missing-flag", defaultValue: "default", context: staticUser)

        #expect(result.flagMetadata["__dd_exposure_cache_hit"] == nil)
        #expect(tracker.exposures.first?.assignment == nil)
        // A failed evaluation still has an evaluation event, with its error code.
        #expect(tracker.evaluationEvents.first?.errorCode == "FLAG_NOT_FOUND")
    }

    @Test("sends the configuration's data policy with or without an assignment", arguments: ["precomputed", "rules"])
    func dataPolicyWithoutAnAssignment(kind: String) async throws {
        // As in the browser, a missing flag and a type mismatch keep the consent of the configuration that they read.
        for consent in [true, false] {
            let tracker = FlagsTrackerMock()
            let context = kind == "rules" ? rulesUser : staticUser
            let wire = kind == "rules"
                ? Fixtures.wire(rules: Fixtures.rulesEntry(response: Fixtures.rulesResponse(observeFullEvaluationData: consent)))
                : Fixtures.wire(precomputed: Fixtures.precomputedEntry(observeFullEvaluationData: consent))
            let provider = makeProvider(wire, tracker: tracker)
            try await provider.initialize(initialContext: context)

            if kind == "rules" {
                _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)
                _ = try provider.getBooleanEvaluation(key: "missing-flag", defaultValue: false, context: context)
                _ = try provider.getStringEvaluation(key: "test-flag", defaultValue: "default", context: context)
            } else {
                _ = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: context)
                _ = try provider.getStringEvaluation(key: "missing-flag", defaultValue: "default", context: context)
                _ = try provider.getBooleanEvaluation(key: "static-flag", defaultValue: false, context: context)
            }

            #expect(tracker.evaluationEvents.map(\.errorCode) == [nil, "FLAG_NOT_FOUND", "TYPE_MISMATCH"])
            #expect(tracker.evaluationEvents.map(\.observeFullEvaluationData) == [consent, consent, consent], "consent \(consent)")
            #expect(tracker.exposures.map(\.observeFullEvaluationData) == [consent, consent, consent], "consent \(consent)")
        }
    }

    @Test("sends the protected data policy when no entry serves the context")
    func dataPolicyWithoutAServingEntry() async throws {
        let tracker = FlagsTrackerMock()
        let provider = makeProvider(Fixtures.wire(precomputed: Fixtures.precomputedEntry(observeFullEvaluationData: true)), tracker: tracker)
        try await provider.initialize(initialContext: staticUser)

        // The precomputed entry was computed for another subject, so no configuration gives the consent, as in the browser.
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: Fixtures.context("other-user"))

        #expect(result.errorCode == .invalidContext)
        #expect(tracker.evaluationEvents.map(\.observeFullEvaluationData) == [false])
    }

    // MARK: - Prerequisites (the browser's dependent-flag tracking)

    private func dependentProvider(
        _ kind: String,
        tracker: FlagsTrackerMock,
        configuration: DatadogCoreProvider.Configuration = .init()
    ) -> DatadogCoreProvider {
        let wire = kind == "rules"
            ? Fixtures.wire(rules: Fixtures.rulesEntry(response: Fixtures.dependentRulesResponse))
            : Fixtures.wire(precomputed: Fixtures.dependentPrecomputedEntry())
        return makeProvider(wire, tracker: tracker, configuration: configuration)
    }

    @Test("tracks every prerequisite, and exposes only those on the served path", arguments: ["precomputed", "rules"])
    func tracksPrerequisites(kind: String) async throws {
        let tracker = FlagsTrackerMock()
        let provider = dependentProvider(kind, tracker: tracker)
        try await provider.initialize(initialContext: staticUser)

        let result = try provider.getBooleanEvaluation(key: "root", defaultValue: false, context: staticUser)

        #expect(result.value == true)
        // An evaluation event for each prerequisite, in evaluation order, then one for the flag.
        #expect(tracker.evaluationEvents.map(\.key) == ["off-path", "on-path", "root"])
        #expect(tracker.evaluationEvents.map(\.assignment?.allocationKey) == ["off-path-allocation", "on-path-allocation", "on-path-rule"])
        // Only the prerequisite on the served path is an exposure and a RUM flag evaluation, before the flag.
        #expect(tracker.exposures.map(\.key) == ["on-path", "root"])
        #expect(tracker.rumEvaluations.map(\.key) == ["on-path", "root"])
        // The prerequisites come from the same configuration as the flag, with the same context and date.
        let root = try #require(tracker.evaluationEvents.last)
        #expect(root.configurationID != nil)
        for prerequisite in tracker.evaluationEvents.dropLast() + tracker.exposures.dropLast() {
            #expect(prerequisite.configurationID == root.configurationID)
            #expect(prerequisite.observeFullEvaluationData == root.observeFullEvaluationData)
            #expect(prerequisite.context == root.context)
            #expect(prerequisite.evaluatedAt == root.evaluatedAt)
            #expect(prerequisite.errorCode == nil)
        }
        // The exposure verdict in the metadata stays the verdict of the flag.
        #expect(result.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
    }

    @Test("tracks the prerequisites of a failed evaluation, without exposures", arguments: ["precomputed", "rules"])
    func failedEvaluationPrerequisites(kind: String) async throws {
        let tracker = FlagsTrackerMock()
        let provider = dependentProvider(kind, tracker: tracker)
        try await provider.initialize(initialContext: staticUser)

        let result = try provider.getBooleanEvaluation(key: "failing-root", defaultValue: false, context: staticUser)

        #expect(result.errorCode == .general)
        #expect(tracker.evaluationEvents.map(\.key) == ["missing", "failing-root"])
        #expect(tracker.evaluationEvents.map(\.errorCode) == ["FLAG_NOT_FOUND", "GENERAL"])
        // A failed evaluation serves no value, so no prerequisite is on its path.
        #expect(tracker.exposures.map(\.key) == ["failing-root"])
        #expect(tracker.rumEvaluations.map(\.key) == ["failing-root"])
    }

    @Test("sends only the prerequisite exposures for an opted-out subject")
    func optedOutSubjectPrerequisites() async throws {
        let tracker = FlagsTrackerMock()
        let optedOut = Fixtures.context("static-user", ["plan": .string("free"), "dd_evaluation_telemetry_opt_out": .boolean(true)])
        let configuration = DatadogCoreProvider.Configuration(enableEvaluationTelemetryOptOutParameter: true)
        let provider = dependentProvider("rules", tracker: tracker, configuration: configuration)
        try await provider.initialize(initialContext: optedOut)

        _ = try provider.getBooleanEvaluation(key: "root", defaultValue: false, context: optedOut)

        #expect(tracker.exposures.map(\.key) == ["on-path", "root"])
        #expect(tracker.evaluationEvents.isEmpty)
        #expect(tracker.rumEvaluations.isEmpty)
    }

    @Test("does not stamp a verdict for an allocation that does not log exposures")
    func noLogIsNotAnExposure() async throws {
        let tracker = FlagsTrackerMock()
        let canada = Fixtures.context("rules-user", ["country": .string("CA")])
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker)
        try await provider.initialize(initialContext: canada)

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: canada)

        #expect(result.flagMetadata["doLog"] == .boolean(false))
        #expect(result.flagMetadata["__dd_exposure_cache_hit"] == nil)
        #expect(result.flagMetadata["__dd_core_configuration_id"] == nil)
    }

    @Test("leaves the assignment token out of tracking")
    func assignmentTokenIsNotTracked() async throws {
        let tracker = FlagsTrackerMock()
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker)
        let context = Fixtures.context("rules-user", ["country": .string("US"), "dd_assignment_token": .string("header.payload.signature")])
        try await provider.initialize(initialContext: context)

        _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(tracker.exposures.first?.context?.attributes == ["country": .string("US")])
    }

    @Test("emits another exposure when the precomputed configuration timestamp changes")
    func newConfigurationIsANewExposure() async throws {
        let tracker = FlagsTrackerMock()
        let provider = makeProvider(Fixtures.precomputedWire, tracker: tracker)
        try await provider.initialize(initialContext: staticUser)
        let first = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: staticUser)

        provider.setConfiguration(.fromString(Fixtures.wire(precomputed: Fixtures.precomputedEntry(createdAt: "2026-07-07T00:00:00.000Z"))))
        let second = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: staticUser)

        #expect(first.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
        #expect(second.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
        #expect(first.flagMetadata["__dd_core_configuration_id"] != second.flagMetadata["__dd_core_configuration_id"])
    }

    @Test("keeps exposures deduplicated when only retrieval metadata changes", arguments: ["precomputed", "rules"])
    func refetchIsTheSameConfiguration(kind: String) async throws {
        let tracker = FlagsTrackerMock()
        let context = kind == "rules" ? rulesUser : staticUser
        func wire(etag: String, fetchedAt: Double) -> String {
            kind == "rules"
                ? Fixtures.rulesWire(etag: etag, fetchedAt: fetchedAt)
                : Fixtures.wire(precomputed: Fixtures.precomputedEntry(etag: etag).merging(["fetchedAt": fetchedAt]) { _, new in new })
        }
        func evaluate(_ provider: DatadogCoreProvider) throws -> [String: FlagMetadataValue] {
            kind == "rules"
                ? try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context).flagMetadata
                : try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: context).flagMetadata
        }
        let provider = makeProvider(wire(etag: "first", fetchedAt: 1), tracker: tracker)
        try await provider.initialize(initialContext: context)
        let first = try evaluate(provider)

        provider.setConfiguration(.fromString(wire(etag: "first", fetchedAt: 2)))
        let refetched = try evaluate(provider)
        provider.setConfiguration(.fromString(wire(etag: "second", fetchedAt: 3)))
        let changedTag = try evaluate(provider)

        #expect(first["__dd_exposure_cache_hit"] == .boolean(false))
        #expect(refetched["__dd_exposure_cache_hit"] == .boolean(true))
        #expect(changedTag["__dd_exposure_cache_hit"] == .boolean(true))
        #expect(refetched["__dd_core_configuration_id"] == first["__dd_core_configuration_id"])
        #expect(try provider.getConfiguration()?.toString().contains("second") == true)
    }

    @Test("waits for the shared cache to load before initialize completes")
    func initializeWaitsForTheExposureCache() async throws {
        let tracker = FlagsTrackerMock()
        tracker.holdsExposureCacheLoad = true
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker)
        let finished = Locked(false)

        let initialization = Task {
            try await provider.initialize(initialContext: rulesUser)
            finished.set(true)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(finished.value == false)

        tracker.finishLoadingExposureCache()
        try await initialization.value
        #expect(finished.value == true)
    }

    // MARK: - Evaluation telemetry opt-out

    @Test("sends only the exposure for an opted-out subject")
    func optedOutSubject() async throws {
        let tracker = FlagsTrackerMock()
        let optedOut = Fixtures.context("rules-user", ["country": .string("US"), "dd_evaluation_telemetry_opt_out": .boolean(true)])
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker, configuration: .init(enableEvaluationTelemetryOptOutParameter: true))
        try await provider.initialize(initialContext: optedOut)

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: optedOut)

        // The attribute remains available to targeting and exposures.
        #expect(result.value == true)
        #expect(result.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
        #expect(tracker.exposures.count == 1)
        #expect(tracker.evaluationEvents.isEmpty)
        #expect(tracker.rumEvaluations.isEmpty)
    }

    @Test("tracks every subject when the opt-out parameter is not enabled")
    func optOutParameterDisabled() async throws {
        let tracker = FlagsTrackerMock()
        let optedOut = Fixtures.context("rules-user", ["country": .string("US"), "dd_evaluation_telemetry_opt_out": .boolean(true)])
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker)
        try await provider.initialize(initialContext: optedOut)

        _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: optedOut)

        #expect(tracker.evaluationEvents.count == 1)
        #expect(tracker.rumEvaluations.count == 1)
    }

    @Test("opts out only with boolean true", arguments: [Value.string("true"), .integer(1), .boolean(false), .null])
    func onlyBooleanTrueOptsOut(value: Value) async throws {
        let tracker = FlagsTrackerMock()
        let context = Fixtures.context("rules-user", ["country": .string("US"), "dd_evaluation_telemetry_opt_out": value])
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker, configuration: .init(enableEvaluationTelemetryOptOutParameter: true))
        try await provider.initialize(initialContext: context)

        _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(tracker.evaluationEvents.count == 1)
        #expect(tracker.rumEvaluations.count == 1)
    }

    @Test("keeps telemetry suppressed while the last context set opted out")
    func lastContextOptedOut() async throws {
        let tracker = FlagsTrackerMock()
        let optedOut = Fixtures.context("rules-user", ["country": .string("US"), "dd_evaluation_telemetry_opt_out": .boolean(true)])
        let provider = makeProvider(Fixtures.rulesWire, tracker: tracker, configuration: .init(enableEvaluationTelemetryOptOutParameter: true))
        try await provider.initialize(initialContext: optedOut)

        _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: rulesUser)
        #expect(tracker.evaluationEvents.isEmpty)

        try await provider.onContextSet(oldContext: optedOut, newContext: rulesUser)
        _ = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: rulesUser)
        #expect(tracker.evaluationEvents.count == 1)
    }
}

/// A value that a test and a task share.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Value

    init(_ value: Value) {
        storedValue = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func set(_ value: Value) {
        lock.lock()
        storedValue = value
        lock.unlock()
    }
}
