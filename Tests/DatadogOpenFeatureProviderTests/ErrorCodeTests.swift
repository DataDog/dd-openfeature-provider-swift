/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Testing
import OpenFeature
@testable import DatadogOpenFeatureProvider

@Suite("OpenFeature error-code transport")
struct ErrorCodeTests {
    @Test("Integer-backed errors round-trip through canonical wire names")
    func canonicalNames() {
        let cases: [(ErrorCode, String)] = [
            (.providerNotReady, "PROVIDER_NOT_READY"),
            (.flagNotFound, "FLAG_NOT_FOUND"),
            (.parseError, "PARSE_ERROR"),
            (.typeMismatch, "TYPE_MISMATCH"),
            (.targetingKeyMissing, "TARGETING_KEY_MISSING"),
            (.invalidContext, "INVALID_CONTEXT"),
            (.general, "GENERAL"),
            (.providerFatal, "PROVIDER_FATAL")
        ]

        for (error, canonicalName) in cases {
            #expect(error.canonicalName == canonicalName)
            #expect(ErrorCode(canonicalName: canonicalName) == error)
        }
        #expect(ErrorCode(canonicalName: "UNKNOWN") == nil)
    }
}
