import XCTest
@testable import CosmoKitCLI

final class DisplayResolverTests: XCTestCase {
    private let defaultRunSimctl = CLI.runSimctlForTesting

    override func tearDown() {
        CLI.runSimctlForTesting = defaultRunSimctl
        super.tearDown()
    }

    func testDuoFixtureYieldsTwoIntegratedDisplaysSortedByScreenID() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("duo-displays.json")
        let data = try Data(contentsOf: fixture)
        let displays = Displays.integrated(fromDisplaysJSON: data)
        XCTAssertEqual(displays, [
            SimDisplay(screenID: 1, deviceName: "primary", displayName: "LCD", width: 1398, height: 2034, scale: 3, nativeRotation: 0),
            SimDisplay(screenID: 3, deviceName: "primary-1", displayName: "LCD-1", width: 2007, height: 2853, scale: 3, nativeRotation: 270)
        ])
    }

    func testIntegratedDisplayDefaultsNativeRotationToZeroWhenOmitted() {
        let json = #"""
        [
          {"displayType":"integrated","screenID":1,"deviceName":"primary","displayName":"LCD","width":1398,"height":2034,"scale":3}
        ]
        """#
        XCTAssertEqual(
            Displays.integrated(fromDisplaysJSON: Data(json.utf8)),
            [SimDisplay(screenID: 1, deviceName: "primary", displayName: "LCD", width: 1398, height: 2034, scale: 3, nativeRotation: 0)]
        )
    }

    func testMalformedNonArrayJSONReturnsNoDisplays() {
        XCTAssertEqual(Displays.integrated(fromDisplaysJSON: Data(#"{"displays":[]}"#.utf8)), [])
        XCTAssertEqual(Displays.integrated(fromDisplaysJSON: Data("not json".utf8)), [])
    }

    func testNonIntegratedEntriesMissingKeysDoNotBreakDecoding() {
        let json = #"""
        [
          {"displayType":"tvOut","screenID":4},
          {"displayType":"integrated","screenID":1,"deviceName":"primary","displayName":"LCD","width":1398,"height":2034,"scale":3,"nativeRotation":0}
        ]
        """#
        XCTAssertEqual(Displays.integrated(fromDisplaysJSON: Data(json.utf8)).map(\.screenID), [1])
    }

    func testUnsortedFixtureIsSortedByScreenID() throws {
        let json = #"""
        [
          {"displayType":"integrated","screenID":3,"deviceName":"primary-1","displayName":"LCD-1","width":2007,"height":2853,"scale":3,"nativeRotation":270},
          {"displayType":"tvOut","screenID":2,"deviceName":"tvOut","displayName":"TV","width":1920,"height":1080,"scale":1,"nativeRotation":0},
          {"displayType":"integrated","screenID":1,"deviceName":"primary","displayName":"LCD","width":1398,"height":2034,"scale":3,"nativeRotation":0}
        ]
        """#
        XCTAssertEqual(Displays.integrated(fromDisplaysJSON: Data(json.utf8)).map(\.screenID), [1, 3])
    }

    func testDeviceWithNilDeviceTypeIdentifierYieldsNoDisplays() {
        CLI.runSimctlForTesting = { args in
            XCTFail("must not query devicetypes without a device type: \(args)")
            return "{}"
        }
        let device = Device(udid: "U", name: "iPhone", state: "Booted", isAvailable: true)
        XCTAssertEqual(Displays.integrated(for: device), [])
    }

    func testDeviceTypeBundleCapabilitiesAreParsed() throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("cosmokit-displays-\(UUID().uuidString).simdevicetype")
        let resources = bundle.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("duo-displays.json")
        let displaysArray = try JSONSerialization.jsonObject(with: try Data(contentsOf: fixture))
        let plist: [String: Any] = ["capabilities": ["displays": displaysArray]]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: resources.appendingPathComponent("capabilities.plist"))
        let deviceTypesJSON = #"{"devicetypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo","bundlePath":"\#(bundle.path)"}]}"#
        CLI.runSimctlForTesting = { args in
            XCTAssertEqual(args, ["list", "devicetypes", "--json"])
            return deviceTypesJSON
        }
        let device = Device(udid: "U", name: "iPhone Duo", state: "Booted", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo")
        XCTAssertEqual(Displays.integrated(for: device).map(\.deviceName), ["primary", "primary-1"])
    }
}
