import XCTest
@testable import CosmoKitCLI

final class FoldableCaptureTests: XCTestCase {
    private let device = Device(udid: "U", name: "iPhone Duo", state: "Booted", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo")
    private let primary = SimDisplay(screenID: 1, deviceName: "primary", displayName: "LCD", width: 1398, height: 2034, scale: 3, nativeRotation: 0)
    private let secondary = SimDisplay(screenID: 3, deviceName: "primary-1", displayName: "LCD-1", width: 2007, height: 2853, scale: 3, nativeRotation: 270)

    private var outputDir: URL!
    private let defaultRunSimctl = CLI.runSimctlForTesting
    private let defaultRunSimctlInterruptible = CLI.runSimctlInterruptibleForTesting
    private let defaultResolveDevice = CLI.resolveDeviceForTesting
    private let defaultIntegratedDisplays = CLI.integratedDisplaysForTesting
    private let defaultMCPExecute = MCPServer.execute

    override func setUp() {
        super.setUp()
        outputDir = FileManager.default.temporaryDirectory.appendingPathComponent("cosmokit-foldable-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: outputDir)
        CLI.runSimctlForTesting = defaultRunSimctl
        CLI.runSimctlInterruptibleForTesting = defaultRunSimctlInterruptible
        CLI.resolveDeviceForTesting = defaultResolveDevice
        CLI.integratedDisplaysForTesting = defaultIntegratedDisplays
        MCPServer.execute = defaultMCPExecute
        super.tearDown()
    }

    private func stubDevice(displays: [SimDisplay] = []) {
        CLI.resolveDeviceForTesting = { _ in self.device }
        CLI.integratedDisplaysForTesting = { _ in displays }
    }

    private func payload(_ outcome: CommandOutcome) throws -> [String: Any] {
        let data = try outcome.jsonData()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertUsage(_ expression: @autoclosure () throws -> Any, file: StaticString = #filePath, line: UInt = #line) -> CommandError? {
        var captured: CommandError?
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            captured = (error as? CLIError)?.commandError
            XCTAssertEqual(captured?.code, .usage, file: file, line: line)
        }
        return captured
    }

    private func object(for line: String) throws -> [String: Any] {
        guard let response = MCPServer.handle(line: line),
              let data = response.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "FoldableCaptureTests", code: 1)
        }
        return object
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "FoldableCaptureTests", code: 2)
        }
        return object
    }

    private func toolText(_ response: [String: Any]) throws -> String {
        guard let result = response["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw NSError(domain: "FoldableCaptureTests", code: 3)
        }
        return text
    }

    private func toolErrorCode(_ response: [String: Any]) throws -> String? {
        try (jsonObject(toolText(response))["error"] as? [String: Any])?["code"] as? String
    }

    func testCaptureForwardsInternalDisplayAsSeparateFlagForm() throws {
        stubDevice(displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U", "--display", "internal"], output: outputDir.path)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(4)), ["io", "U", "screenshot", "--display=internal"])
        XCTAssertEqual(args.count, 5)
        XCTAssertTrue(args[4].hasSuffix(".png"))
        XCTAssertEqual(outcome.human, args[4])
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "internal")
        XCTAssertEqual(body["path"] as? String, args[4])
    }

    func testCaptureForwardsExternalDisplayAsEqualsFlagFormCaseInsensitively() throws {
        stubDevice(displays: [primary, secondary])
        var calls: [[String]] = []
        CLI.runSimctlForTesting = { args in
            calls.append(args)
            return ""
        }
        let outcome = try CLI.perform(command: "capture", args: ["U", "--display=EXTERNAL"], output: outputDir.path)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(4)), ["io", "U", "screenshot", "--display=external"])
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "external")
    }

    func testCaptureOmitsDisplayByDefault() throws {
        stubDevice(displays: [primary])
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
        let body = try payload(outcome)
        XCTAssertNil(body["display"])
        XCTAssertNil(body["displays"])
    }

    func testRecordForwardsDisplayAndParsesDurationFromArgs() throws {
        stubDevice(displays: [primary, secondary])
        var calls: [[String]] = []
        var receivedStopAfter: Double?
        CLI.runSimctlInterruptibleForTesting = { args, stopAfter in
            calls.append(args)
            receivedStopAfter = stopAfter
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U", "--display", "external", "--duration", "2"], output: outputDir.path)
        XCTAssertEqual(receivedStopAfter, 2)
        XCTAssertEqual(calls.count, 1)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(4)), ["io", "U", "recordVideo", "--display=external"])
        XCTAssertEqual(args.count, 5)
        XCTAssertTrue(args[4].hasSuffix(".mp4"))
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "external")
        XCTAssertEqual(body["path"] as? String, args[4])
    }

    func testRecordAcceptsEqualsDisplayAndDurationForms() throws {
        stubDevice(displays: [primary, secondary])
        var calls: [[String]] = []
        var receivedStopAfter: Double?
        CLI.runSimctlInterruptibleForTesting = { args, stopAfter in
            calls.append(args)
            receivedStopAfter = stopAfter
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U", "--display=INTERNAL", "--duration=1.5"], output: outputDir.path)
        XCTAssertEqual(receivedStopAfter, 1.5)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(4)), ["io", "U", "recordVideo", "--display=internal"])
        let body = try payload(outcome)
        XCTAssertEqual(body["display"] as? String, "internal")
    }

    func testRecordOmitsDisplayByDefault() throws {
        stubDevice(displays: [primary])
        var calls: [[String]] = []
        var receivedStopAfter: Double?
        CLI.runSimctlInterruptibleForTesting = { args, stopAfter in
            calls.append(args)
            receivedStopAfter = stopAfter
            return ""
        }
        let outcome = try CLI.perform(command: "record", args: ["U"], output: outputDir.path, duration: 3)
        XCTAssertEqual(receivedStopAfter, 3)
        let args = try XCTUnwrap(calls.first)
        XCTAssertEqual(Array(args.prefix(3)), ["io", "U", "recordVideo"])
        XCTAssertEqual(args.count, 4)
        XCTAssertFalse(args.contains { $0.hasPrefix("--display") })
        let body = try payload(outcome)
        XCTAssertNil(body["display"])
    }

    func testParseCaptureArgsSupportsFormsAndNormalizesDisplay() throws {
        let spaced = try CLI.parseCaptureArgs(["U", "--display", "INTERNAL"], allowDuration: false)
        XCTAssertEqual(spaced.device, "U")
        XCTAssertEqual(spaced.display, "internal")
        XCTAssertNil(spaced.duration)

        let equals = try CLI.parseCaptureArgs(["--display=External", "U"], allowDuration: false)
        XCTAssertEqual(equals.device, "U")
        XCTAssertEqual(equals.display, "external")
        XCTAssertNil(equals.duration)

        let record = try CLI.parseCaptureArgs(["U", "--display", "internal", "--duration", "4"], allowDuration: true)
        XCTAssertEqual(record.device, "U")
        XCTAssertEqual(record.display, "internal")
        XCTAssertEqual(record.duration, "4")

        let omitted = try CLI.parseCaptureArgs([], allowDuration: false)
        XCTAssertNil(omitted.device)
        XCTAssertNil(omitted.display)
        XCTAssertNil(omitted.duration)
    }

    func testParseCaptureArgsRejectsMissingDisplayValue() throws {
        _ = assertUsage(try CLI.parseCaptureArgs(["U", "--display"], allowDuration: false))
        _ = assertUsage(try CLI.parseCaptureArgs(["U", "--display="], allowDuration: false))
        _ = assertUsage(try CLI.perform(command: "capture", args: ["U", "--display"], output: outputDir.path))
        _ = assertUsage(try CLI.perform(command: "record", args: ["U", "--display"], output: outputDir.path, duration: 1))
    }

    func testInvalidDisplayIsUsageErrorInCaptureAndRecord() throws {
        stubDevice(displays: [primary, secondary])
        CLI.runSimctlForTesting = { _ in XCTFail("must not capture"); return "" }
        CLI.runSimctlInterruptibleForTesting = { _, _ in XCTFail("must not record"); return "" }
        let captureError = assertUsage(try CLI.perform(command: "capture", args: ["U", "--display", "bogus"], output: outputDir.path))
        XCTAssertTrue(captureError?.message.contains("usage") == true || captureError?.message.contains("unknown display") == true)
        let recordError = assertUsage(try CLI.perform(command: "record", args: ["U", "--display", "bogus"], output: outputDir.path, duration: 1))
        XCTAssertTrue(recordError?.message.contains("usage") == true || recordError?.message.contains("unknown display") == true)
    }

    func testCaptureAndRecordPayloadJSONIncludeDisplayOnlyWhenSet() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let captureWithout = String(decoding: try encoder.encode(CapturePayload(udid: "U", name: "iPhone Duo", path: "/tmp/a.png")), as: UTF8.self)
        XCTAssertFalse(captureWithout.contains("\"display\""))
        let captureWith = String(decoding: try encoder.encode(CapturePayload(udid: "U", name: "iPhone Duo", path: "/tmp/a.png", display: "internal")), as: UTF8.self)
        XCTAssertTrue(captureWith.contains("\"display\":\"internal\""))

        let recordWithout = String(decoding: try encoder.encode(RecordPayload(udid: "U", name: "iPhone Duo", path: "/tmp/a.mp4")), as: UTF8.self)
        XCTAssertFalse(recordWithout.contains("\"display\""))
        let recordWith = String(decoding: try encoder.encode(RecordPayload(udid: "U", name: "iPhone Duo", path: "/tmp/a.mp4", display: "external")), as: UTF8.self)
        XCTAssertTrue(recordWith.contains("\"display\":\"external\""))
    }

    func testMCPCaptureAndRecordForwardInternalAndExternalDisplay() throws {
        var calls: [[String]] = []
        MCPServer.execute = { _, args, _ in
            calls.append(args)
            return CommandOutcome(human: "ok", json: EmptyPayload())
        }
        _ = try object(for: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"capture_screenshot","arguments":{"device":"iPhone Duo","display":"internal"}}}"#)
        _ = try object(for: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"capture_screenshot","arguments":{"device":"iPhone Duo"}}}"#)
        _ = try object(for: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"record_video","arguments":{"duration":5,"display":"external"}}}"#)
        _ = try object(for: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"record_video","arguments":{"duration":5}}}"#)
        XCTAssertEqual(calls[0], ["iPhone Duo", "--display", "internal"])
        XCTAssertEqual(calls[1], ["iPhone Duo"])
        XCTAssertEqual(calls[2], ["--duration", "5", "--display", "external"])
        XCTAssertEqual(calls[3], ["--duration", "5"])
    }

    func testMCPInvalidDisplayReturnsUsageError() throws {
        MCPServer.execute = { _, _, _ in
            XCTFail("must not execute invalid display")
            return CommandOutcome(human: "ok", json: EmptyPayload())
        }
        for line in [
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"capture_screenshot","arguments":{"device":"iPhone Duo","display":"bogus"}}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"record_video","arguments":{"duration":5,"display":"bogus"}}}"#
        ] {
            let response = try object(for: line)
            XCTAssertEqual((response["result"] as? [String: Any])?["isError"] as? Bool, true)
            XCTAssertEqual(try toolErrorCode(response), "usage")
        }
    }

    func testMCPToolsListExposesDisplayEnumAndStaysWithinBudget() throws {
        let responseText = try XCTUnwrap(MCPServer.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        XCTAssertLessThan(Data(responseText.utf8).count, 20_096)
        let object = try jsonObject(responseText)
        let tools = try XCTUnwrap((object["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        for name in ["capture_screenshot", "record_video"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            let display = try XCTUnwrap(properties["display"] as? [String: Any])
            XCTAssertEqual(display["type"] as? String, "string")
            XCTAssertEqual(display["enum"] as? [String], ["internal", "external"])
        }
    }
}
