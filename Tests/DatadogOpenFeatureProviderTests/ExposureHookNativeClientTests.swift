/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import XCTest
import Foundation
import OpenFeature
import DatadogFlags
@testable import DatadogCore
@testable import DatadogOpenFeatureProvider

/// Pins the exposure decisions that `ExposureHook` gets from the real native client, so the Latest SDK Compatibility
/// job also catches a change in the meaning of the internal API, not only a compile break.
final class ExposureHookNativeClientTests: XCTestCase {
    @MainActor
    func testHookGetsTheNativeExposureDecision() async throws {
        let ready = expectation(description: "exposure hook intake ready")
        let server = try ProviderLocalIntake(ready: ready)
        server.start()
        await fulfillment(of: [ready], timeout: 5)
        defer { server.stop() }
        let instanceName = "provider-exposure-hook-\(UUID().uuidString)"
        let core = Datadog.initialize(with: .init(clientToken: "local-intake-token", env: "local-test"), trackingConsent: .granted, instanceName: instanceName)
        defer { Datadog.internalFlushAndDeinitialize(instanceName: instanceName) }
        Flags.enable(with: .init(customFlagsEndpoint: try server.url("assignments"), customExposureEndpoint: try server.url("exposures")), in: core)
        let api = OpenFeatureAPI()
        defer { api.clearProvider() }
        await api.setProviderAndWait(provider: DatadogProvider(core: core), initialContext: ImmutableContext(targetingKey: "local-user"))
        let recorder = EvaluationRecorder()
        let client = api.getClient()
        client.addHooks(ExposureHook { recorder.record($0) })

        XCTAssertTrue(client.getBooleanValue(key: "local-flag", defaultValue: false))
        XCTAssertTrue(client.getBooleanValue(key: "local-flag", defaultValue: false))

        let all = recorder.all
        XCTAssertEqual(all.map(\.isExposure), [true, true])
        XCTAssertEqual(all.map(\.shouldSend), [true, false])
        XCTAssertEqual(all.map(\.targetingKey), ["local-user", "local-user"])
    }
}
