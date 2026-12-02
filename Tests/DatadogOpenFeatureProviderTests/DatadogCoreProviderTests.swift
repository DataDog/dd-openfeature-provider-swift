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

/// The browser SDK's `DatadogCoreProvider` tests (`core-provider.spec.ts`), ported.
@Suite("DatadogCoreProvider")
internal struct DatadogCoreProviderTests {
    private typealias Fixtures = CoreProviderFixtures

    private func makeProvider(_ wire: String? = nil) -> DatadogCoreProvider {
        let provider = DatadogCoreProvider(configuration: .init(), tracker: nil)
        if let wire {
            provider.setConfiguration(.fromString(wire))
        }
        return provider
    }

    @Test("has core provider metadata")
    func metadata() {
        let provider = makeProvider(Fixtures.rulesWire)

        #expect(provider.metadata.name == "datadog-core")
        #expect(provider.hooks.isEmpty)
    }

    @Test("evaluates rules locally with the supplied context")
    func rulesEvaluation() async throws {
        let provider = makeProvider(Fixtures.rulesWire)
        let canada = Fixtures.context("user-1", ["country": .string("CA")])
        let unitedStates = Fixtures.context("user-1", ["country": .string("US")])

        try await provider.initialize(initialContext: canada)
        let split = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: canada)
        #expect(split.value == true)
        #expect(split.variant == "on")
        #expect(split.reason == "SPLIT")
        #expect(split.flagMetadata["allocationKey"] == .string("fallback"))
        #expect(split.flagMetadata["doLog"] == .boolean(false))
        #expect(split.errorCode == nil)

        try await provider.onContextSet(oldContext: canada, newContext: unitedStates)
        let match = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: unitedStates)
        #expect(match.value == true)
        #expect(match.variant == "on")
        #expect(match.reason == "TARGETING_MATCH")
        #expect(match.flagMetadata["allocationKey"] == .string("allocation"))
        #expect(match.flagMetadata["doLog"] == .boolean(true))
        #expect(match.flagMetadata["__dd_do_log"] == .boolean(true))
        #expect(match.flagMetadata["__dd_allocation_key"] == .string("allocation"))
    }

    @Test("evaluates the context that OpenFeature passes, without the assignment token")
    func evaluatesTheResolvedContext() async throws {
        let provider = makeProvider(Fixtures.rulesWire)
        try await provider.initialize(initialContext: Fixtures.context("user-1", ["country": .string("CA")]))
        let context = Fixtures.context("user-1", ["country": .string("US"), "dd_assignment_token": .string("header.payload.signature")])

        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(result.reason == "TARGETING_MATCH")
    }

    @Test("stays ready and evaluates valid rules when the precomputed branch is invalid")
    func invalidPrecomputedEntry() async throws {
        let provider = makeProvider(Fixtures.wire(precomputed: ["response": "{}"], rules: Fixtures.rulesEntry()))
        let context = Fixtures.context("user-1", ["country": .string("US")])

        try await provider.initialize(initialContext: context)
        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(result.value == true)
        #expect(result.variant == "on")
        #expect(result.reason == "TARGETING_MATCH")
    }

    @Test("stays ready with matching precomputed data when the rules branch is invalid")
    func invalidRulesEntry() async throws {
        let provider = makeProvider(Fixtures.wire(precomputed: Fixtures.precomputedEntry(), rules: Fixtures.rulesEntry(response: "%")))
        let context = Fixtures.context("static-user", ["plan": .string("free")])

        try await provider.initialize(initialContext: context)
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: context)

        #expect(result.value == "static-value")
        #expect(result.variant == "static-variation")
    }

    @Test("uses a rules parse error when mismatched precomputed data cannot fall back to rules")
    func rulesParseError() async throws {
        let provider = makeProvider(Fixtures.wire(precomputed: Fixtures.precomputedEntry(), rules: Fixtures.rulesEntry(response: "%")))
        let context = Fixtures.context("other-user")
        let message = "Rules configuration response could not be decoded"

        await #expect(throws: OpenFeatureError.parseError(message: message)) {
            try await provider.initialize(initialContext: context)
        }
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: context)
        #expect(result.value == "default")
        #expect(result.reason == "ERROR")
        #expect(result.errorCode == .parseError)
        #expect(result.errorMessage == message)
    }

    @Test("uses precomputed configuration only when the context matches")
    func precomputedEvaluation() async throws {
        let provider = makeProvider(Fixtures.precomputedWire)
        let context = Fixtures.context("static-user", ["plan": .string("free")])

        try await provider.initialize(initialContext: context)
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: context)

        #expect(result.value == "static-value")
        #expect(result.variant == "static-variation")
        #expect(result.reason == "TARGETING_MATCH")
        #expect(result.flagMetadata["allocationKey"] == .string("static-allocation"))
        #expect(result.flagMetadata["__dd_core_configuration_id"] != nil)
    }

    @Test("treats an empty initialization context literally")
    func emptyInitializationContext() async throws {
        let provider = makeProvider(Fixtures.wire(precomputed: Fixtures.precomputedEntry(context: ["targetingKey": "test-subject-key"])))

        await #expect(throws: OpenFeatureError.invalidContextError) {
            try await provider.initialize(initialContext: nil)
        }
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: nil)
        #expect(result.value == "default")
        #expect(result.reason == "ERROR")
        #expect(result.errorCode == .invalidContext)
        #expect(result.errorMessage == "Precomputed flags configuration does not match the current context")
    }

    @Test("throws for precomputed-only context changes that do not match the configuration")
    func mismatchedContextChange() async throws {
        let provider = makeProvider(Fixtures.precomputedWire)
        let matching = Fixtures.context("static-user", ["plan": .string("free")])
        let other = Fixtures.context("other-user", ["plan": .string("free")])
        try await provider.initialize(initialContext: matching)

        await #expect(throws: OpenFeatureError.invalidContextError) {
            try await provider.onContextSet(oldContext: matching, newContext: other)
        }
        let result = try provider.getStringEvaluation(key: "static-flag", defaultValue: "default", context: other)
        #expect(result.value == "default")
        #expect(result.reason == "ERROR")
        #expect(result.errorCode == .invalidContext)
        #expect(result.errorMessage == "Precomputed flags configuration does not match the current context")
    }

    @Test("uses rules-based configuration when precomputed context does not match")
    func rulesFallback() async throws {
        let provider = makeProvider(Fixtures.wire(precomputed: Fixtures.precomputedEntry(), rules: Fixtures.rulesEntry()))
        let context = Fixtures.context("other-user", ["country": .string("US")])

        try await provider.initialize(initialContext: context)
        let result = try provider.getBooleanEvaluation(key: "test-flag", defaultValue: false, context: context)

        #expect(result.value == true)
        #expect(result.variant == "on")
        #expect(result.reason == "TARGETING_MATCH")
    }

    @Test("accepts configuration before registration and validates it against the initialization context")
    func configurationBeforeRegistration() async {
        let provider = makeProvider()
        let recorder = ProviderEventRecorder(provider)
        let api = OpenFeatureAPI()

        provider.setConfiguration(.fromString(Fixtures.precomputedWire))
        #expect(recorder.events.isEmpty)
        await api.setProviderAndWait(provider: provider, initialContext: Fixtures.context("static-user", ["plan": .string("free")]))

        #expect(recorder.events.isEmpty)
        #expect(api.getProviderStatus() == .ready)
        #expect(api.getClient().getStringValue(key: "static-flag", defaultValue: "default") == "static-value")
    }

    @Test("emits Ready when setConfiguration recovers from an invalid configuration")
    func readyAfterRecovery() async {
        let provider = makeProvider()
        let recorder = ProviderEventRecorder(provider)
        await #expect(throws: OpenFeatureError.providerNotReadyError) {
            try await provider.initialize(initialContext: nil)
        }

        provider.setConfiguration(.fromString(Fixtures.rulesWire))

        #expect(recorder.events == [.ready, .configurationChanged])
    }

    @Test("emits ConfigurationChanged for replacement configuration")
    func configurationChanged() async throws {
        let provider = makeProvider(Fixtures.rulesWire)
        try await provider.initialize(initialContext: nil)
        let recorder = ProviderEventRecorder(provider)

        provider.setConfiguration(.fromString(Fixtures.rulesWire(etag: "new-rules-etag")))

        #expect(recorder.events == [.configurationChanged])
    }

    @Test("emits Error when setConfiguration receives an invalid configuration")
    func errorEvent() async throws {
        let provider = makeProvider(Fixtures.rulesWire)
        try await provider.initialize(initialContext: nil)
        let recorder = ProviderEventRecorder(provider)
        let message = "Flags configuration contains no usable capability"

        provider.setConfiguration(.fromString(Fixtures.wire()))

        #expect(recorder.events == [.error(errorCode: .parseError, message: message)])
        let result = try provider.getBooleanEvaluation(key: "missing-flag", defaultValue: true, context: nil)
        #expect(result.errorCode == .parseError)
        #expect(result.errorMessage == message)
    }

    @Test("uses parse errors for malformed configured capabilities")
    func malformedCapability() async throws {
        let provider = makeProvider()
        let recorder = ProviderEventRecorder(provider)
        let message = "Rules configuration response could not be decoded"

        provider.setConfiguration(.fromString(Fixtures.wire(rules: Fixtures.rulesEntry(response: "%"))))

        #expect(recorder.events.isEmpty)
        await #expect(throws: OpenFeatureError.parseError(message: message)) {
            try await provider.initialize(initialContext: nil)
        }
        let result = try provider.getBooleanEvaluation(key: "missing-flag", defaultValue: true, context: nil)
        #expect(result.value == true)
        #expect(result.reason == "ERROR")
        #expect(result.errorCode == .parseError)
        #expect(result.errorMessage == message)
    }

    @Test("returns provider not ready when no evaluatable configuration is available")
    func providerNotReady() throws {
        let result = try makeProvider().getBooleanEvaluation(key: "missing-flag", defaultValue: true, context: nil)

        #expect(result.value == true)
        #expect(result.reason == "ERROR")
        #expect(result.errorCode == .providerNotReady)
        #expect(result.errorMessage == "No flags configuration has been set")
    }

    @Test("throws ProviderNotReadyError when initialized without evaluatable configuration")
    func initializeWithoutConfiguration() async {
        await #expect(throws: OpenFeatureError.providerNotReadyError) {
            try await makeProvider().initialize(initialContext: nil)
        }
    }

    @Test("evaluates every value type and keeps the configuration")
    func valueTypes() throws {
        let response = """
            {"data":{"attributes":{"createdAt":1731939805123,"flags":{\
            "integer-flag":{"allocationKey":"a","variationKey":"v","variationType":"NUMBER","variationValue":42,"doLog":true,"reason":"STATIC"},\
            "numeric-flag":{"allocationKey":"a","variationKey":"v","variationType":"NUMBER","variationValue":3.14,"doLog":true,"reason":"STATIC"},\
            "json-flag":{"allocationKey":"a","variationKey":"v","variationType":"OBJECT","variationValue":{"key":"value"},"doLog":true,"reason":"STATIC"}}}}}
            """
        let wire = Fixtures.wire(precomputed: ["response": response])
        let provider = makeProvider(wire)

        #expect(try provider.getIntegerEvaluation(key: "integer-flag", defaultValue: 0, context: nil).value == 42)
        #expect(try provider.getDoubleEvaluation(key: "numeric-flag", defaultValue: 0, context: nil).value == 3.14)
        let object = try provider.getObjectEvaluation(key: "json-flag", defaultValue: .null, context: nil)
        #expect(object.value == .structure(["key": .string("value")]))
        let mismatch = try provider.getStringEvaluation(key: "integer-flag", defaultValue: "default", context: nil)
        #expect(mismatch.errorCode == .typeMismatch)
        #expect(mismatch.errorMessage == nil)

        let saved = try #require(provider.getConfiguration()).toString()
        #expect(jsonObject(saved) == jsonObject(wire))
    }

    private func jsonObject(_ string: String) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: Data(string.utf8))) as? NSDictionary
    }
}
