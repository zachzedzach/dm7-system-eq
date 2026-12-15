import XCTest
@testable import DM7SystemEQ

final class AutoGainTests: XCTestCase {
    func testMakeupIsFixedFromEQResponse() {
        XCTAssertEqual(DM7AutoGain.makeupDB(response: [0, 0, 0]), 0, accuracy: 0.001)
        XCTAssertEqual(DM7AutoGain.makeupDB(response: [6, 6, 6]), -6, accuracy: 0.001)
        XCTAssertEqual(DM7AutoGain.makeupDB(response: [-6, -6, -6]), 6, accuracy: 0.001)
        XCTAssertEqual(DM7AutoGain.makeupDB(response: [30]), -12, accuracy: 0.001)
        XCTAssertEqual(DM7AutoGain.makeupDB(response: [-80]), 12, accuracy: 0.001)
    }

    func testAutoGainDoesNotRideProgramLevel() {
        var stage = DM7AutoGain()
        stage.prepare(sampleRate: 48_000, manualDB: 0, autoDB: -6)
        stage.beginBlock(manualDB: 0, autoDB: -6)
        var gain: Float = 0
        for _ in 0..<48_000 { gain = stage.frame() }
        XCTAssertEqual(gain, pow(10, -6.0 / 20), accuracy: 0.00001)
        XCTAssertEqual(stage.currentAutoDB, -6, accuracy: 0.001)
        stage.beginBlock(manualDB: 0, autoDB: 6)
        let first = stage.frame()
        XCTAssertLessThan(first, 0.51)
        for _ in 0..<96_000 { _ = stage.frame() }
        XCTAssertEqual(stage.currentAutoDB, 6, accuracy: 0.02)
    }

    func testEQMakeupPreservesTheDifferenceBetweenQuietAndLoudPassages() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.bands[1].frequency = 1_000
        settings.bands[1].gain = 6
        processor.update(settings: settings)
        processor.prepare(sampleRate: 48_000)
        func render(_ amplitude: Float) -> Float {
            var samples = (0..<9_600).map { index in
                amplitude * sinf(2 * .pi * 1_000 * Float(index / 2) / 48_000)
            }
            samples.withUnsafeMutableBufferPointer {
                processor.process($0.baseAddress!, frameCount: 4_800, channelCount: 2)
            }
            return sqrt(samples.suffix(2_000).reduce(Float(0)) { $0 + $1 * $1 } / 2_000)
        }
        let quiet = render(0.02)
        let correction = processor.currentAutoGainDB
        let loud = render(0.2)
        XCTAssertEqual(loud / quiet, 10, accuracy: 0.02)
        XCTAssertEqual(processor.currentAutoGainDB, correction, accuracy: 0.001)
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

    func testDisablingAutoReturnsSmoothlyToUnity() {
        var stage = DM7AutoGain()
        stage.prepare(sampleRate: 48_000, manualDB: -6, autoDB: -6)
        stage.beginBlock(manualDB: 0, autoDB: 0)
        let first = stage.frame()
        XCTAssertLessThan(first, 0.26)
        var gain: Float = 0
        for _ in 0..<96_000 { gain = stage.frame() }
        XCTAssertEqual(gain, 1, accuracy: 0.001)
    }
}
