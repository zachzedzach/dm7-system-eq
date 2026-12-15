import Metal
import XCTest
@testable import DM7SystemEQ

@available(macOS 15.0, *)
final class DM7EQProcessorTests: XCTestCase {
    func testOutputPickerExcludesOnlyInternalTapDevices() {
        XCTAssertTrue(OutputDevicePolicy.isInternalTapDevice(uid: "com.coreaudiotapkit.CATap.1234"))
        XCTAssertFalse(OutputDevicePolicy.isInternalTapDevice(uid: "AirPods-Pro-2"))
        XCTAssertFalse(OutputDevicePolicy.isInternalTapDevice(uid: "BuiltInSpeakerDevice"))
        XCTAssertFalse(OutputDevicePolicy.isInternalTapDevice(uid: "MyAggregateDevice"))
        XCTAssertFalse(OutputDevicePolicy.isInternalTapDevice(uid: "com.coreaudiotapkit.CATapOther"))
    }

    func testInputTrimCreatesHeadroomBeforeBassBoost() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.bands[0].frequency = 122
        settings.bands[0].gain = 16.6
        settings.bands[0].q = 0.6
        let original = tone(frequency: 35, sampleRate: 48_000, frames: 4_800, amplitude: 0.5)
        func render(trim: Double) -> [Float] {
            let processor = DM7EQProcessor()
            var next = settings
            next.inputTrimDB = trim
            processor.update(settings: next)
            processor.prepare(sampleRate: 48_000)
            var signal = original
            signal.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
            return signal
        }
        let boosted = render(trim: 0)
        let trimmed = render(trim: -20)
        XCTAssertGreaterThan(boosted.map { abs($0) }.max() ?? 0, 1)
        XCTAssertLessThan(trimmed.map { abs($0) }.max() ?? 1, 1)
        XCTAssertEqual(rms(trimmed, startingAt: 2_000) / rms(boosted, startingAt: 2_000), 0.1, accuracy: 0.001)
    }

    func testInputTrimPersistsAndSmoothsWhileEQIsBypassed() throws {
        let legacy = try JSONDecoder().decode(DM7EQSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(legacy.inputTrimDB, 0)
        var settings = legacy
        settings.isEnabled = false
        settings.highPass.isEnabled = false
        let processor = DM7EQProcessor()
        processor.update(settings: settings)
        processor.prepare(sampleRate: 48_000)
        settings.inputTrimDB = -20
        let restored = try JSONDecoder().decode(DM7EQSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored.inputTrimDB, -20)
        processor.update(settings: restored)
        var signal = [Float](repeating: 0.5, count: 4_800)
        signal.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 1) }
        XCTAssertGreaterThan(signal[0], 0.49)
        XCTAssertEqual(signal[4_799], 0.05, accuracy: 0.0001)
    }

    func testFlatSettingsPassSamplesThrough() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        let processor = DM7EQProcessor()
        processor.update(settings: settings)
        processor.prepare(sampleRate: 48_000)

        var samples = tone(frequency: 733, sampleRate: 48_000, frames: 2_048, amplitude: 0.31)
        let original = samples
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 2_048, channelCount: 2)
        }

        for index in samples.indices {
            XCTAssertEqual(samples[index], original[index], accuracy: 1e-6)
        }
    }

    func testBellBandAddsConfiguredGainAtCenter() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.bands[1].frequency = 1_000
        settings.bands[1].gain = 6
        settings.bands[1].q = 1
        let processor = DM7EQProcessor()
        processor.update(settings: settings)
        processor.prepare(sampleRate: 48_000)

        XCTAssertEqual(processor.responseDB(at: 1_000, sampleRate: 48_000), 6, accuracy: 0.05)
        XCTAssertEqual(processor.responseDB(at: 100, sampleRate: 48_000), 0, accuracy: 0.1)
    }

    func testOuterBandsSwitchBetweenShelfAndPeaking() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.bands[0].gain = 6
        let lowShelf = DM7EQProcessor.responseDB(at: 20, settings: settings, sampleRate: 48_000)
        settings.bands[0].shape = .bell
        let lowBell = DM7EQProcessor.responseDB(at: 20, settings: settings, sampleRate: 48_000)
        XCTAssertGreaterThan(lowShelf, 5)
        XCTAssertLessThan(abs(lowBell), 0.5)

        settings.bands[3].gain = -6
        let highShelf = DM7EQProcessor.responseDB(at: 23_900, settings: settings, sampleRate: 48_000)
        settings.bands[3].shape = .bell
        let highBell = DM7EQProcessor.responseDB(at: 23_900, settings: settings, sampleRate: 48_000)
        XCTAssertLessThan(highShelf, -5)
        XCTAssertLessThan(abs(highBell), 0.2)
    }

    func testShelfQChangesTransitionResponse() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.bands[0].frequency = 100
        settings.bands[0].gain = 12
        settings.bands[0].q = 0.5
        let broadLow = DM7EQProcessor.responseDB(at: 200, settings: settings, sampleRate: 48_000)
        settings.bands[0].q = 2
        let resonantLow = DM7EQProcessor.responseDB(at: 200, settings: settings, sampleRate: 48_000)
        XCTAssertGreaterThan(abs(broadLow - resonantLow), 0.5)

        settings.bands[0].gain = 0
        settings.bands[3].frequency = 6_400
        settings.bands[3].gain = 12
        settings.bands[3].q = 0.5
        let broadHigh = DM7EQProcessor.responseDB(at: 3_200, settings: settings, sampleRate: 48_000)
        settings.bands[3].q = 2
        let resonantHigh = DM7EQProcessor.responseDB(at: 3_200, settings: settings, sampleRate: 48_000)
        XCTAssertGreaterThan(abs(broadHigh - resonantHigh), 0.5)
    }

    func testEdgeFilterSlopesFollowButterworthResponse() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = true
        settings.highPass.frequency = 1_000
        settings.lowPass.isEnabled = false
        settings.bands = settings.bands.map { band in
            var flat = band
            flat.gain = 0
            return flat
        }
        let slopes: [(DM7Slope, Double)] = [(.six, -7), (.twelve, -12.3), (.eighteen, -18.1), (.twentyFour, -24.1)]
        for (slope, octaveDB) in slopes {
            settings.highPass.slope = slope
            XCTAssertEqual(DM7EQProcessor.responseDB(at: 1_000, settings: settings, sampleRate: 48_000), -3, accuracy: 0.15)
            XCTAssertEqual(DM7EQProcessor.responseDB(at: 500, settings: settings, sampleRate: 48_000), octaveDB, accuracy: 0.3)
        }

        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = true
        settings.lowPass.frequency = 1_000
        for (slope, octaveDB) in slopes.prefix(2) {
            settings.lowPass.slope = slope
            XCTAssertEqual(DM7EQProcessor.responseDB(at: 1_000, settings: settings, sampleRate: 48_000), -3, accuracy: 0.15)
            XCTAssertEqual(DM7EQProcessor.responseDB(at: 2_000, settings: settings, sampleRate: 48_000), octaveDB, accuracy: 0.3)
        }
    }

    func testSpectrumFollowsOutputMute() {
        let processor = DM7EQProcessor()
        var dynamics = DM7DynamicsSettings.default
        dynamics.gateEnabled = true
        dynamics.gateThresholdDB = 0
        dynamics.gateRangeDB = 80
        dynamics.gateAttackMilliseconds = 0.1
        var output = DM7OutputSettings.default
        output.isEnabled = false
        processor.update(dynamicsSettings: dynamics)
        processor.update(outputSettings: output)
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 7_000, amplitude: 0.03)
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 7_000, channelCount: 2)
        }
        XCTAssertEqual(processor.peakSnapshot().0, 0)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(processor.spectrumSnapshot().max() ?? 0, 0, accuracy: 0.001)
    }

    func testSpectrumKeepsOppositePhaseStereoAndFollowsOutputGain() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.autoGainEnabled = false
        processor.update(settings: settings)
        var output = DM7OutputSettings.default
        output.gainDB = -12
        processor.update(outputSettings: output)
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 12_000, amplitude: 0.5)
        for index in stride(from: 1, to: samples.count, by: 2) { samples[index] *= -1 }
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 12_000, channelCount: 2)
        }
        XCTAssertTrue(waitUntil(timeout: 1.5) { (processor.spectrumSnapshot().max() ?? 0) > 0.5 })
        XCTAssertLessThan(processor.spectrumSnapshot().max() ?? 1, 0.85)
    }

    func testOutputClipIndicatorHoldsForTwoSeconds() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.autoGainEnabled = false
        processor.update(settings: settings)
        processor.prepare(sampleRate: 48_000)
        var peak: [Float] = [1.1, 0]
        peak.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 1, channelCount: 2) }
        XCTAssertTrue(processor.outputIsClipping)
        var silence = [Float](repeating: 0, count: 48_000 * 2)
        silence.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 48_000, channelCount: 2) }
        XCTAssertTrue(processor.outputIsClipping)
        silence.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 48_000, channelCount: 2) }
        XCTAssertFalse(processor.outputIsClipping)
    }

    func testCueCrossfadesDrySignalAndKeepsOutputControlsActive() {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        eq.lowPass.isEnabled = false
        eq.bands[1].frequency = 1_000
        eq.bands[1].gain = 12
        eq.bands[1].q = 1
        let processor = DM7EQProcessor()
        processor.update(settings: eq)
        processor.prepare(sampleRate: 48_000)

        processor.update(cueEnabled: true)
        var signal = tone(frequency: 1_000, sampleRate: 48_000, frames: 4_800, amplitude: 0.05)
        let original = signal
        signal.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
        XCTAssertGreaterThan(rms(signal, startingAt: 0), rms(original, startingAt: 0))
        for index in 2_000..<signal.count {
            XCTAssertEqual(signal[index], original[index], accuracy: 0.000_001)
        }

        processor.update(cueEnabled: false)
        var processed = original
        processed.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
        XCTAssertGreaterThan(rms(processed, startingAt: 2_000), rms(original, startingAt: 2_000) * 2)

        var output = DM7OutputSettings.default
        output.isEnabled = false
        processor.update(outputSettings: output)
        processor.update(cueEnabled: true)
        var muted = original
        muted.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
        XCTAssertEqual(rms(muted, startingAt: 6_000), 0, accuracy: 0.000_01)
    }

    func testSpectrumSnapshotHas128NormalizedBins() {
        let processor = DM7EQProcessor()
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 7_000, amplitude: 0.03)
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 7_000, channelCount: 2)
        }
        XCTAssertTrue(waitUntil(timeout: 1.5) { (processor.spectrumSnapshot().max() ?? 0) > 0 })
        let snapshot = processor.spectrumSnapshot()
        XCTAssertEqual(snapshot.count, 128)
        XCTAssertTrue(snapshot.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertGreaterThan(snapshot.max() ?? 0, 0)
        let strongestBin = snapshot.enumerated().max(by: { $0.element < $1.element })?.offset
        XCTAssertNotNil(strongestBin)
        XCTAssertTrue((69...77).contains(strongestBin ?? -1), "1 kHz energy should land in its logarithmic RTA bins; peak bin was \(String(describing: strongestBin)) with level \(snapshot.max() ?? 0)")
        XCTAssertGreaterThan(processor.inputPeakSnapshot().0, 0)
        XCTAssertGreaterThan(processor.peakSnapshot().0, 0)
    }

    func testSpectrumBinsHoldPeaksThenRelease() {
        let processor = DM7EQProcessor()
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 7_000, amplitude: 0.2)
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 7_000, channelCount: 2)
        }
        XCTAssertTrue(waitUntil(timeout: 1.5) { (processor.spectrumSnapshot().max() ?? 0) > 0.25 })
        XCTAssertTrue(waitUntil(timeout: 1.5) { (processor.spectrumPeakSnapshot().max() ?? 0) > 0.25 })
        let initialPeak = processor.spectrumPeakSnapshot().max() ?? 0

        feedSilence(to: processor, chunks: 2)
        let heldPeak = processor.spectrumPeakSnapshot().max() ?? 0
        XCTAssertGreaterThan(heldPeak, initialPeak * 0.65, "RTA bins should hold recent peaks for about half a second")
        XCTAssertLessThan(processor.spectrumSnapshot().max() ?? 0, initialPeak * 0.85, "The bars should fall independently of their peak caps")

        feedSilence(to: processor, chunks: 10)
        XCTAssertTrue(waitUntil(timeout: 1.5) {
            (processor.spectrumPeakSnapshot().max() ?? 0) < initialPeak * 0.35
        }, "Held RTA peaks should decay after the hold interval")
    }

    func testCompressorReducesLinkedStereoSignal() {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        eq.lowPass.isEnabled = false
        eq.bands = eq.bands.map { band in
            var flat = band
            flat.gain = 0
            return flat
        }
        var dynamics = DM7DynamicsSettings.default
        dynamics.compressorEnabled = true
        dynamics.compressorThresholdDB = -24
        dynamics.compressorRatio = 4
        dynamics.compressorAttackMilliseconds = 0.1
        dynamics.compressorReleaseMilliseconds = 80
        dynamics.compressorMakeupDB = 0

        let processor = DM7EQProcessor()
        processor.update(settings: eq)
        processor.update(dynamicsSettings: dynamics)
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 12_000, amplitude: 0.5)
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 12_000, channelCount: 2)
        }

        let outputRMS = rms(samples, startingAt: 2_000 * 2)
        XCTAssertLessThan(outputRMS, 0.2, "Compressor should reduce a signal above threshold")
        XCTAssertGreaterThan(processor.dynamicsGainReductionSnapshot().compressor, 8)
    }

    func testGateRangeAndCompressorMakeupAreApplied() {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        eq.lowPass.isEnabled = false
        eq.bands = eq.bands.map { band in
            var flat = band
            flat.gain = 0
            return flat
        }
        var gate = DM7DynamicsSettings.default
        gate.gateEnabled = true
        gate.gateThresholdDB = -30
        gate.gateRangeDB = 36
        gate.gateAttackMilliseconds = 0.1
        gate.gateReleaseMilliseconds = 5

        let processor = DM7EQProcessor()
        processor.update(settings: eq)
        processor.update(dynamicsSettings: gate)
        processor.prepare(sampleRate: 48_000)
        var quietSignal = tone(frequency: 500, sampleRate: 48_000, frames: 8_000, amplitude: 0.005)
        quietSignal.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 8_000, channelCount: 2)
        }
        XCTAssertLessThan(rms(quietSignal, startingAt: 1_000 * 2), 0.0001)
        XCTAssertGreaterThan(processor.dynamicsGainReductionSnapshot().gate, 18)

        var makeup = DM7DynamicsSettings.default
        makeup.compressorEnabled = true
        makeup.compressorThresholdDB = 0
        makeup.compressorRatio = 1
        makeup.compressorMakeupDB = 6
        makeup.compressorAttackMilliseconds = 0.1
        let makeupProcessor = DM7EQProcessor()
        makeupProcessor.update(settings: eq)
        makeupProcessor.update(dynamicsSettings: makeup)
        makeupProcessor.prepare(sampleRate: 48_000)
        var signal = tone(frequency: 500, sampleRate: 48_000, frames: 8_000, amplitude: 0.1)
        signal.withUnsafeMutableBufferPointer { buffer in
            makeupProcessor.process(buffer.baseAddress!, frameCount: 8_000, channelCount: 2)
        }
        XCTAssertEqual(rms(signal, startingAt: 1_000 * 2), 0.1 / sqrt(2) * 2, accuracy: 0.012)
    }

    func testGateOpensWithAttackAndClosesWithRelease() {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        eq.lowPass.isEnabled = false
        var gate = DM7DynamicsSettings.default
        gate.gateEnabled = true
        gate.gateThresholdDB = -30
        gate.gateRangeDB = 40
        gate.gateAttackMilliseconds = 1
        gate.gateReleaseMilliseconds = 100

        let processor = DM7EQProcessor()
        processor.update(settings: eq)
        processor.update(dynamicsSettings: gate)
        processor.prepare(sampleRate: 48_000)
        var quiet = [Float](repeating: 0.001, count: 48_000 * 2)
        quiet.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 48_000, channelCount: 2)
        }
        XCTAssertGreaterThan(processor.dynamicsGainReductionSnapshot().gate, 35)

        var loud = [Float](repeating: 0.1, count: 480 * 2)
        loud.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 480, channelCount: 2)
        }
        XCTAssertGreaterThan(loud.last ?? 0, 0.09, "The gate should open at the attack rate")
    }

    func testLimiterControlsAndPeakCeiling() throws {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        eq.lowPass.isEnabled = false
        var dynamics = DM7DynamicsSettings.default
        dynamics.compressorEnabled = true
        dynamics.limiterMode = true
        dynamics.limiterThresholdDB = -12
        dynamics.limiterReleaseMilliseconds = 75
        dynamics.limiterMakeupDB = 0
        let restored = try JSONDecoder().decode(DM7DynamicsSettings.self, from: JSONEncoder().encode(dynamics))
        XCTAssertEqual(restored, dynamics)

        let processor = DM7EQProcessor()
        processor.update(settings: eq)
        processor.update(dynamicsSettings: restored)
        processor.prepare(sampleRate: 48_000)
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: 12_000, amplitude: 0.5)
        samples.withUnsafeMutableBufferPointer { buffer in
            processor.process(buffer.baseAddress!, frameCount: 12_000, channelCount: 2)
        }
        let peak = samples.map { abs($0) }.max() ?? 0
        XCTAssertLessThanOrEqual(peak, pow(10, -12.0 / 20) + 0.001)
        XCTAssertGreaterThan(peak, 0.24)
        XCTAssertGreaterThan(processor.dynamicsGainReductionSnapshot().compressor, 3)
    }

    func testIndicatorMetalShaderCompiles() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal is unavailable") }
        XCTAssertNotNil(LightRenderer.shared)
    }

    func testStereoMeterP3ZonesAndInactiveSegments() throws {
        guard let renderer = LightRenderer.shared else { throw XCTSkip("Metal is unavailable") }
        func pixel(_ y: Int, level: Float = 1, brightness: Float = 1) throws -> SIMD4<Float> {
            try XCTUnwrap(renderer.sampleIndicator(band: 0, shape: 2, brightness: brightness,
                headroom: 3, x: 15, y: y, size: CGSize(width: 15, height: 300), level: level))
        }
        let green = try pixel(582)
        let yellow = try pixel(152)
        let red = try pixel(23)
        XCTAssertGreaterThan(green.y, green.x)
        XCTAssertGreaterThan(yellow.x, yellow.z)
        XCTAssertGreaterThan(red.x, red.y)
        XCTAssertEqual(green.y, 3, accuracy: 0.02)
        XCTAssertEqual(yellow.x, 3, accuracy: 0.02)
        XCTAssertEqual(red.x, 3, accuracy: 0.02)
        XCTAssertEqual(try pixel(152, level: 0.5).w, 0, accuracy: 0.001)
        XCTAssertEqual(try pixel(571).w, 0, accuracy: 0.001)
        XCTAssertEqual(try pixel(582, brightness: 0.5).y, 1.5, accuracy: 0.02)
    }

    func testIndicatorUsesSolidP3WithoutBloom() throws {
        guard let renderer = LightRenderer.shared else { throw XCTSkip("Metal is unavailable") }
        func pixel(_ brightness: Float, _ headroom: Float, _ x: Int, _ y: Int) throws -> SIMD4<Float> {
            try XCTUnwrap(renderer.sampleIndicator(band: 0, shape: 0, brightness: brightness,
                                                  headroom: headroom, x: x, y: y))
        }
        let center = try pixel(1, 3, 54, 15)
        let corner = try pixel(1, 3, 2, 2)
        let outside = try pixel(1, 3, 54, 6)
        let dim = try pixel(0.5, 3, 54, 15)
        let sdr = try pixel(1, 1, 54, 15)
        XCTAssertEqual(center.x, 3, accuracy: 0.02)
        XCTAssertEqual(center.w, 1, accuracy: 0.01)
        XCTAssertEqual(corner.w, 0, accuracy: 0.001)
        XCTAssertEqual(outside.w, 0, accuracy: 0.001)
        XCTAssertEqual(dim.x, 1.5, accuracy: 0.02)
        XCTAssertEqual(sdr.x, 1, accuracy: 0.02)
    }

    func testStandardDisplayIndicatorsUseBoundedEncodedP3() throws {
        guard let renderer = LightRenderer.shared else { throw XCTSkip("Metal is unavailable") }
        func pixel(_ brightness: Float, _ x: Int, _ y: Int) throws -> SIMD4<Float> {
            try XCTUnwrap(renderer.sampleStandardIndicator(band: 0, shape: 0,
                brightness: brightness, x: x, y: y))
        }
        let full = try pixel(1, 54, 15)
        let dim = try pixel(0.5, 54, 15)
        let over = try pixel(2, 54, 15)
        XCTAssertEqual(full.x, 1, accuracy: 0.005)
        XCTAssertEqual(dim.x, 0.735, accuracy: 0.01)
        XCTAssertEqual(over.x, full.x, accuracy: 0.005)
        XCTAssertEqual(try pixel(1, 2, 2).w, 0, accuracy: 0.005)
        let meter = try XCTUnwrap(renderer.sampleStandardIndicator(band: 0, shape: 2,
            brightness: 1, x: 15, y: 582, size: CGSize(width: 15, height: 300), level: 1))
        XCTAssertGreaterThan(meter.y, meter.x)
        XCTAssertLessThanOrEqual(meter.y, 1)
    }

    func testEncoderLEDIsCurved() throws {
        guard let renderer = LightRenderer.shared else { throw XCTSkip("Metal is unavailable") }
        func alpha(_ x: Int, _ y: Int) throws -> Float {
            try XCTUnwrap(renderer.sampleIndicator(band: 0, shape: 0, brightness: 1,
                headroom: 1, x: x, y: y)).w
        }
        XCTAssertGreaterThan(try alpha(54, 22), 0.9)
        XCTAssertLessThan(try alpha(82, 22), 0.1)
    }

    func testDynamicsTimingDecodesLegacyAndRoundTripsIndependently() throws {
        let legacy = Data(#"{"attackMilliseconds":3,"releaseMilliseconds":250}"#.utf8)
        var settings = try JSONDecoder().decode(DM7DynamicsSettings.self, from: legacy)
        XCTAssertEqual(settings.gateAttackMilliseconds, 3)
        XCTAssertEqual(settings.compressorAttackMilliseconds, 3)
        XCTAssertEqual(settings.gateReleaseMilliseconds, 250)
        XCTAssertEqual(settings.compressorReleaseMilliseconds, 250)
        settings.gateAttackMilliseconds = 2
        settings.compressorAttackMilliseconds = 30
        settings.gateReleaseMilliseconds = 80
        settings.compressorReleaseMilliseconds = 400
        let restored = try JSONDecoder().decode(DM7DynamicsSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored, settings)
    }

    func testGateTimingIsIndependentOfCompressorTiming() {
        var eq = DM7EQSettings.default
        eq.highPass.isEnabled = false
        var first = DM7DynamicsSettings.default
        first.gateEnabled = true
        first.gateThresholdDB = -30
        first.gateAttackMilliseconds = 1
        first.gateReleaseMilliseconds = 20
        var second = first
        second.compressorAttackMilliseconds = 400
        second.compressorReleaseMilliseconds = 1_500

        let a = DM7EQProcessor()
        let b = DM7EQProcessor()
        a.update(settings: eq)
        b.update(settings: eq)
        a.update(dynamicsSettings: first)
        b.update(dynamicsSettings: second)
        a.prepare(sampleRate: 48_000)
        b.prepare(sampleRate: 48_000)
        var left = tone(frequency: 500, sampleRate: 48_000, frames: 4_800, amplitude: 0.005)
        var right = left
        left.withUnsafeMutableBufferPointer { a.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
        right.withUnsafeMutableBufferPointer { b.process($0.baseAddress!, frameCount: 4_800, channelCount: 2) }
        XCTAssertEqual(left, right)
    }

    func testDSPBandGainSupportsPlusMinus20DB() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.bands[1].frequency = 1_000
        settings.bands[1].gain = 30
        settings.bands[1].q = 1
        XCTAssertEqual(DM7EQProcessor.responseDB(at: 1_000, settings: settings, sampleRate: 48_000), 20, accuracy: 0.05)

        settings.bands[1].gain = -30
        XCTAssertEqual(DM7EQProcessor.responseDB(at: 1_000, settings: settings, sampleRate: 48_000), -20, accuracy: 0.05)
    }

    func testStereoDynamicsThroughputReport() {
        let processor = DM7EQProcessor()
        var dynamics = DM7DynamicsSettings.default
        dynamics.gateEnabled = true
        dynamics.compressorEnabled = true
        processor.update(dynamicsSettings: dynamics)
        processor.prepare(sampleRate: 48_000)
        let frames = 48_000 * 3
        var samples = tone(frequency: 1_000, sampleRate: 48_000, frames: frames, amplitude: 0.4)
        let start = DispatchTime.now().uptimeNanoseconds
        samples.withUnsafeMutableBufferPointer { buffer in
            for offset in stride(from: 0, to: frames, by: 512) {
                processor.process(buffer.baseAddress! + offset * 2, frameCount: min(512, frames - offset), channelCount: 2)
            }
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
        print(String(format: "48 kHz stereo with gate and compressor: %.3f s for 3 s of audio (%.1fx realtime)", seconds, 3 / seconds))
        XCTAssertTrue(samples.allSatisfy(\.isFinite))
    }

    private func tone(frequency: Double, sampleRate: Double, frames: Int, amplitude: Double) -> [Float] {
        (0..<frames).flatMap { frame in
            let value = Float(amplitude * sin(2 * Double.pi * frequency * Double(frame) / sampleRate))
            return [value, value]
        }
    }

    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return condition()
    }

    private func feedSilence(to processor: DM7EQProcessor, chunks: Int) {
        for _ in 0..<chunks {
            var silence = [Float](repeating: 0, count: 4_800 * 2)
            silence.withUnsafeMutableBufferPointer { buffer in
                processor.process(buffer.baseAddress!, frameCount: 4_800, channelCount: 2)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private func rms(_ samples: [Float], startingAt index: Int) -> Double {
        let values = samples.dropFirst(index)
        return sqrt(values.reduce(0.0) { $0 + Double($1 * $1) } / Double(values.count))
    }
}
