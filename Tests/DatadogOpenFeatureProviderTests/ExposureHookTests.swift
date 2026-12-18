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

    func queue(_ key: String, _ decisions: FlagExposureDecision...) {
        lock.lock()
        defer { lock.unlock() }
        queued[key, default: []].append(contentsOf: decisions)
    }

    func getDetailsWithExposure<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        var details = getDetails(key: key, defaultValue: defaultValue)
        details.allocationKey = allocationKeys[key]
        details.flagMetadata = metadata[key] ?? [:]
        lock.lock()
        let decision = queued[key]?.isEmpty == false ? queued[key]!.removeFirst() : .none
        lock.unlock()
        return FlagDetailsWithExposure(details: details, exposure: decision)
    }
}

extension FlagExposureDecision {
    static let none = FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: nil, features: [:])

    static func exposure(cacheHit: Bool, targetingKey: String? = "user-1", features: [String: AnyValue] = [:]) -> FlagExposureDecision {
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

/// A native client whose evaluations fail with `error`, as the SDK reports them.
internal final class FailingFlagsClientMock: DatadogFlagsClientMock, FlagsClientInternal, @unchecked Sendable {
    private let error: FlagEvaluationError

    init(error: FlagEvaluationError) {
        self.error = error
        super.init()
    }

    func getDetailsWithExposure<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        FlagDetailsWithExposure(
            details: FlagDetails(key: key, value: defaultValue, error: error),
            exposure: FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: "user-1", features: [:])
        )
    }
}

/// Re-evaluates the flag once from its `after` stage, which OpenFeature runs before any `finally` stage.
private final class ReevaluatingHook: Hook, @unchecked Sendable {
    typealias HookValue = Bool
    var client: Client?
    private var hasReevaluated = false

    func supportsFlagValueType(flagValueType: FlagValueType) -> Bool {
        true
    }

    func after<HookValue>(ctx: HookContext<HookValue>, details: FlagEvaluationDetails<HookValue>, hints: [String: Any]) {
        guard !hasReevaluated, let client else {
            return
        }
        hasReevaluated = true
        _ = client.getBooleanDetails(key: ctx.flagKey, defaultValue: false)
    }
}

/// Each test uses its own `OpenFeatureAPI`, so no OpenFeature state is shared with other suites.
@Suite("ExposureHook end to end")
struct ExposureHookEndToEndTests {
    private static let goldContext = ImmutableContext(targetingKey: "user-1", structure: ImmutableStructure(attributes: ["tier": .string("gold")]))

    private func makeClient(
        _ native: DatadogFlagsClientMock,
        hooks: any Hook...,
        context: EvaluationContext? = Self.goldContext
    ) async -> Client {
        let api = OpenFeatureAPI()
        if let context {
            await api.setProviderAndWait(provider: DatadogProvider(flagsClient: native), initialContext: context)
        } else {
            await api.setProviderAndWait(provider: DatadogProvider(flagsClient: native))
        }
        let client = api.getClient(name: nil, version: nil)
        for hook in hooks {
            client.addHooks(hook)
        }
        return client
    }

    private func exposureMock(_ decisions: FlagExposureDecision...) -> ExposureFlagsClientMock {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on")
        native.allocationKeys["flag"] = "allocation"
        for decision in decisions {
            native.queue("flag", decision)
        }
        return native
    }

    @Test("A first evaluation is a new exposure, and a repeat is a cache hit")
    func firstAndRepeat() async throws {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on", reason: "TARGETING_MATCH")
        native.allocationKeys["flag"] = "allocation"
        native.queue(
            "flag",
            .exposure(cacheHit: false, features: ["holdout.key": .string("h-1"), "holdout.weight": .double(0.5), "holdout.on": .bool(true)]),
            .exposure(cacheHit: true)
        )
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hooks: ExposureHook { recorder.record($0) })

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
        #expect(first.evaluationContext?.getValue(key: "tier") == .string("gold"))
        #expect(first.errorCode == nil)
        #expect(first.features == ["holdout.key": .string("h-1"), "holdout.weight": .double(0.5), "holdout.on": .boolean(true)])
        #expect(first.isExposure && !first.isCacheHit && first.shouldSend)
        #expect(all[1].isExposure && all[1].isCacheHit && !all[1].shouldSend)
    }

    @Test("Split features reach OpenFeature metadata as __dd_feature entries with the allocation key")
    func metadataCarriesHookFeatures() async {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on")
        native.allocationKeys["flag"] = "allocation"
        native.metadata["flag"] = ["__dd_feature.holdout.key": .string("h-1")]
        let client = await makeClient(native, hooks: ExposureHook { _ in })

        let details = client.getBooleanDetails(key: "flag", defaultValue: false)

        #expect(details.flagMetadata == [
            "__dd_observe_full_evaluation_data": .boolean(false),
            "allocationKey": .string("allocation"),
            "__dd_feature.holdout.key": .string("h-1"),
        ])
    }

    @Test("An exposure carries its decision ID in the flag metadata")
    func metadataCarriesDecisionID() async {
        let client = await makeClient(exposureMock(.exposure(cacheHit: false), .exposure(cacheHit: false)), hooks: ExposureHook { _ in })

        let first = client.getBooleanDetails(key: "flag", defaultValue: false).flagMetadata["__dd_exposure_decision"]?.asInteger()
        let second = client.getBooleanDetails(key: "flag", defaultValue: false).flagMetadata["__dd_exposure_decision"]?.asInteger()

        #expect(first != nil && second != nil && first != second)
    }

    @Test("Without an ExposureHook, equal evaluations keep equal details and no decision ID")
    func noHookKeepsEqualDetails() async {
        await ExposureDecisionStore.$recordingOverride.withValue(false) {
            let client = await makeClient(exposureMock(.exposure(cacheHit: false), .exposure(cacheHit: true)))

            let first = client.getBooleanDetails(key: "flag", defaultValue: false)
            let second = client.getBooleanDetails(key: "flag", defaultValue: false)

            #expect(first.flagMetadata["__dd_exposure_decision"] == nil)
            #expect(first == second)
        }
    }

    @Test("A non-exposure with hook features gives the hook its features")
    func nonExposureWithHookFeatures() async throws {
        let recorder = EvaluationRecorder()
        let holdout = FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: "user-1", features: ["holdout.key": .string("h-1")])
        let client = await makeClient(exposureMock(holdout), hooks: ExposureHook { recorder.record($0) })

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(!evaluation.isExposure && !evaluation.shouldSend)
        #expect(evaluation.features == ["holdout.key": .string("h-1")])
    }

    @Test("A throwing callback leaves the evaluation unchanged and logs the first failure as a warning")
    func throwingCallback() async {
        let logger = RecordingLogger()
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "flag", value: .bool(true), variant: "on")
        let client = await makeClient(native, hooks: ExposureHook({ _ in throw CallbackError() }, logger: { logger }))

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
        let client = await makeClient(native, hooks: ExposureHook { recorder.record($0) })

        _ = client.getBooleanDetails(key: "plain", defaultValue: false)

        #expect(recorder.all.map(\.isExposure) == [false])
    }

    @Test("Before the first context, the hook reports the exposure of assignments cached for an earlier subject")
    func cachedSubjectBeforeContext() async throws {
        let recorder = EvaluationRecorder()
        let client = await makeClient(
            exposureMock(.exposure(cacheHit: false, targetingKey: "cached-user")),
            hooks: ExposureHook { recorder.record($0) },
            context: nil
        )

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(evaluation.shouldSend)
        #expect(evaluation.targetingKey == "cached-user")
        #expect(evaluation.evaluationContext?.getTargetingKey() == "cached-user")
    }

    @Test("While a context change is in flight, the hook reports the subject that the SDK evaluated")
    func contextChangeInFlight() async throws {
        let recorder = EvaluationRecorder()
        // OpenFeature holds user-1; the SDK still serves and exposes the previous subject.
        let client = await makeClient(
            exposureMock(.exposure(cacheHit: false, targetingKey: "previous-user")),
            hooks: ExposureHook { recorder.record($0) }
        )

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(evaluation.isExposure && evaluation.shouldSend)
        #expect(evaluation.targetingKey == "previous-user")
        // The OpenFeature context's attributes did not produce this value.
        #expect(evaluation.evaluationContext?.getTargetingKey() == "previous-user")
        #expect(evaluation.evaluationContext?.getValue(key: "tier") == nil)
    }

    @Test("A re-evaluation of the same flag in an after hook keeps each evaluation's own decision")
    func afterHookReevaluation() async {
        let reevaluating = ReevaluatingHook()
        let recorder = EvaluationRecorder()
        let client = await makeClient(
            exposureMock(.exposure(cacheHit: false), .exposure(cacheHit: true)),
            hooks: reevaluating,
            ExposureHook { recorder.record($0) }
        )
        reevaluating.client = client

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        // The inner evaluation completes first, with the cache hit; the outer one keeps its new exposure.
        #expect(recorder.all.map(\.shouldSend) == [false, true])
    }

    @Test("The callback context omits the assignment token, which still reaches the SDK")
    func callbackContextOmitsAssignmentToken() async throws {
        let native = exposureMock(.exposure(cacheHit: false))
        let context = ImmutableContext(
            targetingKey: "user-1",
            structure: ImmutableStructure(attributes: ["dd_assignment_token": .string("jwt"), "tier": .string("gold")])
        )
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hooks: ExposureHook { recorder.record($0) }, context: context)

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let copy = try #require(recorder.all.first?.evaluationContext)
        #expect(copy.getValue(key: "dd_assignment_token") == nil)
        #expect(copy.getValue(key: "tier") == .string("gold"))
        #expect(copy.getTargetingKey() == "user-1")
        #expect(native.lastSetContext?.attributes["dd_assignment_token"] == .string("jwt"))
        #expect(context.getValue(key: "dd_assignment_token") == .string("jwt"))
    }

    @Test("A context without a targeting key reaches the hook as the empty subject id of the Datadog exposure")
    func emptyTargetingKey() async throws {
        let recorder = EvaluationRecorder()
        // The SDK evaluates `FlagsEvaluationContext(targetingKey: "")` and records the exposure under "".
        let client = await makeClient(
            exposureMock(.exposure(cacheHit: false, targetingKey: "")),
            hooks: ExposureHook { recorder.record($0) },
            context: ImmutableContext()
        )

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(evaluation.targetingKey == "")
        #expect(evaluation.shouldSend)
    }

    @Test("A successful evaluation that is not an exposure has shouldSend false")
    func successfulNonExposure() async throws {
        let recorder = EvaluationRecorder()
        let notAnExposure = FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: "user-1", features: [:])
        let client = await makeClient(exposureMock(notAnExposure), hooks: ExposureHook { recorder.record($0) })

        _ = client.getBooleanDetails(key: "flag", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(evaluation.errorCode == nil && evaluation.variant == "on")
        #expect(!evaluation.isExposure && !evaluation.isCacheHit && !evaluation.shouldSend)
    }

    @Test("A native evaluation error reaches the hook with its error code, as a non-exposure", arguments: [
        (FlagEvaluationError.flagNotFound, ErrorCode.flagNotFound),
        (.typeMismatch, .typeMismatch),
        (.general, .general),
        (.parseError, .parseError),
    ])
    func nativeErrorReachesTheHook(error: FlagEvaluationError, expected: ErrorCode) async throws {
        let recorder = EvaluationRecorder()
        let client = await makeClient(FailingFlagsClientMock(error: error), hooks: ExposureHook { recorder.record($0) })

        let details = client.getBooleanDetails(key: "failing", defaultValue: false)

        let evaluation = try #require(recorder.all.first)
        #expect(details.errorCode == expected)
        #expect(evaluation.errorCode == expected)
        #expect(evaluation.variant == nil && evaluation.allocationKey == nil)
        #expect(!evaluation.isExposure && !evaluation.isCacheHit && !evaluation.shouldSend)
    }

    @Test("An evaluation that the provider throws for still reaches the hook in its finally stage")
    func providerThrows() async throws {
        let recorder = EvaluationRecorder()
        let client = await makeClient(exposureMock(), hooks: ExposureHook { recorder.record($0) })

        // A date default value has no native form, so the provider throws and OpenFeature skips the `after` stage.
        let details = client.getObjectDetails(key: "flag", defaultValue: .date(Date()))

        let evaluation = try #require(recorder.all.first)
        #expect(details.errorCode == .general)
        #expect(evaluation.errorCode == .general)
        #expect(!evaluation.isExposure && !evaluation.shouldSend)
    }

    @Test("Every flag type records the SDK decision for the hook")
    func everyFlagType() async {
        let native = ExposureFlagsClientMock()
        native.setupFlag(key: "type-bool", value: .bool(true), variant: "on")
        native.setupFlag(key: "type-string", value: .string("s"), variant: "on")
        native.setupFlag(key: "type-int", value: .int(1), variant: "on")
        native.setupFlag(key: "type-double", value: .double(1.5), variant: "on")
        native.setupFlag(key: "type-object", value: .dictionary(["k": .string("v")]), variant: "on")
        let keys = ["type-bool", "type-string", "type-int", "type-double", "type-object"]
        for key in keys {
            native.allocationKeys[key] = "allocation"
            native.queue(key, .exposure(cacheHit: false))
        }
        let recorder = EvaluationRecorder()
        let client = await makeClient(native, hooks: ExposureHook { recorder.record($0) })

        _ = client.getBooleanDetails(key: "type-bool", defaultValue: false)
        _ = client.getStringDetails(key: "type-string", defaultValue: "")
        _ = client.getIntegerDetails(key: "type-int", defaultValue: 0)
        _ = client.getDoubleDetails(key: "type-double", defaultValue: 0)
        _ = client.getObjectDetails(key: "type-object", defaultValue: .null)

        #expect(recorder.all.map(\.flagKey) == keys)
        #expect(recorder.all.allSatisfy { $0.errorCode == nil && $0.shouldSend })
    }
}

@Suite("ExposureHook decision lookup")
struct ExposureHookDecisionLookupTests {
    private func handle(
        _ hook: ExposureHook,
        targetingKey: String?,
        decision: FlagExposureDecision? = nil,
        errorCode: ErrorCode? = nil,
        provider: String? = "datadog"
    ) {
        var metadata: [String: FlagMetadataValue] = ["allocationKey": .string("allocation")]
        if let decision, let id = ExposureDecisionStore.record(decision) {
            metadata["__dd_exposure_decision"] = .integer(id)
        }
        hook.handle(
            flagKey: "flag",
            variant: errorCode == nil ? "on" : nil,
            flagMetadata: metadata,
            errorCode: errorCode,
            context: targetingKey.map { ImmutableContext(targetingKey: $0) },
            providerName: provider
        )
    }

    @Test("A failed evaluation is a non-exposure")
    func failedEvaluation() {
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }

        handle(hook, targetingKey: "A", decision: .exposure(cacheHit: false, targetingKey: "A", features: ["k": .string("v")]), errorCode: .general)

        #expect(recorder.all.map(\.isExposure) == [false])
        #expect(recorder.all.first?.errorCode == .general)
        #expect(recorder.all.first?.features.isEmpty == true)
    }

    @Test("Without a decision, the hook reports the OpenFeature context, or no targeting key without one")
    func noDecision() {
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }

        handle(hook, targetingKey: "A")
        handle(hook, targetingKey: nil)

        #expect(recorder.all.map(\.targetingKey) == ["A", nil])
        #expect(recorder.all.map(\.isExposure) == [false, false])
    }

    @Test("Evaluations of other providers are skipped with one warning")
    func otherProvider() {
        let logger = RecordingLogger()
        let recorder = EvaluationRecorder()
        let hook = ExposureHook({ recorder.record($0) }, logger: { logger })

        handle(hook, targetingKey: "A", provider: "other")
        handle(hook, targetingKey: "A", provider: nil)

        #expect(recorder.all.isEmpty)
        #expect(logger.messages(at: .warn).filter { $0.contains("DatadogProvider") }.count == 1)
    }

    @Test("The evaluation context is a copy")
    func contextCopy() {
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }
        let context = MutableTestContext(targetingKey: "A")

        hook.handle(flagKey: "flag", variant: "on", flagMetadata: [:], errorCode: nil, context: context, providerName: "datadog")
        context.targetingKey = "changed"

        #expect(recorder.all.first?.evaluationContext?.getTargetingKey() == "A")
    }

    @Test("The store keeps the newest decisions")
    func capacity() throws {
        _ = ExposureHook { _ in }
        let first = try #require(ExposureDecisionStore.record(.none))
        var last = first
        for _ in 0..<ExposureDecisionStore.capacity {
            last = try #require(ExposureDecisionStore.record(.none))
        }

        #expect(ExposureDecisionStore.find(first) == nil)
        #expect(ExposureDecisionStore.find(last) != nil)
    }

    @Test("Concurrent evaluations keep their own decisions")
    func concurrentThreads() {
        let native = ExposureFlagsClientMock()
        let keys = (0..<8).map { "flag-\($0)" }
        for key in keys {
            native.setupFlag(key: key, value: .bool(true), variant: "on")
            native.allocationKeys[key] = "allocation"
        }
        for _ in 0..<50 {
            for (index, key) in keys.enumerated() {
                native.queue(key, .exposure(cacheHit: index.isMultiple(of: 2), targetingKey: "A"))
            }
        }
        let provider = DatadogProvider(flagsClient: native)
        let recorder = EvaluationRecorder()
        let hook = ExposureHook { recorder.record($0) }

        DispatchQueue.concurrentPerform(iterations: keys.count * 50) { index in
            let key = keys[index % keys.count]
            let evaluation = try? provider.getBooleanEvaluation(key: key, defaultValue: false, context: nil)
            hook.handle(
                flagKey: key,
                variant: evaluation?.variant,
                flagMetadata: evaluation?.flagMetadata ?? [:],
                errorCode: nil,
                context: ImmutableContext(targetingKey: "A"),
                providerName: "datadog"
            )
        }

        let all = recorder.all
        #expect(all.count == keys.count * 50)
        for (index, key) in keys.enumerated() {
            #expect(all.filter { $0.flagKey == key }.allSatisfy { $0.isExposure && $0.isCacheHit == index.isMultiple(of: 2) })
        }
    }
}

@Suite("ExposureHook native errors")
struct ExposureHookNativeErrorTests {
    @Test("A successful evaluation keeps its reason and has no error code")
    func success() {
        let evaluation = ProviderEvaluation(FlagDetails(key: "flag", value: true, variant: "on", reason: "TARGETING_MATCH"))
        #expect(evaluation.errorCode == nil)
        #expect(evaluation.reason == "TARGETING_MATCH")
    }
}

/// OpenFeature 0.4.0 removed `MutableContext`, so this test-only context checks that `ExposureHook` copies the context.
private final class MutableTestContext: EvaluationContext {
    var targetingKey: String
    init(targetingKey: String) { self.targetingKey = targetingKey }
    func getTargetingKey() -> String { targetingKey }
    func deepCopy() -> EvaluationContext { MutableTestContext(targetingKey: targetingKey) }
    func keySet() -> Set<String> { [] }
    func getValue(key: String) -> Value? { nil }
    func asMap() -> [String: Value] { [:] }
    func asObjectMap() -> [String: AnyHashable?] { [:] }
}
