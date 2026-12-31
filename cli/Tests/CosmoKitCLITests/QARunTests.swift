import XCTest
@testable import CosmoKitCLI

final class QARunTests: XCTestCase {
    private var tempDirectory: URL!
    private let udid = "11111111-1111-1111-1111-111111111111"
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private let devicesJSON = """
    {
      "devices": {
        "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
          {
            "udid": "11111111-1111-1111-1111-111111111111",
            "name": "iPhone 17 Pro",
            "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
            "state": "Booted",
            "isAvailable": true
          }
        ],
        "com.apple.CoreSimulator.SimRuntime.watchOS-12-0": []
      }
    }
    """

    private let runtimesJSON = """
    {
      "runtimes": [
        {
          "identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-0",
          "name": "iOS 26.0",
          "version": "26.0",
          "isAvailable": true
        }
      ]
    }
    """

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qarun-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        try super.tearDownWithError()
    }

    func testDeviceInfoParseMatchesRuntimeEntry() throws {
        let info = try XCTUnwrap(
            QADeviceInfo.parse(devicesJSON: devicesJSON, runtimesJSON: runtimesJSON, udid: udid)
        )
        XCTAssertEqual(info.udid, udid)
        XCTAssertEqual(info.name, "iPhone 17 Pro")
        XCTAssertEqual(info.deviceType, "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro")
        XCTAssertEqual(info.osName, "iOS")
        XCTAssertEqual(info.osVersion, "26.0")
    }

    func testDeviceInfoParseUsesRuntimeVersionField() throws {
        let runtimes = """
        {
          "runtimes": [
            {
              "identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-4",
              "name": "iOS 26.4",
              "version": "26.4.1",
              "isAvailable": true
            }
          ]
        }
        """
        let devices = """
        {
          "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-26-4": [
              {
                "udid": "\(udid)",
                "name": "iPhone 17 Pro",
                "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
                "state": "Booted",
                "isAvailable": true
              }
            ]
          }
        }
        """
        let info = try XCTUnwrap(QADeviceInfo.parse(devicesJSON: devices, runtimesJSON: runtimes, udid: udid))
        XCTAssertEqual(info.osName, "iOS")
        XCTAssertEqual(info.osVersion, "26.4.1")
    }

    func testDeviceInfoParseDerivesVersionFromRuntimeIdentifierWhenRuntimesEmpty() throws {
        let info = try XCTUnwrap(
            QADeviceInfo.parse(devicesJSON: devicesJSON, runtimesJSON: "{\"runtimes\": []}", udid: udid)
        )
        XCTAssertEqual(info.name, "iPhone 17 Pro")
        XCTAssertEqual(info.osName, "iOS")
        XCTAssertEqual(info.osVersion, "26.0")
    }

    func testDeviceInfoParseReturnsNilForUnknownDevice() {
        XCTAssertNil(QADeviceInfo.parse(devicesJSON: devicesJSON, runtimesJSON: runtimesJSON, udid: "missing"))
    }

    func testRunAndReviewRoundTripThroughStore() throws {
        var run = makeRun(steps: [])
        run.record(
            QAStepRecord(
                id: 1,
                status: .pass,
                actions: ["launch com.apple.Preferences"],
                note: "root list",
                capture: "captures/step-01.png",
                recordedAt: fixedDate
            )
        )
        let review = QAReview(steps: [
            QAStepReview(id: 1, verdict: .pass, reason: "matches expectation", reviewedAt: fixedDate)
        ])

        try QARunStore.save(run, in: tempDirectory)
        XCTAssertEqual(try QARunStore.load(in: tempDirectory), run)

        try QARunStore.save(review, in: tempDirectory)
        XCTAssertEqual(try QARunStore.loadReview(in: tempDirectory), review)

        let runText = try String(contentsOf: tempDirectory.appendingPathComponent("run.json"), encoding: .utf8)
        XCTAssertTrue(runText.contains("\n"))
        XCTAssertTrue(runText.contains("\"cosmokitVersion\""))
        XCTAssertTrue(runText.contains("\"device\""))
        XCTAssertTrue(runText.contains("\"steps\""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDirectory.appendingPathComponent("review.json").path))
    }

    func testRecordingSameStepTwiceReplacesEarlierRecord() throws {
        var run = makeRun(steps: [])
        run.record(QAStepRecord(id: 1, status: .fail, actions: [], note: nil, capture: nil, recordedAt: fixedDate))
        run.record(
            QAStepRecord(
                id: 1,
                status: .pass,
                actions: ["retry"],
                note: "fixed",
                capture: "captures/step-01.png",
                recordedAt: fixedDate
            )
        )
        XCTAssertEqual(run.steps.count, 1)
        XCTAssertEqual(run.steps[0].status, .pass)
        XCTAssertEqual(run.steps[0].actions, ["retry"])
    }

    func testRecordingSameReviewTwiceReplacesEarlierReview() {
        var review = QAReview(steps: [])
        review.record(QAStepReview(id: 1, verdict: .fail, reason: "false positive", reviewedAt: fixedDate))
        review.record(QAStepReview(id: 1, verdict: .pass, reason: "verified", reviewedAt: fixedDate))
        XCTAssertEqual(review.steps.count, 1)
        XCTAssertEqual(review.steps[0].verdict, .pass)
        XCTAssertEqual(review.steps[0].reason, "verified")
    }

    func testVerdictPassesWhenAllStepsPassCaptureExistsAndReviewPasses() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: "captures/step-01.png"),
            makeRecord(id: 2, status: .pass, capture: "captures/step-02.png")
        ])
        let review = makeReview([(1, .pass), (2, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { $0.hasPrefix("captures/") })
        XCTAssertEqual(result.verdict, .pass)
        XCTAssertTrue(result.failures.isEmpty)
    }

    func testVerdictFailsWhenReviewerFailsARunnerPassedStep() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: "captures/step-01.png"),
            makeRecord(id: 2, status: .pass, capture: "captures/step-02.png")
        ])
        let review = QAReview(steps: [
            QAStepReview(id: 1, verdict: .pass, reason: "ok", reviewedAt: fixedDate),
            QAStepReview(id: 2, verdict: .fail, reason: "screen shows error", reviewedAt: fixedDate)
        ])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .fail)
        XCTAssertTrue(result.failures.contains { $0.contains("step 2") })
    }

    func testVerdictFailsWhenStepIsBlocked() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .blocked, capture: nil)
        ])
        let review = makeReview([(1, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .fail)
        XCTAssertTrue(result.failures.contains { $0.contains("step 1") })
    }

    func testVerdictFailsWhenRunnerFailsStep() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .fail, capture: "captures/step-01.png")
        ])
        let review = makeReview([(1, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .fail)
    }

    func testVerdictIsIncompleteWhenStepHasNoRecord() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: "captures/step-01.png")
        ])
        let review = makeReview([(1, .pass), (2, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .incomplete)
        XCTAssertTrue(result.failures.contains { $0.contains("step 2") })
    }

    func testVerdictIsIncompleteWhenCaptureFileIsMissing() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: "captures/step-01.png"),
            makeRecord(id: 2, status: .pass, capture: "captures/step-02.png")
        ])
        let review = makeReview([(1, .pass), (2, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { $0 == "captures/step-01.png" })
        XCTAssertEqual(result.verdict, .incomplete)
        XCTAssertTrue(result.failures.contains { $0.contains("step 2") })
    }

    func testVerdictIsIncompleteWhenCaptureNotRecorded() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: nil)
        ])
        let review = makeReview([(1, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .incomplete)
    }

    func testVerdictIsIncompleteWhenStepHasNoReview() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .pass, capture: "captures/step-01.png"),
            makeRecord(id: 2, status: .pass, capture: "captures/step-02.png")
        ])
        let review = makeReview([(1, .pass)])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .incomplete)
        XCTAssertTrue(result.failures.contains { $0.contains("step 2") })
    }

    func testVerdictFailDominatesIncomplete() {
        let run = makeRun(steps: [
            makeRecord(id: 1, status: .fail, capture: "captures/step-01.png")
        ])
        let review = makeReview([])

        let result = QAVerdict.compute(run: run, review: review, captureExists: { _ in true })
        XCTAssertEqual(result.verdict, .fail)
    }

    // MARK: - Helpers

    private func makeScenario() -> QAScenario {
        QAScenario(
            title: "Settings smoke",
            metadata: ["app": "com.apple.Preferences"],
            steps: [
                QAStep(id: 1, action: "Launch Settings", expectations: ["Opens"]),
                QAStep(id: 2, action: "Tap General", expectations: ["About visible"])
            ]
        )
    }

    private func makeRun(steps: [QAStepRecord]) -> QARun {
        let device = QADeviceInfo(
            udid: udid,
            name: "iPhone 17 Pro",
            deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
            osName: "iOS",
            osVersion: "26.0"
        )
        return QARun(
            scenario: makeScenario(),
            scenarioPath: "examples/qa/settings-smoke.md",
            device: device,
            cosmokitVersion: "0.5.1",
            startedAt: fixedDate,
            steps: steps
        )
    }

    private func makeRecord(id: Int, status: QAStepStatus, capture: String?) -> QAStepRecord {
        QAStepRecord(id: id, status: status, actions: ["action"], note: nil, capture: capture, recordedAt: fixedDate)
    }

    private func makeReview(_ verdicts: [(Int, QAReviewVerdict)]) -> QAReview {
        QAReview(steps: verdicts.map {
            QAStepReview(id: $0.0, verdict: $0.1, reason: "checked", reviewedAt: fixedDate)
        })
    }
}
