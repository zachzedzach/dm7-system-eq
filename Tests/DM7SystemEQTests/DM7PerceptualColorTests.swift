import XCTest
@testable import DM7SystemEQ

final class DM7PerceptualColorTests: XCTestCase {
    func testBandColorsReachP3BoundaryAndKeepTheirHues() {
        for (rgb, hue) in zip(DM7PerceptualColor.bandLinearP3, DM7PerceptualColor.hues) {
            XCTAssertEqual(max(rgb.x, max(rgb.y, rgb.z)), 1, accuracy: 0.00001)
            XCTAssertLessThan(min(rgb.x, min(rgb.y, rgb.z)), 0.0005)
            XCTAssertGreaterThanOrEqual(min(rgb.x, min(rgb.y, rgb.z)), 0)
            let r = 1.2249401763 * rgb.x - 0.2249401763 * rgb.y
            let g = -0.0420569547 * rgb.x + 1.0420569547 * rgb.y
            let b = -0.0196375546 * rgb.x - 0.0786360456 * rgb.y + 1.0982736002 * rgb.z
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
            let labB = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
            let actualHue = (atan2(labB, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
            XCTAssertEqual(actualHue, hue, accuracy: 0.02)
        }
    }
}
