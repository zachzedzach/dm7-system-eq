import Foundation

/// Static EQ makeup gain. The estimate assumes equal energy per octave.
/// It changes with the EQ settings and never follows the program envelope.
struct DM7AutoGain {
    static func makeupDB(response: [Double]) -> Float {
        guard !response.isEmpty else { return 0 }
        let power = response.reduce(0.0) { sum, db in
            sum + pow(10, min(max(db.isFinite ? db : 0, -96), 24) / 10)
        } / Double(response.count)
        return Float(min(max(-10 * log10(max(power, 1e-9)), -12), 12))
    }

    private(set) var manualGain: Float = 1
    private var manualTarget: Float = 1
    private var autoGain: Float = 1
    private var autoTarget: Float = 1
    private var manualTargetDB: Float = 0
    private var autoTargetDB: Float = 0
    private var manualStep: Float = 0
    private var autoStep: Float = 0

    var currentAutoDB: Float { 20 * log10f(max(autoGain, 1e-9)) }

    mutating func prepare(sampleRate: Double, manualDB: Float, autoDB: Float) {
        self = Self()
        manualTargetDB = manualDB
        autoTargetDB = autoDB
        manualGain = powf(10, manualDB / 20)
        autoGain = powf(10, autoDB / 20)
        manualTarget = manualGain
        autoTarget = autoGain
        manualStep = Float(1 - exp(-1 / (sampleRate * 0.020)))
        autoStep = Float(1 - exp(-1 / (sampleRate * 0.150)))
    }

    mutating func beginBlock(manualDB: Float, autoDB: Float) {
        if manualTargetDB != manualDB {
            manualTargetDB = manualDB
            manualTarget = powf(10, manualDB / 20)
        }
        if autoTargetDB != autoDB {
            autoTargetDB = autoDB
            autoTarget = powf(10, autoDB / 20)
        }
    }

    mutating func frame() -> Float {
        manualGain += (manualTarget - manualGain) * manualStep
        autoGain += (autoTarget - autoGain) * autoStep
        return manualGain * autoGain
    }
}
