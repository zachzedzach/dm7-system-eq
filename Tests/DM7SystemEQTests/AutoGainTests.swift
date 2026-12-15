import XCTest
@testable import DM7SystemEQ

final class AutoGainTests: XCTestCase {
    func testMatchesProgramLevelAndLimitsBoostToPeakHeadroom() {
        var stage = DM7AutoGain()
        stage.prepare(sampleRate: 48_000, manualDB: 0)
        for _ in 0..<600 {
            stage.beginBlock(enabled: true, manualDB: 0, frameCount: 480)
            for _ in 0..<480 {
                _ = stage.frame(dryL: 0.2, dryR: 0.2, wetL: 0.1, wetR: 0.1, stereo: true)
            }
            stage.endBlock()
        }
        XCTAssertEqual(stage.currentAutoDB, 6.02, accuracy: 0.2)

        stage = DM7AutoGain()
        stage.prepare(sampleRate: 48_000, manualDB: 0)
        for _ in 0..<600 {
            stage.beginBlock(enabled: true, manualDB: 0, frameCount: 480)
            for _ in 0..<480 {
                _ = stage.frame(dryL: 1.6, dryR: 1.6, wetL: 0.8, wetR: 0.8, stereo: true)
            }
            stage.endBlock()
        }
        XCTAssertEqual(stage.currentAutoDB, -20 * log10(0.8), accuracy: 0.2)
    }

    func testManualPostGainAndQuitFade() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.autoGainEnabled = false
        settings.postGainDB = -20
        processor.update(settings: settings)
        processor.armRouteStart(seconds: 0.02)
        processor.prepare(sampleRate: 48_000)
        var samples = [Float](repeating: 0.5, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        XCTAssertEqual(samples[1918], 0.05, accuracy: 0.0001)
        processor.fadeRouteToDry(seconds: 0.02)
        samples = [Float](repeating: 0.5, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        XCTAssertEqual(samples[958], 0.5 * pow(10, -10.0 / 20), accuracy: 0.002)
        XCTAssertEqual(samples[1918], 0.5, accuracy: 0.0001)
        XCTAssertTrue(processor.routeFadeFinished)
    }

    func testPositivePostGainFadesWithoutAnOvershoot() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.autoGainEnabled = false
        settings.postGainDB = 12
        processor.update(settings: settings)
        processor.armRouteStart(seconds: 0.02)
        processor.prepare(sampleRate: 48_000)
        var samples = [Float](repeating: 0.1, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        processor.fadeRouteToDry(seconds: 0.02)
        samples = [Float](repeating: 0.1, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        XCTAssertEqual(samples[0], 0.1 * pow(10.0, 12.0 / 20.0), accuracy: 0.0001)
        XCTAssertEqual(samples[958], 0.1 * pow(10.0, 6.0 / 20.0), accuracy: 0.002)
        XCTAssertEqual(samples[1918], 0.1, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(samples.max() ?? 0, samples[0] + 0.0001)
    }

    func testLegacySettingsDecodeWithAutoAndUnityPostGain() throws {
        let data = Data(#"{"isEnabled":true,"inputTrimDB":-6}"#.utf8)
        let settings = try JSONDecoder().decode(DM7EQSettings.self, from: data)
        XCTAssertEqual(settings.postGainDB, 0)
        XCTAssertTrue(settings.autoGainEnabled)
        XCTAssertEqual(settings.inputTrimDB, -6)
    }

    func testSilenceDoesNotIncreaseGainAndDisableReturnsToUnity() {
        var stage = DM7AutoGain()
        stage.prepare(sampleRate: 48_000, manualDB: -6)
        stage.beginBlock(enabled: true, manualDB: -6, frameCount: 480)
        for _ in 0..<480 { _ = stage.frame(dryL: 0, dryR: 0, wetL: 0, wetR: 0, stereo: true) }
        stage.endBlock()
        XCTAssertEqual(stage.currentAutoDB, 0, accuracy: 0.001)
        stage.beginBlock(enabled: false, manualDB: 0, frameCount: 48_000)
        var gain: Float = 0
        for _ in 0..<48_000 { gain = stage.frame(dryL: 0, dryR: 0, wetL: 0, wetR: 0, stereo: true) }
        XCTAssertEqual(gain, 1, accuracy: 0.001)
    }
}
