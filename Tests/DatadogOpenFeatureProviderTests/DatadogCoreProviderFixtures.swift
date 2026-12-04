/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2025-Present Datadog, Inc.
 */

import Combine
import Foundation
import Network
import OpenFeature
@_spi(Internal)
import DatadogFlags
@testable import DatadogOpenFeatureProvider

/// The configurations of the browser SDK's `DatadogCoreProvider` tests.
internal enum CoreProviderFixtures {
    /// The rules response of the browser's `rules-v1-wire.json`: the environment "prod", and one boolean flag, `test-flag`.
    /// It serves "on" to every subject, with the reason TARGETING_MATCH where `country` is "US", and SPLIT elsewhere.
    static let rulesResponse = "CgQIABAAEgRwcm9kGm0KCXRlc3QtZmxhZxJgCAAQBBoECAAoASIsCgphbGxvY2F0aW9uEAAaDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByABKAEiJgoIZmFsbGJhY2saDBIKCgRzYWx0EAEYZCIMCgQIABBkEAAYByACIgYSBAoCCAMiAgoAKgJvbioDb2ZmKgJVUyoHY291bnRyeTIEXlVTJDoJCgExCgEyCgEzSgYqBAgAEAJQAA=="

    /// The browser's `rules-v1-wire.json`.
    static let rulesWire = rulesWire(etag: "rules-etag")

    /// The browser's `precomputedConfiguration`: one string flag, computed for the context `static-user` with the plan `free`.
    static let precomputedWire = wire(precomputed: precomputedEntry())

    static func rulesWire(etag: String, fetchedAt: Double? = nil) -> String {
        wire(rules: rulesEntry(etag: etag, fetchedAt: fetchedAt))
    }

    static func rulesEntry(response: String = rulesResponse, etag: String? = nil, fetchedAt: Double? = nil) -> [String: Any] {
        var entry: [String: Any] = ["response": response]
        entry["etag"] = etag
        entry["fetchedAt"] = fetchedAt
        return entry
    }

    /// `rulesResponse` with the configuration's `observe_full_evaluation_data` set to `consent`: field 10, a varint.
    /// A protobuf decoder keeps the last value of a field, so the appended field wins.
    static func rulesResponse(observeFullEvaluationData consent: Bool) -> String {
        let body = Data(base64Encoded: rulesResponse) ?? Data()
        return (body + [0x50, consent ? 1 : 0]).base64EncodedString()
    }

    static func precomputedEntry(
        context: [String: Any] = ["targetingKey": "static-user", "plan": "free"],
        createdAt: String = "2026-07-06T23:01:56.822Z",
        etag: String? = nil,
        observeFullEvaluationData: Bool? = nil
    ) -> [String: Any] {
        let flag: [String: Any] = [
            "allocationKey": "static-allocation",
            "variationKey": "static-variation",
            "variationType": "string",
            "variationValue": "static-value",
            "reason": "TARGETING_MATCH",
            "doLog": true,
        ]
        var attributes: [String: Any] = ["createdAt": createdAt, "flags": ["static-flag": flag]]
        attributes["observeFullEvaluationData"] = observeFullEvaluationData
        var entry: [String: Any] = ["response": json(["data": ["attributes": attributes]]), "context": context]
        entry["etag"] = etag
        return entry
    }

    /// A rules response with dependent flags. Each flag is Boolean, and serves `on` (true) from an allocation that logs
    /// exposures:
    /// - `root`: its first allocation, `off-path-rule`, needs `off-path` to serve `absent-variant`, which it does not.
    ///   Its second allocation, `on-path-rule`, needs `on-path` to serve `on`, and serves.
    /// - `on-path` and `off-path`: they serve every subject, from `on-path-allocation` and `off-path-allocation`.
    /// - `failing-root`: it needs `missing`, a flag that the configuration does not have.
    static let dependentRulesResponse = "Gi0KB29uLXBhdGgSIhAEGgIoASIaChJvbi1wYXRoLWFsbG9jYXRpb24iAiADKAEaLwoIb2ZmLXBhdGgSIxAEGgIoASIbChNvZmYtcGF0aC1hbGxvY2F0aW9uIgIgAygBGj8KBHJvb3QSNxAEGgIoASIXCg1vZmYtcGF0aC1ydWxlEAAiAiABKAEiFgoMb24tcGF0aC1ydWxlEAEiAiABKAEaLgoMZmFpbGluZy1yb290Eh4QBBoCKAEiFgoMbWlzc2luZy1ydWxlEAIiAiABKAEqAm9uKgdvbi1wYXRoKghvZmYtcGF0aCoOYWJzZW50LXZhcmlhbnQqB21pc3NpbmdKBloECAIQA0oGWgQIARAASgZaBAgEEAA="

    /// A precomputed entry for `static-user` with the flags of `dependentRulesResponse`, as the server computes them,
    /// with its `dependencyEvaluations`. The server could not evaluate `failing-root`: its prerequisite `missing` failed.
    static func dependentPrecomputedEntry() -> [String: Any] {
        func flag(_ allocationKey: String, dependencies: [[String: Any]]? = nil) -> [String: Any] {
            var flag: [String: Any] = [
                "allocationKey": allocationKey, "variationKey": "on", "variationType": "boolean",
                "variationValue": true, "reason": "TARGETING_MATCH", "doLog": true,
            ]
            flag["dependencyEvaluations"] = dependencies
            return flag
        }
        let flags = [
            "root": flag("on-path-rule", dependencies: [
                ["flagKey": "off-path", "isPresentInAssignment": false],
                ["flagKey": "on-path", "isPresentInAssignment": true],
            ]),
            "on-path": flag("on-path-allocation"),
            "off-path": flag("off-path-allocation"),
        ]
        let failingRoot: [String: Any] = [
            "reason": "ERROR", "errorCode": "GENERAL",
            "dependencyEvaluations": [["flagKey": "missing", "reason": "ERROR", "errorCode": "FLAG_NOT_FOUND"]],
        ]
        let attributes: [String: Any] = [
            "createdAt": "2026-07-06T23:01:56.822Z", "flags": flags, "flagEvaluationErrors": ["failing-root": failingRoot],
        ]
        return ["response": json(["data": ["attributes": attributes]]), "context": ["targetingKey": "static-user", "plan": "free"]]
    }

    /// A portable configuration string with these entries.
    static func wire(precomputed: Any? = nil, rules: Any? = nil) -> String {
        var envelope: [String: Any] = ["version": 1]
        envelope["precomputed"] = precomputed
        envelope["rules"] = rules
        return json(envelope)
    }

    static func context(_ targetingKey: String, _ attributes: [String: Value] = [:]) -> MutableContext {
        MutableContext(targetingKey: targetingKey, structure: MutableStructure(attributes: attributes))
    }

    private static func json(_ object: Any) -> String {
        // swiftlint:disable:next force_try
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }
}

/// Records the events of a provider.
internal final class ProviderEventRecorder {
    private(set) var events: [ProviderEvent] = []
    private var subscription: AnyCancellable?

    init(_ provider: DatadogCoreProvider) {
        subscription = provider.observe().sink { [weak self] event in
            if let event {
                self?.events.append(event)
            }
        }
    }
}

/// Records the calls of `DatadogCoreProvider` to the tracker. Exposures follow the tracker's repeat rule, without
/// the features and attributes that the tracker also compares.
internal final class FlagsTrackerMock: FlagsTracking {
    private(set) var exposures: [FlagsTracker.Evaluation] = []
    private(set) var evaluationEvents: [FlagsTracker.Evaluation] = []
    private(set) var rumEvaluations: [FlagsTracker.Evaluation] = []
    private var recordedExposures: Set<String> = []
    /// When `true`, `loadExposureCache` completes only at `finishLoadingExposureCache()`.
    var holdsExposureCacheLoad = false
    private var pendingLoad: (() -> Void)?

    func loadExposureCache(completion: @escaping () -> Void) {
        if holdsExposureCacheLoad {
            pendingLoad = completion
        } else {
            completion()
        }
    }

    func finishLoadingExposureCache() {
        pendingLoad?()
        pendingLoad = nil
    }

    func sendFlagExposure(_ evaluation: FlagsTracker.Evaluation) -> FlagExposureDecision {
        exposures.append(evaluation)
        let targetingKey = evaluation.context?.targetingKey
        guard evaluation.errorCode == nil, let assignment = evaluation.assignment, assignment.doLog, let targetingKey else {
            return FlagExposureDecision(isExposure: false, isCacheHit: false, targetingKey: targetingKey, features: [:])
        }
        let entry = [evaluation.key, targetingKey, assignment.allocationKey, assignment.variationKey, evaluation.configurationID ?? ""]
        let isNew = recordedExposures.insert(entry.joined(separator: "|")).inserted
        return FlagExposureDecision(isExposure: true, isCacheHit: !isNew, targetingKey: targetingKey, features: [:])
    }

    func sendFlagEvaluationEvent(_ evaluation: FlagsTracker.Evaluation) {
        evaluationEvents.append(evaluation)
    }

    func sendFlagRUMEvaluation(_ evaluation: FlagsTracker.Evaluation) {
        rumEvaluations.append(evaluation)
    }
}

/// An HTTP server on the loopback interface that answers every request with the same response.
internal final class LocalHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.datadoghq.openfeature-provider.tests.http-server")
    private let response: Data
    private let lock = NSLock()
    private var receivedRequestLines: [String] = []

    /// The first line of each request, such as `GET /rules HTTP/1.1`.
    var requestLines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return receivedRequestLines
    }

    init(headers: [String: String], body: Data) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        var head = "HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        response = Data((head + "\r\n").utf8) + body
    }

    /// Starts the server, and returns the URL of `path` on it.
    func start(path: String) async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            self?.answer(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // The listener calls the handler on `queue`, so the handler removes itself before any other call.
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw URLError(.badURL)
        }
        return url
    }

    func stop() {
        listener.cancel()
    }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else {
                return
            }
            if let line = data.flatMap({ String(data: $0, encoding: .utf8) })?.components(separatedBy: "\r\n").first {
                self.lock.lock()
                self.receivedRequestLines.append(line)
                self.lock.unlock()
            }
            connection.send(content: self.response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
