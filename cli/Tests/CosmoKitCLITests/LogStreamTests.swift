import XCTest
@testable import CosmoKitCLI

final class LogStreamTests: XCTestCase {
    override func tearDown() {
        CLI.runSimctlForTesting = { try Simctl.run($0) }
        CLI.resolveDeviceForTesting = { try Simctl.resolveDevice($0) }
        CLI.startLogStreamForTesting = nil
        super.tearDown()
    }

    func testNormalizeMapsRealNDJSONLine() throws {
        let line = #"{"timezoneName":"","messageType":"Error","eventType":"logEvent","source":null,"formatString":"Unable to initialize qtn_proc: %d","userID":0,"activityIdentifier":0,"subsystem":"com.apple.syspolicy.exec","category":"default","processImagePath":"\/usr\/libexec\/syspolicyd","timestamp":"2026-12-25 14:47:26.371329-0300","eventMessage":"Unable to initialize qtn_proc: 3","processID":474}"#
        let entry = try XCTUnwrap(LogStream.normalize(ndjsonLine: line, seq: 7))
        XCTAssertEqual(entry, LogEntry(
            category: "default",
            level: "error",
            message: "Unable to initialize qtn_proc: 3",
            pid: 474,
            process: "syspolicyd",
            seq: 7,
            source: "oslog",
            subsystem: "com.apple.syspolicy.exec",
            ts: "2026-12-25 14:47:26.371329-0300"
        ))
        XCTAssertEqual(LogStream.humanLine(entry), "14:47:26.371 error [default] Unable to initialize qtn_proc: 3")
    }

    func testNormalizeRejectsNonJSONBanner() {
        let banner = "Filtering the log data using \"process == \\\"Alpha\\\" OR subsystem == \\\"com.example.app\\\"\""
        XCTAssertNil(LogStream.normalize(ndjsonLine: banner, seq: 1))
        XCTAssertNil(LogStream.normalize(ndjsonLine: "", seq: 1))
        XCTAssertNil(LogStream.normalize(ndjsonLine: "[]", seq: 1))
    }

    func testPredicateComposition() {
        XCTAssertEqual(
            LogStream.predicate(bundle: "com.example.app", executable: "Alpha", explicit: nil),
            #"process == "Alpha" OR subsystem == "com.example.app""#
        )
        XCTAssertEqual(
            LogStream.predicate(bundle: "com.example.app", executable: nil, explicit: nil),
            #"subsystem == "com.example.app""#
        )
        XCTAssertEqual(
            LogStream.predicate(bundle: "com.example.app", executable: "Alpha", explicit: #"category == "net""#),
            #"category == "net""#
        )
        XCTAssertNil(LogStream.predicate(bundle: nil, executable: nil, explicit: nil))
    }

    func testStreamArguments() {
        XCTAssertEqual(
            LogStream.streamArguments(udid: "UDID", predicate: nil, level: "default"),
            ["spawn", "UDID", "log", "stream", "--style", "ndjson", "--level", "default"]
        )
        XCTAssertEqual(
            LogStream.streamArguments(udid: "UDID", predicate: #"subsystem == "com.example.app""#, level: "debug"),
            ["spawn", "UDID", "log", "stream", "--style", "ndjson", "--level", "debug", "--predicate", #"subsystem == "com.example.app""#]
        )
    }

    func testStdoutEntry() {
        let entry = LogStream.stdoutEntry(
            line: "hello from print",
            seq: 3,
            process: "Alpha",
            pid: 99,
            timestamp: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(entry.category, "")
        XCTAssertEqual(entry.level, "default")
        XCTAssertEqual(entry.message, "hello from print")
        XCTAssertEqual(entry.pid, 99)
        XCTAssertEqual(entry.process, "Alpha")
        XCTAssertEqual(entry.seq, 3)
        XCTAssertEqual(entry.source, "stdout")
        XCTAssertEqual(entry.subsystem, "")
        XCTAssertTrue(entry.ts.hasPrefix("1970-01-01T00:00:00"))
        XCTAssertEqual(LogStream.humanLine(entry), "00:00:00.000 default [] hello from print")
    }

    func testRotationKeepsSequenceContinuousAndReadSpansRotatedFile() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = entry(1)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lineSize = try encoder.encode(sample).count + 1
        let store = LogStore(directory: dir, udid: "UDID", byteCap: lineSize * 2 + 10)

        for seq in 1...5 {
            store.append(entry(seq))
        }

        let rotated = try String(contentsOf: store.rotatedURL, encoding: .utf8)
        let current = try String(contentsOf: store.currentURL, encoding: .utf8)
        XCTAssertTrue(rotated.contains("\"seq\":3"))
        XCTAssertTrue(rotated.contains("\"seq\":4"))
        XCTAssertTrue(current.contains("\"seq\":5"))
        XCTAssertEqual(store.lastSeq(), 5)

        let spanning = store.read(after: 0, max: 100)
        XCTAssertEqual(spanning.entries.map(\.seq), [3, 4, 5])
        XCTAssertEqual(spanning.nextSeq, 6)
        XCTAssertEqual(spanning.dropped, 2)
        XCTAssertEqual(spanning.path, store.currentURL.path)
        XCTAssertFalse(spanning.running)

        let caughtUp = store.read(after: 2, max: 100)
        XCTAssertEqual(caughtUp.entries.map(\.seq), [3, 4, 5])
        XCTAssertEqual(caughtUp.dropped, 0)
        XCTAssertEqual(caughtUp.nextSeq, 6)

        let newer = store.read(after: 4, max: 100)
        XCTAssertEqual(newer.entries.map(\.seq), [5])
        XCTAssertEqual(newer.nextSeq, 6)
        XCTAssertEqual(newer.dropped, 0)
    }

    func testReadFiltersByGrepAndMinimumLevel() {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LogStore(directory: dir, udid: "UDID", byteCap: 1_000_000)
        store.append(entry(1, level: "debug", message: "network request"))
        store.append(entry(2, level: "info", message: "network response"))
        store.append(entry(3, level: "error", message: "Network crash"))
        store.append(entry(4, level: "fault", message: "disk failure"))
        store.append(entry(5, level: "default", message: "idle"))

        XCTAssertEqual(store.read(after: nil, max: 100, grep: "network", minLevel: "error").entries.map(\.seq), [3])
        XCTAssertEqual(store.read(after: nil, max: 100, grep: nil, minLevel: "debug").entries.map(\.seq), [1, 2, 3, 4, 5])
        XCTAssertEqual(store.read(after: nil, max: 100, grep: "network", minLevel: "debug").entries.map(\.seq), [1, 2, 3])
        XCTAssertEqual(store.read(after: nil, max: 100, grep: nil, minLevel: "fault").entries.map(\.seq), [4])
    }

    func testReadAppliesMaxToLatestEntriesAndAdvancesCursor() {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LogStore(directory: dir, udid: "UDID", byteCap: 1_000_000)
        for seq in 1...5 {
            store.append(entry(seq))
        }
        let limited = store.read(after: 0, max: 2)
        XCTAssertEqual(limited.entries.map(\.seq), [4, 5])
        XCTAssertEqual(limited.nextSeq, 6)
        XCTAssertEqual(limited.dropped, 0)
    }

    func testLogStreamOptionsRejectUnknownFlagAndLaunchWithoutBundle() {
        XCTAssertThrowsError(try CLI.parseLogStreamOptions(["--bogus", "x"], action: "start")) { error in
            XCTAssertEqual((error as? CLIError)?.commandError.code, .usage)
        }
        XCTAssertThrowsError(try CLI.parseLogStreamOptions(["--launch"], action: "stream")) { error in
            XCTAssertEqual((error as? CLIError)?.commandError.code, .usage)
        }
        XCTAssertThrowsError(try CLI.perform(command: "logs", args: ["start", "--bogus", "x"], output: nil)) { error in
            XCTAssertEqual((error as? CLIError)?.commandError.code, .usage)
        }
    }

    func testLogsReadWaitClampsTo25AndMaxTo500() throws {
        let options = try CLI.parseLogStreamOptions(["--wait", "90", "--device", "UDID"], action: "read")
        XCTAssertEqual(options.wait, 25)
        XCTAssertEqual(options.level, "debug")
        let maxOptions = try CLI.parseLogStreamOptions(["--max", "999"], action: "read")
        XCTAssertEqual(maxOptions.max, 500)
    }

    func testBoundedLogsStillUsesLogShowSimctlArgs() throws {
        let device = Device(udid: "UDID", name: "iPhone", state: "Booted", isAvailable: true)
        CLI.resolveDeviceForTesting = { _ in device }
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return "2026-12-25 10:00:00.000000-0300 Cosmokit[42:123] hello\n"
        }
        let outcome = try CLI.perform(command: "logs", args: ["--last", "30s"], output: nil)
        XCTAssertEqual(calls, [["spawn", "UDID", "log", "show", "--last", "30s", "--style", "compact"]])
        XCTAssertTrue(outcome.human.contains("hello"))
    }

    func testLogsStartResolvesBundleExecutableAndUsesSeam() throws {
        let device = Device(udid: "UDID", name: "iPhone", state: "Booted", isAvailable: true)
        CLI.resolveDeviceForTesting = { _ in device }
        let plist = #"""
        {
            "com.example.app" = {
                CFBundleIdentifier = "com.example.app";
                CFBundleDisplayName = "Alpha";
                CFBundleExecutable = "Alpha";
                Bundle = "/Applications/Alpha.app";
                ApplicationType = User;
            };
        }
        """#
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return plist
        }
        var received: (Device, LogStreamOptions)?
        CLI.startLogStreamForTesting = { device, options in
            received = (device, options)
            return LogStreamStatusPayload(running: true, pid: 123, path: "/tmp/logs-UDID.ndjson", udid: device.udid, predicate: options.predicate, bundle: options.bundle)
        }
        let outcome = try CLI.perform(
            command: "logs",
            args: ["start", "--device", "UDID", "--bundle", "com.example.app", "--launch", "--level", "debug"],
            output: nil
        )
        XCTAssertEqual(calls, [["listapps", "UDID"]])
        XCTAssertEqual(received?.1.predicate, #"process == "Alpha" OR subsystem == "com.example.app""#)
        XCTAssertEqual(received?.1.bundle, "com.example.app")
        XCTAssertEqual(received?.1.launch, true)
        XCTAssertEqual(received?.1.level, "debug")
        let envelope = try jsonObject(String(decoding: outcome.jsonData(), as: UTF8.self))
        XCTAssertEqual(envelope["running"] as? Bool, true)
        XCTAssertEqual(envelope["pid"] as? Int, 123)
    }

    func testLogsStartExplicitPredicateSkipsListApps() throws {
        let device = Device(udid: "UDID", name: "iPhone", state: "Booted", isAvailable: true)
        CLI.resolveDeviceForTesting = { _ in device }
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        var received: LogStreamOptions?
        CLI.startLogStreamForTesting = { device, options in
            received = options
            return LogStreamStatusPayload(running: true, pid: 1, path: "/tmp/log", udid: device.udid, predicate: options.predicate, bundle: options.bundle)
        }
        _ = try CLI.perform(
            command: "logs",
            args: ["start", "--device", "UDID", "--bundle", "com.example.app", "--predicate", #"category == "net""#],
            output: nil
        )
        XCTAssertEqual(calls, [])
        XCTAssertEqual(received?.predicate, #"category == "net""#)
    }

    private func tempDirectory() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cosmokit-logstream-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func entry(_ seq: Int, level: String = "default", message: String? = nil) -> LogEntry {
        LogEntry(
            category: "app",
            level: level,
            message: message ?? "message \(seq)",
            pid: 42,
            process: "Alpha",
            seq: seq,
            source: "oslog",
            subsystem: "com.example.app",
            ts: String(format: "2026-12-25 10:00:%02d.000000-0300", seq % 60)
        )
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "LogStreamTests", code: 1)
        }
        return object
    }
}
