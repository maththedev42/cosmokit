//
//  QARun.swift
//  cosmokit CLI
//
//  Contracts for a release-QA run: the device/OS metadata captured at start,
//  the per-step runner records, the reviewer's independent verdicts, the
//  on-disk store (`run.json` / `review.json`) and the overall verdict rule.
//

import Foundation

public struct QADeviceInfo: Codable, Equatable {
    public let udid: String
    public let name: String
    public let deviceType: String
    public let osName: String
    public let osVersion: String

    public init(udid: String, name: String, deviceType: String, osName: String, osVersion: String) {
        self.udid = udid
        self.name = name
        self.deviceType = deviceType
        self.osName = osName
        self.osVersion = osVersion
    }

    /// Builds device info from `simctl list devices --json` and
    /// `simctl list runtimes --json` output. The runtime key that owns the
    /// device in the devices JSON is matched against the runtimes identifiers;
    /// when no runtime entry matches, the OS name and version are derived from
    /// the runtime identifier suffix (e.g. `iOS-26-0` → iOS 26.0).
    public static func parse(devicesJSON: String, runtimesJSON: String, udid: String) -> QADeviceInfo? {
        guard
            let devicesRoot = try? JSONSerialization.jsonObject(with: Data(devicesJSON.utf8)) as? [String: Any],
            let devicesByRuntime = devicesRoot["devices"] as? [String: Any]
        else { return nil }

        var runtimeIdentifier: String?
        var deviceEntry: [String: Any]?
        for (key, value) in devicesByRuntime {
            guard let entries = value as? [[String: Any]] else { continue }
            if let match = entries.first(where: { ($0["udid"] as? String) == udid }) {
                runtimeIdentifier = key
                deviceEntry = match
                break
            }
        }
        guard let runtimeIdentifier, let device = deviceEntry else { return nil }

        let derived = derivePlatform(from: runtimeIdentifier)
        var osName = derived.name
        var osVersion = derived.version

        if
            let runtimesRoot = try? JSONSerialization.jsonObject(with: Data(runtimesJSON.utf8)) as? [String: Any],
            let runtimes = runtimesRoot["runtimes"] as? [[String: Any]],
            let runtime = runtimes.first(where: { ($0["identifier"] as? String) == runtimeIdentifier })
        {
            if let name = runtime["name"] as? String, !name.isEmpty {
                let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
                if let platform = parts.first { osName = platform }
                if parts.count > 1, !parts[1].isEmpty { osVersion = parts[1] }
            }
            if let version = runtime["version"] as? String, !version.isEmpty {
                osVersion = version
            }
        }

        return QADeviceInfo(
            udid: udid,
            name: device["name"] as? String ?? "",
            deviceType: device["deviceTypeIdentifier"] as? String ?? "",
            osName: osName,
            osVersion: osVersion
        )
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-26-0` → ("iOS", "26.0").
    private static func derivePlatform(from runtimeIdentifier: String) -> (name: String, version: String) {
        let suffix = runtimeIdentifier.split(separator: ".").last.map(String.init) ?? runtimeIdentifier
        let components = suffix.split(separator: "-").map(String.init)
        guard let name = components.first else { return (suffix, "") }
        let version = components.dropFirst().joined(separator: ".")
        return (name, version)
    }
}

public enum QAStepStatus: String, Codable, Equatable {
    case pass
    case fail
    case blocked
}

public enum QAReviewVerdict: String, Codable, Equatable {
    case pass
    case fail
}

public enum QAVerdict: String, Codable, Equatable {
    case pass
    case fail
    case incomplete

    /// Pass only when every scenario step has a runner status of pass, its
    /// capture file exists and the reviewer verdict is pass. Any fail or
    /// blocked step gives fail; anything missing gives incomplete.
    public static func compute(
        run: QARun,
        review: QAReview,
        captureExists: (String) -> Bool
    ) -> (verdict: QAVerdict, failures: [String]) {
        var failures: [String] = []
        var sawFailure = false
        var sawIncomplete = false

        for step in run.scenario.steps {
            let id = step.id
            let record = run.steps.first { $0.id == id }
            let stepReview = review.steps.first { $0.id == id }

            if let record {
                if record.status != .pass {
                    sawFailure = true
                    failures.append("step \(id): runner status \(record.status.rawValue)")
                } else if let capture = record.capture, !capture.isEmpty {
                    if !captureExists(capture) {
                        sawIncomplete = true
                        failures.append("step \(id): capture not found: \(capture)")
                    }
                } else {
                    sawIncomplete = true
                    failures.append("step \(id): no capture recorded")
                }
            } else {
                sawIncomplete = true
                failures.append("step \(id): no runner record")
            }

            if let stepReview {
                if stepReview.verdict != .pass {
                    sawFailure = true
                    let reason = stepReview.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if reason.isEmpty {
                        failures.append("step \(id): reviewer verdict fail")
                    } else {
                        failures.append("step \(id): reviewer verdict fail: \(reason)")
                    }
                }
            } else {
                sawIncomplete = true
                failures.append("step \(id): no reviewer verdict")
            }
        }

        let verdict: QAVerdict
        if sawFailure {
            verdict = .fail
        } else if sawIncomplete {
            verdict = .incomplete
        } else {
            verdict = .pass
        }
        return (verdict, failures)
    }
}

public struct QAStepRecord: Codable, Equatable {
    public let id: Int
    public let status: QAStepStatus
    public let actions: [String]
    public let note: String?
    /// Path relative to the run directory, e.g. `captures/step-01.png`.
    public let capture: String?
    public let recordedAt: Date

    public init(
        id: Int,
        status: QAStepStatus,
        actions: [String] = [],
        note: String? = nil,
        capture: String? = nil,
        recordedAt: Date = Date()
    ) {
        self.id = id
        self.status = status
        self.actions = actions
        self.note = note
        self.capture = capture
        self.recordedAt = recordedAt
    }
}

public struct QARun: Codable, Equatable {
    public let scenario: QAScenario
    public let scenarioPath: String
    public let device: QADeviceInfo
    public let cosmokitVersion: String
    public let startedAt: Date
    public var steps: [QAStepRecord]

    public init(
        scenario: QAScenario,
        scenarioPath: String,
        device: QADeviceInfo,
        cosmokitVersion: String,
        startedAt: Date = Date(),
        steps: [QAStepRecord] = []
    ) {
        self.scenario = scenario
        self.scenarioPath = scenarioPath
        self.device = device
        self.cosmokitVersion = cosmokitVersion
        self.startedAt = startedAt
        self.steps = steps
    }

    public func stepRecord(id: Int) -> QAStepRecord? {
        steps.first { $0.id == id }
    }

    /// Records a step result. Recording the same step id twice replaces the
    /// earlier record.
    public mutating func record(_ record: QAStepRecord) {
        if let index = steps.firstIndex(where: { $0.id == record.id }) {
            steps[index] = record
        } else {
            steps.append(record)
        }
        steps.sort { $0.id < $1.id }
    }
}

public struct QAStepReview: Codable, Equatable {
    public let id: Int
    public let verdict: QAReviewVerdict
    public let reason: String?
    public let reviewedAt: Date

    public init(id: Int, verdict: QAReviewVerdict, reason: String? = nil, reviewedAt: Date = Date()) {
        self.id = id
        self.verdict = verdict
        self.reason = reason
        self.reviewedAt = reviewedAt
    }
}

public struct QAReview: Codable, Equatable {
    public var steps: [QAStepReview]

    public init(steps: [QAStepReview] = []) {
        self.steps = steps
    }

    public func stepReview(id: Int) -> QAStepReview? {
        steps.first { $0.id == id }
    }

    /// Records a reviewer verdict. Recording the same step id twice replaces
    /// the earlier verdict.
    public mutating func record(_ review: QAStepReview) {
        if let index = steps.firstIndex(where: { $0.id == review.id }) {
            steps[index] = review
        } else {
            steps.append(review)
        }
        steps.sort { $0.id < $1.id }
    }
}

public enum QARunStore {
    public static let runFileName = "run.json"
    public static let reviewFileName = "review.json"

    public static func save(_ run: QARun, in directory: URL) throws {
        try write(run, to: directory.appendingPathComponent(runFileName), directory: directory)
    }

    public static func load(in directory: URL) throws -> QARun {
        let data = try Data(contentsOf: directory.appendingPathComponent(runFileName))
        return try decoder().decode(QARun.self, from: data)
    }

    public static func loadRun(in directory: URL) throws -> QARun {
        try load(in: directory)
    }

    public static func save(_ review: QAReview, in directory: URL) throws {
        try write(review, to: directory.appendingPathComponent(reviewFileName), directory: directory)
    }

    public static func loadReview(in directory: URL) throws -> QAReview {
        let data = try Data(contentsOf: directory.appendingPathComponent(reviewFileName))
        return try decoder().decode(QAReview.self, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL, directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder().encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
