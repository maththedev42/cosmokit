import XCTest
@testable import CosmoKitCLI

final class QAScenarioTests: XCTestCase {
    func testParsesTitleMetadataAndSteps() throws {
        let markdown = """
        # Settings smoke

        - app: com.apple.Preferences
        - device: iPhone 17 Pro

        1. Launch Settings
           - Expect: Settings opens on the root list
           - Expect: No crash dialog
        2. Tap General
           - Expect: About row is visible
        3. Tap About
           - Expect: iOS version row is visible
        """
        let scenario = try QAScenario.parse(markdown)
        XCTAssertEqual(scenario.title, "Settings smoke")
        XCTAssertEqual(scenario.metadata["app"], "com.apple.Preferences")
        XCTAssertEqual(scenario.metadata["device"], "iPhone 17 Pro")
        XCTAssertEqual(scenario.steps.map(\.id), [1, 2, 3])
        XCTAssertEqual(scenario.steps[0].action, "Launch Settings")
        XCTAssertEqual(scenario.steps[0].expectations, ["Settings opens on the root list", "No crash dialog"])
        XCTAssertEqual(scenario.steps[1].action, "Tap General")
        XCTAssertEqual(scenario.steps[1].expectations, ["About row is visible"])
        XCTAssertEqual(scenario.steps[2].action, "Tap About")
        XCTAssertEqual(scenario.steps[2].expectations, ["iOS version row is visible"])
    }

    func testStepIdsAreSequentialEvenWhenSourceNumbersSkip() throws {
        let markdown = """
        # Skipped numbering

        1. First action
        3. Third action
           - Expect: still second step
        """
        let scenario = try QAScenario.parse(markdown)
        XCTAssertEqual(scenario.steps.map(\.id), [1, 2])
        XCTAssertEqual(scenario.steps.map(\.action), ["First action", "Third action"])
        XCTAssertEqual(scenario.steps[1].expectations, ["still second step"])
    }

    func testExpectationBulletsIgnoreCaseAndSpacing() throws {
        let markdown = """
        # Case

        1. Do it
           -   expect:lowercase bullet
           - EXPECT: upper bullet
        """
        let scenario = try QAScenario.parse(markdown)
        XCTAssertEqual(scenario.steps[0].expectations, ["lowercase bullet", "upper bullet"])
    }

    func testScenarioRoundTripsThroughCodable() throws {
        let scenario = QAScenario(
            title: "Round trip",
            metadata: ["app": "com.apple.Preferences"],
            steps: [QAStep(id: 1, action: "Launch", expectations: ["Opens"])]
        )
        let data = try JSONEncoder().encode(scenario)
        let decoded = try JSONDecoder().decode(QAScenario.self, from: data)
        XCTAssertEqual(decoded, scenario)
    }

    func testMissingTitleThrowsUsage() {
        assertUsage {
            try QAScenario.parse("""
            - app: com.apple.Preferences

            1. Launch Settings
               - Expect: Settings opens
            """)
        }
    }

    func testMissingStepsThrowsUsage() {
        assertUsage {
            try QAScenario.parse("""
            # Empty scenario

            - app: com.apple.Preferences
            """)
        }
    }

    func testEmptyTitleThrowsUsage() {
        assertUsage {
            try QAScenario.parse("""
            #   

            1. Launch Settings
            """)
        }
    }

    private func assertUsage(
        _ expression: () throws -> Any,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard let cliError = error as? CLIError else {
                return XCTFail("expected CLIError, got \(error)", file: file, line: line)
            }
            XCTAssertEqual(cliError.commandError.code, .usage, file: file, line: line)
        }
    }
}
