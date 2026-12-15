import XCTest
@testable import DM7SystemEQ

final class SpectrumAnalysisPlanTests: XCTestCase {
    func testCachedMappingMatchesLogarithmicDisplay() throws {
        for rate in [44_100.0, 48_000, 96_000, 192_000] {
            let period = Int(rate / 28)
            let plan = try XCTUnwrap(SpectrumAnalysisPlan(sampleRate: rate, binCount: 128,
                                                          fftSize: 4096, period: period))
            let range = min(20_000, rate / 2) / 20
            let binFrequency = rate / 4096
            for bucket in 0..<128 {
                let lower = 20 * pow(range, Double(bucket) / 128)
                let upper = 20 * pow(range, Double(bucket + 1) / 128)
                let first = max(1, Int(floor(lower / binFrequency)))
                let last = min(2047, max(first, Int(ceil(upper / binFrequency))))
                XCTAssertEqual(plan.firstBins[bucket], first)
                XCTAssertEqual(plan.lastBins[bucket], last)
            }
            XCTAssertEqual(plan.holdFrames, Int(rate * 0.5))
            XCTAssertGreaterThan(plan.attack, 0)
            XCTAssertLessThan(plan.release, 1)
        }
    }
}
