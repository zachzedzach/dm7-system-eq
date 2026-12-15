import XCTest
@testable import DM7SystemEQ

@available(macOS 15.0, *)
final class DM7OutputStageTests: XCTestCase {
    private func frame(_ stage: DM7OutputStage, _ left: Float, _ right: Float, channels: Int = 2) -> (Float, Float) {
        var left = left
        var right = right
        stage.processFrame(left: &left, right: &right, channelCount: channels)
        return (left, right)
    }

    func testDefaultAndMono() {
        let stage = DM7OutputStage()
        stage.prepare(sampleRate: 48_000)
        let stereo = frame(stage, 0.25, -0.5)
        XCTAssertEqual(stereo.0, 0.25, accuracy: 0.000_001)
        XCTAssertEqual(stereo.1, -0.5, accuracy: 0.000_001)

        stage.update(settings: DM7OutputSettings(gainDB: -6.0206, pan: 1))
        stage.prepare(sampleRate: 48_000)
        let mono = frame(stage, 1, 99, channels: 1)
        XCTAssertEqual(mono.0, 0.5, accuracy: 0.000_01)
        XCTAssertEqual(mono.1, 0)
    }

    func testStereoBalanceAndMute() {
        let stage = DM7OutputStage()
        stage.update(settings: DM7OutputSettings(gainDB: -6.0206, pan: 1))
        stage.prepare(sampleRate: 48_000)
        let right = frame(stage, 1, 1)
        XCTAssertEqual(right.0, 0, accuracy: 0.000_001)
        XCTAssertEqual(right.1, 0.5, accuracy: 0.000_01)

        stage.update(settings: DM7OutputSettings(pan: -1))
        stage.prepare(sampleRate: 48_000)
        let left = frame(stage, 1, 1)
        XCTAssertEqual(left.0, 1, accuracy: 0.000_001)
        XCTAssertEqual(left.1, 0, accuracy: 0.000_001)

        stage.update(settings: DM7OutputSettings(isEnabled: false))
        stage.prepare(sampleRate: 48_000)
        let muted = frame(stage, 1, -1)
        XCTAssertEqual(muted.0, 0)
        XCTAssertEqual(muted.1, 0)
    }

    func testDelayAndFractionalSamples() {
        let stage = DM7OutputStage()
        stage.update(settings: DM7OutputSettings(delayMS: 1))
        stage.prepare(sampleRate: 8_000)
        XCTAssertEqual(frame(stage, 1, -1).0, 0)
        for _ in 0..<7 { XCTAssertEqual(frame(stage, 0, 0).0, 0) }
        let delayed = frame(stage, 0, 0)
        XCTAssertEqual(delayed.0, 1, accuracy: 0.000_001)
        XCTAssertEqual(delayed.1, -1, accuracy: 0.000_001)

        stage.update(settings: DM7OutputSettings(delayMS: 0.0625))
        stage.prepare(sampleRate: 8_000)
        XCTAssertEqual(frame(stage, 1, 1).0, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(frame(stage, 0, 0).0, 0.5, accuracy: 0.000_001)
    }

    func testLiveChangesSmoothAndSettingsRoundTrip() throws {
        let stage = DM7OutputStage()
        stage.prepare(sampleRate: 8_000)
        let settings = DM7OutputSettings(gainDB: -20, pan: 0, delayMS: 0, isEnabled: true)
        let decoded = try JSONDecoder().decode(DM7OutputSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        stage.update(settings: decoded)
        let first = frame(stage, 1, 1).0
        XCTAssertGreaterThan(first, 0.9)
        for _ in 0..<800 { _ = frame(stage, 1, 1) }
        XCTAssertEqual(frame(stage, 1, 1).0, 0.1, accuracy: 0.000_1)

        stage.update(settings: DM7OutputSettings(isEnabled: false))
        for _ in 0..<4_000 { _ = frame(stage, 1, 1) }
        XCTAssertEqual(frame(stage, 1, 1).0, 0)
    }

    func testInvalidControlsAndEmptyFrame() {
        let stage = DM7OutputStage()
        stage.update(settings: DM7OutputSettings(gainDB: .nan, pan: .infinity, delayMS: -.infinity))
        stage.prepare(sampleRate: .nan)
        let valid = frame(stage, 0.25, 0.5)
        XCTAssertEqual(valid.0, 0.25, accuracy: 0.000_001)
        XCTAssertEqual(valid.1, 0.5, accuracy: 0.000_001)
        let empty = frame(stage, 1, 1, channels: 0)
        XCTAssertEqual(empty.0, 0)
        XCTAssertEqual(empty.1, 0)
    }
}
