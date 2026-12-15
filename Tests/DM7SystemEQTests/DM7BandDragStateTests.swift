import CoreGraphics
import XCTest
@testable import DM7SystemEQ

final class DM7BandDragStateTests: XCTestCase {
    private let plot = CGSize(width: 600, height: 400)

    func testEveryBandCanCrossOtherBandsAndReachBothEnds() {
        for kind in DM7BandKind.allCases {
            let initial = DM7BandSettings.defaults(for: kind)
            for target in [20.0, 40, 10_000, 20_000] {
                var drag = DM7BandDragState(band: initial, shiftDown: false, commandDown: false)
                let dx = log(target / initial.frequency) / log(1_000) * Double(plot.width)
                let result = drag.update(current: initial, translation: CGSize(width: dx, height: -50),
                                         shiftDown: false, commandDown: false, plotSize: plot)
                XCTAssertEqual(result.frequency, target, accuracy: 0.001, "Band \(kind), target \(target)")
                XCTAssertEqual(result.gain, 5, accuracy: 0.001)
            }
        }
    }

    func testSecondBandWorksOutsideItsFormerRange() {
        var settings = DM7EQSettings.default
        settings.highPass.isEnabled = false
        settings.lowPass.isEnabled = false
        for frequency in [40.0, 12_000] {
            settings.bands[1].frequency = frequency
            settings.bands[1].gain = 6
            let response = DM7EQProcessor.responseDB(at: frequency, settings: settings, sampleRate: 48_000)
            XCTAssertEqual(response, 6, accuracy: 0.1)
        }
    }

    func testFinalPointerPositionDoesNotJumpOnRelease() {
        let initial = DM7BandSettings.defaults(for: .bass)
        var drag = DM7BandDragState(band: initial, shiftDown: false, commandDown: false)
        let position = CGSize(width: 72, height: -36)
        let lastFrame = drag.update(current: initial, translation: position, shiftDown: false, commandDown: false, plotSize: plot)
        let release = drag.update(current: lastFrame, translation: position, shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertEqual(release, lastFrame)
    }

    func testFreeDragUsesOffsetAndSwitchesToAndFromQWithoutJumping() {
        let initial = DM7BandSettings.defaults(for: .lowMid)
        var drag = DM7BandDragState(band: initial, shiftDown: false, commandDown: false)
        let atStart = drag.update(current: initial, translation: .zero, shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertEqual(atStart, initial)

        let free = drag.update(current: atStart, translation: CGSize(width: 60, height: -40), shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertEqual(free.frequency, initial.frequency * pow(1_000, 0.1), accuracy: 0.001)
        XCTAssertEqual(free.gain, 4, accuracy: 0.001)

        let shiftStart = drag.update(current: free, translation: CGSize(width: 70, height: -40), shiftDown: true, commandDown: false, plotSize: plot)
        XCTAssertEqual(shiftStart, free)
        let quality = drag.update(current: shiftStart, translation: CGSize(width: 90, height: -20), shiftDown: true, commandDown: false, plotSize: plot)
        XCTAssertEqual(quality.q, free.q * 2, accuracy: 0.001)
        XCTAssertEqual(quality.frequency, free.frequency)
        XCTAssertEqual(quality.gain, free.gain)

        let shiftEnd = drag.update(current: quality, translation: CGSize(width: 100, height: -20), shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertEqual(shiftEnd, quality)
        let resumed = drag.update(current: shiftEnd, translation: CGSize(width: 130, height: -40), shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertGreaterThan(resumed.frequency, quality.frequency)
        XCTAssertEqual(resumed.gain, quality.gain + 2, accuracy: 0.001)
    }

    func testShiftTemporarilyOverridesCommandAxisLock() {
        let initial = DM7BandSettings.defaults(for: .highMid)
        var drag = DM7BandDragState(band: initial, shiftDown: false, commandDown: true)
        let locked = drag.update(current: initial, translation: CGSize(width: 30, height: 2), shiftDown: false, commandDown: true, plotSize: plot)
        XCTAssertGreaterThan(locked.frequency, initial.frequency)
        XCTAssertEqual(locked.gain, initial.gain)

        let shiftStart = drag.update(current: locked, translation: CGSize(width: 40, height: 4), shiftDown: true, commandDown: true, plotSize: plot)
        XCTAssertEqual(shiftStart, locked)
        let quality = drag.update(current: shiftStart, translation: CGSize(width: 60, height: 40), shiftDown: true, commandDown: true, plotSize: plot)
        XCTAssertEqual(quality.q, locked.q * 2, accuracy: 0.001)
        let shiftEnd = drag.update(current: quality, translation: CGSize(width: 170, height: 50), shiftDown: false, commandDown: true, plotSize: plot)
        XCTAssertEqual(shiftEnd, quality)
        let resumed = drag.update(current: shiftEnd, translation: CGSize(width: 200, height: 100), shiftDown: false, commandDown: true, plotSize: plot)
        XCTAssertGreaterThan(resumed.frequency, quality.frequency)
        XCTAssertEqual(resumed.gain, quality.gain)
    }

    func testShiftDragRespondsToSmallMovementsAndClampsQ() {
        let initial = DM7BandSettings.defaults(for: .lowMid)
        var drag = DM7BandDragState(band: initial, shiftDown: true, commandDown: false)
        let small = drag.update(current: initial, translation: CGSize(width: 5, height: 80), shiftDown: true, commandDown: false, plotSize: plot)
        XCTAssertEqual(small.q, initial.q * pow(2, 0.25), accuracy: 0.0001)
        XCTAssertEqual(small.frequency, initial.frequency)
        XCTAssertEqual(small.gain, initial.gain)
        let lower = drag.update(current: small, translation: CGSize(width: -20, height: 0), shiftDown: true, commandDown: false, plotSize: plot)
        XCTAssertEqual(lower.q, initial.q / 2, accuracy: 0.0001)
        let maximum = drag.update(current: lower, translation: CGSize(width: 500, height: 0), shiftDown: true, commandDown: false, plotSize: plot)
        XCTAssertEqual(maximum.q, 10)
    }

    func testCommandLocksToVerticalUntilReleased() {
        let initial = DM7BandSettings.defaults(for: .lowMid)
        var drag = DM7BandDragState(band: initial, shiftDown: false, commandDown: true)
        let locked = drag.update(current: initial, translation: CGSize(width: 2, height: -30), shiftDown: false, commandDown: true, plotSize: plot)
        XCTAssertEqual(locked.frequency, initial.frequency)
        XCTAssertGreaterThan(locked.gain, initial.gain)
        let released = drag.update(current: locked, translation: CGSize(width: 20, height: -40), shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertEqual(released, locked)
        let free = drag.update(current: released, translation: CGSize(width: 50, height: -50), shiftDown: false, commandDown: false, plotSize: plot)
        XCTAssertGreaterThan(free.frequency, released.frequency)
        XCTAssertGreaterThan(free.gain, released.gain)
    }
}
