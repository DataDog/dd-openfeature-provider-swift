/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import Foundation
import OpenFeature
import DatadogCore
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// The whole path of a saved configuration, with the Datadog SDK and a local rules endpoint: fetch, save, read again,
/// install, then evaluate through OpenFeature.
@Suite("DatadogCoreProvider end to end")
internal struct DatadogCoreProviderEndToEndTests {
    @Test("fetches the rules, saves them, reads them again and evaluates them")
    func rulesEndToEnd() async throws {
        // Given: the Datadog SDK with Flags, and a rules endpoint.
        let body = try #require(Data(base64Encoded: CoreProviderFixtures.rulesResponse))
        let server = try LocalHTTPServer(headers: ["ETag": "\"v1\""], body: body)
        let endpoint = try await server.start(path: "/rules")
        defer { server.stop() }
        let instanceName = "core-provider-end-to-end-\(UUID().uuidString)"
        let core = Datadog.initialize(
            with: Datadog.Configuration(clientToken: "end-to-end-token", env: "test"),
            trackingConsent: .pending,
            instanceName: instanceName
        )
        defer { Datadog.stopInstance(named: instanceName) }
        // The tracker records exposures in its cache only, so nothing leaves the device.
        Flags.enable(
            with: Flags.Configuration(customFlagsEndpoint: endpoint, trackExposures: false, trackEvaluations: false, rumIntegrationEnabled: false),
            in: core
        )

        // When: fetch, save, read again, install.
        let fetched = try await FlagsConfiguration.fetchRules(core: core)
        let saved = try fetched.toString()
        let provider = DatadogCoreProvider(core: core)
        provider.setConfiguration(.fromString(saved))
        let api = OpenFeatureAPI()
        let subject = CoreProviderFixtures.context("user-\(UUID().uuidString)", ["country": .string("US")])
        await api.setProviderAndWait(provider: provider, initialContext: subject)

        // Then
        #expect(server.requestLines == ["GET /rules?dd_env=test HTTP/1.1"])
        #expect(saved.contains(#""etag":"\"v1\"""#))
        let first = api.getClient().getBooleanDetails(key: "test-flag", defaultValue: false)
        #expect(first.value == true)
        #expect(first.variant == "on")
        #expect(first.reason == "TARGETING_MATCH")
        #expect(first.errorCode == nil)
        #expect(first.flagMetadata["__dd_exposure_cache_hit"] == .boolean(false))
        let repeated = api.getClient().getBooleanDetails(key: "test-flag", defaultValue: false)
        #expect(repeated.flagMetadata["__dd_exposure_cache_hit"] == .boolean(true))
    }
}
