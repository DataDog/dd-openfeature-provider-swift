/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Foundation
import Testing
import OpenFeature
@_spi(Internal)
import DatadogFlags
import DatadogInternal
@testable import DatadogOpenFeatureProvider

/// A native client that returns the exposure decisions queued for each flag, in order.
internal final class ExposureFlagsClientMock: DatadogFlagsClientMock, FlagsClientInternal, @unchecked Sendable {
    private let lock = NSLock()
    private var queued: [String: [FlagExposureDecision]] = [:]
    var allocationKeys: [String: String] = [:]
    var metadata: [String: [String: AnyValue]] = [:]
    var extendedEvaluationDetails: [String: String] = [:]
    var observations: [(FlagEvaluationObservation, FlagsEvaluationContext)] = []

    func queue(_ key: String, _ decisions: FlagExposureDecision...) {
        lock.lock()
        defer { lock.unlock() }
        queued[key, default: []].append(contentsOf: decisions)
    }

    func resolveDetails<T>(
        key: String,
        defaultValue: T
    ) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        var details = getDetails(key: key, defaultValue: defaultValue)
        details.allocationKey = allocationKeys[key]
        details.flagMetadata = metadata[key] ?? [:]
        lock.lock()
        let decision = queued[key]?.isEmpty == false ? queued[key]!.removeFirst() : .none
        lock.unlock()
        return FlagDetailsWithExposure(
            details: details,
            exposure: decision,
            extendedEvaluationDetails: extendedEvaluationDetails[key],
            telemetry: FlagEvaluationTelemetry(
                evaluatedAtMs: 1,
                observeFullEvaluationData: false,
                evaluationTelemetryOptedOut: false,
                valueType: "boolean",
                doLog: decision.isExposure,
                serialID: 1,
                exposureFeatures: [:],
                evaluationFeatures: [:]
            )
        )
    }

    func observeEvaluation(_ evaluation: FlagEvaluationObservation, context: FlagsEvaluationContext) {
        lock.lock()
        observations.append((evaluation, context))
        lock.unlock()
    }
}

extension FlagExposureDecision {
    static let none = FlagExposureDecision(
        isExposure: false,
        isCacheHit: false,
        targetingKey: nil,
        features: [:]
    )

    static func exposure(
        cacheHit: Bool,
        targetingKey: String? = "user-1",
        features: [String: AnyValue] = [:]
    ) -> FlagExposureDecision {
        FlagExposureDecision(isExposure: true, isCacheHit: cacheHit, targetingKey: targetingKey, features: features)
    }
}

/// Collects hook evaluations from several threads under a lock.
internal final class EvaluationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ExposureEvaluation] = []

    func record(_ evaluation: ExposureEvaluation) {
        lock.lock()
        defer { lock.unlock() }
        values.append(evaluation)
    }

    var all: [ExposureEvaluation] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

internal final class RecordingLogger: CoreLogger, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [(CoreLoggerLevel, String)] = []

    func log(_ level: CoreLoggerLevel, message: @autoclosure () -> String, error: Error?) {
        let message = message()
        lock.lock()
        defer { lock.unlock() }
        records.append((level, message))
    }

    func messages(at level: CoreLoggerLevel) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return records.filter { $0.0 == level }.map(\.1)
    }
}

private struct CallbackError: Error {}

private struct OtherProviderMetadata: ProviderMetadata {
    let name: String? = "other"
}

@Suite("ExposureHook end to end", .serialized)
struct ExposureHookEndToEndTests {
    private func makeClient(_ native: DatadogFlagsClientMock, hook: ExposureHook) async -> Client {
        await OpenFeatureAPI.shared.setProviderAndWait(
            provider: DatadogProvider(flagsClient: native),
            initialContext: MutableContext(
                targetingKey: "user-1",
                structure: MutableStructure(attributes: ["tier": .string("gold")])
            )
        )
        let client = OpenFeatureAPI.shared.getClient(name: UUID().uuidString, version: nil)
        client.addHooks(hook)
        return client
    }

    @Test("A first evaluation is a new exposure, and a repeat is a cache hit")
    func firstAndRepeat() async throws {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on", reason: "TARGETING_MATCH")
        native.allocationKeys["flag"] = "allocation"
        native.queue(
            "flag",
            .exposure(
                cacheHit: false,
                features: [
                    "holdout.key": .string("h-1"),
                    "holdout.weight": .double(0.5),
                    "holdout.on": .bool(true)
                ]
            ),
            .exposure(cacheHit: true)
        )
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hook: ExposureHook { recorder.record($0) })

        #expect(client.getBooleanDetails(key: "flag", defaultValue: false).value == true)
        #expect(client.getBooleanDetails(key: "flag", defaultValue: false).value == true)

        let all = recorder.all
        try #require(all.count == 2)
        let first = all[0]
        #expect(first.flagKey == "flag")
        #expect(first.variant == "on")
        #expect(first.allocationKey == "allocation")
        #expect(first.targetingKey == "user-1")
        #expect(first.evaluationContext?.getTargetingKey() == "user-1")
        #expect(first.errorCode == nil)
        #expect(first.features == [
            "holdout.key": .string("h-1"),
            "holdout.weight": .double(0.5),
            "holdout.on": .boolean(true)
        ])
        #expect(first.isExposure && !first.isCacheHit && first.shouldSend)
        #expect(all[1].isExposure && all[1].isCacheHit && !all[1].shouldSend)
        #expect(native.observations.count == 2, "the provider-owned final hook observes each resolution exactly once")
    }

    @Test("Dependencies callback in trace order and one callback failure does not stop later records")
    func dependencyCallbacksAreStatelessAndIsolated() async {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "root", value: .bool(true), variant: "root-on", reason: "TARGETING_MATCH")
        native.allocationKeys["root"] = "root-allocation"
        native.queue("root", .exposure(cacheHit: false))
        native.extendedEvaluationDetails["root"] =
            #"{"version":1,"evaluatedAtMs":1,"observeFullEvaluationData":false,"parentEvaluations":["#
            + #"{"flagKey":"selected","variant":"on","reason":"TARGETING_MATCH","allocationKey":"a","#
            + #""doLog":true,"isPresentInAssignment":true,"exposureCacheHit":false},"#
            + #"{"flagKey":"rejected","variant":"off","reason":"DEFAULT","allocationKey":"b","#
            + #""doLog":true,"isPresentInAssignment":false},"#
            + #"{"flagKey":"failed","reason":"ERROR","errorCode":"FLAG_NOT_FOUND","#
            + #""doLog":false,"isPresentInAssignment":false}]}"#
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hook: ExposureHook { evaluation in
            recorder.record(evaluation)
            if evaluation.flagKey == "selected" { throw CallbackError() }
        })

        _ = client.getBooleanDetails(key: "root", defaultValue: false)

        #expect(recorder.all.map(\.flagKey) == ["selected", "rejected", "failed", "root"])
        #expect(recorder.all.map(\.isExposure) == [true, false, false, true])
        #expect(recorder.all[2].errorCode == .flagNotFound)
    }

    @Test("Absent or invalid dependency envelopes degrade to exactly one root callback")
    func invalidDependencyEnvelopesAreRootOnly() async throws {
        let oversizedParents = (0...64)
            .map {
                #"{"flagKey":"parent-\#($0)","reason":"DEFAULT","doLog":false,"isPresentInAssignment":false}"#
            }
            .joined(separator: ",")
        let envelopes: [String?] = [
            nil,
            "not-json",
            #"{"version":99,"evaluatedAtMs":1,"observeFullEvaluationData":false,"parentEvaluations":["#
                + #"{"flagKey":"partial","reason":"DEFAULT","doLog":false,"isPresentInAssignment":false}]}"#,
            #"{"version":1,"evaluatedAtMs":1,"observeFullEvaluationData":false,"parentEvaluations":["#
                + #"\#(oversizedParents)]}"#
        ]

        for envelope in envelopes {
            let native = ExposureFlagsClientMock()
            native.setupFlag(key: "root", value: .bool(true), variant: "root-on", reason: "TARGETING_MATCH")
            native.allocationKeys["root"] = "root-allocation"
            native.queue("root", .exposure(cacheHit: false))
            native.extendedEvaluationDetails["root"] = envelope
            let recorder = EvaluationRecorder()
            let client = await makeClient(native, hook: ExposureHook { recorder.record($0) })

            let details = client.getBooleanDetails(key: "root", defaultValue: false)

            #expect(details.value == true)
            #expect(recorder.all.map(\.flagKey) == ["root"])
            #expect(native.observations.count == 1)
        }
    }

    @Test("Split features reach OpenFeature metadata as __dd_feature entries with the allocation key")
    func metadataCarriesHookFeatures() async {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on")
        native.allocationKeys["flag"] = "allocation"
        native.metadata["flag"] = ["__dd_feature.holdout.key": .string("h-1")]
        let client = await makeClient(native, hook: ExposureHook { _ in })

        let details = client.getBooleanDetails(key: "flag", defaultValue: false)

        #expect(details.flagMetadata["allocationKey"] == .string("allocation"))
        #expect(details.flagMetadata["__dd_feature.holdout.key"] == .string("h-1"))
        #expect(details.flagMetadata["__dd_exposure_feature.holdout.key"] == nil)
        #expect(details.flagMetadata["__dd_evaluation_feature.holdout.key"] == nil)
    }

    @Test("A throwing callback leaves the evaluation unchanged and logs the first failure as a warning")
    func throwingCallback() async {
        let logger = RecordingLogger()
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on")
        let client = await makeClient(native, hook: ExposureHook({ _ in throw CallbackError() }, logger: { logger }))

        for _ in 0..<3 {
            let details = client.getBooleanDetails(key: "flag", defaultValue: false)
            #expect(details.value == true)
            #expect(details.errorCode == nil)
        }

        #expect(logger.messages(at: .warn).filter { $0.contains("callback failed") }.count == 1)
        #expect(logger.messages(at: .debug).filter { $0.contains("callback failed") }.count == 2)
    }

    @Test("A native client without the internal API gives non-exposures")
    func nativeClientWithoutDecisions() async {
        let native = DatadogFlagsClientMock()
        native.setupFlag(key: "plain", value: .bool(true), variant: "on")
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hook: ExposureHook { recorder.record($0) })

        _ = client.getBooleanDetails(key: "plain", defaultValue: false)

        #expect(recorder.all.map(\.isExposure) == [false])
    }
}

@Suite("ExposureHook decision matching")
struct ExposureHookMatchingTests {
    private func handle(
        _ hook: ExposureHook,
        provider: String? = "datadog",
        errorCode: ErrorCode? = nil,
        metadata: [String: FlagMetadataValue] = [:]
    ) {
        hook.handle(
            flagKey: "flag",
            variant: "on",
            flagMetadata: metadata,
            errorCode: errorCode,
            context: MutableContext(targetingKey: "A"),
            providerName: provider
        )
    }

    @Test("The exposure verdict is reconstructed from final metadata")
    func statelessVerdict() {
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }
        handle(hook, metadata: [
            DatadogProviderMetadata.allocationKey: .string("allocation"),
            DatadogProviderMetadata.doLog: .boolean(true),
            DatadogProviderMetadata.exposureCacheHit: .boolean(true),
            "__dd_feature.cohort": .string("one")
        ])

        #expect(recorder.all.first?.isExposure == true)
        #expect(recorder.all.first?.isCacheHit == true)
        #expect(recorder.all.first?.features == ["cohort": .string("one")])
    }

    @Test("A failed evaluation is a non-exposure")
    func failedEvaluation() {
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }
        handle(hook, errorCode: .general, metadata: [
            DatadogProviderMetadata.allocationKey: .string("allocation"),
            DatadogProviderMetadata.doLog: .boolean(true)
        ])

        #expect(recorder.all.map(\.isExposure) == [false])
        #expect(recorder.all.first?.errorCode == .general)
    }

    @Test("Evaluations of other providers are skipped with one warning")
    func otherProvider() {
        let logger = RecordingLogger()
        let recorder = EvaluationRecorder()
        let hook = ExposureHook({ recorder.record($0) }, logger: { logger })

        handle(hook, provider: "other")
        handle(hook, provider: nil)

        #expect(recorder.all.isEmpty)
        #expect(logger.messages(at: .warn).filter { $0.contains("DatadogProvider") }.count == 1)
    }
}

@Suite("Native errors in OpenFeature details")
struct NativeErrorMappingTests {
    @Test("A native evaluation error becomes an OpenFeature error code with reason ERROR", arguments: [
        (FlagEvaluationError.providerNotReady, ErrorCode.providerNotReady),
        (.flagNotFound, .flagNotFound),
        (.typeMismatch, .typeMismatch),
        (.invalidContext, .invalidContext)
    ])
    func mapsError(native: FlagEvaluationError, expected: ErrorCode) {
        let evaluation = ProviderEvaluation(FlagDetails(key: "flag", value: false, reason: "DEFAULT", error: native))
        #expect(evaluation.errorCode == expected)
        #expect(evaluation.reason == Reason.error.rawValue)
    }

    @Test("A successful evaluation keeps its reason and has no error code")
    func success() {
        let evaluation = ProviderEvaluation(
            FlagDetails(key: "flag", value: true, variant: "on", reason: "TARGETING_MATCH")
        )
        #expect(evaluation.errorCode == nil)
        #expect(evaluation.reason == "TARGETING_MATCH")
    }

    @Test("The exposure hook reports a mapped native error as a non-exposure")
    func hookSeesMappedError() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let recorder = EvaluationRecorder()
                let hook = ExposureHook { recorder.record($0) }
                let details = FlagDetails(key: "flag", value: false, error: .flagNotFound)
                let evaluation = ProviderEvaluation(details)
                hook.handle(
                    flagKey: "flag",
                    variant: evaluation.variant,
                    flagMetadata: evaluation.flagMetadata,
                    errorCode: evaluation.errorCode,
                    context: MutableContext(targetingKey: "A"),
                    providerName: "datadog"
                )
                #expect(recorder.all.first?.errorCode == .flagNotFound)
                #expect(recorder.all.first?.isExposure == false)
                continuation.resume()
            }
        }
    }
}
