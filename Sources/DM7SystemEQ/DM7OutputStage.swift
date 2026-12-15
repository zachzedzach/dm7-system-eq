import Foundation
import Synchronization

/// Controls for the stereo system output. Pan is a stereo balance from -1 to 1.
struct DM7OutputSettings: Equatable, Codable, Sendable {
    var gainDB: Double = 0
    var pan: Double = 0
    var delayMS: Double = 0
    var isEnabled: Bool = true

    static let `default` = DM7OutputSettings()
}

/// One instance belongs to one render stream. Update may run on the control
/// thread. Prepare must run before rendering and must not overlap processFrame.
final class DM7OutputStage: @unchecked Sendable {
    private static let maximumDelayMS = 500.0
    private static let maximumSampleRate = 192_000.0
    private static let capacity = Int(maximumDelayMS * maximumSampleRate / 1_000) + 2

    private let targetLeft = Atomic<Double>(1)
    private let targetRight = Atomic<Double>(1)
    private let targetMono = Atomic<Double>(1)
    private let targetDelayMS = Atomic<Double>(0)

    private let delayBuffer: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var sampleRate = 48_000.0
    private var gainStep = 0.00416
    private var fadeStep = 1.0 / 480.0
    private var leftGain = 1.0
    private var rightGain = 1.0
    private var monoGain = 1.0
    private var delayFrom = 0.0
    private var delayTo = 0.0
    private var delayFade = 1.0

    init() {
        delayBuffer = .allocate(capacity: Self.capacity * 2)
        delayBuffer.initialize(repeating: 0, count: Self.capacity * 2)
    }

    deinit {
        delayBuffer.deinitialize(count: Self.capacity * 2)
        delayBuffer.deallocate()
    }

    /// Publishes targets without touching render state. The render thread
    /// smooths gain and crossfades delay changes to avoid clicks.
    func update(settings: DM7OutputSettings) {
        let db = settings.gainDB.isFinite ? min(max(settings.gainDB, -90), 10) : 0
        let pan = settings.pan.isFinite ? min(max(settings.pan, -1), 1) : 0
        let delay = settings.delayMS.isFinite ? min(max(settings.delayMS, 0), Self.maximumDelayMS) : 0
        let gain = settings.isEnabled ? pow(10, db / 20) : 0
        let leftBalance = pan > 0 ? (pan == 1 ? 0 : cos(pan * .pi / 2)) : 1
        let rightBalance = pan < 0 ? (pan == -1 ? 0 : cos(-pan * .pi / 2)) : 1
        targetLeft.store(gain * leftBalance, ordering: .relaxed)
        targetRight.store(gain * rightBalance, ordering: .relaxed)
        targetMono.store(gain, ordering: .relaxed)
        targetDelayMS.store(delay, ordering: .relaxed)
    }

    /// Clears delay history and initializes smoothers at the current targets.
    func prepare(sampleRate newRate: Double) {
        sampleRate = newRate.isFinite ? min(max(newRate, 8_000), Self.maximumSampleRate) : 48_000
        gainStep = 1 - exp(-1 / (sampleRate * 0.005))
        fadeStep = 1 / (sampleRate * 0.010)
        leftGain = targetLeft.load(ordering: .relaxed)
        rightGain = targetRight.load(ordering: .relaxed)
        monoGain = targetMono.load(ordering: .relaxed)
        delayFrom = targetDelayMS.load(ordering: .relaxed) * sampleRate / 1_000
        delayTo = delayFrom
        delayFade = 1
        writeIndex = 0
        delayBuffer.update(repeating: 0, count: Self.capacity * 2)
    }

    /// Processes the first one or two channels of a frame in place. A mono
    /// stream keeps its level at every pan position and clears the right value.
    func processFrame(left: inout Float, right: inout Float, channelCount: Int) {
        guard channelCount > 0 else {
            left = 0
            right = 0
            return
        }

        delayBuffer[writeIndex] = left
        delayBuffer[Self.capacity + writeIndex] = channelCount > 1 ? right : 0

        if delayFade >= 1 {
            let desired = targetDelayMS.load(ordering: .relaxed) * sampleRate / 1_000
            if abs(desired - delayTo) > 0.001 {
                delayFrom = delayTo
                delayTo = desired
                delayFade = 0
            }
        }

        let delayedLeft = delayedSample(delay: delayTo, channelOffset: 0)
        let delayedRight = channelCount > 1 ? delayedSample(delay: delayTo, channelOffset: Self.capacity) : 0
        var outputLeft = delayedLeft
        var outputRight = delayedRight
        if delayFade < 1 {
            let blend = Float(delayFade)
            let oldLeft = delayedSample(delay: delayFrom, channelOffset: 0)
            outputLeft = oldLeft + (delayedLeft - oldLeft) * blend
            if channelCount > 1 {
                let oldRight = delayedSample(delay: delayFrom, channelOffset: Self.capacity)
                outputRight = oldRight + (delayedRight - oldRight) * blend
            }
            delayFade = min(1, delayFade + fadeStep)
        }

        leftGain = smooth(leftGain, toward: targetLeft.load(ordering: .relaxed))
        rightGain = smooth(rightGain, toward: targetRight.load(ordering: .relaxed))
        monoGain = smooth(monoGain, toward: targetMono.load(ordering: .relaxed))
        left = outputLeft * Float(channelCount > 1 ? leftGain : monoGain)
        right = channelCount > 1 ? outputRight * Float(rightGain) : 0
        writeIndex += 1
        if writeIndex == Self.capacity { writeIndex = 0 }
    }

    private func smooth(_ current: Double, toward target: Double) -> Double {
        let next = current + (target - current) * gainStep
        return abs(next - target) < 0.000_001 ? target : next
    }

    private func delayedSample(delay: Double, channelOffset: Int) -> Float {
        let whole = Int(delay)
        let fraction = Float(delay - Double(whole))
        var newer = writeIndex - whole
        if newer < 0 { newer += Self.capacity }
        var older = newer - 1
        if older < 0 { older += Self.capacity }
        let a = delayBuffer[channelOffset + newer]
        let b = delayBuffer[channelOffset + older]
        return a + (b - a) * fraction
    }
}
