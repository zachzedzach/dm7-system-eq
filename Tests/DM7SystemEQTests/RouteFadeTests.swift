import XCTest
@testable import DM7SystemEQ

final class RouteFadeTests: XCTestCase {
    func testDurationBoundsAndSmoothEndpoints() {
        XCTAssertEqual(RouteFade.duration(-1), 0.02)
        XCTAssertEqual(RouteFade.duration(12), 5)
        XCTAssertEqual(RouteFade.duration(.nan), 1)
        var fade = RouteFade()
        fade.reset(fadedIn: true, sampleRate: 48_000, seconds: 0.02)
        XCTAssertLessThan(fade.next(), 0.000_01)
        for _ in 0..<479 { _ = fade.next() }
        XCTAssertEqual(fade.next(), 0.5, accuracy: 0.002)
        for _ in 0..<500 { _ = fade.next() }
        XCTAssertEqual(fade.next(), 1)
        fade.setTarget(0, sampleRate: 48_000, seconds: 0.02)
        for _ in 0..<960 { _ = fade.next() }
        XCTAssertTrue(fade.isDry)
    }

    func testTrimCompensationAtDeepAttenuation() {
        let gain: Float = 0.001
        let correction = RouteFade.trimCompensation(wet: 0.5, trimGain: gain)
        XCTAssertEqual(((1 - 0.5) + gain * 0.5) * correction, 0.0316228, accuracy: 0.000_001)
        XCTAssertEqual(RouteFade.trimCompensation(wet: 0, trimGain: gain), 1)
        XCTAssertEqual(RouteFade.trimCompensation(wet: 1, trimGain: gain), 1)
        XCTAssertEqual(RouteFade.trimCompensation(wet: 0.5, trimGain: 1), 1)
    }

    func testTrimmedAudioReturnsGraduallyToUntrimmedDirectAudio() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        settings.inputTrimDB = -20
        processor.update(settings: settings)
        processor.armRouteStart(seconds: 0.02)
        processor.prepare(sampleRate: 48_000)
        var samples = [Float](repeating: 0.5, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        XCTAssertEqual(samples[0], 0.5, accuracy: 0.000_1)
        XCTAssertEqual(samples[958], 0.5 * pow(10.0, -10.0 / 20.0), accuracy: 0.002)
        XCTAssertEqual(samples[1918], 0.05, accuracy: 0.000_1)
        processor.fadeRouteToDry(seconds: 0.02)
        samples = [Float](repeating: 0.5, count: 960 * 2)
        samples.withUnsafeMutableBufferPointer {
            processor.process($0.baseAddress!, frameCount: 960, channelCount: 2)
        }
        XCTAssertEqual(samples[0], 0.05, accuracy: 0.000_1)
        XCTAssertEqual(samples[958], 0.5 * pow(10.0, -10.0 / 20.0), accuracy: 0.002)
        XCTAssertEqual(samples[1918], 0.5, accuracy: 0.000_1)
        XCTAssertTrue(processor.routeFadeFinished)
    }
}
