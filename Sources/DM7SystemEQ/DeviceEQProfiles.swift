import Foundation

struct DeviceEQProfile: Codable, Equatable {
    var bankA: DM7EQSettings = .default
    var bankB: DM7EQSettings = .default
    var current: DM7EQSettings = .default
    var bank = "A"
}

struct DeviceEQProfiles: Codable {
    private(set) var devices: [String: DeviceEQProfile] = [:]

    func profile(for uid: String, legacy: DeviceEQProfile? = nil) -> DeviceEQProfile {
        if let profile = devices[uid] { return profile }
        return devices.isEmpty ? (legacy ?? DeviceEQProfile()) : DeviceEQProfile()
    }

    mutating func save(_ profile: DeviceEQProfile, for uid: String) {
        guard !uid.isEmpty else { return }
        devices[uid] = profile
    }
}
