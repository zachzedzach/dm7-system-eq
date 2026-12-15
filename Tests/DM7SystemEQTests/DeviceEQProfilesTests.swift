import XCTest
@testable import DM7SystemEQ

final class DeviceEQProfilesTests: XCTestCase {
    func testSeparateDevicesAndRoundTrip() throws {
        var profiles = DeviceEQProfiles()
        var headphones = DeviceEQProfile()
        headphones.current.inputTrimDB = -12
        headphones.bankA.bands[0].gain = 6
        headphones.bank = "B"
        var speakers = DeviceEQProfile()
        speakers.current.bands[1].gain = -3
        profiles.save(headphones, for: "bluetooth:one")
        XCTAssertEqual(profiles.profile(for: "speakers"), DeviceEQProfile())
        profiles.save(speakers, for: "speakers")
        let restored = try JSONDecoder().decode(DeviceEQProfiles.self, from: JSONEncoder().encode(profiles))
        XCTAssertEqual(restored.profile(for: "bluetooth:one"), headphones)
        XCTAssertEqual(restored.profile(for: "speakers"), speakers)
        XCTAssertEqual(restored.profile(for: "bluetooth:two"), DeviceEQProfile())
    }

    func testLegacyMigratesOnlyToFirstDevice() {
        var profiles = DeviceEQProfiles()
        var legacy = DeviceEQProfile()
        legacy.current.inputTrimDB = -9
        let first = profiles.profile(for: "first", legacy: legacy)
        XCTAssertEqual(first, legacy)
        profiles.save(first, for: "first")
        XCTAssertEqual(profiles.profile(for: "second", legacy: legacy), DeviceEQProfile())
        profiles.save(legacy, for: "")
        XCTAssertNil(profiles.devices[""])
    }
}
