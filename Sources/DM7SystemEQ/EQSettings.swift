import Foundation

enum DM7BandKind: Int, CaseIterable, Identifiable, Sendable, Codable {
    case bass
    case lowMid
    case highMid
    case treble

    var id: Int { rawValue }
    var name: String { ["BASS", "LOW MID", "HIGH MID", "TREBLE"][rawValue] }
    var defaultShape: Shape { [.lowShelf, .bell, .bell, .highShelf][rawValue] }
    var frequencyRange: ClosedRange<Double> {
        switch self {
        case .bass: 20...500
        case .lowMid: 120...2_000
        case .highMid: 500...8_000
        case .treble: 1_500...20_000
        }
    }
    var defaultFrequency: Double { [100, 400, 1_600, 6_400][rawValue] }
    var defaultQ: Double { [0.8, 1.0, 1.0, 0.8][rawValue] }

    enum Shape: Sendable, Equatable, Codable {
        case lowShelf
        case bell
        case highShelf
    }
}

enum DM7Slope: Int, CaseIterable, Identifiable, Sendable, Codable, Hashable {
    case six = 6
    case twelve = 12
    case eighteen = 18
    case twentyFour = 24

    var id: Int { rawValue }
    var order: Int { rawValue / 6 }
    var stages: Int { (order + 1) / 2 }
    var label: String { "−\(rawValue) dB/oct" }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(Int.self)
        let bounded = min(max(value, Self.six.rawValue), Self.twentyFour.rawValue)
        self = Self.allCases.min { abs($0.rawValue - bounded) < abs($1.rawValue - bounded) } ?? .twelve
    }
}

enum DM7EdgeKind {
    case highPass
    case lowPass

    var frequencyRange: ClosedRange<Double> {
        switch self {
        case .highPass: 20...2_000
        case .lowPass: 20...20_000
        }
    }

    var slopes: [DM7Slope] {
        switch self {
        case .highPass: [.six, .twelve, .eighteen, .twentyFour]
        case .lowPass: [.six, .twelve]
        }
    }

    func clampedSlope(_ slope: DM7Slope) -> DM7Slope {
        slopes.contains(slope) ? slope : .twelve
    }
}

struct DM7EdgeFilter: Equatable, Sendable, Codable {
    var isEnabled: Bool
    var frequency: Double
    var slope: DM7Slope

    static let highPass = DM7EdgeFilter(isEnabled: true, frequency: 30, slope: .twelve)
    static let lowPass = DM7EdgeFilter(isEnabled: false, frequency: 18_000, slope: .twelve)

    func clamped(for kind: DM7EdgeKind) -> Self {
        var result = self
        let range = kind.frequencyRange
        result.frequency = min(max(frequency.isFinite ? frequency : range.lowerBound, range.lowerBound), range.upperBound)
        result.slope = kind.clampedSlope(slope)
        return result
    }
}

struct DM7BandSettings: Equatable, Sendable, Codable {
    var kind: DM7BandKind
    var isEnabled: Bool = true
    var shape: DM7BandKind.Shape
    var frequency: Double
    var gain: Double = 0
    var q: Double

    static func defaults(for kind: DM7BandKind) -> DM7BandSettings {
        DM7BandSettings(kind: kind, shape: kind.defaultShape, frequency: kind.defaultFrequency, q: kind.defaultQ)
    }
}

struct DM7EQSettings: Equatable, Sendable, Codable {
    var isEnabled = true
    var inputTrimDB = 0.0
    var postGainDB = 0.0
    var autoGainEnabled = true
    var highPass = DM7EdgeFilter.highPass
    var lowPass = DM7EdgeFilter.lowPass
    var bands = DM7BandKind.allCases.map(DM7BandSettings.defaults(for:))

    static let `default` = DM7EQSettings()

    private enum CodingKeys: String, CodingKey {
        case isEnabled, inputTrimDB, postGainDB, autoGainEnabled, highPass, lowPass, bands
    }

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? isEnabled
        let trim = try values.decodeIfPresent(Double.self, forKey: .inputTrimDB) ?? 0
        inputTrimDB = trim.isFinite ? min(max(trim, -60), 0) : 0
        let post = try values.decodeIfPresent(Double.self, forKey: .postGainDB) ?? 0
        postGainDB = post.isFinite ? min(max(post, -20), 20) : 0
        autoGainEnabled = try values.decodeIfPresent(Bool.self, forKey: .autoGainEnabled) ?? true
        highPass = try (values.decodeIfPresent(DM7EdgeFilter.self, forKey: .highPass) ?? highPass).clamped(for: .highPass)
        lowPass = try (values.decodeIfPresent(DM7EdgeFilter.self, forKey: .lowPass) ?? lowPass).clamped(for: .lowPass)
        bands = try values.decodeIfPresent([DM7BandSettings].self, forKey: .bands) ?? bands
    }
}

struct DM7DynamicsSettings: Equatable, Sendable, Codable {
    var gateEnabled = false
    var gateThresholdDB = -55.0
    var gateRangeDB = 30.0
    var compressorEnabled = false
    var compressorThresholdDB = -18.0
    var compressorRatio = 4.0
    var gateAttackMilliseconds = 10.0
    var gateReleaseMilliseconds = 100.0
    var compressorAttackMilliseconds = 10.0
    var compressorReleaseMilliseconds = 100.0
    var compressorMakeupDB = 0.0
    var limiterMode = false
    var limiterThresholdDB = -6.0
    var limiterReleaseMilliseconds = 100.0
    var limiterMakeupDB = 0.0

    static let `default` = DM7DynamicsSettings()

    private enum CodingKeys: String, CodingKey {
        case gateEnabled, gateThresholdDB, gateRangeDB, compressorEnabled
        case compressorThresholdDB, compressorRatio, compressorMakeupDB
        case gateAttackMilliseconds, gateReleaseMilliseconds
        case compressorAttackMilliseconds, compressorReleaseMilliseconds
        case limiterMode, limiterThresholdDB, limiterReleaseMilliseconds, limiterMakeupDB
        case attackMilliseconds, releaseMilliseconds
    }

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        gateEnabled = try values.decodeIfPresent(Bool.self, forKey: .gateEnabled) ?? gateEnabled
        gateThresholdDB = try values.decodeIfPresent(Double.self, forKey: .gateThresholdDB) ?? gateThresholdDB
        gateRangeDB = try values.decodeIfPresent(Double.self, forKey: .gateRangeDB) ?? gateRangeDB
        compressorEnabled = try values.decodeIfPresent(Bool.self, forKey: .compressorEnabled) ?? compressorEnabled
        compressorThresholdDB = try values.decodeIfPresent(Double.self, forKey: .compressorThresholdDB) ?? compressorThresholdDB
        compressorRatio = try values.decodeIfPresent(Double.self, forKey: .compressorRatio) ?? compressorRatio
        compressorMakeupDB = try values.decodeIfPresent(Double.self, forKey: .compressorMakeupDB) ?? compressorMakeupDB
        limiterMode = try values.decodeIfPresent(Bool.self, forKey: .limiterMode) ?? limiterMode
        limiterThresholdDB = try values.decodeIfPresent(Double.self, forKey: .limiterThresholdDB) ?? limiterThresholdDB
        limiterReleaseMilliseconds = try values.decodeIfPresent(Double.self, forKey: .limiterReleaseMilliseconds) ?? limiterReleaseMilliseconds
        limiterMakeupDB = try values.decodeIfPresent(Double.self, forKey: .limiterMakeupDB) ?? limiterMakeupDB
        let oldAttack = try values.decodeIfPresent(Double.self, forKey: .attackMilliseconds)
        let oldRelease = try values.decodeIfPresent(Double.self, forKey: .releaseMilliseconds)
        gateAttackMilliseconds = try values.decodeIfPresent(Double.self, forKey: .gateAttackMilliseconds) ?? oldAttack ?? gateAttackMilliseconds
        gateReleaseMilliseconds = try values.decodeIfPresent(Double.self, forKey: .gateReleaseMilliseconds) ?? oldRelease ?? gateReleaseMilliseconds
        compressorAttackMilliseconds = try values.decodeIfPresent(Double.self, forKey: .compressorAttackMilliseconds) ?? oldAttack ?? compressorAttackMilliseconds
        compressorReleaseMilliseconds = try values.decodeIfPresent(Double.self, forKey: .compressorReleaseMilliseconds) ?? oldRelease ?? compressorReleaseMilliseconds
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(gateEnabled, forKey: .gateEnabled)
        try values.encode(gateThresholdDB, forKey: .gateThresholdDB)
        try values.encode(gateRangeDB, forKey: .gateRangeDB)
        try values.encode(compressorEnabled, forKey: .compressorEnabled)
        try values.encode(compressorThresholdDB, forKey: .compressorThresholdDB)
        try values.encode(compressorRatio, forKey: .compressorRatio)
        try values.encode(gateAttackMilliseconds, forKey: .gateAttackMilliseconds)
        try values.encode(gateReleaseMilliseconds, forKey: .gateReleaseMilliseconds)
        try values.encode(compressorAttackMilliseconds, forKey: .compressorAttackMilliseconds)
        try values.encode(compressorReleaseMilliseconds, forKey: .compressorReleaseMilliseconds)
        try values.encode(compressorMakeupDB, forKey: .compressorMakeupDB)
        try values.encode(limiterMode, forKey: .limiterMode)
        try values.encode(limiterThresholdDB, forKey: .limiterThresholdDB)
        try values.encode(limiterReleaseMilliseconds, forKey: .limiterReleaseMilliseconds)
        try values.encode(limiterMakeupDB, forKey: .limiterMakeupDB)
    }
}
