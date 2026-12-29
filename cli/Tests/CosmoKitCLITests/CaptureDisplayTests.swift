import XCTest
@testable import CosmoKitCLI

final class CaptureDisplayTests: XCTestCase {
    private let singleDevice = Device(udid: "U", name: "iPhone 16", state: "Booted", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16")
    private let primary = SimDisplay(screenID: 1, deviceName: "primary", displayName: "LCD", width: 1398, height: 2034, scale: 3, nativeRotation: 0)
    private let secondary = SimDisplay(screenID: 3, deviceName: "primary-1", displayName: "LCD-1", width: 2007, height: 2853, scale: 3, nativeRotation: 270)

    private var outputDir: URL!
    private let defaultRunSimctl = CLI.runSimctlForTesting
    private let defaultRunSimctlInterruptible = CLI.runSimctlInterruptibleForTesting
    private let defaultResolveDevice = CLI.resolveDeviceForTesting
    private let defaultIntegratedDisplays = CLI.integratedDisplaysForTesting
    private let defaultExecute = MCPServer.execute

    override func setUp() {
        super.setUp()
        outputDir = FileManager.default.temporaryDirectory.appendingPathComponent("cosmokit-capture-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: outputDir)
        CLI.runSimctlForTesting = defaultRunSimctl
        CLI.runSimctlInterruptibleForTesting = defaultRunSimctlInterruptible
        CLI.resolveDeviceForTesting = defaultResolveDevice
        CLI.integratedDisplaysForTesting = defaultIntegratedDisplays
        MCPServer.execute = defaultExecute
        super.tearDown()
    }

    private func stubDevice(_ device: Device, displays: [SimDisplay]) {
        CLI.resolveDeviceForTesting = { _ in device }
        CLI.integratedDisplaysForTesting = { _ in displays }
    }

    private func mcpResponse(_ line: String) throws -> [String: Any] {
        let response = try XCTUnwrap(MCPServer.handle(line: line))
        let data = try XCTUnwrap(response.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func payload(_ outcome: CommandOutcome) throws -> [String: Any] {
        let data = try outcome.jsonData()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertUsage(_ expression: @autoclosure () throws -> CommandOutcome, file: StaticString = #filePath, line: UInt = #line) -> CommandError? {
        var captured: CommandError?
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            captured = (error as? CLIError)?.commandError
            XCTAssertEqual(captured?.code, .usage, file: file, line: line)
        }
        return captured
    }

    func testSingleDisplayCaptureWithoutFlagKeepsExactArgumentsAndJSON() throws {
        stubDevice(singleDevice, displays: [primary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(3)), ["io", "U", "screenshot"])
        XCTAssertEqual(args.count, 4)
        XCTAssertFalse(args.contains { $0.hasPrefix("--display") })
        let path = args[3]
        XCTAssertTrue(path.hasSuffix(".png"))
        XCTAssertTrue(path.contains("CosmoKit-Screenshot-iPhone-16-"))
        XCTAssertEqual(outcome.human, path)
        let body = try payload(outcome)
        XCTAssertEqual(body["path"] as? String, path)
        XCTAssertNil(body["displays"], "single-display captures must keep the old JSON shape")
    }

    func testNoDisplaysDetectedCaptureWithoutFlagKeepsExactArgumentsAndJSON() throws {
        stubDevice(singleDevice, displays: [])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(3)), ["io", "U", "screenshot"])
        XCTAssertEqual(args.count, 4)
        XCTAssertFalse(args.contains { $0.hasPrefix("--display") })
        let path = args[3]
        XCTAssertTrue(path.hasSuffix(".png"))
        XCTAssertTrue(path.contains("CosmoKit-Screenshot-iPhone-16-"))
        XCTAssertNil(try payload(outcome)["displays"], "undetected displays must keep the old JSON shape")
    }

    func testSingleDisplayRecordWithoutFlagKeepsExactArgumentsAndJSON() throws {
        stubDevice(singleDevice, displays: [primary])
        var calls: [[String]] = []
        var receivedStopAfter: Double?
        CLI.runSimctlInterruptibleForTesting = { args, stopAfter in
            calls.append(args)
            receivedStopAfter = stopAfter
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3)
        XCTAssertEqual(receivedStopAfter, 3)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(3)), ["io", "U", "recordVideo"])
        XCTAssertEqual(args.count, 4)
        XCTAssertTrue(args[3].hasSuffix(".mp4"))
        let body = try payload(outcome)
        XCTAssertEqual(body["path"] as? String, args[3])
        XCTAssertNil(body["display"])
    }

    func testTwoDisplayCaptureWithoutFlagCapturesBothDisplays() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=1"])
        XCTAssertEqual(Array(calls[1].prefix(4)), ["io", "U", "screenshot", "--display=3"])
        let firstPath = calls[0][4]
        let secondPath = calls[1][4]
        XCTAssertTrue(firstPath.hasSuffix("-primary.png"))
        XCTAssertTrue(secondPath.hasSuffix("-primary-1.png"))
        XCTAssertNotEqual(firstPath, secondPath)
        XCTAssertEqual(outcome.human, [firstPath, secondPath].joined(separator: "\n"))
        let body = try payload(outcome)
        XCTAssertEqual(body["path"] as? String, firstPath)
        let displays = try XCTUnwrap(body["displays"] as? [[String: Any]])
        XCTAssertEqual(displays.count, 2)
        XCTAssertEqual(displays[0]["name"] as? String, "primary")
        XCTAssertEqual(displays[0]["screenID"] as? Int, 1)
        XCTAssertEqual(displays[0]["path"] as? String, firstPath)
        XCTAssertEqual(displays[1]["name"] as? String, "primary-1")
        XCTAssertEqual(displays[1]["screenID"] as? Int, 3)
        XCTAssertEqual(displays[1]["path"] as? String, secondPath)
    }

    func testTwoDisplayRecordWithoutFlagUsesFirstDisplay() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlInterruptibleForTesting = { args, _ in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 2)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "recordVideo", "--display=1"])
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "primary")
    }

    func testCaptureDisplayFlagParsesEverywhereAndFilters() throws {
        let flags = CLI.extractFlags(["--json", "capture", "U", "--display", "primary-1", "--output", "shots", "--duration", "5"])
        XCTAssertEqual(flags.display, "primary-1")
        XCTAssertEqual(flags.rest, ["capture", "U"])
        XCTAssertEqual(flags.output, "shots")
        XCTAssertEqual(flags.duration, "5")
    }

    func testCaptureDisplayAllCapturesBothDisplays() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        _ = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path, display: "all")
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=1"])
        XCTAssertEqual(Array(calls[1].prefix(4)), ["io", "U", "screenshot", "--display=3"])
        XCTAssertTrue(calls[0][4].hasSuffix("-primary.png"))
        XCTAssertTrue(calls[1][4].hasSuffix("-primary-1.png"))
    }

    func testCaptureDisplayNameSelectsSingleDisplay() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path, display: "primary-1")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=primary-1"])
        let body = try payload(outcome)
        let displays = try XCTUnwrap(body["displays"] as? [[String: Any]])
        XCTAssertEqual(displays.count, 1)
        XCTAssertEqual(displays[0]["screenID"] as? Int, 3)
    }

    func testCaptureDisplayOnSingleDisplayPassesThrough() throws {
        stubDevice(singleDevice, displays: [primary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        _ = try CLI.perform(command: "capture", args: ["U"], output: outputDir.path, display: "1")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=1"])
    }

    func testRecordDisplayNamePassesThroughAndReportsDisplay() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlInterruptibleForTesting = { args, _ in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3, display: "primary-1")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "recordVideo", "--display=primary-1"])
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "primary-1")
    }

    func testRecordDisplayAllIsUsageError() {
        stubDevice(singleDevice, displays: [primary, secondary])
        CLI.runSimctlInterruptibleForTesting = { _, _ in
            XCTFail("must not record")
            return ""
        }
        let error = assertUsage(try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3, display: "all"))
        XCTAssertTrue(error?.message.contains("record one display at a time") == true)
    }

    func testUnknownDisplayIsUsageErrorListingValidNames() {
        stubDevice(singleDevice, displays: [primary, secondary])
        CLI.runSimctlForTesting = { _ in
            XCTFail("must not capture")
            return ""
        }
        let error = assertUsage(try CLI.perform(command: "capture", args: ["U"], output: outputDir.path, display: "bogus"))
        let message = try? XCTUnwrap(error?.message)
        XCTAssertTrue(message?.contains("primary") == true)
        XCTAssertTrue(message?.contains("primary-1") == true)
        XCTAssertTrue(message?.contains("1") == true)
        XCTAssertTrue(message?.contains("3") == true)
        XCTAssertTrue(message?.contains("all") == true)
        _ = assertUsage(try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3, display: "bogus"))
    }

    func testDisplayFlagInArgsWorksForMCPWrappedCalls() throws {
        stubDevice(singleDevice, displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        _ = try CLI.perform(command: "capture", args: ["U", "--display", "primary-1"], output: outputDir.path)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=primary-1"])
    }

    func testStreamFallbackAddsDisplayOnlyForMultiDisplayDevice() throws {
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }

        CLI.integratedDisplaysForTesting = { _ in [self.primary, self.secondary] }
        let duoServer = StreamServer(device: singleDevice, source: "simctl", branch: "test", worktree: "/tmp")
        _ = duoServer.captureFrame()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(4)), ["io", "U", "screenshot", "--display=1"])
        XCTAssertTrue(calls[0][4].contains("cosmokit-stream-"))

        calls.removeAll()
        CLI.integratedDisplaysForTesting = { _ in [self.primary] }
        let singleServer = StreamServer(device: singleDevice, source: "simctl", branch: "test", worktree: "/tmp")
        _ = singleServer.captureFrame()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Array(calls[0].prefix(3)), ["io", "U", "screenshot"])
        XCTAssertFalse(calls[0].contains { $0.hasPrefix("--display") })
    }
    func testExtractFlagsParsesDisplayEqualsAndPreservesFollowingFlags() {
        let before = CLI.extractFlags(["--display=primary", "capture", "U"])
        XCTAssertEqual(before.display, "primary")
        XCTAssertEqual(before.rest, ["capture", "U"])

        let empty = CLI.extractFlags(["capture", "U", "--display="])
        XCTAssertEqual(empty.display, "")
        XCTAssertEqual(empty.rest, ["capture", "U"])

        let missing = CLI.extractFlags(["capture", "U", "--display", "--output", "/tmp"])
        XCTAssertEqual(missing.display, "")
        XCTAssertEqual(missing.output, "/tmp")
        XCTAssertEqual(missing.rest, ["capture", "U"])
    }

    func testEmptyOrPrefixedDisplayIsUsageErrorWithoutSimctl() {
        stubDevice(singleDevice, displays: [primary, secondary])
        CLI.runSimctlForTesting = { _ in
            XCTFail("must not capture")
            return ""
        }
        CLI.runSimctlInterruptibleForTesting = { _, _ in
            XCTFail("must not record")
            return ""
        }
        for command in ["capture", "record"] {
            let duration: Double? = command == "record" ? 3 : nil
            for value in ["", "--bogus"] {
                let error = assertUsage(try CLI.perform(command: command, args: ["U"], output: outputDir.path, duration: duration, display: value))
                XCTAssertEqual(error?.message, "--display requires a value")
            }
            let missing = assertUsage(try CLI.perform(command: command, args: ["U", "--display"], output: outputDir.path, duration: duration))
            XCTAssertEqual(missing?.message, "--display requires a value")
            let prefixed = assertUsage(try CLI.perform(command: command, args: ["U", "--display", "--output", outputDir.path], output: outputDir.path, duration: duration))
            XCTAssertEqual(prefixed?.message, "--display requires a value")
            let equals = assertUsage(try CLI.perform(command: command, args: ["U", "--display=--bogus"], output: outputDir.path, duration: duration))
            XCTAssertEqual(equals?.message, "--display requires a value")
        }
    }

    func testCaptureAllAndUnknownDisplayOnEmptyDisplaysReportNoneWithoutAdvertiseAll() {
        stubDevice(singleDevice, displays: [])
        CLI.runSimctlForTesting = { _ in
            XCTFail("must not capture")
            return ""
        }
        for value in ["all", "bogus"] {
            let error = assertUsage(try CLI.perform(command: "capture", args: ["U"], output: outputDir.path, display: value))
            let message = error?.message ?? ""
            XCTAssertTrue(message.hasSuffix("valid displays: none"), message)
        }
    }

    func testRecordUnknownDisplayOmitsAllOnDuoAndEmptyDisplays() {
        stubDevice(singleDevice, displays: [primary, secondary])
        CLI.runSimctlInterruptibleForTesting = { _, _ in
            XCTFail("must not record")
            return ""
        }
        let duoError = assertUsage(try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3, display: "bogus"))
        let duoMessage = duoError?.message ?? ""
        XCTAssertTrue(duoMessage.contains("primary"))
        XCTAssertTrue(duoMessage.contains("primary-1"))
        XCTAssertFalse(duoMessage.contains("all"))

        stubDevice(singleDevice, displays: [])
        let emptyError = assertUsage(try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3, display: "bogus"))
        let emptyMessage = emptyError?.message ?? ""
        XCTAssertTrue(emptyMessage.hasSuffix("valid displays: none"), emptyMessage)
        XCTAssertFalse(emptyMessage.contains("all"))
    }

    func testMCPCaptureAndRecordForwardDisplayAndOmitByDefault() throws {
        var captureCalls: [[String]] = []
        MCPServer.execute = { _, args, _ in
            captureCalls.append(args)
            return CommandOutcome(human: "capture", json: EmptyPayload())
        }
        _ = try mcpResponse(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"capture_screenshot","arguments":{"device":"iPhone Duo","display":"primary-1"}}}"#)
        _ = try mcpResponse(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"capture_screenshot","arguments":{"device":"iPhone Duo"}}}"#)
        XCTAssertEqual(captureCalls[0], ["iPhone Duo", "--display", "primary-1"])
        XCTAssertEqual(captureCalls[1], ["iPhone Duo"])

        var recordCalls: [[String]] = []
        MCPServer.execute = { _, args, _ in
            recordCalls.append(args)
            return CommandOutcome(human: "record", json: EmptyPayload())
        }
        _ = try mcpResponse(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"record_video","arguments":{"duration":5,"display":"primary-1"}}}"#)
        _ = try mcpResponse(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"record_video","arguments":{"duration":5}}}"#)
        XCTAssertEqual(recordCalls[0], ["--duration", "5", "--display", "primary-1"])
        XCTAssertEqual(recordCalls[1], ["--duration", "5"])
    }

    func testToolsListDisplayDescriptionsAndBudget() throws {
        let line = try XCTUnwrap(MCPServer.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        let data = Data(line.utf8)
        XCTAssertLessThan(data.count, 20_096)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let tools = try XCTUnwrap((root["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let capture = try XCTUnwrap(tools.first { $0["name"] as? String == "capture_screenshot" })
        let captureSchema = try XCTUnwrap(capture["inputSchema"] as? [String: Any])
        let captureProperties = try XCTUnwrap(captureSchema["properties"] as? [String: Any])
        let captureDisplay = try XCTUnwrap(captureProperties["display"] as? [String: Any])
        XCTAssertTrue((captureDisplay["description"] as? String)?.contains("all") == true)
        let record = try XCTUnwrap(tools.first { $0["name"] as? String == "record_video" })
        let recordSchema = try XCTUnwrap(record["inputSchema"] as? [String: Any])
        let recordProperties = try XCTUnwrap(recordSchema["properties"] as? [String: Any])
        let recordDisplay = try XCTUnwrap(recordProperties["display"] as? [String: Any])
        XCTAssertFalse((recordDisplay["description"] as? String)?.contains("all") == true)
    }
}
