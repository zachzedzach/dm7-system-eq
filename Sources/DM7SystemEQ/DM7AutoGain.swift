import Foundation

/// Matches the processed program to the direct signal using a slowly averaged,
/// frequency-weighted energy estimate. The render thread owns all state.
struct DM7AutoGain {
    private var dryEnergy: Float = 0
    private var wetEnergy: Float = 0
    private var dryPreviousL: Float = 0
    private var dryPreviousR: Float = 0
    private var wetPreviousL: Float = 0
    private var wetPreviousR: Float = 0
    private var blockDry: Float = 0
    private var blockWet: Float = 0
    private var blockPeak: Float = 0
    private var autoTarget: Float = 1
    private var autoGain: Float = 1
    private var manualGain: Float = 1
    private var manualTarget: Float = 1
    private var manualTargetDB: Float = 0
    private var manualStep: Float = 0
    private var autoStep: Float = 0
    private var enabled = false
    private var frames = 0
    private var rate: Float = 48_000

    var currentAutoDB: Float { 20 * log10f(max(autoGain, 1e-9)) }

    mutating func prepare(sampleRate: Double, manualDB: Float) {
        self = Self()
        rate = Float(sampleRate)
        manualTargetDB = manualDB
        manualGain = powf(10, manualDB / 20)
        manualTarget = manualGain
        manualStep = 1 - expf(-1 / (rate * 0.020))
    }

    mutating func beginBlock(enabled: Bool, manualDB: Float, frameCount: Int) {
        if enabled && !self.enabled {
            dryEnergy = 0
            wetEnergy = 0
            autoTarget = 1
        }
        self.enabled = enabled
        if manualTargetDB != manualDB {
            manualTargetDB = manualDB
            manualTarget = powf(10, manualDB / 20)
        }
        self.frames = frameCount
        blockDry = 0
        blockWet = 0
        blockPeak = 0
        if !enabled { autoTarget = 1 }
        autoStep = 1 - expf(-1 / (rate * (autoTarget < autoGain ? 0.080 : 1.5)))
    }

    /// Returns the combined post gain. Measurement excludes the manual gain.
    mutating func frame(dryL: Float, dryR: Float, wetL: Float, wetR: Float, stereo: Bool) -> Float {
        manualGain += (manualTarget - manualGain) * manualStep
        autoGain += (autoTarget - autoGain) * autoStep
        if enabled {
            let dl = dryL - dryPreviousL
            let dr = dryR - dryPreviousR
            let wl = wetL - wetPreviousL
            let wr = wetR - wetPreviousR
            blockDry += dryL * dryL + 0.5 * dl * dl
            blockWet += wetL * wetL + 0.5 * wl * wl
            if stereo {
                blockDry += dryR * dryR + 0.5 * dr * dr
                blockWet += wetR * wetR + 0.5 * wr * wr
            }
            dryPreviousL = dryL
            dryPreviousR = dryR
            wetPreviousL = wetL
            wetPreviousR = wetR
            blockPeak = max(blockPeak, abs(wetL), abs(wetR))
        }
        return manualGain * autoGain
    }

    mutating func endBlock() {
        guard enabled, frames > 0 else { return }
        let smoothing = 1 - expf(-Float(frames) / (rate * 0.4))
        dryEnergy += (blockDry / Float(frames) - dryEnergy) * smoothing
        wetEnergy += (blockWet / Float(frames) - wetEnergy) * smoothing
        // Hold through silence and avoid boosting a signal suppressed by a gate.
        guard dryEnergy > 0.000_003, wetEnergy > 0.000_000_01 else { return }
        let match = min(max(10 * log10f(dryEnergy / wetEnergy), -12), 12)
        // Limit automatic boosts to the available peak headroom.
        let headroom = blockPeak > 0 ? max(0, -20 * log10f(blockPeak) - manualTargetDB) : 12
        autoTarget = powf(10, min(match, headroom) / 20)
    }
}
