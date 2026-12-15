import XCTest
@testable import DM7SystemEQ

final class EncoderScaleTests: XCTestCase {
    func testLinearGainAndThreshold() {
        let gain = EncoderScale(range: -20...20, logarithmic: false)
        XCTAssertEqual(gain.value(at: 0.5), 0, accuracy: 0.0001)
        XCTAssertEqual(gain.normalized(-10), 0.25, accuracy: 0.0001)
        let threshold = EncoderScale(range: -60...0, logarithmic: false)
        XCTAssertEqual(threshold.value(at: 0.5), -30, accuracy: 0.0001)
    }

    func testLogarithmicFrequencyAndTime() {
        for range in [20.0...20_000, 0.1...500, 5...2_000] {
            let scale = EncoderScale(range: range, logarithmic: true)
            for position in [0.0, 0.25, 0.5, 0.75, 1] {
                XCTAssertEqual(scale.normalized(scale.value(at: position)), position, accuracy: 0.0001)
            }
            XCTAssertEqual(scale.value(at: -1), range.lowerBound, accuracy: 0.0001)
            XCTAssertEqual(scale.value(at: 2), range.upperBound, accuracy: 0.0001)
        }
    }
}
