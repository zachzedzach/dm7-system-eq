import XCTest
@testable import DM7SystemEQ

final class DM7ResponseCurveTests: XCTestCase {
    func testRepeatedDragPreviewProducesFiniteCurves() {
        let processor = DM7EQProcessor()
        var settings = DM7EQSettings.default
        let start = Date()
        for frame in 0..<240 {
            let position = Double(frame) / 239
            settings.bands[1].frequency = 100 * pow(20, position)
            settings.bands[1].gain = -12 + 24 * position
            processor.update(settings: settings)
            let curve = DM7EQProcessor.responseCurve(settings: settings, count: 360)
            XCTAssertTrue(curve.allSatisfy(\.isFinite))
        }
        print(String(format: "240 drag previews and curves: %.3f seconds", Date().timeIntervalSince(start)))
    }

    func testPreparedCurveMatchesIndividualResponses() {
        var settings = DM7EQSettings.default
        settings.bands[0].gain = 8
        settings.bands[1].gain = -12
        settings.bands[1].q = 3
        settings.bands[2].gain = 5
        settings.highPass.isEnabled = true
        settings.lowPass.isEnabled = true
        for enabled in [true, false] {
            settings.isEnabled = enabled
            let curve = DM7EQProcessor.responseCurve(settings: settings, count: 96)
            XCTAssertEqual(curve.count, 97)
            for index in curve.indices {
                let frequency = 20 * pow(1_000, Double(index) / 96)
                let expected = DM7EQProcessor.responseDB(at: frequency, settings: settings, sampleRate: 48_000)
                XCTAssertEqual(curve[index], expected, accuracy: 0.00001)
            }
        }
    }
}
