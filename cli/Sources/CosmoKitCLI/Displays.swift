//
//  Displays.swift
//  cosmokit CLI
//
//  Reads the display layout a simulator device type declares. Foldable
//  devices such as iPhone Duo have more than one integrated display, and
//  simctl requires an explicit --display for them.
//

import Foundation

public struct SimDisplay: Codable, Equatable {
    public let screenID: Int
    public let deviceName: String
    public let displayName: String
    public let width: Int
    public let height: Int
    public let scale: Int
    public let nativeRotation: Int

    public init(screenID: Int, deviceName: String, displayName: String, width: Int, height: Int, scale: Int, nativeRotation: Int) {
        self.screenID = screenID
        self.deviceName = deviceName
        self.displayName = displayName
        self.width = width
        self.height = height
        self.scale = scale
        self.nativeRotation = nativeRotation
    }
}

public enum Displays {
    private struct RawDisplay: Decodable {
        let displayType: String?
        let screenID: Int?
        let deviceName: String?
        let displayName: String?
        let width: Int?
        let height: Int?
        let scale: Int?
        let nativeRotation: Int?
    }

    private struct LossyRawDisplay: Decodable {
        let value: RawDisplay?

        init(from decoder: Decoder) throws {
            value = try? RawDisplay(from: decoder)
        }
    }

    private struct DeviceTypesPayload: Decodable {
        struct Entry: Decodable {
            let identifier: String
            let bundlePath: String?
        }
        let devicetypes: [Entry]
    }

    public static func integrated(fromDisplaysJSON data: Data) -> [SimDisplay] {
        guard let wrapped = try? JSONDecoder().decode([LossyRawDisplay].self, from: data) else { return [] }
        return wrapped
            .compactMap(\.value)
            .filter { $0.displayType == "integrated" }
            .compactMap { raw in
                guard let screenID = raw.screenID,
                      let deviceName = raw.deviceName,
                      let displayName = raw.displayName,
                      let width = raw.width,
                      let height = raw.height,
                      let scale = raw.scale else { return nil }
                return SimDisplay(
                    screenID: screenID,
                    deviceName: deviceName,
                    displayName: displayName,
                    width: width,
                    height: height,
                    scale: scale,
                    nativeRotation: raw.nativeRotation ?? 0
                )
            }
            .sorted { $0.screenID < $1.screenID }
    }

    public static func integrated(for device: Device) -> [SimDisplay] {
        guard let identifier = device.deviceTypeIdentifier, !identifier.isEmpty else { return [] }
        do {
            let json = try CLI.runSimctlForTesting(["list", "devicetypes", "--json"])
            guard let data = json.data(using: .utf8) else { return [] }
            let payload = try JSONDecoder().decode(DeviceTypesPayload.self, from: data)
            guard let bundlePath = payload.devicetypes.first(where: { $0.identifier == identifier })?.bundlePath,
                  !bundlePath.isEmpty else { return [] }
            let plistURL = URL(fileURLWithPath: bundlePath)
                .appendingPathComponent("Contents")
                .appendingPathComponent("Resources")
                .appendingPathComponent("capabilities.plist")
            let plistData = try Data(contentsOf: plistURL)
            let root = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
            guard let dictionary = root as? [String: Any] else { return [] }
            let displays = (dictionary["displays"] as? [Any])
                ?? ((dictionary["capabilities"] as? [String: Any])?["displays"] as? [Any])
            guard let displays,
                  JSONSerialization.isValidJSONObject(displays) else { return [] }
            let displaysData = try JSONSerialization.data(withJSONObject: displays)
            return integrated(fromDisplaysJSON: displaysData)
        } catch {
            return []
        }
    }
}
