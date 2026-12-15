import Foundation

/// A sample-counted transition between the direct signal and the processed mix.
struct RouteFade {
    static let minimumDuration = 0.02
    static let maximumDuration = 5.0
    static let defaultDuration = 1.0
    static let preferenceKey = "dm7RouteFadeSeconds"

    static func duration(_ value: Double) -> Double {
        guard value.isFinite else { return defaultDuration }
        return min(max(value, minimumDuration), maximumDuration)
    }

    /// Correct the linear crossfade so trim moves evenly in decibels.
    /// The correction never increases the level of the linear blend.
    static func trimCompensation(wet: Float, trimGain: Float) -> Float {
        guard wet > 0, wet < 1, trimGain > 0, trimGain < 1 else { return 1 }
        let linearBlend = (1 - wet) + trimGain * wet
        let decibelBlend = expf(logf(trimGain) * wet)
        return min(1, decibelBlend / linearBlend)
    }

    private(set) var position: Double = 1
    private var target: Double = 1
    private var step: Double = 0
    private var remaining = 0

    var isDry: Bool { position == 0 && target == 0 }

    mutating func reset(fadedIn: Bool, sampleRate: Double, seconds: Double) {
        position = fadedIn ? 0 : 1
        target = position
        remaining = 0
        setTarget(1, sampleRate: sampleRate, seconds: seconds)
    }

    mutating func setTarget(_ next: Double, sampleRate: Double, seconds: Double) {
        guard target != next else { return }
        target = next
        remaining = max(1, Int((sampleRate * Self.duration(seconds)).rounded()))
        step = abs(target - position) / Double(remaining)
    }

    mutating func next() -> Float {
        if remaining > 0 {
            remaining -= 1
            if remaining == 0 {
                position = target
            } else if position < target {
                position = min(target, position + step)
            } else if position > target {
                position = max(target, position - step)
            }
        }
        // Smoothstep has zero slope at both ends of the transition.
        return Float(position * position * (3 - 2 * position))
    }
}
