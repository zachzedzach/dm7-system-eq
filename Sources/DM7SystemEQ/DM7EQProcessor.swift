import Accelerate
import CoreAudioTapKit
import Foundation
import Synchronization

/// Realtime-safe four-band DM7-style EQ with optional high-pass and low-pass
/// filters. UI changes are published through atomic coefficient banks; the
/// render callback never takes a lock or creates a buffer.
@available(macOS 15.0, *)
final class DM7EQProcessor: AudioProcessor {
    private static let fftSize = 4_096
    private static let fftLog2Size: vDSP_Length = 12
    static let rtaBinCount = 128
    private static let analyzerQueueCapacity = 16_384

    private let settingsLock = NSLock()
    private var controlSettings = DM7EQSettings.default
    private var controlDynamicsSettings = DM7DynamicsSettings.default

    private let bandCoefficients = (0..<4).map { _ in AtomicBiquadCoefficients() }
    private let highPassCoefficients = (0..<4).map { _ in AtomicBiquadCoefficients() }
    private let lowPassCoefficients = (0..<4).map { _ in AtomicBiquadCoefficients() }
    private let dynamicsConfiguration = AtomicDynamicsConfiguration()
    private let outputStage = DM7OutputStage()
    private let cueEnabled = Atomic<Bool>(false)
    private let routeStartArmed = Atomic<Bool>(false)
    private let routeTarget = Atomic<Float>(1)
    private let routeSeconds = Atomic<Double>(RouteFade.defaultDuration)
    private let routeIsDry = Atomic<Bool>(false)
    private var routeFade = RouteFade()
    private let inputGainTarget = Atomic<Float>(1)
    private let postGainTargetDB = Atomic<Float>(0)
    private let autoGainEnabled = Atomic<Bool>(true)
    private let autoCorrectionDB = Atomic<Float>(0)
    private var postGain = DM7AutoGain()
    private let autoGainReadout = Atomic<Float>(0)
    private var inputGain: Float = 1
    private var inputGainStep: Float = 0.00416
    private var cueMix: Float = 0
    private var cueStep: Float = 1 / 441

    // Two state chains per biquad preserve stereo separation. These value
    // buffers are allocated once, before Core Audio starts calling process().
    private var bandStates = (0..<8).map { _ in BiquadState() }
    private var highPassStates = (0..<8).map { _ in BiquadState() }
    private var lowPassStates = (0..<8).map { _ in BiquadState() }
    private var activeDynamics = DynamicsParameters.default
    private var gateEnvelope: Float = 0
    private var compressorEnvelope: Float = 0
    private var gateGainLinear: Float = 1
    private var compressorGainLinear: Float = 1

    private let sampleRate = Atomic<Double>(44_100)
    private let spectrumPeriod = Atomic<Int>(1_575)
    private var frameCounter = 0
    // Single producer and consumer. The index release/acquire pairs protect
    // these slots until the consumer has finished reading them.
    private let analyzerSamples: UnsafeMutablePointer<Float>
    private let analyzerWriteIndex = Atomic<UInt64>(0)
    private let analyzerReadIndex = Atomic<UInt64>(0)
    private let analyzerQueue: DispatchQueue
    private var analyzerTimer: DispatchSourceTimer?

    private var fftSetup: FFTSetup?
    private var fftWindow = [Float](repeating: 0, count: DM7EQProcessor.fftSize)
    private var fftInput = [Float](repeating: 0, count: DM7EQProcessor.fftSize)
    private var fftReal = [Float](repeating: 0, count: DM7EQProcessor.fftSize / 2)
    private var fftImaginary = [Float](repeating: 0, count: DM7EQProcessor.fftSize / 2)
    private var spectrumRing = [Float](repeating: 0, count: DM7EQProcessor.fftSize)
    private var spectrumRightRing = [Float](repeating: 0, count: DM7EQProcessor.fftSize)
    private var leftFFTPower = [Float](repeating: 0, count: DM7EQProcessor.fftSize / 2)
    private var spectrumWriteIndex = 0
    private var spectrumFramesFilled = 0
    // The analyzer queue owns this plan. Frequency ranges and smoothing depend
    // only on the sample rate, so compute them once per rate change.
    private var spectrumPlan: SpectrumAnalysisPlan?
    private let spectrumSequence = Atomic<UInt64>(0)
    private let spectrumValues = (0..<DM7EQProcessor.rtaBinCount).map { _ in AtomicFloatCell(0) }
    private let spectrumPeakValues = (0..<DM7EQProcessor.rtaBinCount).map { _ in AtomicFloatCell(0) }
    private var smoothedSpectrum = [Float](repeating: 0, count: DM7EQProcessor.rtaBinCount)
    private var heldSpectrumPeaks = [Float](repeating: 0, count: DM7EQProcessor.rtaBinCount)
    private var peakHoldFrames = [Int](repeating: 0, count: DM7EQProcessor.rtaBinCount)
    private var heldLeftPeak: Float = 0
    private var heldRightPeak: Float = 0
    private var heldInputLeftPeak: Float = 0
    private var heldInputRightPeak: Float = 0
    private var outputClipFrames = 0
    private let outputClip = Atomic<Bool>(false)
    private let inputPeakLeft = AtomicFloatCell(0)
    private let inputPeakRight = AtomicFloatCell(0)
    private let outputPeakLeft = AtomicFloatCell(0)
    private let outputPeakRight = AtomicFloatCell(0)
    private let gateReduction = AtomicFloatCell(0)
    private let compressorReduction = AtomicFloatCell(0)

    init() {
        analyzerSamples = .allocate(capacity: Self.analyzerQueueCapacity * 2)
        analyzerSamples.initialize(repeating: 0, count: Self.analyzerQueueCapacity * 2)
        analyzerQueue = DispatchQueue(label: "io.github.zachzedzach.dm7systemeq.rta", qos: .userInitiated)
        fftSetup = vDSP_create_fftsetup(Self.fftLog2Size, FFTRadix(kFFTRadix2))
        publishCoefficients(for: controlSettings, sampleRate: 44_100)
        updateAutoCorrection(for: controlSettings, sampleRate: 44_100)
        buildHannWindow()
        startAnalyzer()
    }

    deinit {
        analyzerTimer?.cancel()
        analyzerSamples.deinitialize(count: Self.analyzerQueueCapacity * 2)
        analyzerSamples.deallocate()
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    /// Replaces all EQ parameters. Call from the UI/control thread.
    func update(settings: DM7EQSettings) {
        let rate = max(sampleRate.load(ordering: .relaxed), 8_000)
        settingsLock.lock()
        var previous = controlSettings
        controlSettings = settings
        settingsLock.unlock()
        let trim = settings.inputTrimDB.isFinite ? min(max(settings.inputTrimDB, -60), 0) : 0
        inputGainTarget.store(Float(pow(10, trim / 20)), ordering: .relaxed)
        let post = settings.postGainDB.isFinite ? min(max(settings.postGainDB, -20), 20) : 0
        postGainTargetDB.store(Float(post), ordering: .relaxed)
        autoGainEnabled.store(settings.autoGainEnabled, ordering: .relaxed)
        previous.inputTrimDB = settings.inputTrimDB
        previous.postGainDB = settings.postGainDB
        previous.autoGainEnabled = settings.autoGainEnabled
        if previous != settings {
            publishCoefficients(for: settings, sampleRate: rate)
            updateAutoCorrection(for: settings, sampleRate: rate)
        }
    }

    func update(dynamicsSettings: DM7DynamicsSettings) {
        let rate = max(sampleRate.load(ordering: .relaxed), 8_000)
        settingsLock.lock()
        controlDynamicsSettings = dynamicsSettings
        settingsLock.unlock()
        dynamicsConfiguration.publish(DynamicsParameters(settings: dynamicsSettings, sampleRate: rate))
    }

    func update(outputSettings: DM7OutputSettings) {
        outputStage.update(settings: outputSettings)
    }

    /// Auditions the dry signal before the output stage. Cue is never stored.
    func update(cueEnabled: Bool) {
        self.cueEnabled.store(cueEnabled, ordering: .releasing)
    }

    /// Called before starting the audio engine, while its render callback is stopped.
    func armRouteStart(seconds: Double) {
        routeSeconds.store(RouteFade.duration(seconds), ordering: .relaxed)
        routeTarget.store(1, ordering: .releasing)
        routeIsDry.store(false, ordering: .releasing)
        routeStartArmed.store(true, ordering: .releasing)
    }

    /// The render callback completes the fade before the audio tap is released.
    func fadeRouteToDry(seconds: Double) {
        routeSeconds.store(RouteFade.duration(seconds), ordering: .relaxed)
        routeTarget.store(0, ordering: .releasing)
    }

    var routeFadeFinished: Bool { routeIsDry.load(ordering: .acquiring) }

    /// Prepares sample-rate-dependent filter coefficients away from the render
    /// callback. The FFT buffers and setup already exist from init().
    func prepare(sampleRate newRate: Double) {
        let rate = min(max(newRate, 8_000), 192_000)
        sampleRate.store(rate, ordering: .releasing)
        analyzerTimer?.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        let fadeIn = routeStartArmed.exchange(false, ordering: .acquiringAndReleasing)
        routeFade.reset(fadedIn: fadeIn, sampleRate: rate, seconds: routeSeconds.load(ordering: .relaxed))
        routeIsDry.store(false, ordering: .releasing)
        outputClipFrames = 0
        outputClip.store(false, ordering: .relaxed)
        spectrumPeriod.store(max(1, Int(rate / 28)), ordering: .releasing)
        cueStep = Float(1 / (rate * 0.010))
        inputGainStep = Float(1 - exp(-1 / (rate * 0.005)))
        inputGain = inputGainTarget.load(ordering: .relaxed)
        cueMix = cueEnabled.load(ordering: .acquiring) ? 1 : 0
        outputStage.prepare(sampleRate: rate)
        settingsLock.lock()
        let settings = controlSettings
        let dynamicsSettings = controlDynamicsSettings
        settingsLock.unlock()
        publishCoefficients(for: settings, sampleRate: rate)
        updateAutoCorrection(for: settings, sampleRate: rate)
        postGain.prepare(sampleRate: rate, manualDB: postGainTargetDB.load(ordering: .relaxed),
                         autoDB: autoGainEnabled.load(ordering: .relaxed) ? autoCorrectionDB.load(ordering: .relaxed) : 0)
        dynamicsConfiguration.publish(DynamicsParameters(settings: dynamicsSettings, sampleRate: rate))
    }

    /// Processes interleaved audio in place. The callback performs only fixed
    /// loops, scalar math, atomic reads/writes, and the preconfigured FFT.
    func process(_ samples: UnsafeMutablePointer<Float>, frameCount: Int, channelCount: Int) {
        guard frameCount > 0, channelCount > 0 else { return }
        var blockPeakLeft: Float = 0
        var blockPeakRight: Float = 0
        var blockInputPeakLeft: Float = 0
        var blockInputPeakRight: Float = 0

        for index in 0..<4 {
            let leftIndex = index * 2
            let rightIndex = leftIndex + 1
            let bandFallback = bandStates[leftIndex].coefficients
            let highFallback = highPassStates[leftIndex].coefficients
            let lowFallback = lowPassStates[leftIndex].coefficients
            let band = bandCoefficients[index].read(fallback: bandFallback)
            let high = highPassCoefficients[index].read(fallback: highFallback)
            let low = lowPassCoefficients[index].read(fallback: lowFallback)
            bandStates[leftIndex].coefficients = band
            bandStates[rightIndex].coefficients = band
            highPassStates[leftIndex].coefficients = high
            highPassStates[rightIndex].coefficients = high
            lowPassStates[leftIndex].coefficients = low
            lowPassStates[rightIndex].coefficients = low
        }

        let activeChannels = min(channelCount, 2)
        activeDynamics = dynamicsConfiguration.read(fallback: activeDynamics)
        let cueTarget: Float = cueEnabled.load(ordering: .acquiring) ? 1 : 0
        let trimTarget = inputGainTarget.load(ordering: .relaxed)
        let autoDB = autoGainEnabled.load(ordering: .relaxed) ? autoCorrectionDB.load(ordering: .relaxed) : 0
        postGain.beginBlock(manualDB: postGainTargetDB.load(ordering: .relaxed), autoDB: autoDB)
        let routeGoal = routeTarget.load(ordering: .acquiring)
        routeFade.setTarget(Double(routeGoal), sampleRate: sampleRate.load(ordering: .relaxed),
                            seconds: routeSeconds.load(ordering: .relaxed))
        var blockGateGain: Float = 1
        var blockCompressorGain: Float = 1
        var writeIndex = analyzerWriteIndex.load(ordering: .relaxed)
        let readLimit = analyzerReadIndex.load(ordering: .acquiring) + UInt64(Self.analyzerQueueCapacity)
        for frame in 0..<frameCount {
            let offset = frame * channelCount
            // Keep the untrimmed input for the transition to direct playback.
            let directLeft = samples[offset]
            let directRight = activeChannels > 1 ? samples[offset + 1] : directLeft
            inputGain += (trimTarget - inputGain) * inputGainStep
            if abs(trimTarget - inputGain) < 0.000_001 { inputGain = trimTarget }
            let dryLeft = samples[offset] * inputGain
            let dryRight = activeChannels > 1 ? samples[offset + 1] * inputGain : dryLeft
            for channel in 0..<activeChannels {
                let stateIndexForChannel = channel
                var value = samples[offset + channel] * inputGain
                if channel == 0 {
                    blockInputPeakLeft = max(blockInputPeakLeft, abs(value))
                } else {
                    blockInputPeakRight = max(blockInputPeakRight, abs(value))
                }
                for stage in 0..<4 {
                    let stateIndex = stage * 2 + stateIndexForChannel
                    value = highPassStates[stateIndex].process(value)
                }
                for band in 0..<4 {
                    let stateIndex = band * 2 + stateIndexForChannel
                    value = bandStates[stateIndex].process(value)
                }
                for stage in 0..<4 {
                    let stateIndex = stage * 2 + stateIndexForChannel
                    value = lowPassStates[stateIndex].process(value)
                }
                samples[offset + channel] = value
            }

            let detector = activeChannels > 1
                ? max(abs(samples[offset]), abs(samples[offset + 1]))
                : abs(samples[offset])
            let gateDetectorCoefficient = detector > gateEnvelope
                ? activeDynamics.gateAttackCoefficient
                : activeDynamics.gateReleaseCoefficient
            gateEnvelope = detector + (gateEnvelope - detector) * gateDetectorCoefficient
            let compressorDetectorCoefficient = detector > compressorEnvelope
                ? activeDynamics.compressorAttackCoefficient
                : activeDynamics.compressorReleaseCoefficient
            compressorEnvelope = detector + (compressorEnvelope - detector) * compressorDetectorCoefficient

            let gateTarget: Float = activeDynamics.gateEnabled && gateEnvelope < activeDynamics.gateThresholdLinear
                ? activeDynamics.gateRangeLinear
                : 1
            let gateCoefficient = gateTarget > gateGainLinear
                ? activeDynamics.gateAttackCoefficient
                : activeDynamics.gateReleaseCoefficient
            gateGainLinear = gateTarget + (gateGainLinear - gateTarget) * gateCoefficient

            let compressorTarget: Float
            if activeDynamics.compressorEnabled && compressorEnvelope > activeDynamics.compressorThresholdLinear {
                compressorTarget = powf(activeDynamics.compressorThresholdLinear / max(compressorEnvelope, 1e-9), activeDynamics.compressorExponent)
            } else {
                compressorTarget = 1
            }
            let compressorCoefficient = compressorTarget < compressorGainLinear
                ? activeDynamics.compressorAttackCoefficient
                : activeDynamics.compressorReleaseCoefficient
            compressorGainLinear = compressorTarget + (compressorGainLinear - compressorTarget) * compressorCoefficient

            blockGateGain = min(blockGateGain, gateGainLinear)
            blockCompressorGain = min(blockCompressorGain, compressorGainLinear)
            let makeupGain = activeDynamics.compressorEnabled ? activeDynamics.makeupGainLinear : 1
            let dynamicsGain = gateGainLinear * compressorGainLinear * makeupGain
            var left = samples[offset] * dynamicsGain
            var right = activeChannels > 1 ? samples[offset + 1] * dynamicsGain : left
            let post = postGain.frame()
            left *= post
            right *= post
            if cueMix < cueTarget {
                cueMix = min(cueTarget, cueMix + cueStep)
            } else if cueMix > cueTarget {
                cueMix = max(cueTarget, cueMix - cueStep)
            }
            left += (dryLeft - left) * cueMix
            right += (dryRight - right) * cueMix
            outputStage.processFrame(left: &left, right: &right, channelCount: activeChannels)
            let wet = routeFade.next()
            if wet == 0 {
                left = directLeft
                right = directRight
            } else if wet < 1 {
                left = directLeft + (left - directLeft) * wet
                right = directRight + (right - directRight) * wet
                // Automatic makeup is part of the EQ sound. Crossfade that
                // complete sound without applying a second level correction.
                let manual = postGain.manualGain
                let effectiveGain = inputGain * (manual + (1 - manual) * cueMix)
                let trimCorrection = RouteFade.trimCompensation(wet: wet, trimGain: effectiveGain)
                left *= trimCorrection
                right *= trimCorrection
            }
            samples[offset] = left
            blockPeakLeft = max(blockPeakLeft, abs(left))
            if activeChannels > 1 {
                samples[offset + 1] = right
                blockPeakRight = max(blockPeakRight, abs(right))
            }
            // Analyze the final stereo output, including dynamics, gain and mute.
            if writeIndex < readLimit {
                let slot = Int(writeIndex & UInt64(Self.analyzerQueueCapacity - 1)) * 2
                analyzerSamples[slot] = left
                analyzerSamples[slot + 1] = right
                writeIndex += 1
            }
        }

        autoGainReadout.store(postGain.currentAutoDB, ordering: .relaxed)
        analyzerWriteIndex.store(writeIndex, ordering: .releasing)
        if routeFade.isDry { routeIsDry.store(true, ordering: .releasing) }

        let rate = Float(max(sampleRate.load(ordering: .relaxed), 8_000))
        if max(blockPeakLeft, blockPeakRight) >= 1 {
            outputClipFrames = Int(rate * 2)
        } else {
            outputClipFrames = max(0, outputClipFrames - frameCount)
        }
        outputClip.store(outputClipFrames > 0, ordering: .relaxed)
        let release = expf(-Float(frameCount) / (rate * 0.28))
        heldInputLeftPeak = max(blockInputPeakLeft, heldInputLeftPeak * release)
        heldInputRightPeak = max(blockInputPeakRight, heldInputRightPeak * release)
        heldLeftPeak = max(blockPeakLeft, heldLeftPeak * release)
        heldRightPeak = max(blockPeakRight, heldRightPeak * release)
        inputPeakLeft.value.store(Self.normalizedPeak(heldInputLeftPeak), ordering: .relaxed)
        inputPeakRight.value.store(Self.normalizedPeak(heldInputRightPeak), ordering: .relaxed)
        outputPeakLeft.value.store(Self.normalizedPeak(heldLeftPeak), ordering: .relaxed)
        outputPeakRight.value.store(Self.normalizedPeak(heldRightPeak), ordering: .relaxed)
        gateReduction.value.store(Self.gainReductionDB(blockGateGain), ordering: .relaxed)
        compressorReduction.value.store(Self.gainReductionDB(blockCompressorGain), ordering: .relaxed)
    }

    /// Returns 128 logarithmically spaced output bars normalized over
    /// −70 to 0 dBFS. Each bin follows the louder stereo channel.
    var currentAutoGainDB: Float { autoGainReadout.load(ordering: .relaxed) }
    var outputIsClipping: Bool { outputClip.load(ordering: .relaxed) }

    func spectrumSnapshot() -> [Float] {
        spectrumSnapshot(values: spectrumValues)
    }

    /// Returns the separate 0.5-second peak-hold caps for the RTA bars.
    func spectrumPeakSnapshot() -> [Float] {
        spectrumSnapshot(values: spectrumPeakValues)
    }

    private func spectrumSnapshot(values: [AtomicFloatCell]) -> [Float] {
        var result = [Float](repeating: 0, count: Self.rtaBinCount)
        for _ in 0..<3 {
            let beginning = spectrumSequence.load(ordering: .acquiring)
            if beginning & 1 == 1 { continue }
            for index in 0..<Self.rtaBinCount {
                result[index] = values[index].value.load(ordering: .relaxed)
            }
            let ending = spectrumSequence.load(ordering: .acquiring)
            if beginning == ending { return result }
        }
        // The analyzer can be publishing during all three attempts. Atomic
        // cells still provide useful levels, and a missed frame must not show
        // a false drop to silence.
        for index in 0..<Self.rtaBinCount {
            result[index] = values[index].value.load(ordering: .relaxed)
        }
        return result
    }

    /// Output peak meters normalized over a −60…0 dBFS range, with a short
    /// release. Call from the UI thread; the render callback only stores two
    /// atomic scalar values.
    func peakSnapshot() -> (Float, Float) {
        (outputPeakLeft.value.load(ordering: .relaxed), outputPeakRight.value.load(ordering: .relaxed))
    }

    /// Input peak meters before the EQ filters, normalized over −60…0 dBFS.
    func inputPeakSnapshot() -> (Float, Float) {
        (inputPeakLeft.value.load(ordering: .relaxed), inputPeakRight.value.load(ordering: .relaxed))
    }

    func dynamicsGainReductionSnapshot() -> (gate: Float, compressor: Float) {
        (gateReduction.value.load(ordering: .relaxed), compressorReduction.value.load(ordering: .relaxed))
    }

    /// Calculates the graph response from the same RBJ coefficients used by
    /// process(). This is intended for the UI and may do ordinary math/locking.
    func responseDB(at frequency: Double, sampleRate rate: Double) -> Double {
        settingsLock.lock()
        let settings = controlSettings
        settingsLock.unlock()
        return Self.responseDB(at: frequency, settings: settings, sampleRate: rate)
    }

    /// Pure response helper for drawing many graph points from one settings snapshot.
    static func responseCurve(settings: DM7EQSettings, count: Int, sampleRate rate: Double = 48_000) -> [Double] {
        let safeRate = min(max(rate, 8_000), 192_000)
        guard settings.isEnabled else { return Array(repeating: 0, count: count + 1) }
        var filters: [BiquadCoefficients] = []
        for (edge, highPass) in [(settings.highPass, true), (settings.lowPass, false)] where edge.isEnabled {
            for stage in 0..<edge.slope.stages {
                filters.append(edgeStageCoefficients(frequency: edge.frequency, slope: edge.slope,
                    stage: stage, sampleRate: safeRate, isHighPass: highPass))
            }
        }
        for band in settings.bands where band.isEnabled {
            filters.append(bandCoefficients(for: band, sampleRate: safeRate))
        }
        return (0...count).map { index in
            let frequency = 20 * pow(1_000, Double(index) / Double(count))
            let response = filters.reduce(0.0) { $0 + responseDB(using: $1, at: frequency, sampleRate: safeRate) }
            return min(max(response, -96), 24)
        }
    }

    static func responseDB(at frequency: Double, settings: DM7EQSettings, sampleRate rate: Double) -> Double {
        let safeRate = min(max(rate, 8_000), 192_000)
        let hz = min(max(frequency, 1), safeRate * 0.499)
        guard settings.isEnabled else { return 0 }

        var response = 0.0
        if settings.highPass.isEnabled {
            let edge = settings.highPass
            for stage in 0..<edge.slope.stages {
                response += Self.responseDB(
                    using: Self.edgeStageCoefficients(
                        frequency: edge.frequency,
                        slope: edge.slope, stage: stage,
                        sampleRate: safeRate,
                        isHighPass: true
                    ),
                    at: hz,
                    sampleRate: safeRate
                )
            }
        }
        for band in settings.bands where band.isEnabled {
            response += Self.responseDB(
                using: Self.bandCoefficients(for: band, sampleRate: safeRate),
                at: hz,
                sampleRate: safeRate
            )
        }
        if settings.lowPass.isEnabled {
            let edge = settings.lowPass
            for stage in 0..<edge.slope.stages {
                response += Self.responseDB(
                    using: Self.edgeStageCoefficients(
                        frequency: edge.frequency,
                        slope: edge.slope, stage: stage,
                        sampleRate: safeRate,
                        isHighPass: false
                    ),
                    at: hz,
                    sampleRate: safeRate
                )
            }
        }
        return min(max(response, -96), 24)
    }

    private func updateAutoCorrection(for settings: DM7EQSettings, sampleRate: Double) {
        let response = Self.responseCurve(settings: settings, count: 96, sampleRate: sampleRate)
        autoCorrectionDB.store(DM7AutoGain.makeupDB(response: response), ordering: .relaxed)
    }

    private func publishCoefficients(for settings: DM7EQSettings, sampleRate: Double) {
        let enabled = settings.isEnabled
        for index in 0..<4 {
            let band = settings.bands[index]
            let coefficients = enabled && band.isEnabled
                ? Self.bandCoefficients(for: band, sampleRate: sampleRate)
                : .identity
            bandCoefficients[index].publish(coefficients)
        }

        let highEnabled = enabled && settings.highPass.isEnabled
        for stage in 0..<4 {
            let coefficients = highEnabled && stage < settings.highPass.slope.stages
                ? Self.edgeStageCoefficients(
                    frequency: settings.highPass.frequency,
                    slope: settings.highPass.slope, stage: stage,
                    sampleRate: sampleRate,
                    isHighPass: true
                )
                : .identity
            highPassCoefficients[stage].publish(coefficients)
        }

        let lowEnabled = enabled && settings.lowPass.isEnabled
        for stage in 0..<4 {
            let coefficients = lowEnabled && stage < settings.lowPass.slope.stages
                ? Self.edgeStageCoefficients(
                    frequency: settings.lowPass.frequency,
                    slope: settings.lowPass.slope, stage: stage,
                    sampleRate: sampleRate,
                    isHighPass: false
                )
                : .identity
            lowPassCoefficients[stage].publish(coefficients)
        }
    }

    private static func bandCoefficients(for band: DM7BandSettings, sampleRate: Double) -> BiquadCoefficients {
        if abs(band.gain) < 1e-12 { return .identity }
        let frequency = clampedFrequency(band.frequency, sampleRate: sampleRate)
        let q = min(max(band.q, 0.1), 10)
        let gainDB = min(max(band.gain, -20), 20)
        let omega = 2 * Double.pi * frequency / sampleRate
        let cosine = cos(omega)
        let sine = sin(omega)

        switch band.shape {
        case .bell:
            let amplitude = pow(10, gainDB / 40)
            let alpha = sine / (2 * q)
            return BiquadCoefficients(
                b0: 1 + alpha * amplitude,
                b1: -2 * cosine,
                b2: 1 - alpha * amplitude,
                a0: 1 + alpha / amplitude,
                a1: -2 * cosine,
                a2: 1 - alpha / amplitude
            )
        case .lowShelf:
            return shelfCoefficients(
                amplitude: pow(10, gainDB / 40),
                cosine: cosine,
                sine: sine,
                q: q,
                isLowShelf: true
            )
        case .highShelf:
            return shelfCoefficients(
                amplitude: pow(10, gainDB / 40),
                cosine: cosine,
                sine: sine,
                q: q,
                isLowShelf: false
            )
        }
    }

    private static func shelfCoefficients(amplitude: Double, cosine: Double, sine: Double, q: Double, isLowShelf: Bool) -> BiquadCoefficients {
        // Shelf Q controls the transition and resonance; Q = 1/sqrt(2)
        // gives the standard monotonic shelf.
        let alpha = sine / (2 * q)
        let beta = 2 * sqrt(amplitude) * alpha
        if isLowShelf {
            return BiquadCoefficients(
                b0: amplitude * ((amplitude + 1) - (amplitude - 1) * cosine + beta),
                b1: 2 * amplitude * ((amplitude - 1) - (amplitude + 1) * cosine),
                b2: amplitude * ((amplitude + 1) - (amplitude - 1) * cosine - beta),
                a0: (amplitude + 1) + (amplitude - 1) * cosine + beta,
                a1: -2 * ((amplitude - 1) + (amplitude + 1) * cosine),
                a2: (amplitude + 1) + (amplitude - 1) * cosine - beta
            )
        }
        return BiquadCoefficients(
            b0: amplitude * ((amplitude + 1) + (amplitude - 1) * cosine + beta),
            b1: -2 * amplitude * ((amplitude - 1) + (amplitude + 1) * cosine),
            b2: amplitude * ((amplitude + 1) + (amplitude - 1) * cosine - beta),
            a0: (amplitude + 1) - (amplitude - 1) * cosine + beta,
            a1: 2 * ((amplitude - 1) - (amplitude + 1) * cosine),
            a2: (amplitude + 1) - (amplitude - 1) * cosine - beta
        )
    }

    private static func edgeCoefficients(frequency: Double, q: Double, sampleRate: Double, isHighPass: Bool) -> BiquadCoefficients {
        let hz = clampedFrequency(frequency, sampleRate: sampleRate)
        let omega = 2 * Double.pi * hz / sampleRate
        let cosine = cos(omega)
        let alpha = sin(omega) / (2 * min(max(q, 0.3), 8))
        if isHighPass {
            return BiquadCoefficients(
                b0: (1 + cosine) / 2,
                b1: -(1 + cosine),
                b2: (1 + cosine) / 2,
                a0: 1 + alpha,
                a1: -2 * cosine,
                a2: 1 - alpha
            )
        }
        return BiquadCoefficients(
            b0: (1 - cosine) / 2,
            b1: 1 - cosine,
            b2: (1 - cosine) / 2,
            a0: 1 + alpha,
            a1: -2 * cosine,
            a2: 1 - alpha
        )
    }

    private static func edgeStageCoefficients(frequency: Double, slope: DM7Slope, stage: Int, sampleRate: Double, isHighPass: Bool) -> BiquadCoefficients {
        let order = slope.order
        let hasFirstOrder = order % 2 == 1
        if hasFirstOrder && stage == 0 {
            // Bilinear transform of the real Butterworth pole.
            let hz = clampedFrequency(frequency, sampleRate: sampleRate)
            let k = tan(Double.pi * hz / sampleRate)
            let denominator = 1 + k
            let b0 = isHighPass ? 1 / denominator : k / denominator
            let b1 = isHighPass ? -b0 : b0
            return BiquadCoefficients(b0: b0, b1: b1, b2: 0, a0: 1, a1: (k - 1) / denominator, a2: 0)
        }
        let pairIndex = stage - (hasFirstOrder ? 1 : 0)
        let q = 1 / (2 * sin(Double(2 * pairIndex + 1) * Double.pi / Double(2 * order)))
        return edgeCoefficients(frequency: frequency, q: q, sampleRate: sampleRate, isHighPass: isHighPass)
    }

    private static func clampedFrequency(_ frequency: Double, sampleRate: Double) -> Double {
        min(max(frequency.isFinite ? frequency : 1_000, 1), sampleRate * 0.45)
    }

    private static func normalizedPeak(_ amplitude: Float) -> Float {
        guard amplitude > 1e-6 else { return 0 }
        let decibels = 20 * log10f(amplitude)
        return min(max((decibels + 60) / 60, 0), 1)
    }

    private static func gainReductionDB(_ gain: Float) -> Float {
        max(0, -20 * log10f(max(gain, 1e-6)))
    }

    private static func responseDB(using coefficients: BiquadCoefficients, at frequency: Double, sampleRate: Double) -> Double {
        let omega = 2 * Double.pi * min(max(frequency, 1), sampleRate * 0.499) / sampleRate
        let cosine = cos(omega)
        let sine = sin(omega)
        let cosine2 = cos(2 * omega)
        let sine2 = sin(2 * omega)
        let numeratorReal = Double(coefficients.b0) + Double(coefficients.b1) * cosine + Double(coefficients.b2) * cosine2
        let numeratorImaginary = -Double(coefficients.b1) * sine - Double(coefficients.b2) * sine2
        let denominatorReal = 1 + Double(coefficients.a1) * cosine + Double(coefficients.a2) * cosine2
        let denominatorImaginary = -Double(coefficients.a1) * sine - Double(coefficients.a2) * sine2
        let numerator = hypot(numeratorReal, numeratorImaginary)
        let denominator = hypot(denominatorReal, denominatorImaginary)
        return 20 * log10(max(numerator / max(denominator, 1e-12), 1e-12))
    }

    private func buildHannWindow() {
        let divisor = Float(Self.fftSize - 1)
        for index in 0..<Self.fftSize {
            fftWindow[index] = 0.5 - 0.5 * cosf(2 * .pi * Float(index) / divisor)
        }
    }

    // The render callback publishes its bounded queue once per audio block.
    /// Stop periodic analyzer wakeups once the audio route has stopped.
    func pauseAnalyzer() {
        analyzerTimer?.schedule(deadline: .distantFuture)
    }

    private func startAnalyzer() {
        let timer = DispatchSource.makeTimerSource(queue: analyzerQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.consumeAnalyzerSamples() }
        analyzerTimer = timer
        timer.resume()
    }

    private func consumeAnalyzerSamples() {
        var readIndex = analyzerReadIndex.load(ordering: .relaxed)
        let writeIndex = analyzerWriteIndex.load(ordering: .acquiring)
        let period = spectrumPeriod.load(ordering: .relaxed)
        while readIndex < writeIndex {
            let slot = Int(readIndex & UInt64(Self.analyzerQueueCapacity - 1)) * 2
            pushSpectrumSample(analyzerSamples[slot], right: analyzerSamples[slot + 1], period: period)
            readIndex += 1
        }
        analyzerReadIndex.store(readIndex, ordering: .releasing)
    }

    private func pushSpectrumSample(_ sample: Float, right: Float, period: Int) {
        spectrumRing[spectrumWriteIndex] = sample
        spectrumRightRing[spectrumWriteIndex] = right
        spectrumWriteIndex += 1
        if spectrumWriteIndex == Self.fftSize { spectrumWriteIndex = 0 }
        if spectrumFramesFilled < Self.fftSize { spectrumFramesFilled += 1 }
        frameCounter += 1
        if spectrumFramesFilled == Self.fftSize, frameCounter >= period {
            frameCounter = 0
            calculateSpectrum()
        }
    }

    private func calculateSpectrum() {
        guard let fftSetup else { return }
        transformSpectrum(right: false, setup: fftSetup)
        transformSpectrum(right: true, setup: fftSetup)
    }

    private func transformSpectrum(right: Bool, setup: FFTSetup) {
        for index in 0..<Self.fftSize {
            let source = (spectrumWriteIndex + index) & (Self.fftSize - 1)
            fftInput[index] = (right ? spectrumRightRing[source] : spectrumRing[source]) * fftWindow[index]
        }

        fftInput.withUnsafeMutableBufferPointer { input in
            fftReal.withUnsafeMutableBufferPointer { real in
                fftImaginary.withUnsafeMutableBufferPointer { imaginary in
                    guard let inputBase = input.baseAddress,
                          let realBase = real.baseAddress,
                          let imaginaryBase = imaginary.baseAddress else { return }
                    var split = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)
                    inputBase.withMemoryRebound(to: DSPComplex.self, capacity: Self.fftSize / 2) { complexInput in
                    vDSP_ctoz(complexInput, 2, &split, 1, vDSP_Length(Self.fftSize / 2))
                    }
                    vDSP_fft_zrip(setup, &split, 1, Self.fftLog2Size, FFTDirection(FFT_FORWARD))
                    if right {
                        publishSpectrum(from: realBase, imaginary: imaginaryBase)
                    } else {
                        for bin in 1..<(Self.fftSize / 2) {
                            leftFFTPower[bin] = realBase[bin] * realBase[bin] + imaginaryBase[bin] * imaginaryBase[bin]
                        }
                    }
                }
            }
        }
    }

    private func publishSpectrum(from real: UnsafeMutablePointer<Float>, imaginary: UnsafeMutablePointer<Float>) {
        let rate = sampleRate.load(ordering: .relaxed)
        if spectrumPlan?.sampleRate != rate {
            spectrumPlan = SpectrumAnalysisPlan(sampleRate: rate, binCount: Self.rtaBinCount,
                                               fftSize: Self.fftSize,
                                               period: spectrumPeriod.load(ordering: .relaxed))
        }
        guard let plan = spectrumPlan else { return }
        // vDSP's real forward FFT doubles the result. The Hann window has
        // a coherent gain of 0.5, so a full-scale bin-centered sine reads 0 dBFS.
        let amplitudeScale = Float(2.0 / Double(Self.fftSize))
        let beginning = spectrumSequence.load(ordering: .relaxed)
        spectrumSequence.store(beginning | 1, ordering: .releasing)
        let elapsedFrames = plan.period
        let attack = plan.attack
        let release = plan.release
        let peakRelease = plan.peakRelease
        let holdFrames = plan.holdFrames

        for bucket in 0..<Self.rtaBinCount {
            let firstBin = plan.firstBins[bucket]
            let lastBin = plan.lastBins[bucket]
            var power: Float = 0
            var count = 0
            if firstBin <= lastBin {
                for bin in firstBin...lastBin {
                    let rightPower = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
                    power += max(leftFFTPower[bin], rightPower) * amplitudeScale * amplitudeScale
                    count += 1
                }
            }
            let rms = sqrtf(power / Float(max(count, 1)))
            let decibels = 20 * log10f(max(rms, 1e-9))
            let normalized = min(max((decibels + 70) / 70, 0), 1)
            let previous = smoothedSpectrum[bucket]
            smoothedSpectrum[bucket] = normalized >= previous
                ? previous + (normalized - previous) * attack
                : normalized + (previous - normalized) * release

            if normalized >= heldSpectrumPeaks[bucket] {
                heldSpectrumPeaks[bucket] = normalized
                peakHoldFrames[bucket] = holdFrames
            } else if peakHoldFrames[bucket] > 0 {
                peakHoldFrames[bucket] = max(0, peakHoldFrames[bucket] - elapsedFrames)
            } else {
                heldSpectrumPeaks[bucket] *= peakRelease
            }
            spectrumValues[bucket].value.store(smoothedSpectrum[bucket], ordering: .relaxed)
            spectrumPeakValues[bucket].value.store(heldSpectrumPeaks[bucket], ordering: .relaxed)
        }
        spectrumSequence.store((beginning | 1) + 1, ordering: .releasing)
    }
}

/// Fixed frequency mapping and smoothing constants for one sample rate.
struct SpectrumAnalysisPlan {
    let sampleRate: Double
    let period: Int
    let firstBins: [Int]
    let lastBins: [Int]
    let attack: Float
    let release: Float
    let peakRelease: Float
    let holdFrames: Int

    init?(sampleRate: Double, binCount: Int, fftSize: Int, period: Int) {
        let maximumFrequency = min(20_000.0, sampleRate * 0.5)
        guard maximumFrequency > 20, binCount > 0, fftSize > 2 else { return nil }
        self.sampleRate = sampleRate
        self.period = max(1, period)
        let binFrequency = sampleRate / Double(fftSize)
        let range = maximumFrequency / 20
        var first = [Int]()
        var last = [Int]()
        first.reserveCapacity(binCount)
        last.reserveCapacity(binCount)
        for bucket in 0..<binCount {
            let lower = 20 * pow(range, Double(bucket) / Double(binCount))
            let upper = 20 * pow(range, Double(bucket + 1) / Double(binCount))
            let start = max(1, Int(floor(lower / binFrequency)))
            first.append(start)
            last.append(min(fftSize / 2 - 1, max(start, Int(ceil(upper / binFrequency)))))
        }
        firstBins = first
        lastBins = last
        let interval = Double(self.period) / max(sampleRate, 8_000)
        attack = Float(1 - exp(-interval / 0.025))
        release = Float(exp(-interval / 0.12))
        peakRelease = Float(exp(-interval / 0.20))
        holdFrames = Int(sampleRate * 0.5)
    }
}

private struct BiquadCoefficients: Sendable {
    var b0: Float
    var b1: Float
    var b2: Float
    var a1: Float
    var a2: Float
    let isIdentity: Bool

    static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    init(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        let safeA0 = abs(a0) < 1e-12 ? 1 : a0
        self.b0 = Float(b0 / safeA0)
        self.b1 = Float(b1 / safeA0)
        self.b2 = Float(b2 / safeA0)
        self.a1 = Float(a1 / safeA0)
        self.a2 = Float(a2 / safeA0)
        self.isIdentity = self.b0 == 1 && self.b1 == 0 && self.b2 == 0 && self.a1 == 0 && self.a2 == 0
    }

    fileprivate init(b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
        self.isIdentity = b0 == 1 && b1 == 0 && b2 == 0 && a1 == 0 && a2 == 0
    }
}

private struct DynamicsParameters: Sendable {
    var gateEnabled: Bool
    var gateThresholdLinear: Float
    var gateRangeLinear: Float
    var compressorEnabled: Bool
    var compressorThresholdLinear: Float
    var compressorExponent: Float
    var gateAttackCoefficient: Float
    var gateReleaseCoefficient: Float
    var compressorAttackCoefficient: Float
    var compressorReleaseCoefficient: Float
    var makeupGainLinear: Float

    static let `default` = DynamicsParameters(settings: .default, sampleRate: 44_100)

    init(settings: DM7DynamicsSettings, sampleRate: Double) {
        let rate = Float(min(max(sampleRate, 8_000), 192_000))
        let gateThreshold = Float(min(max(settings.gateThresholdDB, -90), 0))
        let gateRange = Float(min(max(settings.gateRangeDB, 0), 80))
        let compressorThreshold = Float(min(max(settings.limiterMode ? settings.limiterThresholdDB : settings.compressorThresholdDB, -90), 0))
        let ratio = Float(min(max(settings.compressorRatio, 1), 20))
        let makeup = Float(min(max(settings.limiterMode ? settings.limiterMakeupDB : settings.compressorMakeupDB, -20), 20))

        gateEnabled = settings.gateEnabled
        gateThresholdLinear = powf(10, gateThreshold / 20)
        gateRangeLinear = powf(10, -gateRange / 20)
        compressorEnabled = settings.compressorEnabled
        compressorThresholdLinear = powf(10, compressorThreshold / 20)
        compressorExponent = settings.limiterMode ? 1 : 1 - 1 / ratio
        gateAttackCoefficient = Self.timeCoefficient(milliseconds: settings.gateAttackMilliseconds, minimum: 0.1, maximum: 500, rate: rate)
        gateReleaseCoefficient = Self.timeCoefficient(milliseconds: settings.gateReleaseMilliseconds, minimum: 5, maximum: 2_000, rate: rate)
        compressorAttackCoefficient = settings.limiterMode ? 0 : Self.timeCoefficient(milliseconds: settings.compressorAttackMilliseconds, minimum: 0.1, maximum: 500, rate: rate)
        compressorReleaseCoefficient = Self.timeCoefficient(milliseconds: settings.limiterMode ? settings.limiterReleaseMilliseconds : settings.compressorReleaseMilliseconds, minimum: 5, maximum: 2_000, rate: rate)
        makeupGainLinear = powf(10, makeup / 20)
    }

    private static func timeCoefficient(milliseconds: Double, minimum: Double, maximum: Double, rate: Float) -> Float {
        let seconds = Float(min(max(milliseconds, minimum), maximum) / 1_000)
        return expf(-1 / (seconds * rate))
    }
}

@available(macOS 15.0, *)
private final class AtomicDynamicsConfiguration {
    private let sequence = Atomic<UInt64>(0)
    private let gateEnabled = Atomic<Bool>(false)
    private let gateThresholdLinear = Atomic<Float>(0.0017782794)
    private let gateRangeLinear = Atomic<Float>(0.03162278)
    private let compressorEnabled = Atomic<Bool>(false)
    private let compressorThresholdLinear = Atomic<Float>(0.12589254)
    private let compressorExponent = Atomic<Float>(0.75)
    private let gateAttackCoefficient = Atomic<Float>(0.997735)
    private let gateReleaseCoefficient = Atomic<Float>(0.9997735)
    private let compressorAttackCoefficient = Atomic<Float>(0.997735)
    private let compressorReleaseCoefficient = Atomic<Float>(0.9997735)
    private let makeupGainLinear = Atomic<Float>(1)

    func publish(_ value: DynamicsParameters) {
        let version = sequence.load(ordering: .relaxed) & ~UInt64(1)
        sequence.store(version + 1, ordering: .releasing)
        gateEnabled.store(value.gateEnabled, ordering: .relaxed)
        gateThresholdLinear.store(value.gateThresholdLinear, ordering: .relaxed)
        gateRangeLinear.store(value.gateRangeLinear, ordering: .relaxed)
        compressorEnabled.store(value.compressorEnabled, ordering: .relaxed)
        compressorThresholdLinear.store(value.compressorThresholdLinear, ordering: .relaxed)
        compressorExponent.store(value.compressorExponent, ordering: .relaxed)
        gateAttackCoefficient.store(value.gateAttackCoefficient, ordering: .relaxed)
        gateReleaseCoefficient.store(value.gateReleaseCoefficient, ordering: .relaxed)
        compressorAttackCoefficient.store(value.compressorAttackCoefficient, ordering: .relaxed)
        compressorReleaseCoefficient.store(value.compressorReleaseCoefficient, ordering: .relaxed)
        makeupGainLinear.store(value.makeupGainLinear, ordering: .relaxed)
        sequence.store(version + 2, ordering: .releasing)
    }

    func read(fallback: DynamicsParameters) -> DynamicsParameters {
        for _ in 0..<2 {
            let firstVersion = sequence.load(ordering: .acquiring)
            if firstVersion & 1 == 1 { continue }
            let value = DynamicsParameters(
                gateEnabled: gateEnabled.load(ordering: .relaxed),
                gateThresholdLinear: gateThresholdLinear.load(ordering: .relaxed),
                gateRangeLinear: gateRangeLinear.load(ordering: .relaxed),
                compressorEnabled: compressorEnabled.load(ordering: .relaxed),
                compressorThresholdLinear: compressorThresholdLinear.load(ordering: .relaxed),
                compressorExponent: compressorExponent.load(ordering: .relaxed),
                gateAttackCoefficient: gateAttackCoefficient.load(ordering: .relaxed),
                gateReleaseCoefficient: gateReleaseCoefficient.load(ordering: .relaxed),
                compressorAttackCoefficient: compressorAttackCoefficient.load(ordering: .relaxed),
                compressorReleaseCoefficient: compressorReleaseCoefficient.load(ordering: .relaxed),
                makeupGainLinear: makeupGainLinear.load(ordering: .relaxed)
            )
            if firstVersion == sequence.load(ordering: .acquiring) { return value }
        }
        return fallback
    }
}

private extension DynamicsParameters {
    init(
        gateEnabled: Bool,
        gateThresholdLinear: Float,
        gateRangeLinear: Float,
        compressorEnabled: Bool,
        compressorThresholdLinear: Float,
        compressorExponent: Float,
        gateAttackCoefficient: Float,
        gateReleaseCoefficient: Float,
        compressorAttackCoefficient: Float,
        compressorReleaseCoefficient: Float,
        makeupGainLinear: Float
    ) {
        self.gateEnabled = gateEnabled
        self.gateThresholdLinear = gateThresholdLinear
        self.gateRangeLinear = gateRangeLinear
        self.compressorEnabled = compressorEnabled
        self.compressorThresholdLinear = compressorThresholdLinear
        self.compressorExponent = compressorExponent
        self.gateAttackCoefficient = gateAttackCoefficient
        self.gateReleaseCoefficient = gateReleaseCoefficient
        self.compressorAttackCoefficient = compressorAttackCoefficient
        self.compressorReleaseCoefficient = compressorReleaseCoefficient
        self.makeupGainLinear = makeupGainLinear
    }
}

private extension BiquadCoefficients {
    init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
        self.init(b0, b1, b2, a0, a1, a2)
    }
}

@available(macOS 15.0, *)
private final class AtomicBiquadCoefficients {
    private let sequence = Atomic<UInt64>(0)
    private let b0 = Atomic<Float>(1)
    private let b1 = Atomic<Float>(0)
    private let b2 = Atomic<Float>(0)
    private let a1 = Atomic<Float>(0)
    private let a2 = Atomic<Float>(0)

    func publish(_ value: BiquadCoefficients) {
        let version = sequence.load(ordering: .relaxed) & ~UInt64(1)
        sequence.store(version + 1, ordering: .releasing)
        b0.store(value.b0, ordering: .relaxed)
        b1.store(value.b1, ordering: .relaxed)
        b2.store(value.b2, ordering: .relaxed)
        a1.store(value.a1, ordering: .relaxed)
        a2.store(value.a2, ordering: .relaxed)
        sequence.store(version + 2, ordering: .releasing)
    }

    func read(fallback: BiquadCoefficients) -> BiquadCoefficients {
        for _ in 0..<2 {
            let firstVersion = sequence.load(ordering: .acquiring)
            if firstVersion & 1 == 1 { continue }
            let value = BiquadCoefficients(
                b0: b0.load(ordering: .relaxed),
                b1: b1.load(ordering: .relaxed),
                b2: b2.load(ordering: .relaxed),
                a1: a1.load(ordering: .relaxed),
                a2: a2.load(ordering: .relaxed)
            )
            let lastVersion = sequence.load(ordering: .acquiring)
            if firstVersion == lastVersion { return value }
        }
        return fallback
    }
}

@available(macOS 15.0, *)
private final class AtomicFloatCell {
    let value: Atomic<Float>
    init(_ initialValue: Float) { value = Atomic(initialValue) }
}

private struct BiquadState {
    var coefficients = BiquadCoefficients.identity
    private var x1: Float = 0
    private var x2: Float = 0
    private var y1: Float = 0
    private var y2: Float = 0

    mutating func process(_ input: Float) -> Float {
        let output: Float
        if coefficients.isIdentity {
            output = input
        } else {
            output = coefficients.b0 * input
                + coefficients.b1 * x1
                + coefficients.b2 * x2
                - coefficients.a1 * y1
                - coefficients.a2 * y2
        }
        // Keep history current even for bypassed stages so re-enabling is smooth.
        x2 = x1
        x1 = input
        y2 = y1
        y1 = output
        return output.isFinite ? output : 0
    }
}
