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

// MARK: - Context Conversion Tests (OpenFeature → DatadogFlags)

@Suite("Basic Context Conversion")
internal struct BasicContextConversionTests {
    @Test("Basic context with targeting key and attributes")
    func basicContextConversion() async throws {
        // Given
        let context = ImmutableContext(
            targetingKey: "user123",
            structure: ImmutableStructure(attributes: [
                "email": Value.string("test@example.com"),
                "age": Value.integer(25),
            ])
        )

        // When
        let flagsContext = try FlagsEvaluationContext(context)

        // Then
        #expect(flagsContext.targetingKey == "user123")
        #expect(flagsContext.attributes["email"] == AnyValue.string("test@example.com"))
        #expect(flagsContext.attributes["age"] == AnyValue.int(25)) // Preserved as integer
    }

    @Test("Context without targeting key")
    func contextWithNoTargetingKey() async throws {
        let context = ImmutableContext(
            structure: ImmutableStructure(attributes: [
                "region": Value.string("us-west-2"),
                "plan": Value.string("premium"),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey.isEmpty)
        #expect(flagsContext.attributes["region"] == AnyValue.string("us-west-2"))
        #expect(flagsContext.attributes["plan"] == AnyValue.string("premium"))
    }

    @Test("Context with empty attributes")
    func contextWithEmptyAttributes() async throws {
        let context = ImmutableContext(
            targetingKey: "user456",
            structure: ImmutableStructure(attributes: [:])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "user456")
        #expect(flagsContext.attributes.isEmpty)
    }
}

@Suite("Type Preservation and Complex Types")
internal struct TypeConversionTests {
    @Test("Complex attribute types with type preservation")
    func contextWithComplexAttributeTypes() async throws {
        let context = ImmutableContext(
            targetingKey: "user789",
            structure: ImmutableStructure(attributes: [
                "string": Value.string("text"),
                "integer": Value.integer(42),
                "double": Value.double(3.14),
                "boolean": Value.boolean(true),
                "null": Value.null,
                "structure": Value.structure([
                    "nested": Value.string("value"),
                    "count": Value.integer(10),
                ]),
                "list": Value.list([
                    Value.string("item1"),
                    Value.string("item2"),
                ]),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "user789")

        // All values should be preserved with their original types
        #expect(flagsContext.attributes["string"] == AnyValue.string("text"))
        #expect(flagsContext.attributes["integer"] == AnyValue.int(42))
        #expect(flagsContext.attributes["double"] == AnyValue.double(3.14))
        #expect(flagsContext.attributes["boolean"] == AnyValue.bool(true))
        #expect(flagsContext.attributes["null"] == AnyValue.null)

        // Complex types should be preserved as dictionaries
        let structureValue = flagsContext.attributes["structure"]
        #expect(structureValue != nil)
        if case .dictionary(let dict) = structureValue {
            #expect(dict["nested"] == AnyValue.string("value"))
            #expect(dict["count"] == AnyValue.int(10))
        }

        // Arrays should be preserved as arrays
        let listValue = flagsContext.attributes["list"]
        #expect(listValue != nil)
        if case .array(let array) = listValue {
            #expect(array.count == 2)
            #expect(array[0] == AnyValue.string("item1"))
            #expect(array[1] == AnyValue.string("item2"))
        }
    }

    @Test("Context with date should throw error")
    func contextWithDateShouldThrow() async throws {
        let context = ImmutableContext(
            targetingKey: "user_with_date",
            structure: ImmutableStructure(attributes: [
                "date": Value.date(Date(timeIntervalSince1970: 1_609_459_200)) // 2021-01-01
            ])
        )

        // Date conversion should now throw an error instead of falling back to string
        #expect(throws: OpenFeatureError.valueNotConvertableError) {
            _ = try FlagsEvaluationContext(context)
        }
    }

    @Test("Date assignment token remains an unusable credential without failing the context")
    func dateAssignmentTokenDoesNotFailContext() throws {
        let context = ImmutableContext(
            targetingKey: "subject",
            structure: ImmutableStructure(attributes: [
                "dd_assignment_token": .date(Date(timeIntervalSince1970: 1_609_459_200)),
                "plan": .string("premium"),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "subject")
        #expect(flagsContext.attributes["dd_assignment_token"] == .bool(false))
        #expect(flagsContext.attributes["plan"] == .string("premium"))
    }

    @Test("Unusable assignment-token values do not require targeting-value conversion")
    func unusableAssignmentTokensDoNotFailContext() throws {
        let date = Value.date(Date(timeIntervalSince1970: 1_609_459_200))
        let values: [Value] = [
            .boolean(true), .integer(42), .double(1.5), date,
            .list([date]), .structure(["nested": date]),
        ]
        for value in values {
            let context = ImmutableContext(
                targetingKey: "subject",
                structure: ImmutableStructure(attributes: [
                    "dd_assignment_token": value,
                    "plan": .string("premium"),
                ])
            )
            let flagsContext = try FlagsEvaluationContext(context)
            #expect(flagsContext.attributes["dd_assignment_token"] == .bool(false))
            #expect(flagsContext.attributes["plan"] == .string("premium"))
        }
    }

    @Test("String and absent assignment credentials preserve context-update semantics")
    func assignmentTokenStringsAndRemoval() throws {
        let cases: [(Value, AnyValue)] = [
            (.string("opaque-token"), .string("opaque-token")),
            (.string(""), .string("")),
            (.null, .null),
        ]
        for (token, expectedToken) in cases {
            let context = ImmutableContext(
                targetingKey: "subject",
                structure: ImmutableStructure(attributes: ["dd_assignment_token": token])
            )
            let flagsContext = try FlagsEvaluationContext(context)
            #expect(flagsContext.attributes["dd_assignment_token"] == expectedToken)
        }
        #expect(try FlagsEvaluationContext(ImmutableContext(targetingKey: "subject")).attributes["dd_assignment_token"] == nil)
    }

    @Test("Assignment token does not stop conversion of other attributes")
    func assignmentTokenKeepsOtherAttributes() throws {
        // Enough keys that the token is rarely iterated last, so an early loop exit would drop attributes.
        for token in [Value.string("opaque-token"), .integer(1)] {
            var attributes: [String: Value] = ["dd_assignment_token": token]
            for i in 0..<50 {
                attributes["attr\(i)"] = .string("v\(i)")
            }
            let context = ImmutableContext(targetingKey: "subject", structure: ImmutableStructure(attributes: attributes))

            let flagsContext = try FlagsEvaluationContext(context)

            #expect(flagsContext.attributes.count == 51)
            for i in 0..<50 {
                #expect(flagsContext.attributes["attr\(i)"] == .string("v\(i)"))
            }
        }
    }

    @Test("Large numbers and numeric edge cases")
    func contextWithLargeNumbers() async throws {
        let context = ImmutableContext(
            targetingKey: "user_numbers",
            structure: ImmutableStructure(attributes: [
                "maxInt64": Value.integer(Int64.max),
                "minInt64": Value.integer(Int64.min),
                "largeDouble": Value.double(Double.greatestFiniteMagnitude),
                "smallDouble": Value.double(Double.leastNonzeroMagnitude),
                "negativeDouble": Value.double(-999.999),
                "zero": Value.integer(0),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "user_numbers")
        #expect(flagsContext.attributes["maxInt64"] == AnyValue.int(Int(Int64.max)))
        #expect(flagsContext.attributes["minInt64"] == AnyValue.int(Int(Int64.min)))
        #expect(flagsContext.attributes["zero"] == AnyValue.int(0))

        // Check that large/small doubles are preserved as doubles
        #expect(flagsContext.attributes["largeDouble"] == AnyValue.double(Double.greatestFiniteMagnitude))
        #expect(flagsContext.attributes["smallDouble"] == AnyValue.double(Double.leastNonzeroMagnitude))
        #expect(flagsContext.attributes["negativeDouble"] == AnyValue.double(-999.999))
    }

    @Test("Deeply nested structures")
    func contextWithNestedStructures() async throws {
        // Test deeply nested structure conversion
        let context = ImmutableContext(
            targetingKey: "nested_user",
            structure: ImmutableStructure(attributes: [
                "profile": Value.structure([
                    "personal": Value.structure([
                        "name": Value.structure([
                            "first": Value.string("John"),
                            "last": Value.string("Doe"),
                        ]),
                        "age": Value.integer(30),
                    ]),
                    "settings": Value.structure([
                        "theme": Value.string("dark"),
                        "notifications": Value.list([
                            Value.string("email"),
                            Value.string("push"),
                            Value.string("sms"),
                        ]),
                    ]),
                ]),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "nested_user")

        // Complex nested structure should be preserved as nested dictionaries
        let profileValue = flagsContext.attributes["profile"]
        #expect(profileValue != nil)
        if case .dictionary(let profile) = profileValue {
            if case .dictionary(let personal) = profile["personal"] {
                if case .dictionary(let name) = personal["name"] {
                    #expect(name["first"] == AnyValue.string("John"))
                    #expect(name["last"] == AnyValue.string("Doe"))
                }
                #expect(personal["age"] == AnyValue.int(30))
            }
            if case .dictionary(let settings) = profile["settings"] {
                #expect(settings["theme"] == AnyValue.string("dark"))
                if case .array(let notifications) = settings["notifications"] {
                    #expect(notifications.contains(AnyValue.string("email")))
                    #expect(notifications.contains(AnyValue.string("push")))
                    #expect(notifications.contains(AnyValue.string("sms")))
                }
            }
        }
    }
}

@Suite("String Edge Cases and Special Characters")
internal struct StringHandlingTests {
    @Test("Special characters and encoding")
    func contextWithSpecialCharacters() async throws {
        let context = ImmutableContext(
            targetingKey: "user-special_123",
            structure: ImmutableStructure(attributes: [
                "email": Value.string("user+test@example.com"),
                "name": Value.string("José María"),
                "description": Value.string("Line 1\nLine 2\tTabbed"),
                "json": Value.string("{\"key\": \"value\"}"),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "user-special_123")
        #expect(flagsContext.attributes["email"] == AnyValue.string("user+test@example.com"))
        #expect(flagsContext.attributes["name"] == AnyValue.string("José María"))
        #expect(flagsContext.attributes["description"] == AnyValue.string("Line 1\nLine 2\tTabbed"))
        #expect(flagsContext.attributes["json"] == AnyValue.string("{\"key\": \"value\"}"))
    }

    @Test("String attribute edge cases")
    func contextAttributeEdgeCases() async throws {
        let context = ImmutableContext(
            targetingKey: "edge_cases",
            structure: ImmutableStructure(attributes: [
                "empty_string": Value.string(""),
                "whitespace": Value.string("   "),
                "newlines": Value.string("\n\n\n"),
                "unicode": Value.string("🎉 Hello 世界 🌍"),
                "very_long": Value.string(String(repeating: "x", count: 1_000)),
            ])
        )

        let flagsContext = try FlagsEvaluationContext(context)

        #expect(flagsContext.targetingKey == "edge_cases")
        #expect(flagsContext.attributes["empty_string"] == AnyValue.string(""))
        #expect(flagsContext.attributes["whitespace"] == AnyValue.string("   "))
        #expect(flagsContext.attributes["newlines"] == AnyValue.string("\n\n\n"))
        #expect(flagsContext.attributes["unicode"] == AnyValue.string("🎉 Hello 世界 🌍"))
        if case .string(let longString) = flagsContext.attributes["very_long"] {
            #expect(longString.count == 1_000)
        }
    }
}
